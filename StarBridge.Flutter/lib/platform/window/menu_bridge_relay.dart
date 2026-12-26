import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter/services.dart';

import '../../features/account/account_models.dart';
import '../../features/chat_bubble_appearance/bridge_others_chat_bubbles.dart';
import '../../features/onboarding/connection_mode_port.dart';
import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../features/social_spaces/core_party_view_leases.dart';
import '../bridge/activity_protocol.dart';
import '../bridge/activity_scope_handoff.dart';
import '../bridge/bridge_client_session.dart';
import '../bridge/bridge_envelope.dart';
import '../../shared/bounded_inline_avatar.dart';
import 'menu_activity_members.dart';
import 'menu_activity_scope.dart';
import 'menu_bridge_request_policy.dart';
import 'menu_bridge_payload.dart';
import 'menu_bridge_relay_envelopes.dart';
import 'menu_bridge_relay_names.dart';

/// Lets client pages shown in the menu engine reach the primary Host session.
/// The Host pipe has one client, so the menu engine sends here. Only the listed
/// names pass; the Host still validates the owner and generation of each one.
final class MenuBridgeRelay {
  MenuBridgeRelay(
    this.session, {
    required this.mode,
    this.ownProfile,
    this.ownProfileChanges,
    this.countedOnline,
    this.scmOnly,
    this.presenceChanges,
    this.channel = const MethodChannel('starbridge/menu-primary'),
  }) {
    _accountWork = session.events
        .where(
          (event) =>
              event.name == 'account.changed' ||
              event.name == 'bootstrap.invalidated',
        )
        .listen((_) => _forgetOwners());
    _removeGenerationWork = session.observeGenerationChanges(
      (_, _) => _forgetOwners(),
    );
  }
  late final StreamSubscription<BridgeEnvelope> _accountWork;
  late final void Function() _removeGenerationWork;

  final BridgeClientSession session;

  /// Borrowed lazily: the connection mode owner is composed after this relay.
  final ConnectionModeControl? Function() mode;

  /// The user's own name and avatar, for the menu's fleet and organization
  /// pages (their own rows, their own chat lines). Nothing else of the account.
  final AccountProfile? Function()? ownProfile;
  final Listenable? ownProfileChanges;

  /// Whether the user counts as online for a rally (not invisible or offline),
  /// as the client decides it. Its owner is composed after this relay.
  final bool Function()? countedOnline;

  /// Whether the account is SCM-only (no linked legacy account), so the menu's
  /// organization pages hide the entries the relay cannot serve, as the client
  /// does. A single yes or no; nothing else of the account is sent.
  final bool Function()? scmOnly;
  final Listenable? Function()? presenceChanges;
  Listenable? _presenceListened;
  Listenable? _profileListened;
  final MethodChannel channel;
  ConnectionModeControl? _listened;
  void Function()? _removeModeWork;

  /// Pending pause questions: true when the menu answered, false when it hid
  /// (or greeted again) first.
  final _pauses = <int, Completer<bool>>{};
  int _pauseSerial = 0;

  static const hallRequests = menuHallRequests;
  static const fleetRequests = menuFleetRequests;

  /// The organization page as in the client (see menu_bridge_relay_names.dart).
  static const communityRequests = menuRelayCommunityRequests;
  static const clientOnly = menuRelayClientOnly;
  static const requests = menuRelayRequests;
  static const _capabilities = menuRelayCapabilities;
  static const _events = menuRelayEvents;
  static const _readOnly = menuRelayReadOnly;
  static bool changesImages(String name, Map<String, Object?> payload) =>
      menuRelayChangesImages(name, payload);

  static const _deadline = Duration(seconds: 25);
  static const _pauseWait = Duration(seconds: 3);

  final _open = <String, (String, BridgeRequestOperation)>{};
  StreamSubscription<BridgeEnvelope>? _eventWork;
  int? _opening;
  int _revision = 0;
  late final _activities = MenuActivityScope(session);

  /// Each opening that hid, until the menu engine says its cancelled work has
  /// exited. Another hide never stands in for that word.
  final _exits = <int, Completer<void>>{};

