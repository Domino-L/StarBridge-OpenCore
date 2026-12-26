import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_directory_models.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_view.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rail_previews.dart';

import '../../features/communities/community_image_test_support.dart';
import '../../features/communities/community_workspace_test.dart'
    show WorkspaceTestPort;
import '../../features/official_fleet/official_fleet_away_count_test.dart'
    show crewWithAwayMembers;

Future<void> _pump(WidgetTester tester, Locale locale, Widget child) async {
  tester.view.devicePixelRatio = 1;
  // Only tall rail tiles render the member preview.
  tester.view.physicalSize = const Size(1920, 1440);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      home: Scaffold(body: child),
    ),
  );
  await settleCommunityImages(tester);
  await tester.pumpAndSettle();
  final leaks = <String>{};
  for (final widget in tester.allWidgets) {
    final value = switch (widget) {
      Text() => widget.data ?? widget.textSpan?.toPlainText(),
      RichText() => widget.text.toPlainText(),
      _ => null,
    };
    if (value != null && value.contains(RegExp(r'[{}]'))) leaks.add(value);
  }
  expect(leaks, isEmpty);
}

void main() {
  for (final (locale, template, shortcut) in [
    (const Locale('zh', 'CN'), '游戏中 {inGame} · 在线 {online}', '游戏中 1 · 在线 2'),
    (const Locale('zh', 'TW'), '遊戲中 {inGame} · 在線 {online}', '遊戲中 1 · 在線 2'),
    (
      const Locale('en', 'US'),
      'In game {inGame} · online {online}',
      'In game 1 · online 2',
    ),
  ]) {
    test('presence template in $locale', () {
      final value = AppStrings.resolve(locale)
          .text('officialFleet.tile.presence');
      expect(value, isNot(contains('{away}')));
      expect(value, template);
    });

    testWidgets('community holo member tally in $locale', (tester) async {
      final port = WorkspaceTestPort();
      addTearDown(port.changes.close);
      await _pump(
        tester,
        locale,
        CommunityWorkspaceView(
          port: port,
          targetRef: 'a' * 32,
          organizationKey: 'org',
          holo: true,
          actions: const SizedBox.shrink(),
        ),
      );
      // D1618: the port reports 1 online, and that one is in game, so the
      // presence line splits it as in game 1 + online 0 (sum = online total).
      expect(
        find.text(
          template.replaceAll('{inGame}', '1').replaceAll('{online}', '0'),
        ),
        findsWidgets,
      );
      expect(
        find.text(
          template.replaceAll('{inGame}', '1').replaceAll('{online}', '1'),
        ),
        findsNothing,
      );
    });

    testWidgets('community shortcut in $locale', (tester) async {
      await _pump(
        tester,
        locale,
        Align(
          child: SizedBox(
            width: 224,
            child: CommunityShortcutRow(
              community: CommunityCard(name: 'Crew', targetRef: 'x'),
              iconOnly: false,
              selected: true,
              unread: 0,
              muted: false,
              presence: (inGame: 1, online: 3),
            ),
          ),
        ),
      );
      expect(find.text(shortcut), findsOneWidget);
    });

    testWidgets('official fleet member tally in $locale', (tester) async {
      await _pump(
        tester,
        locale,
        Builder(
          builder: (context) => SizedBox(
            width: 360,
            child: OfficialFleetRailPreviews.members(
              context,
              crewWithAwayMembers(),
              null,
              'officialFleet:7',
            ),
          ),
        ),
      );
      expect(
        find.text(
          template.replaceAll('{inGame}', '1').replaceAll('{online}', '3'),
        ),
        findsOneWidget,
      );
    });
  }
}
