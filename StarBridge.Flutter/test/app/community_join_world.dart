import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/community_join_pending_store.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/communities/community_organization_sharing_adapter.dart';
import 'package:starbridge_flutter/features/settings/community_member_override.dart';
import 'package:starbridge_flutter/features/settings/community_member_sharing.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../features/settings/community_join_hangar_choice_test.dart'
    show JoinHangarFixture;
import '../features/settings/community_sharing_test.dart'
    show SharingFixture, membershipTime, target;
import '../features/settings/event_sharing_controller_test.dart' as fixture;
import 'community_sharing_flow_test.dart' show Harness;

final joinDialog = find.byKey(const Key('community-sharing-dialog'));
const _on = EventSharingChoice(
  enabled: true,
  selectedTypes: EventSharingChoice.allTypes,
);

/// The moments of one save at which something else may happen.
enum JoinMoment {
  readDirectory,
  readShips,
  readMembers,
  saveItems,
  saveShips,
  saveActivity,
}

/// Everything outside the application: his settings on this computer, the
/// members, the ship list and activity on the server, each with its revision
/// rule, and who sees what by them. Only the dialog and these ports are used,
/// so the same tests run on earlier versions.
class JoinWorld {
  JoinWorld._(this.tester, this.port, this.ships, this.activity, this.store);
  final WidgetTester tester;
  final WorldSettings port;
  final WorldShips ships;
  final fixture.Harness activity;
  CommunityJoinPendingStore store;
  late Harness h;
  CommunitySharingTarget joined = target('B');
  int _hour = 0;
  bool activityFails = false;

  /// The next save of activity is not answered before this is.
  Future<Object?>? activityPause;

  /// Runs once at [_moment] of the next save.
  VoidCallback? _meanwhile;
  JoinMoment? _moment;
  bool get meanwhilePending => _meanwhile != null;

  /// After each write that was accepted.
  VoidCallback? wrote;

  /// Everything in memory is gone; only what was written to files is left.
  Future<void> restart() async {
    forgetMeanwhile();
    await h.dispose(tester);
    store = CommunityJoinPendingStore(store.file);
    final settings = port.settings, targets = port.targets;
    h = await _open(tester);
    port
      ..settings = settings
      ..targets = targets;
    await h.controller.refresh();
    await settle();
  }

  Future<Harness> _open(WidgetTester tester) => Harness.create(
    tester,
    fixture: port,
    hangar: ships,
    eventSession: activity.session,
    pendingStore: store,
  );

  /// Whether his choices can be written to their file.
  set choicesWritable(bool on) {
    final blocked = Directory(
      '${store.file.path}.$pid-${identityHashCode(store)}.tmp',
    );
    on ? blocked.deleteSync() : blocked.createSync();
  }

  /// Another program has their file open: it can be neither read nor replaced.
  RandomAccessFile? _held;
  void holdChoices() =>
      _held = store.file.openSync(mode: FileMode.append)..lockSync();
  void releaseChoices() {
    _held
      ?..unlockSync()
      ..closeSync();
    _held = null;
  }

  /// What a restart just now would find.
  PendingJoinChoice? get written =>
      store.read(owner, removeDifferentOwner: false)[('b', joined.joinedAt)];

  /// Somebody else signs in, in none of these organizations but A.
  void signsOut() {
    final settings = port.settings, targets = port.targets;
    final chosen = {...ships.selected}, options = {...ships.options};
    final wasActivity = activity.snapshot;
    activity.subject = 'somebody-else';
    port
      ..revision += 1
      ..targets = CommunitySharingTargets(
        primaryFleetCode: 'A',
        communities: [target('A')],
      )
      ..settings = settings.copyWith(
        communities: [target('A').choice(fields: 1)],
      );
    ships
      ..revision += 1
      ..options.remove('B')
      ..selected.remove('B');
    activity.codes.clear();
    _writeActivity(false);
    _signsIn = () {
      expect(ships.selected.contains('B'), isFalse);
      expect(port.settings.communities!.any(joined.matches), isFalse);
      activity
        ..subject = 'synthetic-owner'
        ..codes.add('B')
        ..snapshot = {
          ...wasActivity,
          'revision': (activity.snapshot['revision'] as int) + 1,
        };
      port
        ..revision += 1
        ..settings = settings
        ..targets = targets;
      ships
        ..revision += 1
        ..options.clear()
        ..options.addAll(options)
        ..selected.clear()
        ..selected.addAll(chosen);
      _accountChanged();
    };
    _accountChanged();
  }

  int _events = 0;
  VoidCallback? _signsIn;
  bool get away => _signsIn != null;
  void signsInAgain() {
    final run = _signsIn!;
    _signsIn = null;
    run();
  }

