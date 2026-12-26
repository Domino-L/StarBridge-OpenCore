import 'package:flutter/foundation.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionSource;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_removable_chip_group.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/features/common/organization_audit_log.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_audit_settings.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../official_fleet/official_fleet_governance_test_support.dart';

void main() {
  setUpAll(loadFonts);
  testWidgets('fleet local type, search and matches stay in the loaded scope', (
    t,
  ) async {
    final port = ManagementFake();
    addTearDown(port.changes.close);
    await pump(t, OfficialFleetAuditSettings(port: port, source: source));
    final reads = port.reads.length;
    expect(find.text('已读到的 1 条中，符合 1 条'), findsOneWidget);
    await t.tap(find.byKey(const Key('log-filter-grant.assign')));
    await t.pumpAndSettle();
    expect(find.text('已读到的 1 条中，符合 0 条'), findsOneWidget);
    await t.enterText(find.byType(TextField), '撤销');
    await t.tap(find.byKey(const Key('log-filter-grant.revoke')));
    await t.pumpAndSettle();
    expect(find.text('已读到的 1 条中，符合 1 条'), findsOneWidget);
    expect(port.reads.length, reads);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets(
      'Windows local midnight, missing fields, fixed list origin and chips $mode',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final search = TextEditingController();
        addTearDown(search.dispose);
        var type = 'All', query = '';
        var more = 0;
        try {
          await pump(
            t,
            Theme(
              data: buildStarBridgeTheme(
                FutureRestraintStyle.resolve(mode),
                const Locale('zh', 'CN'),
              ),
              child: SizedBox(
                width: 720,
                height: 640,
                child: StatefulBuilder(
                  builder: (_, update) => OrganizationAuditLog(
                    bounded: true,
                    now: DateTime(2026, 1, 1, 12),
                    entries: [
                      const OrganizationAuditEntry(
                        at: null,
                        action: '缺时间',
                        key: Key('unknown'),
                      ),
                      OrganizationAuditEntry(
                        at: DateTime(2025, 12, 31, 23, 59).toUtc(),
                        action: '加入',
                        key: const Key('join'),
                      ),
                      OrganizationAuditEntry(
                        at: DateTime(2026, 1, 1, 0, 1).toUtc(),
                        actor: '甲乙',
                        action: '设置',
                        key: const Key('settings'),
                        target: '丙',
                        detail: '详情',
                      ),
                      OrganizationAuditEntry(
                        at: DateTime(2025, 12, 29).toUtc(),
                        action: '编辑',
                        key: const Key('edit'),
                      ),
                    ],
                    types: const {'All': '全部', 'member': '成员'},
                    type: type,
                    query: query,
                    search: search,
                    onFilter: (a, b) => update(() {
                      type = a;
                      query = b;
                    }),
                    loading: false,
                    onMore: () {
                      more++;
                    },
                  ),
                ),
              ),
            ),
            window: const Size(1280, 800),
          );
          double y(String label) => t.getTopLeft(find.text(label)).dy;
          expect(y('今天'), lessThan(y('00:01')));
          expect(y('00:01'), lessThan(y('昨天')));
          expect(y('昨天'), lessThan(y('23:59')));
          expect(y('23:59'), lessThan(y('编辑')));
          expect(y('编辑'), lessThan(y('时间未知')));
          expect(
            find.descendant(
              of: find.byKey(const Key('unknown')),
              matching: find.byType(Text),
            ),
            findsOneWidget,
          );
          final list = find.byKey(const Key('audit-list'));
          final before = t.getTopLeft(list);
          await t.enterText(find.byType(TextField), '详情');
          await t.tap(find.byKey(const Key('log-filter-member')));
          await t.pumpAndSettle();
          expect(t.getTopLeft(list), before);
          StarBridgeRemovableChipGroup chips() =>
              t.widget(find.byType(StarBridgeRemovableChipGroup));
          expect(chips().chips.length, 2);
          chips().onRemove('type', InteractionSource.keyboard);
          await t.pumpAndSettle();
          expect(type, 'All');
          expect(query, '详情');
          expect(chips().chips.length, 1);
          await t.tap(find.byKey(const Key('audit-clear')));
          await t.pumpAndSettle();
          expect(search.text, isEmpty);
          expect(query, isEmpty);
          final moreButton = find.byKey(const Key('log-next'));
          await t.ensureVisible(moreButton);
          await t.pumpAndSettle();
          expect(
            find.descendant(of: list, matching: moreButton),
            findsOneWidget,
          );
          final button = t.getRect(moreButton);
          for (final key in ['join', 'settings', 'edit', 'unknown']) {
            final row = t.getRect(find.byKey(Key(key)));
            expect(row.overlaps(button), isFalse);
            expect(row.bottom, lessThanOrEqualTo(button.top));
          }
          await t.tap(find.text('加载更多'));
          await t.pumpAndSettle();
          expect(more, 1);
          expect(t.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }
  testWidgets('fleet empty, retry, and local search do not fetch on filter', (
    t,
  ) async {
    final port = ManagementFake()..readError = const FormatException();
    addTearDown(port.changes.close);
    await pump(t, OfficialFleetAuditSettings(port: port, source: source));
    expect(find.byType(StarBridgePageState), findsOneWidget);
    port.readError = null;
    port.pages['readGovernanceAudit'] = {
      ...sample('cxgov-audit'),
      'items': <Map<String, Object?>>[],
    };
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(find.text('暂无操作记录'), findsOneWidget);
    final n = port.reads.length;
    await t.enterText(find.byType(TextField), '未命中');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(find.text('没有符合条件的操作记录'), findsOneWidget);
    expect(port.reads.length, n);
  });
}
