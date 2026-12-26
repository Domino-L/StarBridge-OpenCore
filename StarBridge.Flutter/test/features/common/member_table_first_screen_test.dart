import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/common/management_member_row.dart';
import 'package:starbridge_flutter/features/communities/example_communities.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../official_fleet/official_fleet_governance_test_support.dart' as gov;
import '../../design_system/interaction/interaction_batch3dp_visual_test.dart'
    show loadVisualFonts;

String ref(int i) => i.toRadixString(16).padLeft(64, '0');

class _Members
    implements OfficialFleetMembersPort, OfficialFleetMembersSummaryPort {
  _Members(this.r);
  final _Roster r;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<void> close() async {}
  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery q,
  ) => r.readSummaryPage(q);
  @override
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery q,
  ) => r.readSummaryPage(q);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 9; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

class _Roster extends gov.ManagementFake {
  @override
  Future<OfficialFleetMemberDirectorySnapshot> readSummaryPage(
    OfficialFleetMemberDirectoryQuery q,
  ) async {
    const u = OfficialFleetMemberField(OfficialFleetMemberFieldState.unknown);
    OfficialFleetMember row(int n) {
      final i = n % 25;
      final linked = i != 3;
      return OfficialFleetMember(
        memberRef: ref(n),
        callsign: '成员$n',
        gameId: '成员$n',
        officialRankName: n == 1
            ? '首领'
            : n == 2
            ? '军官'
            : i == 4
            ? '指挥官'
            : i % 3 == 0
            ? '领航员'
            : '队员',
        officialRankValue: null,
        presence: n == 1
            ? OfficialFleetMemberPresence.online
            : OfficialFleetMemberPresence.offline,
        server: u,
        ship: u,
        location: u,
        starBridgeConnected: linked ? i != 5 : null,
        identityState: linked && i != 5
            ? OfficialFleetMemberIdentityState.starBridge
            : OfficialFleetMemberIdentityState.scm,
        isSelf: n == 1,
        officialFleetRoleEditable: n != 3,
        officialFleetRoleEditReason: n == 3 ? 'rankInsufficient' : null,
        lastOnlineDays: [3, null, 0, null, 30, 35, 11, 65][i % 8],
      );
    }

    final start = (q.pageNumber - 1) * q.pageSize;
    return OfficialFleetMemberDirectorySnapshot.available(
      query: q,
      members: [
        for (int j = start; j < start + q.pageSize && j < 1286; j++) row(j),
      ],
      totalCount: 1286,
      onlineCount: null,
      inGameCount: null,
      totalPages: (1286 / q.pageSize).ceil(),
    );
  }
}

int _visibleRows(WidgetTester t) {
  final rows = find.byWidgetPredicate(
    (w) => w is ManagementMemberRow && w.member != null,
  );
  final view = t.getRect(
    find.ancestor(of: rows.first, matching: find.byType(ListView)).first,
  );
  int count = 0;
  for (final e in rows.evaluate()) {
    final rect = t.getRect(find.byWidget(e.widget));
    expect(rect.height, 52);
    if (rect.top >= view.top && rect.bottom <= view.bottom) count++;
  }
  debugPrint('viewport $view rows=$count');
  return count;
}

void main() {
  setUpAll(loadVisualFonts);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });
  for (final scene in ['m1', 'm6c', 'c1', 'c7', 'm7']) {
    testWidgets('1280x800 $scene', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final r = _Roster();
      try {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1280, 800);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        final composition = AppComposition.forTest(
          windowChrome: InMemoryWindowChrome(),
          shellChrome: InMemoryShellChrome(
            initial: InMemoryShellChrome.connectedProjection,
          ),
          communitiesPortFactory: () => ExampleCommunities(),
          accountPort: InMemoryAccountAdapter.forReview(
            AccountReviewState.signedIn,
          ),
          officialFleetPort: InMemoryOfficialFleetAdapter(
            initial: OfficialFleetSnapshot.available(
              fleet: const OfficialFleetSummary(
                sourceRef: 'officialFleet:7',
                sid: '星港',
                name: '星港远征队',
                officialRankName: '首领',
                officialRankValue: null,
                profile: OfficialFleetProfileDetails(memberCount: 1286),
              ),
              freshness: OfficialFleetFreshness.live,
              resourceVersion: 11,
              observedAtUtc: DateTime.utc(2026, 12, 16),
            ),
          ),

          officialFleetMembersPort: _Members(r),
        );
        final authority = gov.AuthorityFake(r, delegate: true, audit: true);
        composition.officialFleet.communication.configureGovernance(
          owner: authority,
          create: () => authority,
        );
        await t.pumpWidget(StarBridgeApp(composition: composition));
        await _settle(t);
        Future<void> tap(Finder f) async {
          if (f.hitTestable().evaluate().isEmpty) {
            await t.ensureVisible(f.last);
            await _settle(t);
          }
          await t.tap(f.hitTestable().last);
          await _settle(t);
        }

        Future<void> key(String k) => tap(find.byKey(Key(k)));
        await key('/fleet');
        if (scene.startsWith('c')) {
          await t.tapAt(t.getCenter(find.textContaining('探索交流').first));
          await _settle(t);
          await t.tapAt(t.getCenter(find.text('管理').first));
          await _settle(t);
          await key('settings-nav-memberManagement');
          if (scene == 'c7') {
            await tap(find.text('筛选'));
            await tap(find.text('成员'));
            await tap(find.text('应用'));
          }
        } else {
          await key('official-fleet-tab-manage');
          await key('official-fleet-settings-nav-memberManagement');
          if (scene == 'm6c') {
            await tap(find.text('筛选'));
            await tap(find.text('30 天未上线'));
            await tap(find.text('已接入星海舰桥'));
            await tap(find.text('应用'));
          }
          if (scene == 'm7') {
            final row = find.byKey(ValueKey(ref(0)));
            Scrollable.of(t.element(row)).position.jumpTo(4 * 52);
            await _settle(t);
            for (final i in [4, 5, 6]) {
              await key('check-${ref(i)}');
            }
            expect(find.text('已选 3 人'), findsOneWidget);
          }
        }
        if (scene == 'm6c') expect(find.text('条件 2 个'), findsOneWidget);
        if (scene == 'c7') expect(find.text('条件 1 个'), findsOneWidget);
        expect(_visibleRows(t), scene.startsWith('c') ? 6 : 4);
        if (scene == 'm6c') {
          t.view.physicalSize = const Size(2048, 800);
          await _settle(t);
          expect(find.text('条件 2 个'), findsOneWidget);
          expect(find.textContaining('已读 1286 / 1286 · 符合'), findsOneWidget);
          expect(_visibleRows(t), 6);
        }
        if (scene == 'm1' || scene == 'm6c' || scene == 'm7') {
          t.view.physicalSize = const Size(1024, 800);
          await _settle(t);
          expect(_visibleRows(t), 3);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
        await t.pumpWidget(const SizedBox());
        unawaited(r.changes.close());
      }
    });
  }
}