  void _accountChanged() {
    port.events.add(null);
    h.memberships.value++;
    activity.connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'account.changed',
        correlationId: null,
        sequence: ++_events,
        sessionGeneration: activity.session.activeGeneration,
        payload: const {},
      ),
    );
  }

  static Future<JoinWorld> start(
    WidgetTester tester, {
    CommunitySharingScope? row,
    Map<String, String> members = const {},
    bool shipsOn = false,
    bool activityOn = false,
    bool shipsAvailable = true,
    bool shipsReadable = true,
    PendingJoinChoice? pending,
  }) async {
    tester.view.physicalSize = const Size(1200, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final port = WorldSettings();
    final ships = WorldShips()
      ..available = shipsAvailable
      ..readable = shipsReadable;
    addTearDown(ships.events.close);
    final activity = fixture.Harness()
      ..joinedAt = membershipTime
      ..codes.clear()
      ..codes.add('B');
    final folder = Directory.current.createTempSync('starbridge-world-');
    final store = CommunityJoinPendingStore(File('${folder.path}/p.json'));
    final w = JoinWorld._(tester, port, ships, activity, store);
    addTearDown(() {
      w.releaseChoices();
      folder.deleteSync(recursive: true);
    });
    if (pending != null) {
      store.replace(w.owner, {('b', membershipTime): pending});
    }
    port.reached = w._reached;
    ships.reached = w._reached;
    port.wrote = ships.wrote = () => w.wrote?.call();
    activity.beforeSave = () async {
      w._reached(JoinMoment.saveActivity);
      final pause = w.activityPause;
      w.activityPause = null;
      await pause;
      final stale =
          activity.writes.last.payload['expectedRevision'] !=
          activity.snapshot['revision'];
      activity
        ..failSave = stale || widensOnOldBasis(activity) || w.activityFails
        ..failCode = stale || widensOnOldBasis(activity)
            ? 'events.conflict'
            : 'events.write_unconfirmed';
    };
    activity.afterSave = () => w.wrote?.call();
    w.h = await w._open(tester);
    port
      ..members = {...members}
      ..targets = CommunitySharingTargets(
        primaryFleetCode: 'A',
        communities: [target('A'), w.joined],
      )
      ..settings = port.settings.copyWith(
        communities: [target('A').choice(fields: 15), ?row],
      );
    if (shipsOn) ships.selected.add('B');
    if (activityOn) w._writeActivity(true);
    await w.h.controller.refresh();
    await w.settle();
    return w;
  }

  String get owner => jsonEncode(
    BridgeAccountContext(
      environment: 'test',
      authority: 'scm',
      subject: activity.subject,
    ).toJson(),
  );

  void _reached(JoinMoment moment) {
    if (moment != _moment) return;
    final run = _meanwhile;
    _meanwhile = null;
    _moment = null;
    run?.call();
  }

  void during(JoinMoment moment, VoidCallback run) {
    _moment = moment;
    _meanwhile = run;
  }

  void forgetMeanwhile() {
    _moment = null;
    _meanwhile = null;
  }

  Future<void> settle() => h.settle(tester);
  Future<void> wait(Duration time) async {
    await tester.pump(time);
    await settle();
  }

  // What he sees and does.
  bool get asked => joinDialog.evaluate().isNotEmpty;
  Finder _part(String key) => find.byKey(Key('community-sharing-$key'));

  /// Whether [key] can be ticked just now.
  bool offers(String key) =>
      tester.widget<StarBridgeCheckboxTile>(_part(key)).onChanged != null;
  bool ticked(String key) =>
      tester.widget<StarBridgeCheckboxTile>(_part(key)).value;

  /// The four items are saved already and only the rest is asked.
  bool get locked => !offers('1');
  bool says(String text) => find.textContaining(text).evaluate().isNotEmpty;

  Future<void> tick(String key, [bool? on]) async {
    if (on != null && ticked(key) == on) return;
    await tester.tap(_part(key));
    await tester.pump();
  }

  Future<void> press(String key) async {
    await tester.tap(_part(key));
    await settle();
  }

  /// The application ends a moment after he pressed.
  Future<void> pressAndRestart(String key, int moments) async {
    await tester.tap(_part(key));
    for (var i = 0; i < moments; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    await restart();
  }

  Future<void> pressTwice(String key) async {
    await tester.tap(_part(key));
    await tester.tap(_part(key), warnIfMissed: false);
    await settle();
  }

  Future<void> openUnsaved() async {
    h.controller.requestCommunityConfirmation?.call();
    await settle();
  }

  // What is so, whatever the application believes.
  CommunitySharingScope? get row =>
      port.settings.communities?.where(joined.matches).firstOrNull;
  int get items => row?.fields ?? 0;
  bool get sharesShips => ships.selected.contains('B');
  bool get sharesActivity => activityTypes != 0;
  int get activityTypes {
    if (activity.snapshot['publicationEnabled'] != true) return 0;
    final rows = (activity.snapshot['settings'] as Map)['communities'] as List;
    for (final row in rows.cast<Map<Object?, Object?>>()) {
      if (row['code'] != 'B' || row['joinedAt'] != joined.joinedAt) continue;
      final choice = row['choice'] as Map;
      if (choice['enabled'] == true) return choice['selectedTypes'] as int;
    }
    return 0;
  }

  /// `person:item` for all that somebody can see, as
  /// CommunityRealtimeScope.ResolveForMember has it.
  Set<String> get seen {
    final row = this.row;
    return {
      if (row != null && port.settings.publicationEnabled)
        for (final MapEntry(key: person, value: since) in {
          'admin': membershipTime,
          'member': membershipTime,
          ...port.members,
        }.entries)
          for (final item in const [1, 2, 4, 8])
            if (row.fields & _fieldsFor(row, person, since) & item != 0)
              '$person:$item',
      if (sharesShips) 'ships',
      if (sharesActivity) 'activity',
    };
  }

  static int _fieldsFor(
    CommunitySharingScope row,
    String person,
    String since,
  ) {
    for (final rule in row.memberOverrides ?? const []) {
      if (rule.accountId == person && moment(rule.joinedAt) == moment(since)) {
        return rule.fields;
      }
    }
    return row.allMembersCanView ||
            row.administratorsCanView && person == 'admin'
        ? 15
        : 0;
  }

  // What happens elsewhere.
  String _later() => DateTime.utc(
    2026,
    11,
  ).add(Duration(hours: ++_hour)).toIso8601String().replaceFirst('Z', '+00:00');

  void personRejoins(String person) => port.members[person] = _later();

  /// His settings are saved in another window.
  void elsewhere(CommunitySharingScope Function(CommunitySharingScope) edit) {
    port
      ..revision += 1
      ..settings = port.settings.copyWith(
        communities: [
          for (final row in port.settings.communities!)
            joined.matches(row) ? edit(row) : row,
        ],
      );
  }

  void shipsElsewhere(bool on) {
    ships.revision++;
    on ? ships.selected.add('B') : ships.selected.remove('B');
  }

  /// He switches them off in the organization's own page, in this program.
  Future<Future<Object?> Function()> shipsPage() async {
    final editor = CommunityOrganizationSharingAdapter(ships);
    final draft = await editor.read(null);
    return () => editor.save(draft.editRef, null, null, [
      for (final row in draft.page.options)
        if (row.reference == '1'.padLeft(32, '0')) row.reference,
    ]);
  }

  void activityElsewhere(bool on, {int? types}) =>
      _writeActivity(on, types: types);
  void _writeActivity(bool on, {int? types}) => activity.snapshot = {
    'schemaVersion': 1,
    'revision': (activity.snapshot['revision'] as int) + 1,
    'operationId': '3' * 32,
    'appliedAt': '2026-12-06T00:00:00Z',
    'publicationEnabled': true,
    'settings': {
      'room': {'enabled': false, 'selectedTypes': 47},
      'communities': [
        {
          'code': 'B',
          'joinedAt': joined.joinedAt,
          'choice': EventSharingChoice(
            enabled: on,
            selectedTypes: types ?? _on.selectedTypes,
          ).toJson(),
        },
      ],
    },
  };

  /// He leaves and joins again; what the server had for him there is gone.
  void rejoins() {
    joined = target('B', time: _later());
    port.targets = CommunitySharingTargets(
      primaryFleetCode: 'A',
      communities: [target('A'), joined],
    );
    ships
      ..revision += 1
      ..selected.remove('B');
    activity.joinedAt = joined.joinedAt;
    h.memberships.value++;
  }

  Future<void> close() async {
    releaseChoices();
    await h.dispose(tester);
    await tester.runAsync(activity.close);
  }
}

/// A save needs the revision its own reader last read.
class WorldSettings extends SharingFixture
    implements CommunityMemberSharingPort {
  void Function(JoinMoment)? reached;
  VoidCallback? wrote;
  Map<String, String> members = {};
  bool membersReadable = true;
  int memberReads = 0;
  int? _lease;

  /// The directory is not answered before this is.
  Future<Object?>? pause;

  /// Nor whether his settings are in effect before this.
  Future<Object?>? statusPause;
  @override
  bool get communityMemberSharingSupported => true;
  @override
  Future<CommunitySharingTargets> readCommunityTargets() async {
    reached?.call(JoinMoment.readDirectory);
    final pause = this.pause;
    this.pause = null;
    await pause;
    return super.readCommunityTargets();
  }

  @override
  Future<void> close() async {}
  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async {
    final pause = statusPause;
    statusPause = null;
    await pause;
    return super.publication(
      action,
      revision: revision,
      firstOfficialDefault: firstOfficialDefault,
    );
  }

  @override
  Future<LocalPrivacySnapshot> read() async {
    _lease = revision;
    return super.read();
  }

  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings value) async {
    reached?.call(JoinMoment.saveItems);
    if (failSave) {
      throw const BridgeClientException('privacy_local.write_failed');
    }
    if (_lease != revision) {
      throw const BridgeClientException('privacy_local.conflict');
    }
    try {
      return await super.save(value);
    } finally {
      wrote?.call();
    }
  }

  @override
  Future<CommunityMemberPage> readCommunityMembers(
    CommunitySharingScope scope, {
    int offset = 0,
    String? revision,
  }) async {
    memberReads++;
    reached?.call(JoinMoment.readMembers);
    if (!membersReadable) throw StateError('unavailable');
    return CommunityMemberPage.fromJson(
      {
        'schemaVersion': 3,
        'code': scope.code,
        'joinedAt': scope.joinedAt,
        'revision': 'a' * 64,
        'offset': 0,
        'total': members.length,
        'members': [
          for (final MapEntry(:key, :value) in members.entries)
            {
              'accountId': key,
              'joinedAt': value,
              'legacyGroupFields': 0,
              'name': key,
              'handle': key,
              'defaultCanView': true,
              'isSelf': false,
            },
        ],
      },
      scope,
      offset,
      revision,
    );
  }
}

