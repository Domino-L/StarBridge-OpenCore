import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/official_fleet_strings.dart';
import 'package:starbridge_flutter/features/common/organization_holo_online.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_connected_members.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_chat_workspace.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_visibility.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_module.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../settings/local_privacy_page_test.dart' show app, viewport;
import 'official_fleet_runtime_members_test.dart'
    show query, runtimePage, connectedPage, member;

class _ConnectedHost {
  _ConnectedHost() {
    session.acceptHostCapabilities([
      'officialFleet.runtimeMembers',
      'officialFleet.connectedMembers',
    ]);
    listener = pair.host.incoming.listen((r) async {
      if (r.name == 'bridge.cancel') return;
      if (r.name == 'officialFleet.waitConnectedActivity') return;
      names.add(r.name);
      final payload = switch (r.name) {
        'account.getCurrent' => <String, Object?>{
          'schemaVersion': 1,
          'state': 'signedIn',
        },
        'officialFleet.getConnectedMembers' => connected,
        'officialFleet.getRuntimeMembers' => runtimePage(),
        _ => throw StateError('Unexpected ${r.name}'),
      };
      await pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: r.name,
          correlationId: r.correlationId,
          sessionGeneration: r.sessionGeneration,
          accountContext: account,
          status: 'ok',
          payload: payload,
        ),
      );
    });
  }
  static const account = BridgeAccountContext(
    environment: 'fixture',
    authority: 'scm',
    subject: 'synthetic',
  );
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  late final StreamSubscription<BridgeEnvelope> listener;
  final names = <String>[];
  Map<String, Object?> connected = connectedPage();
  Future<void> close() async {
    await listener.cancel();
    await session.close();
    await pair.host.close();
  }
}

