import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../platform/host/native_host_session_connector.dart';
import '../account/game_identity_verification.dart';
import 'bridge_first_use_game_identity.dart';
import 'bridge_online_installation_adapter.dart';
import 'online_installation_port.dart';
import 'online_review_failure.dart';
import 'online_review_port.dart';

// A narrow native route, not the complete firstUse capability or entry policy.
final class BridgeOnlineReviewAdapter
    implements
        OnlineReviewPort,
        OnlineReviewGameIdentitySource,
        OnlineReviewRecoveryPort {
  BridgeOnlineReviewAdapter(this.session, {this.onModeChanged});
  final Future<void> Function()? onModeChanged;
  static const capability = 'onboarding.onlineReview.v1';
  static const retainedCapability = 'onboarding.onlineReview.v2';
  static const reauthorizationCapability =
      'onboarding.onlineReauthorization.v1';
  static const _recoveryTimeout = Duration(seconds: 20);
  bool get _v2 => session.hostCapabilities.contains(retainedCapability);
  bool get _available => _v2 || session.hostCapabilities.contains(capability);
  final BridgeClientSession session;
  @override
  late final GameIdentityVerificationPort gameIdentity =
      BridgeFirstUseGameIdentity(session, () => _current?.revision);
  OnlineReviewSnapshot? _current;
  String? _key;
  int? _generation;
  bool? _observedV2;
  _OnlineAuthCancellation? _authWait;
  int _epoch = 0;
  void _invalidate() {
    _epoch++;
    _current = null;
    _key = null;
    _generation = null;
    _observedV2 = null;
  }

  @override
  Stream<void> get invalidations => session.events
      .where(
        (e) => const {
          'account.changed',
          'bootstrap.invalidated',
          'onboarding.changed',
          'gameLog.changed',
        }.contains(e.name),
      )
      .map((_) {
        _invalidate();
      });
  @override
  Future<OnlineReviewSnapshot> read() async {
    if (!_available) {
      _invalidate();
      return const OnlineReviewSnapshot();
    }
    return _request('read', const {});
  }

  @override
  Future<OnlineReviewSnapshot> realignAndRead() async {
    await _realign();
    return _request('read', const {}, recovery: true);
  }

  Future<void> _realign() async {
    final epoch = _epoch;
    try {
      await NativeHostSessionConnector.realignGeneration(
        session,
        timeout: _recoveryTimeout,
      );
    } on Object catch (failure) {
      throw OnlineReviewRequestFailure(OnlineReviewFailure.codeOf(failure));
    }
    if (epoch != _epoch) throw OnlineReviewRequestFailure('client:superseded');
  }

  @override
  Future<OnlineReviewSnapshot> cancelPending() async {
    if (!_v2) throw OnlineReviewRequestFailure('client:capability');
    if (_authWait != null) {
      throw OnlineReviewRequestFailure('client:superseded');
    }
    // Do not replay a cancel or use an observation cached before the failure.
    final OnlineReviewSnapshot current;
    try {
      current = await _request('read', const {}, recovery: true);
    } on OnlineReviewFailure catch (failure) {
      if (failure.code == 'client:superseded') rethrow;
      if (failure.code == 'client:generation' ||
          failure.code == 'host:firstUse.context_changed') {
        await _realign();
      }
      return _cancelFromMode();
    }
    if (!current.canCancel ||
        current.state == OnlineReviewState.operationInProgress ||
        current.state == OnlineReviewState.authorizing ||
        !await _installationIdle(current.revision!)) {
      return current;
    }
    if (!identical(current, _current)) {
      throw OnlineReviewRequestFailure('client:superseded');
    }
    if (_generation != session.activeGeneration) {
      throw OnlineReviewRequestFailure('client:generation');
    }
    return _request('cancel', {'revision': current.revision}, recovery: true);
  }

  Future<OnlineReviewSnapshot> _cancelFromMode() async {
    if (!_v2) throw OnlineReviewRequestFailure('client:capability');
    final epoch = ++_epoch;
    final generation = session.activeGeneration;
    final response = await _receive('onboarding.mode.read', const {
      'schemaVersion': 1,
    }, timeout: _recoveryTimeout);
    _requireCurrent(epoch, generation, response.sessionGeneration);
    final payload = response.payload;
    final revision = payload['revision'];
    final state = payload['state'];
    if (payload['schemaVersion'] is! int ||
        payload['schemaVersion'] != 1 ||
        revision is! int ||
        revision < 0 ||
        revision > 9223372036854775807 ||
        !OnlineReviewModeState.values.any((mode) => mode.name == state)) {
      throw const _OnlineReviewWireFailure('schema');
    }
    if (state != 'signInRequired' || !await _installationIdle(revision)) {
      return const OnlineReviewSnapshot();
    }
    return _request('cancel', {'revision': revision}, recovery: true);
  }

  // A recovery cancel must never retire an installation that another entry
  // already started: only an idle installation for this revision is cancelled.
  Future<bool> _installationIdle(int revision) async {
    if (!session.hostCapabilities.contains(
      BridgeOnlineInstallationAdapter.capability,
    )) {
      return false;
    }
    final epoch = _epoch;
    final generation = session.activeGeneration;
    final response = await _receive('onboarding.onlineInstallation.read', {
      'schemaVersion': 1,
      'revision': revision,
    }, timeout: _recoveryTimeout);
    _requireCurrent(epoch, generation, response.sessionGeneration);
    final OnlineInstallationSnapshot observed;
    try {
      observed = OnlineInstallationWire.parse(
        response.payload,
        revision,
        generation,
      );
    } on FormatException {
      throw OnlineReviewRequestFailure('client:wire.installation');
    }
    return observed.phase == OnlineInstallationPhase.idle;
  }

  @override
  Future<OnlineReviewSnapshot> execute(
    OnlineReviewAction action,
    int revision, {
    String? confirmationKey,
  }) {
    final waiting = _authWait;
    if (action == OnlineReviewAction.cancel && waiting != null) {
      // A same-generation notification revokes review facts, not the original
      // outstanding authentication request's narrow cancellation provenance.
      if (!_available ||
          waiting.generation != session.activeGeneration ||
          waiting.v2 != _v2 ||
          waiting.revision != revision ||
          waiting.cancelling) {
        throw OnlineReviewRequestFailure(
          !_available
              ? 'client:capability'
              : waiting.generation != session.activeGeneration
              ? 'client:generation'
              : 'client:superseded',
        );
      }
      waiting.cancelling = true;
      _key = null;
      return _cancelAuthentication(waiting);
    }
    final current = _current;
    if (!_available ||
        current == null ||
        _generation != session.activeGeneration ||
        _observedV2 != _v2 ||
        current.revision != revision ||
        !(switch (action) {
          OnlineReviewAction.begin => current.canBegin,
          OnlineReviewAction.login => current.canLogin,
          OnlineReviewAction.resume => _v2 && current.canResume,
          OnlineReviewAction.reauthorize =>
            _v2 &&
                current.canReauthorize &&
                session.hostCapabilities.contains(reauthorizationCapability),
          OnlineReviewAction.review => current.canReview,
          OnlineReviewAction.confirm =>
            current.canConfirm && confirmationKey == _key && _key != null,
          OnlineReviewAction.cancel => current.canCancel,
        })) {
      throw OnlineReviewRequestFailure(
        !_available || _observedV2 != null && _observedV2 != _v2
            ? 'client:capability'
            : _generation != null && _generation != session.activeGeneration
            ? 'client:generation'
            : 'client:superseded',
      );
    }
    // Keep only the observed mode revision for cancelling an in-flight login;
    // the confirmation key is consumed before any asynchronous write starts.
    _key = null;
    if (action == OnlineReviewAction.login ||
        action == OnlineReviewAction.resume ||
        action == OnlineReviewAction.reauthorize) {
      if (waiting != null) {
        throw OnlineReviewRequestFailure('client:superseded');
      }
      final receipt = _OnlineAuthCancellation(
        session.activeGeneration,
        _v2,
        revision,
      );
      _authWait = receipt;
      return _authenticate(action, receipt);
    }
    return _request(action.name, {
      'revision': revision,
      if (action == OnlineReviewAction.confirm)
        'confirmationKey': confirmationKey,
    });
  }

  Future<OnlineReviewSnapshot> _authenticate(
    OnlineReviewAction action,
    _OnlineAuthCancellation receipt,
  ) async {
    try {
      return await _request(action.name, {'revision': receipt.revision});
    } finally {
      // An original cancellation already in flight still owns its real ack.
      if (identical(_authWait, receipt) && !receipt.cancelling) {
        _authWait = null;
      }
    }
  }

  Future<OnlineReviewSnapshot> _cancelAuthentication(
    _OnlineAuthCancellation receipt,
  ) async {
    try {
      return await _request('cancel', {'revision': receipt.revision});
    } finally {
      if (identical(_authWait, receipt)) _authWait = null;
    }
  }

  Future<OnlineReviewSnapshot> _request(
    String action,
    Map<String, Object?> payload, {
    bool recovery = false,
  }) async {
    final epoch = ++_epoch;
    final generation = session.activeGeneration;
    final v2 = _v2;
    try {
      if (!_available || recovery && !v2) {
        throw OnlineReviewRequestFailure('client:capability');
      }
      final response = await _receive(
        'onboarding.onlineReview.${v2 ? 'v2.' : ''}$action',
        {'schemaVersion': v2 ? 2 : 1, ...payload},
        // Browser authorization and actual cleanup can exceed ordinary reads.
        timeout: recovery ? _recoveryTimeout : const Duration(minutes: 5),
      );
      _requireCurrent(epoch, generation, response.sessionGeneration);
      if (v2 != _v2 ||
          action == 'reauthorize' &&
              !session.hostCapabilities.contains(reauthorizationCapability) ||
          !_available) {
        throw OnlineReviewRequestFailure('client:capability');
      }
      final value = OnlineReviewWire.parse(
        response.payload,
        retainedProtocol: v2,
        reauthorizationSupported:
            v2 && session.hostCapabilities.contains(reauthorizationCapability),
      );
      _current = value;
      _key = value.confirmationKey;
      _generation = generation;
      _observedV2 = v2;
      if (action == 'begin' || action == 'cancel') {
        await onModeChanged?.call();
        _requireCurrent(epoch, generation, response.sessionGeneration);
      }
      return value;
    } on Object catch (failure) {
      if (epoch != _epoch) {
        throw OnlineReviewRequestFailure('client:superseded');
      }
      _invalidate();
      if (failure is OnlineReviewFailure) rethrow;
      throw OnlineReviewRequestFailure(OnlineReviewFailure.codeOf(failure));
    }
  }

  Future<BridgeEnvelope> _receive(
    String name,
    Map<String, Object?> payload, {
    Duration? timeout,
  }) async {
    final BridgeEnvelope response;
    try {
      response = await session.request(
        name,
        payload: payload,
        timeout: timeout,
      );
    } on Object catch (failure) {
      throw OnlineReviewRequestFailure(OnlineReviewFailure.codeOf(failure));
    }
    if (response.accountContext != null) {
      throw OnlineReviewRequestFailure('client:accountContext');
    }
    if (response.status != 'ok' || response.error != null) {
      throw OnlineReviewRequestFailure('client:status');
    }
    return response;
  }

  void _requireCurrent(int epoch, int generation, int responseGeneration) {
    if (epoch != _epoch) {
      throw OnlineReviewRequestFailure('client:superseded');
    }
    if (generation != session.activeGeneration ||
        responseGeneration != generation) {
      throw OnlineReviewRequestFailure('client:generation');
    }
  }
}