/// The ship list on the server; an edit of an older one is turned down.
class WorldShips extends JoinHangarFixture {
  void Function(JoinMoment)? reached;
  VoidCallback? wrote;

  /// Tries begun while it is not available.
  int unavailableRequests = 0;
  bool readable = true;

  /// Saved, and the answer never arrives.
  bool unanswered = false;

  /// The next read is not answered before this is.
  Future<Object?>? pause;
  final _edits = <String, int>{};
  @override
  Future<CommunityHangarSharing> readHangarSharing() async {
    if (!available) unavailableRequests++;
    reached?.call(JoinMoment.readShips);
    final pause = this.pause;
    this.pause = null;
    await pause;
    if (!readable) throw StateError('unavailable');
    final editor = await super.readHangarSharing();
    _edits[editor.editRef] = revision;
    return editor;
  }

  @override
  Future<CommunityHangarSharingOutcome> saveHangarSharing(
    String editRef,
    List<String> refs, {
    bool includeImages = false,
  }) async {
    reached?.call(JoinMoment.saveShips);
    if (_edits[editRef] != revision) {
      writes++;
      return const CommunityHangarSharingOutcome(
        'rejected',
        error: 'refreshRequired',
      );
    }
    final result = await super.saveHangarSharing(editRef, refs);
    wrote?.call();
    return unanswered ? const CommunityHangarSharingOutcome('unknown') : result;
  }
}

