import 'dart:async';
import 'dart:convert';

import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/activity_scope_handoff.dart';
import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

/// One reference for one visible page or editor. A close can only retire the
/// reference returned to that owner, even after another page registers.
final class OrganizationActivityScope {
  OrganizationActivityScope(this.session, this.target);

  final BridgeClientSession session;
  final ActivityOrganization target;
  late final int generation = session.activeGeneration;
  BridgeAccountContext? _owner;
  String? reference;
  bool _closed = false;
  bool openedExplicitly = false;
  bool _reopening = false;

  bool get current =>
      !_closed && !session.isClosed && generation == session.activeGeneration;

  bool get registered =>
      current && reference != null && identical(_handoff.scopeOwner, this);
  late final _handoff = ActivityScopeHandoff.of(session);
  final _reads = <BridgeRequestOperation>{};
  final _pendingReads = <String, Future<Map<String, Object?>>>{};

  Future<void> open({
    ActivityOpening? opening,
    bool explicitOnly = false,
  }) async {
    if (!current) throw const BridgeClientException('activities.staleScope');
    if (!session.hostCapabilities.contains(activityScopeMethod)) {
      throw const BridgeClientException('activities.upgradeRequired');
    }
    final account = await session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    if (!current) throw const BridgeClientException('activities.staleScope');
    if (accountTemporarilyUnavailable(account)) {
      throw const BridgeClientException('activities.unavailable');
    }
    if (!hasRelayAccount(account)) {
      throw const BridgeClientException('activities.unauthenticated');
    }
    _owner = account.accountContext;
    final response = await _handoff.changeScope(() {
      if (!current || _handoff.menuOwnsScope.value) {
        throw const BridgeClientException('activities.staleScope');
      }
      final protocol = ActivityProtocol.of(session);
      final explicit = opening?.take(session, target) == true;
      if (!explicit && (explicitOnly || !protocol.visible)) {
        throw BridgeClientException(
          protocol.block.value ?? 'activities.unauthenticated',
        );
      }
      openedExplicitly = explicit;
      _reopening = explicit && protocol.canReprobe;
      protocol.scopeChanged();
      _handoff.scopeOwner = this;
      return session.request(
        activityScopeMethod,
        accountContext: _owner,
        payload: {
          'schemaVersion': 1,
          'scopeType': target.type,
          'scopeId': target.id,
          if (explicit) 'openIntent': true,
        },
      );
    });
    final ref = response.payload['scopeRef'];
    if (!sameActivityAccount(_owner, response.accountContext) ||
        response.payload['schemaVersion'] != 1 ||
        ref is! String ||
        ref.isEmpty) {
      throw const FormatException('Invalid activity scope');
    }
    if (!current) {
      await _closeReference(ref);
      throw const BridgeClientException('activities.staleScope');
    }
    reference = ref;
  }

  Future<Map<String, Object?>> request(
    String method, [
    Map<String, Object?> fields = const {},
  ]) {
    if (!activityScopedReads.contains(method)) return _request(method, fields);
    final key = jsonEncode([method, fields]);
    return _pendingReads.putIfAbsent(
      key,
      () => _request(method, fields).whenComplete(() {
        _pendingReads.remove(key);
      }),
    );
  }

  Future<Map<String, Object?>> _request(
    String method,
    Map<String, Object?> fields,
  ) async {
    if (!registered ||
        (!ActivityProtocol.of(session).visible &&
            !(_reopening && method == activityReadMethod))) {
      throw const BridgeClientException('activities.staleScope');
    }
    final operation = session.beginRequest(
      method,
      accountContext: _owner,
      payload: {'schemaVersion': 1, 'scopeRef': reference, ...fields},
    );
    if (activityScopedReads.contains(method)) _reads.add(operation);
    final BridgeEnvelope response;
    try {
      response = await operation.future;
    } finally {
      _reads.remove(operation);
    }
    if (!registered) throw const BridgeClientException('activities.staleScope');
    if (!sameActivityAccount(_owner, response.accountContext) ||
        response.payload['schemaVersion'] != 1) {
      throw const FormatException('Invalid activity response');
    }
    return response.payload;
  }

  void close() {
    if (identical(_handoff.scopeOwner, this)) {
      _handoff.scopeOwner = null;
      if (reference != null) ActivityProtocol.of(session).scopeChanged();
    }
    _closed = true;
    if (!session.isClosed) {
      for (final read in _reads.toList()) {
        unawaited(read.cancel());
      }
    }
    if (reference case final ref?) unawaited(_closeReference(ref));
    reference = null;
  }

  Future<void> _closeReference(String ref) async {
    if (session.isClosed ||
        generation != session.activeGeneration ||
        (!_reopening && !ActivityProtocol.of(session).visible)) {
      return;
    }
    try {
      await session.request(
        activityScopeMethod,
        accountContext: _owner,
        payload: {'schemaVersion': 1, 'scopeRef': ref},
      );
    } on Object {
      // Closing an already retired reference is harmless.
    }
  }
}

/// A closed organization can be checked from its existing entry without
/// mounting a reader or making the activity UI visible during the probe.
Future<void> reprobeOrganizationActivities(
  BridgeClientSession session,
  ActivityOpening opening,
) async {
  final protocol = ActivityProtocol.of(session);
  if (!protocol.canReprobe || !opening.current) return;
  final scope = OrganizationActivityScope(session, opening.target);
  try {
    await scope.open(opening: opening, explicitOnly: true);
    if (opening.navigationCurrent) await scope.request(activityReadMethod);
  } on Object {
    // The protocol retains the host's availability decision.
  } finally {
    opening.cancel();
    scope.close();
  }
}