// UI transport provenance only, never a Native physical-exit/installation proof.
final class _OnlineAuthCancellation {
  _OnlineAuthCancellation(this.generation, this.v2, this.revision);
  final int generation, revision;
  final bool v2;
  bool cancelling = false;
}

abstract final class OnlineReviewWire {
  static OnlineReviewSnapshot parse(
    Map<String, Object?> raw, {
    bool retainedProtocol = false,
    bool reauthorizationSupported = false,
  }) {
    _shape(raw, 'shape', {
      'schemaVersion',
      'revision',
      'modeState',
      'identity',
      if (retainedProtocol) 'retainsSession',
    });
    if (raw['schemaVersion'] is! int ||
        raw['schemaVersion'] != (retainedProtocol ? 2 : 1) ||
        raw['revision'] is! int ||
        (raw['revision'] as int) < 0 ||
        (raw['revision'] as int) > 9223372036854775807) {
      _bad('schema');
    }
    final mode = _enum(
      raw['modeState'],
      OnlineReviewModeState.values,
      'modeState',
    );
    final retained = retainedProtocol ? raw['retainsSession'] : false;
    if (retained is! bool ||
        mode == OnlineReviewModeState.offline && !retained ||
        retained &&
            (mode == OnlineReviewModeState.local ||
                mode == OnlineReviewModeState.online)) {
      _bad('retained');
    }
    final value = raw['identity'];
    if (value is! Map<String, Object?>) _bad('identityShape');
    _shape(value, 'identityShape', const {
      'state',
      'localHandle',
      'authoritativeHandle',
      'accountDisplayName',
      'confirmationKey',
    });
    final state = _enum(value['state'], OnlineReviewState.values, 'state');
    final local = _handle(value['localHandle']),
        remote = _handle(value['authoritativeHandle']);
    final display = value['accountDisplayName'], key = value['confirmationKey'];
    if (display != null &&
        (display is! String ||
            display.trim().isEmpty ||
            display.length > 128 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(display))) {
      _bad('display');
    }
    if (key != null &&
        (key is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(key))) {
      _bad('key');
    }
    final reviewed = state == OnlineReviewState.reviewRequired;
    final accountReviewed = state == OnlineReviewState.accountReviewRequired;
    final installedReviewed =
        state == OnlineReviewState.installedReviewRequired;
    if ((reviewed || accountReviewed || installedReviewed) != (key != null)) {
      _bad('keyPresence');
    }
    if ((accountReviewed ||
            state == OnlineReviewState.accountConfirmedForHandoff) &&
        (!retained ||
            mode != OnlineReviewModeState.signInRequired ||
            local != null)) {
      _bad('accountReview');
    }
    final matched =
        local != null &&
        remote != null &&
        local.toLowerCase() == remote.toLowerCase();
    if ((installedReviewed || state == OnlineReviewState.boundOnlineIdentity) &&
        (mode != OnlineReviewModeState.online || !matched)) {
      _bad('installedReview');
    }
    if ((reviewed || state == OnlineReviewState.confirmedForHandoff) &&
        (mode != OnlineReviewModeState.signInRequired || !matched)) {
      _bad('review');
    }
    if ((mode == OnlineReviewModeState.local ||
            mode == OnlineReviewModeState.offline) &&
        state != OnlineReviewState.notStarted) {
      _bad('localMode');
    }
    return OnlineReviewSnapshot(
      revision: raw['revision'] as int,
      modeState: mode,
      state: state,
      localHandle: local,
      authoritativeHandle: remote,
      accountDisplayName: display as String?,
      confirmationKey: key as String?,
      retainsSession: retained,
      reauthorizationSupported: retainedProtocol && reauthorizationSupported,
    );
  }

  static T _enum<T extends Enum>(Object? value, List<T> values, String check) =>
      values.where((s) => s.name == value).singleOrNull ?? _bad(check);
  static void _shape(
    Map<String, Object?> raw,
    String check,
    Set<String> fields,
  ) {
    if (raw.length != fields.length || !fields.every(raw.containsKey)) {
      _bad(check);
    }
  }

  static String? _handle(Object? value) {
    if (value == null) return null;
    if (value is! String ||
        !RegExp(r'^[\p{L}\p{N}_.-]{2,64}$', unicode: true).hasMatch(value)) {
      _bad('handle');
    }
    return value;
  }

  static Never _bad(String check) => throw _OnlineReviewWireFailure(check);
}

final class _OnlineReviewWireFailure extends FormatException
    implements OnlineReviewFailure {
  const _OnlineReviewWireFailure(String check) : super('client:wire.$check');

  @override
  String get code => message;
}
