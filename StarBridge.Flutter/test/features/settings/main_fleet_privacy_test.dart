import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_compact_select.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_pane.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;
import 'official_runtime_privacy_test.dart' show OfficialPrivacyFixture;
import 'privacy_preview_test.dart'
    show fleetPrivacyTile, pumpFleetLeaveWorkspace;

StarBridgeCheckboxTile _tile(WidgetTester tester, String name) =>
    tester.widget(fleetPrivacyTile(name));
final _rank = find.byKey(const Key('privacy-official-audience'));
int _writes(OfficialPrivacyFixture port) =>
    port.calls.where((call) => call == 'officialSave').length;

Future<LocalPrivacyController> _open(
  WidgetTester tester,
  OfficialPrivacyFixture port,
) async {
  size(tester, const Size(1280, 800));
  final c = LocalPrivacyController(port);
  addTearDown(c.dispose);
  await tester.pumpWidget(
    app(OrganizationPrivacyPane(controller: c, mainFleet: true)),
  );
  await tester.pumpAndSettle();
  return c;
}

void main() {
  setUpAll(loadFonts);

  for (final (locale, label) in [
    (const Locale('zh', 'CN'), '隐私'),
    (const Locale('zh', 'TW'), '隱私'),
    (const Locale('en', 'US'), 'Privacy'),
  ]) {
    testWidgets('sharing navigation and localized labels in $locale', (
      tester,
    ) async {
      await pumpFleetLeaveWorkspace(tester, locale: locale);
      final nav = find.byKey(
        const ValueKey('official-fleet-settings-nav-sharing'),
      );
      expect(
        find.descendant(of: nav, matching: find.text(label)),
        findsOneWidget,
      );
      await tester.tap(nav);
      await tester.pumpAndSettle();
      final strings = AppStrings.resolve(locale);
      for (final key in ['audienceHint', 'exceptionsHint']) {
        final full = 'privacy.official.workspace.$key';
        final hint = strings.text(full);
        expect(hint, isNot(full));
        if (locale.languageCode == 'zh') {
          expect(hint, isNot(matches(RegExp('[a-zA-Z]'))));
        }
        expect(find.text(hint), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final width in [1280.0, 760.0, 720.0]) {
    testWidgets('fleet settings fit at ${width}x800', (tester) async {
      await pumpFleetLeaveWorkspace(tester, viewport: Size(width, 800));
      final nav = find.byKey(
        const ValueKey('official-fleet-settings-nav-sharing'),
      );
      if (nav.evaluate().isNotEmpty) {
        await tester.tap(nav);
      } else {
        await tester.tap(
          find.byKey(
            const ValueKey('official-fleet-settings-category-control'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('隐私').hitTestable().last);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('org-privacy-follow')), findsNothing);
      expect(find.text('机库'), findsNothing);
      final page = tester.widget<SettingsPageLayout>(
        find.byType(SettingsPageLayout),
      );
      expect(page.embedded, isTrue);
      expect(page.title, '示例主舰队');
      final tiles = tester.widgetList<StarBridgeCheckboxTile>(
        find.byType(StarBridgeCheckboxTile),
      );
      expect(tiles.map((tile) => tile.label), [
        '在线与游戏中',
        '所在服务器',
        '当前舰船',
        '当前位置',
      ]);
      await tester.ensureVisible(find.text('成员例外'));
      await tester.pumpAndSettle();
      final row = tester.widget<SettingsRow>(
        find.widgetWithText(SettingsRow, '成员例外'),
      );
      expect(row.enabled, isFalse);
      expect(row.onActivate, isNull);
      expect(row.hint, '主舰队暂不支持单独设置成员');
      expect(find.text('0 人'), findsOneWidget);
      expect(find.text('按主舰队星级；读不到星级的成员只按“全体成员”算'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('each rank selection saves once and keeps the fields', (
    tester,
  ) async {
    final port = OfficialPrivacyFixture()
      ..savedFields = 5
      ..audienceSupported = true;
    final c = await _open(tester, port);
    var writes = 0;
    for (final rank in [4, 3, 2, 1, null]) {
      await tester.tap(_rank);
      await tester.pumpAndSettle();
      final label = rank == null ? '全体成员' : '${6 - rank} 星及以上';
      await tester.tap(find.text(label).hitTestable().last);
      await tester.pumpAndSettle();
      expect(_writes(port), ++writes);
      expect(port.savedFields, 5);
      expect(port.lastAudience!.maximumRankValue, rank);
      expect(c.officialDirty, isFalse);
      expect(
        tester.widget<StarBridgeCompactSelect<int>>(_rank).value,
        rank ?? 0,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a second field waits for the first receipt and uses its revision',
    (tester) async {
      final port = OfficialPrivacyFixture()
        ..holdOfficialSave = Completer<void>();
      final c = await _open(tester, port);
      expect(_rank, findsNothing);
      await tester.tap(fleetPrivacyTile('server'));
      await tester.pump();
      expect(_tile(tester, 'server').onChanged, isNull);
      expect(_writes(port), 1);
      await tester.tap(fleetPrivacyTile('ship'));
      await tester.pump();
      expect(_writes(port), 1);
      expect(c.officialDraftFields, 8);
      port.holdOfficialSave!.complete();
      await tester.pumpAndSettle();
      expect(_writes(port), 2);
      expect(port.revision, 3);
      expect(port.savedFields, 10);
      expect(c.officialDirty, isFalse);
      expect(_tile(tester, 'ship').value, isTrue);
      expect(_tile(tester, 'server').value, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('clearing the last field saves once without a rank limit', (
    tester,
  ) async {
    final port = OfficialPrivacyFixture()
      ..savedFields = 1
      ..audienceSupported = true
      ..savedAudience = 2;
    final c = await _open(tester, port);
    await tester.tap(fleetPrivacyTile('presence'));
    await tester.pumpAndSettle();
    expect(_writes(port), 1);
    expect(port.lastAudience!.maximumRankValue, isNull);
    expect(c.officialScope?.fields, 0);
    expect(c.errorKey, isNull);
    expect(c.officialDirty, isFalse);
    expect(
      tester.widget<StarBridgeCompactSelect<int>>(_rank).onSelected,
      isNull,
    );
    expect(find.textContaining('未共享任何信息时'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a rejected write restores saved fields and offers a reread', (
    tester,
  ) async {
    final port = OfficialPrivacyFixture()
      ..savedFields = 4
      ..officialError = const BridgeClientException('privacy_local.conflict');
    final c = await _open(tester, port);
    await tester.tap(fleetPrivacyTile('location'));
    await tester.pumpAndSettle();
    expect(_writes(port), 1);
    expect(c.officialDirty, isFalse);
    expect(_tile(tester, 'location').value, isTrue);
    expect(_tile(tester, 'location').onChanged, isNull);
    expect(find.text('设置已发生变化，请重新读取后再编辑。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('organization-privacy-reload')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('privacy-leave-dialog')), findsNothing);
    expect(_tile(tester, 'location').onChanged, isNotNull);
    expect(_writes(port), 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reconfirmation submits the saved choice once', (tester) async {
    final port = OfficialPrivacyFixture()
      ..savedFields = 3
      ..publicationStatusError = 'official_fleet.choice_changed';
    await _open(tester, port);
    await tester.tap(find.byKey(const Key('organization-privacy-reconfirm')));
    await tester.pumpAndSettle();
    expect(_writes(port), 1);
    expect(port.savedFields, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('old fleet is explained and unavailable fields stay disabled', (
    tester,
  ) async {
    final port = OfficialPrivacyFixture()
      ..savedFields = 3
      ..scopeVersion = 2;
    await _open(tester, port);
    expect(find.text('你之前的设置属于原来的舰队，这里需要重新选择。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, OfficialPrivacyFixture()..supported = false);
    expect(find.text('需要更新星海舰桥后使用'), findsOneWidget);
    expect(_tile(tester, 'presence').onChanged, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