void main() {
  test('r54 handshake accepts counts and three filters; old fixture stays all-only', () {
    final connected = OfficialFleetConnectedMembers.parse(
      connectedPage(),
      query.sourceRef,
      parseOfficialFleetMembers,
    )!;
    final next = connected.filtered(query, parseOfficialFleetMembers);
    expect(next.onlineCount, 61);
    expect(next.inGameCount, 30);
    expect(next.supportedFilters, OfficialFleetMemberFilter.values.toSet());
    final old = parseOfficialFleetMembers(runtimePage(), query, runtime: true);
    expect(old.onlineCount, isNull);
    expect(old.supportedFilters, {OfficialFleetMemberFilter.all});
    for (final missing in [
      'members',
      'onlineCount',
      'inGameCount',
      'awayCount',
    ]) {
      expect(
        OfficialFleetConnectedMembers.parse(
          {...connectedPage()}..remove(missing),
          query.sourceRef,
          parseOfficialFleetMembers,
        ),
        isNull,
      );
    }
    final empty = OfficialFleetConnectedMembers.parse(
      {
        ...connectedPage(),
        'members': <Object?>[],
        'onlineCount': 0,
        'inGameCount': 0,
        'awayCount': 0,
      },
      query.sourceRef,
      parseOfficialFleetMembers,
    )!;
    expect(empty.filtered(query, parseOfficialFleetMembers).onlineCount, 0);
  });

  test('online and in-game filters page and search locally', () {
    final connected = OfficialFleetConnectedMembers.parse(
      connectedPage(),
      query.sourceRef,
      parseOfficialFleetMembers,
    )!;
    final online = connected.filtered(
      query.copyWith(
        filter: OfficialFleetMemberFilter.online,
        pageNumber: 2,
        pageSize: 25,
      ),
      parseOfficialFleetMembers,
    );
    expect(online.members, hasLength(25));
    expect(online.totalPages, 3);
    expect(online.onlineCount, 61);
    final playing = connected.filtered(
      query.copyWith(
        filter: OfficialFleetMemberFilter.inGame,
        pageNumber: 2,
        pageSize: 25,
      ),
      parseOfficialFleetMembers,
    );
    expect(playing.members, hasLength(5));
    expect(playing.totalCount, 30);
    final found = connected.filtered(
      query.copyWith(
        filter: OfficialFleetMemberFilter.inGame,
        search: 'PILOT 029',
      ),
      parseOfficialFleetMembers,
    );
    expect(found.members.single.callsign, 'Pilot 029');
    expect(found.onlineCount, 61);
    final empty = connected.filtered(
      query.copyWith(
        filter: OfficialFleetMemberFilter.online,
        search: 'nobody',
      ),
      parseOfficialFleetMembers,
    );
    expect(empty.members, isEmpty);
    expect(empty.onlineCount, 61);
  });

  test(
    'a newer callsign restriction is not undone by an earlier r54 identity',
    () {
      final connected = OfficialFleetConnectedMembers.parse(
        connectedPage(),
        query.sourceRef,
        parseOfficialFleetMembers,
      )!;
      final page = runtimePage();
      member(page)
        ..['memberRef'] = 1.toRadixString(16).padLeft(64, '0')
        ..['identityState'] = 'callsignModerated'
        ..['callsign'] = 'Member'
        ..['profileEntryAllowed'] = false
        ..remove('profileTargetRef');
      final row = parseOfficialFleetMembers(
        connected.overlay(page),
        query,
        runtime: true,
      ).members.single;
      expect(
        row.identityState,
        OfficialFleetMemberIdentityState.callsignModerated,
      );
      expect(row.callsign, isNot('Pilot 000'));
      expect(row.profileEntryAllowed, isFalse);
      expect(row.presence, OfficialFleetMemberPresence.inGame);
      final sidebar = connected
          .attach(
            parseOfficialFleetMembers(
              connected.overlay(page),
              query,
              runtime: true,
            ),
          )
          .connectedMembers!
          .firstWhere((m) => m.memberRef == row.memberRef);
      expect(sidebar.callsign, isNot('Pilot 000'));
      expect(
        sidebar.identityState,
        OfficialFleetMemberIdentityState.callsignModerated,
      );
      expect(sidebar.profileEntryAllowed, isFalse);
    },
  );

  test('actual bridge falls back when connected fields are missing', () async {
    final h = _ConnectedHost();
    final adapter = BridgeOfficialFleetMembersAdapter(h.session);
    addTearDown(() async {
      await adapter.close();
      await h.close();
    });
    final current = await adapter.read(query);
    expect(current.onlineCount, 61);
    expect(current.connectedMembers, hasLength(61));
    expect(
      current.members.single.presence,
      OfficialFleetMemberPresence.offline,
      reason: 'A linked SCM row absent from the complete r54 list is offline.',
    );
    h.connected = {...connectedPage()}..remove('onlineCount');
    final old = await adapter.read(query);
    expect(old.onlineCount, isNull);
    expect(old.connectedMembers, isNull);
    expect(old.members.single.presence, OfficialFleetMemberPresence.inGame);
    expect(old.supportedFilters, {OfficialFleetMemberFilter.all});
  });

  test(
    'r54 frame paging merges one read and rejects a replaced source',
    () async {
      final whole = connectedPage(count: 205);
      final rows = whole['members'] as List;
      final offsets = <int>[];
      var wrongSource = false;
      Future<Map<String, Object?>> page(Map<String, Object?> request) async {
        final offset = request['offset'] as int? ?? 0;
        offsets.add(offset);
        return {
          ...whole,
          'offset': offset,
          if (wrongSource && offset > 0) 'sourceRef': 'officialFleet:8',
          'members': rows.skip(offset).take(100).toList(),
          'nextOffset': offset + 100 < rows.length ? offset + 100 : null,
        };
      }

      final result = await readConnectedFleetPages(query.sourceRef, page);
      expect(result!['members'], hasLength(205));
      expect(offsets, [0, 100, 200]);
      wrongSource = true;
      expect(await readConnectedFleetPages(query.sourceRef, page), isNull);
    },
  );

  test(
    'losing r54 while filtered returns to the existing all directory',
    () async {
      final h = _ConnectedHost();
      final module = createOfficialFleetMembersModule(
        BridgeOfficialFleetMembersAdapter(h.session),
      );
      addTearDown(() async {
        module.dispose();
        await h.close();
      });
      await module.open(query.sourceRef);
      await module.setFilter(OfficialFleetMemberFilter.online);
      h.connected = {
        'schemaVersion': 1,
        'sourceRef': query.sourceRef,
        'availability': 'unavailable',
      };
      await module.refresh();
      expect(
        module.projection.value.query?.filter,
        OfficialFleetMemberFilter.all,
      );
      expect(
        module.projection.value.members.single.presence,
        OfficialFleetMemberPresence.inGame,
      );
      expect(module.projection.value.onlineCount, isNull);
    },
  );

  testWidgets(
    'r54 sidebar totals and groups survive search, second page and leaving members',
    (tester) async {
      viewport(tester, const Size(1200, 800));
      late _ConnectedHost host;
      late OfficialFleetMembersModule module;
      await tester.runAsync(() async {
        host = _ConnectedHost();
        module = createOfficialFleetMembersModule(
          BridgeOfficialFleetMembersAdapter(host.session),
        );
        await module.open(query.sourceRef);
        await module.setFilter(OfficialFleetMemberFilter.online);
        await module.goToPage(2);
      });
      await tester.pumpWidget(
        app(OfficialFleetOnlinePane(members: module.realtimeSummary)),
      );
      await tester.pump();
      expect(module.projection.value.query?.pageNumber, 2);
      expect(module.realtimeSummary.value.visibleOnlineCount, 61);
      expect(find.text('游戏中 · 30'), findsOneWidget);
      final column = tester.widget<OrganizationHoloOnlineColumn>(
        find.byType(OrganizationHoloOnlineColumn),
      );
      expect(column.groups.map((group) => group.label), [
        '游戏中 · 30',
        '在线 · 30',
        '暂离 · 1',
      ]);
      await tester.runAsync(() async => module.search('Pilot 060'));
      await tester.pump();
      expect(module.projection.value.members, hasLength(1));
      expect(module.realtimeSummary.value.visibleOnlineCount, 61);
      module.setRuntimeActivityVisible(false);
      setFleetMembersVisible(module, false);
      await tester.pump(const Duration(seconds: 31));
      expect(module.projection.value.members.single.presenceExpired, isFalse);
      expect(module.realtimeSummary.value.visibleOnlineCount, 61);
      expect(find.text('游戏中 · 30'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        module.dispose();
        await host.close();
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  test('r54 scope copy exists in three languages', () {
    const key = 'officialFleet.members.connectedCoverage';
    expect(simplifiedOfficialFleetStrings[key], '只统计 0.7.4 及以上版本在线的成员');
    expect(traditionalOfficialFleetStrings[key], '只統計 0.7.4 及以上版本在線的成員');
    expect(
      englishOfficialFleetStrings[key],
      'Only members online using version 0.7.4 or later are counted',
    );
  });

  test('channel keeps the shared runtime worker; hidden surfaces pause it', () {
    for (final section in OfficialFleetWorkspaceSection.values) {
      expect(
        officialFleetMembersRuntimeVisible(section, surfaceVisible: true),
        section == OfficialFleetWorkspaceSection.members ||
            section == OfficialFleetWorkspaceSection.channel,
      );
      expect(
        officialFleetMembersRuntimeVisible(section, surfaceVisible: false),
        isFalse,
      );
    }
  });
}
