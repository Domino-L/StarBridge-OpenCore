import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard_page.dart';
import 'package:starbridge_flutter/shared/embedded_avatar.dart';

import 'restricted_samples.dart';

const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGM8YWPDgA0wYRUdtBIA/xQBUEfB7b0AAAAASUVORK5CYII=';

class _Port implements SwiftLeaderboardPort {
  @override
  Future<Map<String, Object?>> call(
    String action, {
    bool? optIn,
    bool claimPrompt = false,
  }) async {
    const at = '2026-11-03T12:00:00Z';
    if (action == 'earned') return {'earnedAt': <String, Object?>{}};
    if (action == 'consent.read') {
      return {
        'supported': true,
        'consent': {
          'schemaVersion': 1,
          'state': 'opted-in',
          'optedIn': true,
          'decidedAt': at,
        },
      };
    }
    return {
      'supported': true,
      'board': {
        'schemaVersion': 1,
        'computedAt': at,
        'entries': [
          {
            'rank': 1,
            'handle': 'Avatar-Pilot',
            'bestMs': 500000,
            'achievedOn': '2026-11-03',
            'avatar': _png,
          },
        ],
        'me': {'rank': 1, 'bestMs': 500000, 'optedIn': true},
      },
    };
  }
}

void main() {
  leaderboardTestWidgets('a board row with an inline avatar lays out without errors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1160, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = SwiftLeaderboardController(_Port());
    const locale = Locale('zh', 'CN');
    await tester.pumpWidget(
      MaterialApp(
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
        home: Scaffold(body: SwiftLeaderboardPage(controller: c)),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Avatar-Pilot'), findsOneWidget);
    expect(find.byType(EmbeddedAvatar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
}
