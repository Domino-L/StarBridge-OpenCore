import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/achievement_hall_palette.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_locked_item.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';

final _stage2 = achievementCatalog.singleWhere(
  (entry) => entry.id == 'contract-gauntlet-2',
);
final _graduate = achievementCatalog.singleWhere(
  (entry) => entry.id == 'contract-gauntlet-graduate',
);

AchievementCollection _collection(Iterable<String> earned) =>
    AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      earnedAt: {for (final id in earned) id: DateTime.utc(2026, 11, 30)},
    );

void main() {
  for (final locale in AppStrings.supportedLocales) {
    testWidgets('$locale shows prerequisites on locked hall cards', (
      tester,
    ) async {
      final strings = AppStrings.resolve(locale);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final expected = switch (locale.countryCode) {
        'CN' => '先完成「战斗试炼·1」',
        'TW' => '先完成「戰鬥試煉·1」',
        _ => 'Complete “Combat Gauntlet · 1” first',
      };
      Future<void> show(Iterable<String> earned) async {
        final presentation = AchievementPresentation(
          _stage2,
          _collection(earned),
          strings,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark),
              locale,
            ),
            home: Scaffold(
              body: Column(
                children: [
                  AchievementHallLockedItem(
                    item: presentation,
                    objectWidth: 96,
                    primary: Colors.white,
                    secondary: Colors.grey,
                    palette: const AchievementHallPalette(light: false),
                    focus: focus,
                    onInspect: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show([]);
      expect(find.text(expected), findsOneWidget);
      await show(['contract-gauntlet-1']);
      expect(find.text(expected), findsNothing);
      await show(['contract-gauntlet-2']);
      expect(find.text(expected), findsNothing);
      expect(tester.takeException(), isNull);

      final graduate = AchievementPresentation(
        _graduate,
        _collection(_graduate.prerequisites.take(7)),
        strings,
      );
      expect(graduate.prerequisiteHint, switch (locale.countryCode) {
        'CN' => '集齐战斗试炼·1–8',
        'TW' => '集齊戰鬥試煉·1–8',
        _ => 'Earn Combat Gauntlet 1–8',
      });
      expect(
        AchievementPresentation(
          _graduate,
          _collection(_graduate.prerequisites),
          strings,
        ).prerequisiteHint,
        isNull,
      );
    });
  }
}
