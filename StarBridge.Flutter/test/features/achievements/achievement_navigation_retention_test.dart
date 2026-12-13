import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievements_feature.dart';

import 'achievement_page_test_support.dart' show settleAchievementHall;

void main() {
  testWidgets(
    'returning to the same achievement feature retains data without a fresh read',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 420);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final account = createAccountModule(
        InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
      );
      addTearDown(account.dispose);
      await account.initialize();
      final port = _CollectionPort();
      final feature = createAchievementsFeature(account, port: port);
      addTearDown(() => feature.onDispose?.call());
      var visible = true;
      late StateSetter navigate;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('en'),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                navigate = setState;
                return visible
                    ? feature.buildDestination(context)
                    : const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await settleAchievementHall(tester);
      final summary = tester
          .widget<Text>(find.byKey(const Key('achievement-summary')))
          .textSpan!
          .toPlainText();
      final reads = port.reads;
      navigate(() => visible = false);
      await tester.pumpAndSettle();
      port.hold = Completer<AchievementCollection>();
      navigate(() => visible = true);
      await tester.pump();
      expect(
        port.reads,
        reads,
        reason: 'A fresh same-session return must not reread or replace the first frame.',
      );
      await settleAchievementHall(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('achievement-summary')))
            .textSpan!
            .toPlainText(),
        summary,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

final class _CollectionPort implements AchievementCollectionPort {
  int reads = 0;
  Completer<AchievementCollection>? hold;
  @override
  Future<AchievementCollection> read({required int generation}) {
    reads++;
    return hold?.future ??
        Future.value(
          AchievementCollection(
            generation: generation,
            status: AchievementCollectionStatus.ready,
            earnedAt: {'first-entry': DateTime.utc(2026, 9, 4)},
          ),
        );
  }
}
