// The hall inside the real application shell on Windows: whatever width the
// shell leaves it, a row of cards neither overflows nor stops short.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_view.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../friends/social_layout_test.dart' show loadFonts;

final _cards = find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      (key.value.startsWith('achievement-hall-item-') ||
          key.value.startsWith('achievement-hall-locked-item-'));
});

/// How far the widest card row ends from the page's right padding.
double _spare(WidgetTester tester) {
  final page = find.byType(AchievementsPage);
  final padding = tester.element(page).tokens.density.pagePadding;
  final right = _cards
      .evaluate()
      .map((e) => tester.getRect(find.byWidget(e.widget)).right)
      .reduce((a, b) => a > b ? a : b);
  return tester.getRect(page).right - padding - right;
}

void main() {
  setUpAll(loadFonts);

  testWidgets(
    'the hall fills the shell at every window width',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final navigation = ValueNotifier<OpenDestinationIntent?>(null);
      addTearDown(navigation.dispose);
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        preferences: InMemoryAppPreferences(),
        accountPort: InMemoryAccountAdapter.forReview(
          AccountReviewState.signedIn,
        ),
      );
      await tester.pumpWidget(
        StarBridgeApp(composition: composition, navigationRequests: navigation),
      );
      await tester.pumpAndSettle();
      navigation.value = const OpenDestinationIntent('/achievements');
      await tester.pumpAndSettle();
      final page = tester.widget<AchievementsPage>(
        find.byType(AchievementsPage),
      );
      // Review composition has no records; hand the real page some. The app
      // may read again (and find nothing), so this is repeated after resizes.
      Future<void> records() async {
        page.session!.collection.value = AchievementCollection(
          generation: page.account.value.generation,
          status: AchievementCollectionStatus.ready,
          earnedAt: {
            for (final d in achievementCatalog.take(21))
              d.id: DateTime.utc(2026, 10, 8),
          },
        );
        await tester.pumpAndSettle();
      }

      await records();
      expect(find.byType(AchievementHallView), findsOneWidget);
      expect(_cards, findsWidgets);

      final pageWidths = <double>{};
      Future<void> sweep(String state) async {
        for (var width = 900.0; width <= 2560; width += 7) {
          tester.view.physicalSize = Size(width, 900);
          await tester.pumpAndSettle();
          if (_cards.evaluate().isEmpty) await records();
          final reason = '$state, window $width';
          expect(tester.takeException(), isNull, reason: reason);
          expect(_spare(tester), closeTo(0, 1), reason: reason);
          pageWidths.add(
            width - tester.getSize(find.byType(AchievementsPage)).width,
          );
        }
      }

      await sweep('sidebar as it starts');
      tester.view.physicalSize = const Size(1600, 900);
      await tester.pumpAndSettle();
      final before = tester.getSize(find.byType(AchievementsPage)).width;
      await tester.tap(find.byKey(const Key('navigation-collapse')));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(AchievementsPage)).width,
        isNot(before),
      );
      await sweep('sidebar toggled');
      expect(pageWidths.length, greaterThan(1));
    },
  );
}
