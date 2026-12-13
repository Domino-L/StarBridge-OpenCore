import 'dart:async';

import '../bridge/activity_protocol.dart';
import '../bridge/activity_scope_handoff.dart';
import '../bridge/bridge_client_session.dart';
import '../bridge/bridge_envelope.dart';
import 'menu_activity_members.dart';

typedef _MenuActivityReference = ({
  int opening,
  int generation,
  BridgeAccountContext owner,
  String ref,
  MenuActivityMembers members,
});

final class MenuActivityScope {
  MenuActivityScope(this.session) : handoff = ActivityScopeHandoff.of(session);

  final BridgeClientSession session;
  final ActivityScopeHandoff handoff;
  _MenuActivityReference? _reference;
  int _revision = 0;

  bool matchesEvent(BridgeEnvelope event) =>
      _reference?.generation == event.sessionGeneration &&
      _reference?.ref == event.payload['scopeRef'];

  Future<String> forward(
    int opening,
    BridgeEnvelope request,
    BridgeAccountContext owner, {
    required bool Function() current,
    required Future<String> Function(
      void Function(BridgeEnvelope)? observe,
      MenuActivityMembers? members,
    )
    send,
    required String Function() stale,
  }) async {
    final payload = request.payload;
    final ref = payload['scopeRef'];
    final isEvent =
        activityEventWrites.contains(request.name) ||
        payload['kind'] == 'event' ||
        const {
          'eventId',
          'eventHistory',
          'eventGoingPage',
        }.any(payload.containsKey);
    // The menu window gates on its own reads' features; this window only
    // forwards, and never reads the main activity list itself.
    if (isEvent && !ActivityProtocol.of(session).eventsForwarded) return stale();
    bool ownsReference() {
      final scope = _reference;
      return scope != null &&
          scope.opening == opening &&
          scope.generation == request.sessionGeneration &&
          sameActivityAccount(scope.owner, owner) &&
          scope.ref == ref;
    }

    if (activityScopedReads.contains(request.name) ||
        activityScopedWrites.contains(request.name)) {
      if (!current() || !ownsReference()) return stale();
      final scope = _reference;
      final result = await send(null, scope?.members);
      return current() && identical(scope, _reference) ? result : stale();
    }

    final revision = _revision;
    final openingScope = !payload.containsKey('scopeRef');
    return handoff.changeScope(() async {
      if (!current() || revision != _revision) return stale();
      if (!openingScope && !ownsReference()) return stale();
      if (openingScope) {
        final protocol = ActivityProtocol.of(session);
        if (!protocol.visible &&
            !(payload['openIntent'] == true && protocol.canReprobe)) {
          return stale();
        }
        handoff.menuOwnsScope.value = true;
      } else {
        _reference = null;
      }
      try {
        BridgeEnvelope? response;
        final result = await send((value) => response = value, null);
        final next = response;
        final nextRef = next?.payload['scopeRef'];
        if (openingScope &&
            next != null &&
            next.status == 'ok' &&
            next.payload['schemaVersion'] == 1 &&
            sameActivityAccount(next.accountContext, owner) &&
            nextRef is String &&
            nextRef.isNotEmpty) {
          final scope = (
            opening: opening,
            generation: next.sessionGeneration,
            owner: owner,
            ref: nextRef,
            members: MenuActivityMembers(),
          );
          if (current() && revision == _revision) {
            _reference = scope;
          } else {
            await _close(scope);
          }
        }
        return result;
      } finally {
        if (_reference == null) handoff.menuOwnsScope.value = false;
      }
    });
  }

  void retire() {
    _revision++;
    final scope = _reference;
    _reference = null;
    unawaited(
      handoff.changeScope(() async {
        if (scope != null) await _close(scope);
        handoff.menuOwnsScope.value = false;
      }),
    );
  }

  void forget() {
    _revision++;
    _reference = null;
    handoff.menuOwnsScope.value = false;
  }

  Future<void> _close(_MenuActivityReference scope) async {
    if (session.isClosed || session.activeGeneration != scope.generation) {
      return;
    }
    try {
      await session.request(
        activityScopeMethod,
        accountContext: scope.owner,
        payload: {'schemaVersion': 1, 'scopeRef': scope.ref},
      );
    } on BridgeClientException {
      // The account or another scope change may have retired it already.
    }
  }
}