  static bool accepts(String method) => method == 'bridgeRelay';
  Map<String, Object?> get presentation => {
    'pageRelay': !session.isClosed,
    'pageRelayActivityIdentity': _activityIdentity,
  };

  Future<Object?> handle(
    Object? arguments, {
    required int? opening,
    required bool Function() isCurrent,
  }) async {
    // The only word a hidden menu may still send: it carries nothing but the
    // opening that hid, and only ends a wait.
    if (arguments is Map && arguments['action'] == 'exited') {
      if (arguments['opening'] case final int opening) _exited(opening);
      return null;
    }
    if (arguments is! Map ||
        arguments['opening'] != opening ||
        opening == null ||
        !isCurrent() ||
        session.isClosed) {
      throw PlatformException(code: 'menu.closed');
    }
    return switch (arguments['action']) {
      'hello' => _hello(opening),
      'request' => _request(
        arguments['payload'],
        arguments['activityConnection'],
      ),
      'cancel' => _cancel(arguments['payload']),
      'paused' => _paused(arguments['payload']),
      _ => throw PlatformException(code: 'menu.invalidRelay'),
    };
  }

  /// The menu was hidden. Requests already sent still finish and answer, so a
  /// trade write never reports a false failure; no new events are forwarded.
  /// Reads already relayed are cancelled now: a hidden menu shows none of them,
  /// and a mode change must not find them still running at the Host.
  void retire() {
    if (_opening case final opening?) {
      ActivityProtocol.of(session).windowChanged();
      _exits[opening] ??= Completer<void>();
      // A menu engine that never answers must not grow this without end.
      while (_exits.length > 4) {
        _exits.remove(_exits.keys.first);
      }
    }
    for (final (name, operation) in _open.values.toList()) {
      if (_readOnly.contains(name)) unawaited(operation.cancel());
    }
    _activities.retire();
    _releaseMenuParty();
    _unsubscribe();
  }

  /// C6: the PARTY the menu's rooms page shows, held for it in this engine
  /// beside the client's own rooms page; only the last viewer deactivates.
  ({SpaceRef ref, BridgeAccountContext owner})? _menuParty;

  /// Core user id → the opaque number the menu sees (R1 P1-1).
  final _people = <int, int>{};
  // R2 P2: numbers keep counting after a clear, so no stale page row can
  // ever be shown under someone else's name.
  int _nextPerson = 1000001;
  int _opaquePerson(int real) => _people[real] ??= _nextPerson++;