/// Somebody he had singled out in the membership that person had then.
CommunityMemberOverride singledOut(
  String person,
  int fields, {
  String since = membershipTime,
}) =>
    CommunityMemberOverride(accountId: person, joinedAt: since, fields: fields);

/// Whether the server refuses the save it was just asked for: it shares more,
/// and goes by a revision that is not the one there is, as
/// RelayStorage.SaveEventPolicyAsync has it.
bool widensOnOldBasis(fixture.Harness activity) {
  Map<String, int> shared(Object? on, Object? settings) => {
    if (on == true && settings is Map)
      for (final row in [
        {'code': null, 'choice': settings['room']},
        ...settings['communities'] as List,
      ])
        '${row['code']} ${row['joinedAt']}': EventSharingChoice.fromJson(
          (row['choice'] as Map).cast(),
        ).effectiveTypes,
  };
  final asked = activity.writes.last.payload, now = activity.snapshot;
  final before = shared(now['publicationEnabled'], now['settings']);
  return asked['basisRevision'] != now['revision'] &&
      shared(
        asked['publicationEnabled'],
        asked['settings'],
      ).entries.any((row) => row.value & ~(before[row.key] ?? 0) != 0);
}

/// A moment as the Host compares it: with all seven digits, in any offset.
String moment(String text) {
  final digits = RegExp(r'\.(\d+)').firstMatch(text)?[1] ?? '';
  final whole = DateTime.parse(text.replaceFirst(RegExp(r'\.\d+'), ''));
  return '${whole.toUtc().toIso8601String()} ${digits.padRight(7, '0')}';
}
