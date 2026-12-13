import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/account/account_models.dart';
import '../../features/onboarding/connection_mode_port.dart';
import '../../features/personal_profile/bridge_profile_wallpaper_packs.dart';
import '../../features/personal_profile/profile_wallpaper_packs.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/activity_scope_handoff.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_connection.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../platform/window/menu_bridge_relay.dart';
import '../../shared/bounded_inline_avatar.dart';
import '../diagnostics/menu_relay_diagnostics.dart';
import 'menu_relay_greeting_deadline.dart';

typedef _ActivityIdentity = ({int relay, int account, int? connection});

/// The menu engine's side of the page relay: one real [BridgeClientSession]
/// whose frames travel through the primary engine. Hiding the menu closes
/// traffic the way offline mode does, so a hidden hall sends nothing.
final class MenuPageRelay extends ChangeNotifier
    implements ConnectionModeControl {
  // greetingElapsed is a fake-time seam; production always uses Stopwatch.
  MenuPageRelay(this._channel, {Duration Function()? greetingElapsed})
    : _retryDeadline = MenuGreetingDeadline(retryLimit, greetingElapsed);
  static const retryLimit = Duration(minutes: 5);

  final MethodChannel _channel;
  final MenuGreetingDeadline _retryDeadline;
  int _opening = -1;
  int _connectRefusedOpening = -2;
  (int, int, int, bool, bool, bool)? _loggedState;
  final _generationLog = MenuRelayGenerationDiagnostics();
  bool _enabled = false, _wanted = false, _disposed = false;

  /// The primary's online fact, kept while the menu is hidden: hiding is not
  /// going offline (see [hostMode]).
  bool _hostOnline = false;
  _RelayConnection? _connection;
  BridgeClientSession? _session;
  _MenuGreeting? _greeting;
  int _contextRevision = 0;
  Object? _relay, _epoch;
  _ActivityIdentity? _activityIdentity;
  Completer<void>? _paused;
  final _exits = <Future<void> Function()>{};
  final _clientOnly = StreamController<String>.broadcast(sync: true);

  /// A page asked for something that is done in the client only (the name of
  /// the request). It was answered here and never left the menu.
  Stream<String> get clientOnlyAsked => _clientOnly.stream;

  /// The relayed page the user touched last (pages share one session).
  Object? lastTouched;

  int get opening => _opening;
  bool get enabled => _enabled;
  bool get active => _enabled && _wanted;

  /// The connection mode for pages that must keep their writes when the menu
  /// hides (organizations, main fleet): it follows the primary's online fact,
  /// not visibility. Images and the hall use this relay itself, which closes
  /// with the menu. A hidden menu sends nothing either way: the primary and
  /// native refuse it, and reads in flight are cancelled there.
  ConnectionModeControl get hostMode => _hostMode;
  late final _hostMode = _HostMode(this);

  /// Pages using the shared session. They outlive a session replaced after a
  /// revocation (they connect again), so only switching the relay off or
  /// disposing it forgets them.
  final _holders = <Object>{};

  /// The user's own name and avatar while this opening is shown; gone when the
  /// menu hides or the session is released.
  AccountProfile? get ownProfile => _ownProfile;
  AccountProfile? _ownProfile;

  /// Whether the user counts as online for a rally, as the client decides it.
  bool get countedOnline => _countedOnline;
  bool _countedOnline = true;

  /// Whether the account is SCM-only, as the client decides it.
  bool get scmOnly => _scmOnly;
  bool _scmOnly = false;

  /// Moves when the account behind the session changes.
  int get contextRevision => _contextRevision;

  static _ActivityIdentity? _activityIdentityOf(Map<Object?, Object?> state) =>
      switch ((
        state['relay'],
        state['generation'],
        state['activityConnection'],
      )) {
        (final int relay, final int account, final int? connection) => (
          relay: relay,
          account: account,
          connection: connection,
        ),
        _ => null,
      };

  /// Binds a click even before this opening has greeted the primary.
  bool Function()? captureActivityOpen() {
    final identity = _activityIdentity;
    if (!active || identity == null) return null;
    final opening = _opening, context = _contextRevision;
    return () {
      final session = _session;
      return active &&
          _opening == opening &&
          _contextRevision == context &&
          _activityIdentity == identity &&
          _relay == identity.relay &&
          session != null &&
          !session.isClosed &&
          session.activeGeneration == identity.account &&
          ActivityProtocol.of(session).connection.value == identity.connection;
    };
  }

  /// A page whose network work must have exited before the primary may switch
  /// the connection mode of a hidden menu. Returns the removal.
  void Function() registerExit(Future<void> Function() exited) {
    _exits.add(exited);
    return () => _exits.remove(exited);
  }

  /// From the surface's snapshot, on every opening and hide.
  void update({
    required int opening,
    required bool wanted,
    required bool enabled,
  }) {
    final wasActive = active, previous = _opening;
    _opening = opening;
    _wanted = wanted;
    _enabled = enabled;
    if (!active || previous != opening) {
      _stopGreeting();
      _retryDeadline.reset();
    }
    if (!enabled) _holders.clear();
    if (!enabled && _session != null) unawaited(release());
    if (!active) _ownProfile = null;
    if (_session case final session?
        when wasActive != active || previous != opening) {
      ActivityProtocol.of(session).windowChanged();
    }
    if (wasActive != active) notifyListeners();
    if (wasActive && !active) unawaited(_confirmExit(previous));
  }

  /// Hiding cancelled this engine's work (its mode closed with [active]). Once
  /// that work has really exited, the primary hears so for the hidden opening.
  Future<void> _confirmExit(int opening) async {
    await Future.wait([
      for (final exited in _exits.toList())
        exited().then<void>((_) {}, onError: (Object _) {}),
    ]);
    await _channel
        .invokeMethod<void>('bridgeRelay', {
          'opening': opening,
          'action': 'exited',
        })
        .then<void>((_) {}, onError: (Object _) {});
  }

  /// The surface's snapshot. A new native tools epoch means the account or
  /// session detached, so nothing of the old session may be reused.
  void fromSnapshot(int opening, bool wanted, Map<Object?, Object?> value) {
    final epoch = value['localToolsEpoch'];
    if (epoch != null && epoch != _epoch) {
      if (_epoch != null) _revoke();
      _epoch = epoch;
    }
    if (wanted && (!active || opening != _opening)) {
      final identity = value['pageRelayActivityIdentity'];
      _activityIdentity = identity is Map
          ? _activityIdentityOf(identity)
          : null;
    }
    update(
      opening: opening,
      wanted: wanted,
      enabled: wanted ? value['pageRelay'] == true : _enabled,
    );
  }

  void _revoke() {
    _contextRevision++;
    _retryDeadline.reset();
    unawaited(release());
  }

  Future<WallpaperImageStatus> readOwnerWallpaper(String id) async {
    final opening = _opening, revision = _contextRevision;
    bool current() =>
        active && opening == _opening && revision == _contextRevision;

    // Already stopped: take the fallback at once instead of adding another
    // listener to a greeting other pages keep pending (12-05 review P2).
    if (greetingStopped) return const WallpaperImageStatus('unknown');
    final holder = Object();
    try {
      final connected = connect(holder: holder);
      final greeting = _greeting;
      final session = await Future.any<BridgeClientSession?>([
        connected,
        if (greeting != null) greeting.stopping.future.then((_) => null),
      ]);
      if (session == null && greeting?.stopped == true) {
        return const WallpaperImageStatus('unknown');
      }
      if (session == null || !current()) {
        throw const BridgeDisconnectedException();
      }
      if (!session.hostCapabilities.contains('wallpapers.imageStatus')) {
        return const WallpaperImageStatus('unknown');
      }
      final status = await BridgeProfileWallpaperPacks(session)
          .image(id, visitor: false);
      if (!current()) throw const BridgeDisconnectedException();
      return status;
    } finally {
      unawaited(releaseFor(holder));
    }
  }

  /// Shares the current opening's greeting, including its temporary retries.
  /// Null means the greeting was cancelled or the relay cannot serve it.
  Future<BridgeClientSession?> connect({Object? holder}) {
    if (!active || _disposed) {
      if (_connectRefusedOpening != _opening) {
        _connectRefusedOpening = _opening;
        MenuRelayDiagnostics.record('connectRefused', {
          'enabled': _enabled,
          'wanted': _wanted,
          'disposed': _disposed,
        });
      }
      return Future.value(null);
    }
    if (holder != null) _holders.add(holder);
    if (_greeting case final pending?) {
      _deadlineStopped(pending);
      return pending.result.future;
    }
    _retryDeadline.resume();
    final greeting = _greeting = _MenuGreeting(_opening, _retryDeadline);
    unawaited(_hello(greeting));
    return greeting.result.future;
  }

  /// Why the current greeting has not connected yet; null while none failed.
  String? get greetingProblem =>
      _greeting?.problem ?? (greetingStopped ? 'noAnswer' : null);

  bool get greetingStopped => _retryDeadline.stopped;

  /// Restarts a stopped greeting when the user asks to try again.
  void retryGreeting() {
    if (!active || _disposed || !greetingStopped) return;
    _retryDeadline.reset();
    final greeting = _greeting;
    if (greeting == null) {
      notifyListeners();
      unawaited(connect());
      return;
    }
    if (greeting.stopping.isCompleted) greeting.stopping = Completer<void>();
    greeting.nextDelay = 1;
    notifyListeners();
    unawaited(_hello(greeting));
  }

  void _noteProblem(_MenuGreeting greeting, String problem) {
    if (greeting.problem == problem) return;
    greeting.problem = problem;
    MenuRelayDiagnostics.record('greetingProblem', {'problem': problem});
    if (!_disposed) notifyListeners();
  }

  bool _isCurrent(_MenuGreeting greeting) =>
      !_disposed &&
      active &&
      greeting.opening == _opening &&
      identical(_greeting, greeting);

  bool _deadlineStopped(_MenuGreeting greeting) {
    if (!greeting.stopped) return false;
    _stopRetrying(greeting);
    return true;
  }

  Future<void> _hello(_MenuGreeting greeting, {bool retry = false}) async {
    if (!_isCurrent(greeting) || _deadlineStopped(greeting)) return;
    if (retry) _retryDeadline.start();
    _retryDeadline.arm(() => _stopRetrying(greeting));
    final deadline = greeting.timer = Timer(const Duration(seconds: 5), () {
      _noteProblem(greeting, 'noAnswer');
      _retryGreeting(greeting);
    });
    // An in-flight platform call may still answer after its deadline.
    bool awaitingReply() =>
        _isCurrent(greeting) &&
        identical(greeting.timer, deadline) &&
        !_deadlineStopped(greeting);

    String? reply;
    try {
      reply = await _channel.invokeMethod<String>('bridgeRelay', {
        'opening': greeting.opening,
        'action': 'hello',
      });
    } catch (error, stack) {
      if (!awaitingReply()) return;
      switch (error) {
        case PlatformException(code: 'menu.closed') ||
            BridgeDisconnectedException() ||
            TimeoutException() ||
            BridgeTimeoutException():
          _noteProblem(greeting, 'noAnswer');
          _retryGreeting(greeting);
        // These used to end the greeting for good, so the page said "reopen
        // the menu" (feedback 15). A primary that is still starting has no
        // handler yet, and a refusal may clear: keep retrying with back-off
        // and say why meanwhile.
        case MissingPluginException():
          _noteProblem(greeting, 'clientStarting');
          _retryGreeting(greeting);
        case PlatformException():
          _noteProblem(greeting, 'refused');
          _retryGreeting(greeting);
        default:
          _failGreeting(greeting, error, stack);
      }
      return;
    }
    if (!awaitingReply()) return;
    deadline.cancel();
    greeting.timer = null;
    if (reply == null) {
      _noteProblem(greeting, 'refused');
      _retryGreeting(greeting);
      return;
    }
    try {
      final state = jsonDecode(reply) as Map;
      // A reply must name its generation even when a session is cached;
      // otherwise a stale session would pass as verified (12-03 review).
      if (state['generation'] is! int) {
        throw const FormatException('hello reply without a generation');
      }
      // Another primary composition: its session is not this one.
      if (_session != null && state['relay'] != _relay) {
        _contextRevision++;
        unawaited(_closeSession());
        if (!_isCurrent(greeting)) return;
      }
      _relay = state['relay'];
      final newSession = _session == null;
      final session = _session ??= _open(state['generation'] as int);
      _applyState(state);
      final capabilities = state['capabilities'];
      MenuRelayDiagnostics.record('hello', {
        'opening': greeting.opening,
        ..._generationLog.fields(
          state['generation'] as int,
          session.activeGeneration,
        ),
        'caps': capabilities is List ? capabilities.length : -1,
        'read': session.hostCapabilities.contains('communities.read'),
        'comms':
            capabilities is List &&
            capabilities.contains('communities.commands'),
        'spaces':
            capabilities is List && capabilities.contains('socialSpaces.core'),
        'browser':
            capabilities is List &&
            capabilities.contains(
              'applicationPreferences.menu.externalBrowser',
            ),
        'accepted': session.hostCapabilities.contains('communities.commands'),
        'newSession': newSession,
      });
      if (_isCurrent(greeting)) _stopGreeting(session);
    } catch (error, stack) {
      if (_isCurrent(greeting)) _failGreeting(greeting, error, stack);
    }
  }

  void _retryGreeting(_MenuGreeting greeting) {
    if (!_isCurrent(greeting) || _deadlineStopped(greeting)) return;
    greeting.timer?.cancel();
    final delay = greeting.nextDelay;
    greeting.nextDelay = math.min(delay * 2, 30);
    greeting.timer = Timer(Duration(seconds: delay), () {
      unawaited(_hello(greeting, retry: true));
    });
  }

  void _stopRetrying(_MenuGreeting greeting) {
    if (!_isCurrent(greeting) || greeting.stopping.isCompleted) return;
    _retryDeadline.stop();
    greeting.stopping.complete();
    MenuRelayDiagnostics.record('greetingStopped', const {});
    greeting.timer?.cancel();
    greeting.timer = null;
    // Page greetings stay pending; wallpaper waits end through stopping.
    if (!_disposed) notifyListeners();
  }

  void _stopGreeting([BridgeClientSession? session]) {
    final greeting = _greeting;
    _greeting = null;
    greeting?.timer?.cancel();
    _retryDeadline.cancelTimer();
    if (session != null) _retryDeadline.accepted();
    greeting?.result.complete(session);
  }

  void _failGreeting(_MenuGreeting greeting, Object error, StackTrace stack) {
    _greeting = null;
    greeting.timer?.cancel();
    _retryDeadline.cancelTimer();
    greeting.result.completeError(error, stack);
  }

  BridgeClientSession _open(int generation) {
    final session = BridgeClientSession(
      connection: _connection = _RelayConnection(_send, (name) {
        if (!_clientOnly.isClosed) _clientOnly.add(name);
      }),
      sessionGeneration: generation,
    );
    ActivityScopeHandoff.of(session).menuRelayed = true;
    session.observeGenerationChanges((_, _) {
      _contextRevision++;
      // A generation reported by this hello is current. An event arriving
      // while a hello is in flight or backing off starts that greeting again
      // at once (the shared session is still good): the new attempt's own
      // deadline makes the older in-flight reply stale.
      _retryDeadline.reset();
      if (_greeting case final pending?
          when pending.timer != null || pending.stopping.isCompleted) {
        pending.timer?.cancel();
        pending.timer = null;
        pending.nextDelay = 1;
        if (pending.stopping.isCompleted) pending.stopping = Completer<void>();
        unawaited(_hello(pending));
      }
      // The session is still retiring the old generation's requests.
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    });
    return session;
  }

  void _applyState(Map<dynamic, dynamic> state) {
    final session = _session, generation = state['generation'];
    if (session == null || session.isClosed || generation is! int) {
      MenuRelayDiagnostics.record('stateDropped', {
        'reason': session == null
            ? 'noSession'
            : session.isClosed
            ? 'closed'
            : 'noGeneration',
      });
      return;
    }
    _resume();
    if (generation > session.activeGeneration) {
      session.advanceGeneration(generation);
    }
    if (generation < session.activeGeneration) {
      MenuRelayDiagnostics.record('stateIgnored', {
        ..._generationLog.fields(generation, session.activeGeneration),
      });
      return;
    }
    _activityIdentity = _activityIdentityOf(state);
    final activities = ActivityProtocol.of(session);
    activities.acceptConnection(state['activityConnection'], affectsRead: true);
    if (state['activityAccountAbsent'] case final bool absent) {
      activities.observeAccount(absent ? 'signedOut' : 'signedIn');
    }
    if (state.containsKey('activityBlock')) {
      activities.block.value = state['activityBlock'] as String?;
    }
    final names = state['capabilities'];
    if (names is List) {
      session.acceptHostCapabilities(names.whereType<String>());
    }
    final logged = (
      generation,
      session.activeGeneration,
      names is List ? names.length : -1,
      session.hostCapabilities.contains('communities.commands'),
      session.hostCapabilities.contains('socialSpaces.core'),
      session.hostCapabilities.contains('communities.read'),
    );
    // Presence and profile pushes repeat the same state: log changes only.
    if (logged != _loggedState) {
      _loggedState = logged;
      MenuRelayDiagnostics.record('state', {
        ..._generationLog.fields(logged.$1, logged.$2),
        'caps': logged.$3,
        'comms': logged.$4,
        'spaces': logged.$5,
        'read': logged.$6,
      });
    }
    if (state['countedOnline'] case final bool counted) {
      _countedOnline = counted;
    }
    // An older primary sends no value: that is not SCM-only.
    final scmOnly = state['scmOnly'] == true;
    if (scmOnly != _scmOnly) {
      _scmOnly = scmOnly;
      notifyListeners();
    }
    final self = state['self'];
    final profile = !active || self is! Map
        ? null
        : AccountProfile(
            displayName: self['displayName'] is String
                ? self['displayName'] as String
                : null,
            avatarImageData: boundedInlineAvatar(self['avatarImageData']),
          );
    if (profile?.displayName != _ownProfile?.displayName ||
        profile?.avatarImageData != _ownProfile?.avatarImageData) {
      _ownProfile = profile;
      notifyListeners();
    }
    final online = state['online'] == true;
    if (online != _hostOnline) {
      _hostOnline = online;
      notifyListeners();
      _hostMode._changed();
    }
  }

  /// A `bridgeEvent` from the primary engine, for this opening only.
  void accept(Object? arguments) {
    if (arguments is! Map ||
        !active ||
        arguments['opening'] != _opening ||
        arguments['payload'] is! String) {
      return;
    }
    final Map<dynamic, dynamic> message;
    try {
      message = jsonDecode(arguments['payload'] as String) as Map;
    } on FormatException {
      return;
    }
    if (message['kind'] == 'state') {
      _applyState(message);
    } else if (message['kind'] == 'pause' && message['id'] is int) {
      _pause(message['id'] as int);
    } else if (message['kind'] == 'resume') {
      _resume();
    } else if (message['kind'] == 'event' && message['envelope'] is Map) {
      _connection?.push(
        BridgeEnvelope.fromJson(
          (message['envelope'] as Map).cast<String, Object?>(),
        ),
      );
    }
  }

  /// Stops this engine's network work through the session's own mode change,
  /// answers once it has stopped, and holds until the primary's change is over.
  void _pause(int id) {
    final session = _session;
    Future<void> answer() =>
        _send('paused', '$id').then<void>((_) {}, onError: (Object _) {});
    if (session == null || session.isClosed || _paused != null) {
      unawaited(answer());
      return;
    }
    final resume = _paused = Completer<void>();
    unawaited(
      session
          .runConnectionModeChange(() async {
            await answer();
            await resume.future;
          })
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void _resume() {
    final resume = _paused;
    _paused = null;
    if (resume != null && !resume.isCompleted) resume.complete();
  }

  Future<String?> _send(String action, String payload) =>
      _channel.invokeMethod<String>('bridgeRelay', {
        'opening': _opening,
        'action': action,
        'payload': payload,
        if (_session case final session?)
          'activityConnection': ActivityProtocol.of(session).connection.value,
      });

  /// One page let go. The shared session goes only when no page holds it.
  Future<void> releaseFor(Object holder) async {
    _holders.remove(holder);
    if (_holders.isEmpty) await release();
  }

  /// Releases traffic, retaining this opening/generation's retry budget.
  Future<void> release() async {
    _stopGreeting();
    await _closeSession();
  }

  Future<void> _closeSession() async {
    final session = _session;
    _session = null;
    _connection = null;
    if (_hostOnline) {
      _hostOnline = false;
      _hostMode._changed();
    }
    _ownProfile = null;
    _scmOnly = false;
    _resume();
    await session?.close();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_clientOnly.close());
    unawaited(release());
    super.dispose();
  }

  @override
  ConnectionModeSnapshot get snapshot => ConnectionModeSnapshot(
    scope: _session?.activeGeneration ?? 0,
    revision: 0,
    state: _hostOnline && active
        ? ConnectionModeState.online
        : ConnectionModeState.switching,
  );
  @override
  bool get allowsOnlineTraffic =>
      _hostOnline && active && _session?.connectionModeChanging != true;
  @override
  bool get busy => false;
  @override
  bool get failed => false;
  @override
  bool get canEnterOffline => false;
  @override
  Future<bool> enterOffline() async => false;
}

final class _RelayConnection implements BridgeConnection {
  _RelayConnection(this._send, this._clientOnly);
  final void Function(String name) _clientOnly;
  final Future<String?> Function(String action, String payload) _send;
  final _incoming = StreamController<BridgeEnvelope>.broadcast();
  bool _closed = false;

  @override
  Stream<BridgeEnvelope> get incoming => _incoming.stream;

  void push(BridgeEnvelope envelope) {
    if (!_closed) _incoming.add(envelope);
  }

  @override
  Future<void> send(BridgeEnvelope envelope) async {
    if (_closed) throw const BridgeDisconnectedException();
    if (MenuBridgeRelay.clientOnly.contains(envelope.name) ||
        MenuBridgeRelay.changesImages(envelope.name, envelope.payload)) {
      _clientOnly(envelope.name);
      scheduleMicrotask(
        () => push(
          BridgeEnvelope(
            protocolVersion: envelope.protocolVersion,
            messageType: 'response',
            name: envelope.name,
            correlationId: envelope.correlationId,
            sessionGeneration: envelope.sessionGeneration,
            payload: const {},
            status: 'error',
            error: const BridgeErrorBody(
              code: 'menu.client_only',
              message: 'menu.client_only',
              retryable: false,
            ),
          ),
        ),
      );
      return;
    }
    if (envelope.name == 'bridge.cancel') {
      await _send('cancel', envelope.payload['targetCorrelationId'] as String);
      return;
    }
    final reply = await _send('request', jsonEncode(envelope.toJson()));
    if (reply == null) throw const BridgeDisconnectedException();
    push(
      BridgeEnvelope.fromJson(
        (jsonDecode(reply) as Map).cast<String, Object?>(),
      ),
    );
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _incoming.close();
  }
}

final class _HostMode extends ChangeNotifier implements ConnectionModeControl {
  _HostMode(this._relay);
  final MenuPageRelay _relay;

  void _changed() => notifyListeners();

  bool get _online =>
      _relay._hostOnline && _relay._session?.connectionModeChanging != true;

  @override
  ConnectionModeSnapshot get snapshot => ConnectionModeSnapshot(
    scope: _relay._session?.activeGeneration ?? 0,
    revision: 0,
    state: _relay._hostOnline
        ? ConnectionModeState.online
        : ConnectionModeState.switching,
  );
  @override
  bool get allowsOnlineTraffic => _online;
  @override
  bool get busy => false;
  @override
  bool get failed => false;
  @override
  bool get canEnterOffline => false;
  @override
  Future<bool> enterOffline() async => false;
}

final class _MenuGreeting {
  _MenuGreeting(this.opening, this.deadline);
  final int opening;
  final MenuGreetingDeadline deadline;
  final result = Completer<BridgeClientSession?>();
  Completer<void> stopping = Completer<void>();
  // The reply deadline or the delay before the next attempt.
  Timer? timer;
  bool get stopped => deadline.stopped;
  int nextDelay = 1;
  // clientStarting, refused or noAnswer (existing diagnostic tokens).
  String? problem;
}
