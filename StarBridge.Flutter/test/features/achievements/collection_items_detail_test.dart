import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';

void main() {
  const groups = {
    'collection-zoologist',
    'collection-botanist',
    'collection-geologist',
  };
  const others = {'collection-irradiated-pearl', 'collection-weapon-master'};
  final cards = achievementCatalog
      .where((d) => d.groupId == 'collection' && !others.contains(d.id))
      .toList();

  test('the nine item cards say what counts, the group cards do not', () {
    expect(cards, hasLength(12));
    for (final d in cards) {
      expect(d.conditionNoteKey == null, groups.contains(d.id), reason: d.id);
    }
  });

  for (final (locale, counts) in [
    (const Locale('zh', 'CN'), '拿到手里，或在背包里挪一下就算'),
    (const Locale('zh', 'TW'), '拿到手裡，或在背包裡移動一下就算'),
    (
      const Locale('en', 'US'),
      'Hold it or move it in your inventory to count it',
    ),
  ]) {
    testWidgets('$locale note under the condition, never on a concealed card', (
      tester,
    ) async {
      for (final d in cards) {
        for (final earned in [false, true]) {
          await tester.pumpWidget(_app(locale, d, earned: earned));
          await tester.pumpAndSettle();
          final concealed = d.hidden && !earned;
          expect(
            find.text(counts),
            groups.contains(d.id) || concealed || earned
                ? findsNothing
                : findsOneWidget,
            reason: '${d.id} earned=$earned',
          );
          expect(tester.takeException(), isNull);
        }
      }
    });
  }
}

Widget _app(
  Locale locale,
  AchievementDefinition definition, {
  required bool earned,
}) => MaterialApp(
  locale: locale,
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    locale,
  ),
  home: Scaffold(
    body: AchievementDetail(
      definition: definition,
      collection: AchievementCollection(
        generation: 1,
        status: AchievementCollectionStatus.ready,
        earnedAt: {if (earned) definition.id: DateTime.utc(2027)},
        progress: const {},
      ),
    ),
  ),
);