  void _releaseMenuParty() {
    final party = _menuParty;
    _menuParty = null;
    if (party == null ||
        !CorePartyViewLeases.of(session).release(this, party.ref) ||
        session.isClosed) {
      return;
    }
    unawaited(
      session
          .request(
            'socialSpaces.write',
            accountContext: party.owner,
            payload: {
              'schemaVersion': 1,
              'operation': 'deactivate',
              'kind': party.ref.kind.wire,
              'spaceKey': party.ref.key,
            },
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  static SpaceRef? _partyRef(Map<String, Object?> payload) =>
      payload['kind'] == 'PARTY' && payload['spaceKey'] is String
      ? (kind: SocialSpaceKind.party, key: payload['spaceKey'] as String)
      : null;

  /// [endPauses] is false for another page greeting the same opening: a
  /// pause question in flight still waits for this engine's answer.
  void _unsubscribe({bool endPauses = true}) {
    _opening = null;
    unawaited(_eventWork?.cancel());
    ActivityProtocol.of(session).removeListener(_activityGateChanged);
    for (final pause in _pauses.values) {
      if (endPauses && !pause.isCompleted) pause.complete(false);
    }
    _listened?.removeListener(_publishState);
    _listened = null;
    _profileListened?.removeListener(_publishState);
    _profileListened = null;
    _presenceListened?.removeListener(_publishState);
    _presenceListened = null;
    _eventWork = null;
  }

  /// The menu sees an opaque owner per account, never the Host's subject
  /// (for a legacy account that is its account id). Requests map it back.
  /// Forgotten when the account or session changes.
  final _owners = <String, BridgeAccountContext>{};
  final _ownerTokens = <(String, String, String), String>{};
  final _random = Random.secure();

  BridgeAccountContext? _toMenu(BridgeAccountContext? real) {
    if (real == null) return null;
    final key = (real.environment, real.authority, real.subject);
    final token = _ownerTokens[key] ??= List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _owners[token] = real;
    return BridgeAccountContext(
      environment: real.environment,
      authority: real.authority,
      subject: token,
    );
  }

  late final _tradeLooks = BridgeOthersChatBubbles(session);
  (String, String?, DateTime)? _lastLook;
  int _lookEpoch = 0;

  // Only enrich an admitted history reply. The menu already knows which
  // thread requested it, so no identity or appearance capability crosses.
  Future<String?> _tradeItem(String ref) async {
    final cached = _lastLook;
    if (cached != null && cached.$1 == ref && DateTime.now().isBefore(cached.$3)) {
      return cached.$2;
    }
    final epoch = _lookEpoch;
    try {
      final selection = (await _tradeLooks.read([ref]).timeout(
        const Duration(seconds: 2),
      ))[ref];
      if (epoch != _lookEpoch || selection == null) return null;
      final item = selection.itemId;
      if (item != null && item.length > 64) return null;
      _lastLook = (ref, item, DateTime.now().add(const Duration(minutes: 5)));
      return item;
    } on Object {
      return null;
    }
  }

  void _forgetOwners() {
    _lookEpoch++;
    _tradeLooks.reset();
    _lastLook = null;
    // R1 P1-2: a forgotten owner must not keep the menu's lease forever.
    _releaseMenuParty();
    _people.clear();
    _owners.clear();
    _ownerTokens.clear();
    _activities.forget();
  }

  void _exited(int opening) {
    final exit = _exits.remove(opening);
    if (exit != null && !exit.isCompleted) exit.complete();
  }

  /// A paused menu engine has drained all its work, hidden openings' included.
  void _allExited() {
    for (final exit in _exits.values) {
      if (!exit.isCompleted) exit.complete();
    }
    _exits.clear();
  }

  /// The window owner is gone: nothing may stay subscribed to this session.
  void dispose() {
    retire();
    _allExited();
    unawaited(_accountWork.cancel());
    _removeGenerationWork();
    _forgetOwners();
    _removeModeWork?.call();
    _removeModeWork = null;
  }

  Map<String, Object?> get _activityIdentity => {
    'relay': identityHashCode(this),
    'generation': session.activeGeneration,
    'activityConnection': ActivityProtocol.of(session).connection.value,
  };
  Map<String, Object?> get _state => {
    'kind': 'state',
    ..._activityIdentity,
    'activityBlock': ActivityProtocol.of(session).block.value,
    'activityAccountAbsent': ActivityProtocol.of(session).accountAbsent,
    'capabilities': [
      for (final name in session.hostCapabilities)
        if (_capabilities.contains(name)) name,
    ],
    'online':
        !session.connectionModeChanging && mode()?.allowsOnlineTraffic == true,
    'self': _self(),
    'countedOnline': countedOnline?.call() ?? true,
    'scmOnly': scmOnly?.call() ?? false,
  };

  String _hello(int opening) {
    // Each page greets; their reads in flight for this opening carry on, and
    // so does a pause question asked of it. A new opening ends that question,
    // but a hidden opening's exit is still awaited (within the same 3 s): its
    // cancelled work may not have exited yet. The next hide replaces it.
    if (_opening != opening) {
      ActivityProtocol.of(session).windowChanged();
      if (_opening != null) _activities.retire();
    }
    _unsubscribe(endPauses: _opening != opening);
    _opening = opening;
    final activities = ActivityProtocol.of(session);
    _activitiesVisible = activities.visible;
    activities.addListener(_activityGateChanged);
    _eventWork = session.events
        .where((event) => _events.contains(event.name))
        .listen(_publishEvent);
    _listened = mode()?..addListener(_publishState);
    _profileListened = ownProfileChanges?..addListener(_publishState);
    _presenceListened = presenceChanges?.call()?..addListener(_publishState);
    _removeModeWork ??= session.registerConnectionModeNetworkWork(
      ConnectionModeNetworkWork(
        pause: _pauseMenu,
        reconcile: () async {
          _publish(const {'kind': 'resume'});
          _publishState();
        },
      ),
    );
    return jsonEncode(_state);
  }

  bool _activitiesVisible = false;
  void _activityGateChanged() {
    final visible = ActivityProtocol.of(session).visible;
    if (_activitiesVisible && !visible) _activities.forget();
    _activitiesVisible = visible;
    _publishState();
  }

  void _publishState() => _publish(_state);

  /// Exactly two fields: no email, contact, token or account id ever leaves.
  Map<String, Object?>? _self() {
    final profile = ownProfile?.call();
    if (profile == null) return null;
    return {
      'displayName': ?profile.displayName,
      'avatarImageData': ?boundedInlineAvatar(profile.avatarImageData),
    };
  }

  /// A mode change waits until the open menu's network work has really stopped.
  /// A hidden menu already aborted its work when it hid, so it is not asked.
  /// An open menu is asked to pause; a hidden one already cancelled its work
  /// and is waited for until it has exited. A menu that hides while being
  /// asked is then waited for the same way. 3 s in all: a stuck menu engine
  /// must not hold the mode change forever.
  Future<void> _pauseMenu() async {
    final clock = Stopwatch()..start();
    Future<T?> bounded<T>(Future<T> work) async {
      final left = _pauseWait - clock.elapsed;
      if (left <= Duration.zero) return null;
      try {
        return await work.timeout(left);
      } on TimeoutException {
        return null;
      }
    }

    if (_opening != null) {
      final id = ++_pauseSerial;
      final done = _pauses[id] = Completer<bool>();
      _publish({'kind': 'pause', 'id': id});
      try {
        if (await bounded(done.future) != false) return;
      } finally {
        _pauses.remove(id);
      }
    }
    // Every hidden opening, including one that hides while this waits.
    while (_exits.isNotEmpty) {
      final pending = [for (final exit in _exits.values) exit.future];
      if (await bounded(Future.wait(pending)) == null) return;
    }
  }

  String? _paused(Object? payload) {
    final pause = payload is String ? _pauses[int.tryParse(payload)] : null;
    if (pause != null && !pause.isCompleted) {
      _allExited();
      pause.complete(true);
    }
    return null;
  }

  void _publishEvent(BridgeEnvelope event) {
    if (event.name == activityInvalidatedEvent &&
        !_activities.matchesEvent(event)) {
      return;
    }
    _publish({
      'kind': 'event',
      'envelope': BridgeEnvelope(
        protocolVersion: event.protocolVersion,
        messageType: event.messageType,
        name: event.name,
        sessionGeneration: event.sessionGeneration,
        sequence: event.sequence,
        // An account event only moves the generation; its body stays here.
        payload: switch (event.name) {
          'marketplace.changed' =>
            menuWithoutContact(event.payload) as Map<String, Object?>,
          'marketplace.chatPushed' || 'marketplace.realtime' =>
            menuWithoutContact(event.payload) as Map<String, Object?>,
          activityInvalidatedEvent || activityConnectionEvent => {
            'schemaVersion': event.payload['schemaVersion'],
            'connectionGeneration': event.payload['connectionGeneration'],
            if (event.name == activityInvalidatedEvent)
              'scopeRef': event.payload['scopeRef'],
          },
          _ => const {},
        },
      ).toJson(),
    });
  }

  void _publish(Map<String, Object?> message) {
    final opening = _opening;
    if (opening == null) return;
    unawaited(
      channel
          .invokeMethod<void>('bridgeEvent', {
            'opening': opening,
            'revision': ++_revision,
            'payload': jsonEncode(message),
          })
          .catchError((Object _) {}),
    );
  }

  Future<String> _request(Object? payload, Object? activityConnection) async {
    if (payload is! String) throw PlatformException(code: 'menu.invalidRelay');
    final request = BridgeEnvelope.fromJson(
      (jsonDecode(payload) as Map).cast<String, Object?>(),
    );
    final id = request.correlationId!;
    // One answer per id: a reused id would hide the first one from cancel.
    if (_open.containsKey(id)) {
      return jsonEncode(
        menuRelayError(request, id, 'menu.duplicate_request').toJson(),
      );
    }
    if (request.messageType != 'request' ||
        !requests.contains(request.name) ||
        changesImages(request.name, request.payload) ||
        (request.name == 'wallpapers.imageStatus' &&
            (request.accountContext != null ||
                request.payload['audience'] != 'owner'))) {
      return jsonEncode(
        menuRelayError(request, id, 'menu.relay_not_allowed').toJson(),
      );
    }
    if (request.name == 'socialSpaces.write' &&
        menuRelaySpaceClientOnly.contains(request.payload['operation'])) {
      return jsonEncode(
        menuRelayError(request, id, 'menu.relay_not_allowed').toJson(),
      );
    }
    if (request.sessionGeneration != session.activeGeneration) {
      return jsonEncode(
        menuRelayAnswer(request, id, status: 'cancelled').toJson(),
      );
    }
    final owner = request.accountContext;
    final realOwner = owner == null ? null : _owners[owner.subject];
    if (owner != null &&
        (realOwner == null ||
            realOwner.environment != owner.environment ||
            realOwner.authority != owner.authority)) {
      // An owner this relay never handed out, or one from before an account
      // change: the page reads the account again.
      return jsonEncode(
        menuRelayError(
          request,
          id,
          request.name.startsWith('marketplace.')
              ? 'marketplace.context_changed'
              : request.name.startsWith('communities.') ||
                    request.name.startsWith('officialFleet.')
              ? 'communities.refreshRequired'
              : 'bridge.account_context_required',
        ).toJson(),
      );
    }
    if (session.connectionModeChanging) {
      return jsonEncode(
        menuRelayError(
          request,
          id,
          'bridge.mode_changing',
          retryable: true,
        ).toJson(),
      );
    }
    final opening = _opening;
    if (request.name == activityScopeMethod ||
        activityScopedReads.contains(request.name) ||
        activityScopedWrites.contains(request.name)) {
      if (opening == null || realOwner == null) {
        return jsonEncode(
          menuRelayError(request, id, 'activities.staleScope').toJson(),
        );
      }
      return _activities.forward(
        opening,
        request,
        realOwner,
        current: () =>
            _opening == opening &&
            session.activeGeneration == request.sessionGeneration &&
            (request.payload['openIntent'] != true ||
                activityConnection ==
                    ActivityProtocol.of(session).connection.value) &&
            sameActivityAccount(_owners[owner?.subject], realOwner),
        send: (observe, members) => _forward(
          request,
          id,
          realOwner,
          onResponse: observe,
          members: members,
        ),
        stale: () => jsonEncode(
          menuRelayError(request, id, 'activities.staleScope').toJson(),
        ),
      );
    }
    if (request.name == 'socialSpaces.write' &&
        request.payload['operation'] == 'deactivate') {
      // The client's own page may still show this PARTY: keep its presence.
      final ref = _partyRef(request.payload);
      if (ref != null && _menuParty?.ref == ref) _menuParty = null;
      if (ref != null && !CorePartyViewLeases.of(session).release(this, ref)) {
        return jsonEncode(
          menuRelayAnswer(
            request,
            id,
            status: 'ok',
            payload: const {'schemaVersion': 1, 'data': true},
            owner: _toMenu(realOwner),
          ).toJson(),
        );
      }
    }
    return _forward(
      request,
      id,
      realOwner,
      onResponse:
          request.name == 'socialSpaces.read' &&
              request.payload['operation'] == 'history' &&
              request.payload['passive'] != true &&
              realOwner != null
          ? (response) {
              // Opening a PARTY in the menu: hold it beside the client page.
              final ref = _partyRef(request.payload);
              if (ref == null ||
                  (response.status ?? 'ok') != 'ok' ||
                  _opening == null) {
                return;
              }
              CorePartyViewLeases.of(session).hold(this, ref);
              _menuParty = (ref: ref, owner: realOwner);
            }
          : null,
    );
  }

  Future<String> _forward(
    BridgeEnvelope request,
    String id,
    BridgeAccountContext? realOwner, {
    void Function(BridgeEnvelope)? onResponse,
    MenuActivityMembers? members,
  }) async {
    if (_open.containsKey(id)) {
      return jsonEncode(
        menuRelayError(request, id, 'menu.duplicate_request').toJson(),
      );
    }
    final payload = members == null
        ? request.payload
        : members.command(request.name, request.payload);
    if (payload == null) {
      return jsonEncode(
        menuRelayError(request, id, 'activities.staleScope').toJson(),
      );
    }
    final receipt = request.name == 'communities.markChatRead' ||
        request.name == 'socialSpaces.write' &&
            payload['operation'] == 'markRead';
    if (receipt &&
        (session.connectionModeChanging ||
            mode()?.allowsOnlineTraffic == false ||
            countedOnline?.call() == false)) {
      return jsonEncode(
        menuRelayAnswer(request, id, status: 'cancelled').toJson(),
      );
    }
    final operation = session.beginRequest(
      request.name,
      payload: payload,
      accountContext: realOwner,
      timeout: _deadline,
    );
    _open[id] = (request.name, operation);
    try {
      final response = await operation.future;
      onResponse?.call(response);
      final visible = request.name.startsWith('socialSpaces.')
          ? menuSpacePayload(response.payload, _opaquePerson)
                as Map<String, Object?>
          : menuVisiblePayload(
              request.name,
              members?.response(request.name, response.payload) ?? response.payload,
            );
      final owner = _toMenu(response.accountContext);
      String encode(Map<String, Object?> body) => jsonEncode(
        menuRelayAnswer(
          request,
          id,
          status: response.status ?? 'ok',
          generation: response.sessionGeneration,
          payload: body,
          owner: owner,
        ).toJson(),
      );
      final ref = payload['ref'], data = visible['data'];
      if (request.name == 'marketplace.chat' &&
          payload['operation'] == 'history' &&
          payload['before'] == null &&
          response.status == 'ok' &&
          ref is String &&
          data is Map &&
          realOwner != null &&
          _open[id]?.$2 == operation &&
          sameActivityAccount(_owners[request.accountContext?.subject], realOwner)) {
        final item = await _tradeItem(ref);
        if (!sameActivityAccount(_owners[request.accountContext?.subject], realOwner) ||
            _open[id]?.$2 != operation) {
          return jsonEncode(menuRelayAnswer(request, id, status: 'cancelled').toJson());
        }
        if (item != null) {
          final wire = encode({
            ...visible,
            'data': {...data, 'partnerBubbleItem': item},
          });
          // MenuRelayForward::kReplyBytes. Preserve history at the limit.
          const limit = 10 * 1024 * 1024;
          if (wire.length * 3 <= limit || utf8.encode(wire).length <= limit) {
            return wire;
          }
        }
      }
      return encode(visible);
    } on BridgeRemoteException catch (error) {
      return jsonEncode(
        menuRelayError(
          request,
          id,
          error.code,
          retryable: error.retryable,
          payload: menuVisiblePayload(
            request.name,
            members?.response(request.name, error.activityDetails) ??
                error.activityDetails,
          ),
        ).toJson(),
      );
    } on BridgeCancelledException {
      return jsonEncode(
        menuRelayAnswer(request, id, status: 'cancelled').toJson(),
      );
    } on BridgeStaleGenerationException {
      return jsonEncode(
        menuRelayAnswer(request, id, status: 'cancelled').toJson(),
      );
    } on BridgeTimeoutException {
      return jsonEncode(
        menuRelayError(request, id, 'bridge.timeout', retryable: true).toJson(),
      );
    } finally {
      _open.remove(id);
    }
  }

  String? _cancel(Object? payload) {
    if (payload is String) {
      final work = _open[payload];
      if (work != null && !activityScopedWrites.contains(work.$1)) {
        _open.remove(payload);
        unawaited(work.$2.cancel());
      }
    }
    return null;
  }
}
