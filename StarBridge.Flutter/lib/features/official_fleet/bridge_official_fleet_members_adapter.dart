import '../common/last_online_days.dart';

import 'dart:async';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../shared/bounded_inline_avatar.dart';
import '../communities/community_activity.dart';
import '../onboarding/connection_mode_port.dart';
import 'official_fleet_bridge_values.dart' as wire;
import 'official_fleet_members_models.dart';
import 'official_fleet_connected_members.dart';
import 'official_fleet_members_port.dart';
import 'official_fleet_read_failure.dart';

/// Consumes only the Host's projection of SCM's registered-member directory.
/// Account generation and response ownership remain enforced by BridgeSession.
final class BridgeOfficialFleetMembersAdapter
    implements
        OfficialFleetMembersPort,
        OfficialFleetMembersActivityPort,
        OfficialFleetMembersSummaryPort {
  BridgeOfficialFleetMembersAdapter(this._session) {
    _activity = CommunityActivity(
      _session,
      onlineAllowed: () => _mode?.allowsOnlineTraffic != false,
      visible: () => _runtimeActivityVisible,
    );
    _activity.configureHintStrategy(null);
    _activityErrors = _activity.errors.stream.listen((error) {
      if (error == 'notAllowed' || error == 'identityUnavailable') {
        _runtimeInvalidations.add(null);
      }
    });
    var runtimeSupported = _session.hostCapabilities.contains(
      'officialFleet.runtimeMembers',
    );
    _capabilities = _session.capabilitiesChanged.listen((_) {
      _activity.reconcileAdmission();
      final supported = _session.hostCapabilities.contains(
        'officialFleet.runtimeMembers',
      );
      if (runtimeSupported && !supported) {
        _runtimeInvalidations.add(null);
      } else if (!runtimeSupported && supported) {
        _activity.changes.add(null);
      }
      runtimeSupported = supported;
    });
    _unobserveGeneration = _session.observeGenerationChanges((_, _) {
      retireRuntimeActivity();
      _runtimeInvalidations.add(null);
    });
    _subscription = _session.events.listen((event) {
      if (event.name == 'account.changed') {
        retireRuntimeActivity();
        _runtimeInvalidations.add(null);
      } else if (event.name == 'bootstrap.invalidated') {
        _invalidations.add(null);
      }
    });
  }
  final BridgeClientSession _session;
  bool _runtimeActivityVisible = true;
  @override
  void setRuntimeActivityVisible(bool visible) {
    if (_runtimeActivityVisible == visible) return;
    _runtimeActivityVisible = visible;
    _activity.reconcileAdmission();
  }

  late final CommunityActivity _activity;
  late final StreamSubscription<String> _activityErrors;
  late final StreamSubscription<void> _capabilities;
  late final void Function() _unobserveGeneration;
  final _runtimeInvalidations = StreamController<void>.broadcast();
  ConnectionModeControl? _mode;
  (Object, int?, ConnectionModeState, bool, bool)? _modeKey;
  (String, String, OfficialFleetMemberFilter, int, int)? _queryKey;
  void bindConnectionMode(ConnectionModeControl mode) {
    if (identical(mode, _mode)) return;
    _mode?.removeListener(_modeChanged);
    _mode = mode;
    mode.addListener(_modeChanged);
    _modeChanged();
  }

  void _modeChanged() {
    final mode = _mode;
    if (mode == null) return;
    final value = mode.snapshot;
    final key = (
      value.scope,
      value.revision,
      value.state,
      mode.failed,
      mode.allowsOnlineTraffic,
    );
    if (key == _modeKey) return;
    final previous = _modeKey;
    _modeKey = key;
    _activity.reconcileAdmission();
    // Only a new revision of the same scope, state, failure and traffic
    // admission is no change of authority: reread silently and keep the rows
    // (user report 2026-10-29: the list blanked on every revision).
    if (previous != null &&
        previous.$1 == key.$1 &&
        previous.$3 == key.$3 &&
        previous.$4 == key.$4 &&
        previous.$5 == key.$5) {
      if (!_activity.changes.isClosed) _activity.changes.add(null);
      return;
    }
    _runtimeInvalidations.add(null);
  }

  @override
  Stream<void> get runtimeChanges => _activity.changes.stream;
  @override
  Stream<void> get runtimeScopeInvalidations => _runtimeInvalidations.stream;
  @override
  void retireRuntimeActivity() => _activity.configureHintStrategy(null);
  final _invalidations = StreamController<void>.broadcast();
  late final StreamSubscription<BridgeEnvelope> _subscription;
  @override
  Stream<void> get invalidations => _invalidations.stream;

  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  ) => _read(query, watchActivity: true);

  @override
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery query,
  ) => _read(query, watchActivity: false);

  Future<OfficialFleetMemberDirectorySnapshot> _read(
    OfficialFleetMemberDirectoryQuery query, {
    required bool watchActivity,
  }) async {
    final key = (
      query.sourceRef,
      query.search,
      query.filter,
      query.pageNumber,
      query.pageSize,
    );
    if (watchActivity && key != _queryKey) {
      _queryKey = key;
      retireRuntimeActivity();
    }
    try {
      if (_mode?.allowsOnlineTraffic == false) {
        throw const BridgeClientException('account.local_mode');
      }
      final runtime = _session.hostCapabilities.contains(
        'officialFleet.runtimeMembers',
      );
      if (watchActivity &&
          runtime &&
          !_session.hostCapabilities.contains(
            'officialFleet.connectedMembers',
          )) {
        _activity.configureHintStrategy(
          CommunityActivityHintStrategy(
            sourceRef: query.sourceRef,
            command: 'officialFleet.waitRuntimeActivity',
            capability: 'officialFleet.runtimeActivity',
            payload: {
              'schemaVersion': 2,
              'sourceRef': query.sourceRef,
              'search': query.search,
              'filter': 'all',
              'pageNumber': query.pageNumber,
              'pageSize': query.pageSize,
            },
          ),
        );
      } else if (watchActivity &&
          !_session.hostCapabilities.contains(
            'officialFleet.connectedMembers',
          )) {
        retireRuntimeActivity();
      }
      final account = await _session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
      wire.requireSchema(account.payload);
      if (account.payload['state'] != 'signedIn' ||
          account.accountContext == null) {
        throw const BridgeFormatException('Current SCM session required.');
      }
      OfficialFleetConnectedMembers? connected;
      if (_session.hostCapabilities.contains(
        'officialFleet.connectedMembers',
      )) {
        try {
          final payload = await readConnectedFleetPages(query.sourceRef, (
            payload,
          ) async {
            final reply = await _session.request(
              'officialFleet.getConnectedMembers',
              accountContext: account.accountContext,
              payload: payload,
              timeout: const Duration(seconds: 12),
            );
            return reply.payload;
          });
          if (payload != null) {
            connected = OfficialFleetConnectedMembers.parse(
              payload,
              query.sourceRef,
              parseOfficialFleetMembers,
            );
          }
        } on Object {
          /* Older/missing projection uses the shipped runtime lane. */
        }
      }
      if (watchActivity &&
          _session.hostCapabilities.contains(
            'officialFleet.connectedMembers',
          )) {
        _activity.configureHintStrategy(
          CommunityActivityHintStrategy(
            sourceRef: query.sourceRef,
            command: 'officialFleet.waitConnectedActivity',
            capability: 'officialFleet.connectedMembers',
            payload: {'schemaVersion': 1, 'sourceRef': query.sourceRef},
          ),
        );
      }
      if (connected != null && query.filter != OfficialFleetMemberFilter.all) {
        return connected.filtered(query, parseOfficialFleetMembers);
      }
      if (query.filter != OfficialFleetMemberFilter.all) {
        return OfficialFleetMemberDirectorySnapshot.unavailable(
          query: query,
          failureKey: 'officialFleet.members.error.unavailable',
        );
      }
      // The SCM directory remains all-only when r54 is unavailable.
      final directoryQuery = query.copyWith(
        filter: OfficialFleetMemberFilter.all,
      );
      final response = await _session.request(
        runtime
            ? 'officialFleet.getRuntimeMembers'
            : 'officialFleet.getMembers',
        timeout: runtime ? const Duration(seconds: 12) : null,
        accountContext: account.accountContext,
        payload: {
          'schemaVersion': runtime ? 2 : 1,
          'sourceRef': query.sourceRef,
          'search': query.search,
          'filter': directoryQuery.filter.name,
          'pageNumber': query.pageNumber,
          'pageSize': query.pageSize,
        },
      );
      final parsed = parseOfficialFleetMembers(
        connected?.overlay(response.payload) ?? response.payload,
        directoryQuery,
        runtime: runtime || connected != null,
      );
      return connected?.attach(parsed) ?? parsed;
    } on Object catch (error) {
      // The module retains the same authorized query on transient failures.
      return OfficialFleetMemberDirectorySnapshot.unavailable(
        query: query,
        failureKey: fleetReadFailureKey(error, members: true),
        transientFailure: fleetReadIsTransient(error),
      );
    }
  }

  @override
  Future<void> close() async {
    _unobserveGeneration();
    _mode?.removeListener(_modeChanged);
    await _activityErrors.cancel();
    await _capabilities.cancel();
    await _activity.close();
    await _runtimeInvalidations.close();
    await _subscription.cancel();
    await _invalidations.close();
  }
}

OfficialFleetMemberDirectorySnapshot parseOfficialFleetMembers(
  Map<String, Object?> payload,
  OfficialFleetMemberDirectoryQuery query, {
  bool runtime = false,
}) {
  if (runtime ? payload['schemaVersion'] != 2 : payload['schemaVersion'] != 1) {
    throw const BridgeFormatException('Invalid member schema.');
  }
  final connectedCounts =
      runtime &&
      payload['runtimeCapabilities'] is Map &&
      (payload['runtimeCapabilities'] as Map)['onlineCount'] == true &&
      (payload['runtimeCapabilities'] as Map)['inGameCount'] == true &&
      payload['onlineCount'] is int &&
      payload['inGameCount'] is int &&
      (payload['onlineCount'] as int) >= (payload['inGameCount'] as int) &&
      (payload['inGameCount'] as int) >= 0;
  if (runtime) {
    final caps = payload['runtimeCapabilities'];
    final filters = payload['supportedFilters'];
    if (caps is! Map ||
        caps.length != 6 ||
        const [
          'presence',
          'server',
          'ship',
          'location',
        ].any((key) => caps[key] != true) ||
        caps['onlineCount'] != connectedCounts ||
        caps['inGameCount'] != connectedCounts ||
        filters is! List ||
        (connectedCounts
            ? filters.length != 3 ||
                  !filters.toSet().containsAll(['all', 'online', 'inGame'])
            : filters.length != 1 || filters.single != 'all')) {
      throw const BridgeFormatException('Invalid runtime handshake.');
    }
  }
  final rows = payload['members'];
  final total = wire.optionalNonNegativeInt(payload, 'totalCount');
  final pages = wire.optionalNonNegativeInt(payload, 'totalPages');
  if (payload['sourceRef'] != query.sourceRef ||
      payload['search'] != query.search ||
      payload['pageNumber'] != query.pageNumber ||
      payload['pageSize'] != query.pageSize ||
      payload['filter'] != query.filter.name ||
      !connectedCounts && query.filter != OfficialFleetMemberFilter.all ||
      payload['coverage'] != 'scmRegisteredMembers' ||
      total == null ||
      pages == null ||
      pages != (total == 0 ? 1 : (total / query.pageSize).ceil()) ||
      !connectedCounts && payload['onlineCount'] != null ||
      !connectedCounts && payload['inGameCount'] != null ||
      rows is! List ||
      rows.length > query.pageSize ||
      rows.length > total) {
    throw const BridgeFormatException('Invalid scoped member page.');
  }
  final references = <String>{};
  final members = <OfficialFleetMember>[];
  for (final value in rows) {
    if (value is! Map) throw const BridgeFormatException('Invalid member.');
    final row = value.cast<String, Object?>();
    final reference = wire.requiredString(row, 'memberRef');
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(reference) ||
        !references.add(reference) ||
        (runtime && row['identityState'] != 'unavailable'
            ? !const {
                'offline',
                'online',
                'away',
                'inGame',
              }.contains(row['presence'])
            : row['presence'] != 'unknown') ||
        row['officialRankValue'] != null) {
      throw const BridgeFormatException('Invalid member facts.');
    }
    final identityState = row.containsKey('identityState')
        ? switch (row['identityState']) {
            'scm' => OfficialFleetMemberIdentityState.scm,
            'starBridge' => OfficialFleetMemberIdentityState.starBridge,
            'restricted' => OfficialFleetMemberIdentityState.restricted,
            'callsignModerated' =>
              OfficialFleetMemberIdentityState.callsignModerated,
            'unavailable' => OfficialFleetMemberIdentityState.unavailable,
            _ => throw const BridgeFormatException('Invalid member identity.'),
          }
        : null;
    final linked = identityState == OfficialFleetMemberIdentityState.starBridge;
    final moderated =
        identityState == OfficialFleetMemberIdentityState.callsignModerated;
    final unavailable =
        identityState == OfficialFleetMemberIdentityState.unavailable;
    final restricted =
        identityState == OfficialFleetMemberIdentityState.restricted ||
        moderated;
    final canMatchRealtime =
        linked || moderated && row['starBridgeConnected'] == true;
    final personKey = row['runtimePersonKey'];
    if (personKey != null &&
        (!runtime ||
            !canMatchRealtime ||
            personKey is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(personKey))) {
      throw const BridgeFormatException('Invalid runtime person key.');
    }
    OfficialFleetMemberField field(String key) {
      if (!runtime) {
        return const OfficialFleetMemberField(
          OfficialFleetMemberFieldState.unknown,
        );
      }
      final value = row[key];
      if (value is! Map ||
          value.keys.any(
            (k) => !const {'state', 'value', 'confidence'}.contains(k),
          ) ||
          !const {
            'value',
            'unknown',
            'notShared',
            'notInGame',
          }.contains(value['state']) ||
          (value['state'] == 'value'
              ? value['value'] is! String ||
                    (value['value'] as String).trim().isEmpty ||
                    (value['value'] as String).length > 512 ||
                    RegExp(r'[\u0000-\u001f\u007f-\u009f]')
                        .hasMatch(value['value'] as String)
              : value['value'] != null || value['confidence'] != null) ||
          value['confidence'] != null &&
              (value['confidence'] is! String ||
                  (value['confidence'] as String).length > 32 ||
                  RegExp(r'[\u0000-\u001f\u007f-\u009f]')
                      .hasMatch(value['confidence'] as String))) {
        throw const BridgeFormatException('Invalid runtime cell.');
      }
      return OfficialFleetMemberField(
        OfficialFleetMemberFieldState.values.byName(value['state'] as String),
        value: value['value'] as String?,
      );
    }

    final server = field('server'),
        ship = field('ship'),
        location = field('location');
    String? fact(String key, int max) {
      final value = row[key];
      if (value != null &&
          (value is! String ||
              value.length > max ||
              RegExp(r'[\u0000-\u001f\u007f-\u009f]').hasMatch(value))) {
        throw const BridgeFormatException('Invalid runtime fact.');
      }
      return value as String?;
    }

    final region = runtime ? fact('serverRegion', 32) : null;
    final targetCode = runtime ? fact('arrivalTargetCode', 512) : null;
    final hiddenReason = runtime ? fact('locationHiddenReason', 32) : null;
    final hasSession = runtime ? row['hasServerSession'] : null;
    final pending = runtime ? row['arrivalPending'] : false;
    final inactiveState = unavailable
        ? OfficialFleetMemberFieldState.unknown
        : OfficialFleetMemberFieldState.notInGame;
    if (runtime &&
        (hasSession != null && hasSession is! bool ||
            pending is! bool ||
            hiddenReason != null && hiddenReason != 'lowConfidence' ||
            !canMatchRealtime &&
                row['presence'] != (unavailable ? 'unknown' : 'offline') ||
            unavailable && row['lastOnlineDays'] != null ||
            server.state == OfficialFleetMemberFieldState.notShared &&
                (region != null || hasSession != null) ||
            location.state == OfficialFleetMemberFieldState.notShared &&
                (pending == true ||
                    targetCode != null ||
                    hiddenReason != null) ||
            row['presence'] != 'inGame' &&
                (server.state != inactiveState ||
                    ship.state != inactiveState ||
                    location.state != inactiveState ||
                    region != null ||
                    hasSession != null ||
                    pending == true ||
                    targetCode != null ||
                    hiddenReason != null))) {
      throw const BridgeFormatException('Conflicting public runtime facts.');
    }
    final image = row['avatarImageData'];
    final target = row['profileTargetRef'];
    final self = row['isSelf'];
    final entry = row['profileEntryAllowed'];
    if ((moderated || unavailable) && entry != false ||
        entry != null &&
            (entry != false || (!linked && !restricted && !unavailable))) {
      throw const BridgeFormatException('Invalid member profile entry.');
    }
    final profileEntryAllowed = entry != false;
    if (self != null && (self != true || !linked || !profileEntryAllowed)) {
      throw const BridgeFormatException('Invalid self member.');
    }
    if (canMatchRealtime
        ? row['starBridgeConnected'] != true ||
              row['avatarUrl'] != null ||
              target != (linked && profileEntryAllowed ? reference : null)
        : row['starBridgeConnected'] != null || target != null) {
      throw const BridgeFormatException('Conflicting member identity fields.');
    }
    if (moderated && row['avatarUrl'] != null ||
        image != null &&
            ((!linked && !restricted) ||
                row['avatarUrl'] != null ||
                image is! String ||
                image.length > 4096 ||
                boundedInlineAvatar(image) == null)) {
      throw const BridgeFormatException('Conflicting member identity fields.');
    }
    final avatar = wire.optionalString(row, 'avatarUrl');
    if (avatar != null) {
      final uri = Uri.tryParse(avatar);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const BridgeFormatException('Invalid member avatar.');
      }
    }
    final callsign = restricted
        ? wire.optionalString(row, 'callsign') ?? ''
        : wire.requiredString(row, 'callsign');
    members.add(
      OfficialFleetMember(
        memberRef: reference,
        runtimePersonKey: personKey as String?,
        lastOnlineDays: readLastOnlineDays(row['lastOnlineDays']),
        callsign: moderated
            ? '成员'
            : restricted && callsign == '—'
            ? ''
            : callsign,
        gameId: '',
        avatarUrl: avatar,
        identityState: identityState,
        avatarImageData: image as String?,
        profileTargetRef: target as String?,
        profileEntryAllowed: profileEntryAllowed,
        isSelf: self == true,
        officialFleetRoleEditable: row['officialFleetRoleEditable'] as bool?,
        officialFleetRoleEditReason: wire.optionalString(
          row,
          'officialFleetRoleEditReason',
        ),
        officialRankName:
            wire.optionalString(row, 'organizationRank') ??
            wire.optionalString(row, 'officialRankName'),
        officialRankValue: null,
        presence: runtime
            ? OfficialFleetMemberPresence.values.byName(
                row['presence'] == 'online'
                    ? 'online'
                    : row['presence'] as String,
              )
            : OfficialFleetMemberPresence.unknown,
        starBridgeConnected: canMatchRealtime ? true : null,
        server: server,
        ship: ship,
        location: location,
        serverRegion: region,
        hasServerSession: hasSession as bool?,
        locationHiddenReason: hiddenReason,
        arrivalTargetCode: targetCode,
        arrivalPending: pending as bool,
      ),
    );
  }
  return OfficialFleetMemberDirectorySnapshot.available(
    query: query,
    members: members,
    totalCount: total,
    totalPages: pages,
    onlineCount: connectedCounts ? payload['onlineCount'] as int : null,
    inGameCount: connectedCounts ? payload['inGameCount'] as int : null,
    supportedFilters: connectedCounts
        ? OfficialFleetMemberFilter.values.toSet()
        : const {OfficialFleetMemberFilter.all},
    coverage: OfficialFleetRosterCoverage.scmRegisteredMembers,
    // The legacy schema2 handshake supplies four columns. Complete r54
    // projections additionally supply counts and filters; schema1 stays
    // identity-only. Transport capability alone never enables either.
    runtimeCapabilities: runtime
        ? OfficialFleetMemberRuntimeCapabilities(
            presence: true,
            server: true,
            ship: true,
            location: true,
            onlineCount: connectedCounts,
            inGameCount: connectedCounts,
          )
        : const OfficialFleetMemberRuntimeCapabilities.none(),
  );
}
