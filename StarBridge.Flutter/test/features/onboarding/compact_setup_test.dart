import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_copy.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_status.dart';

import 'onboarding_page_test.dart' show pumpSetup;
import 'onboarding_test_support.dart';

class ReadOnlyTelemetry extends Fake implements GameTelemetryPort {
  @override
  final ValueNotifier<GameTelemetryState> state = ValueNotifier(
    const GameTelemetryState(status: GameTelemetryStatus.serviceOff),
  );
}

void main() {
  for (final (locale, title) in const [
    (Locale('zh', 'CN'), '游戏遥测'),
    (Locale('zh', 'TW'), '遊戲遙測'),
    (Locale('en', 'US'), 'Game telemetry'),
  ]) {
    for (final skip in [false, true]) {
      testWidgets('compact $locale skip sign-in and telemetry: $skip', (
        tester,
      ) async {
        final telemetry = ReadOnlyTelemetry();
        addTearDown(telemetry.state.dispose);
        final port = FakeOnboardingPort(
          facts(signedIn: false, onlineReviewed: false),
        );
        final controller = await pumpSetup(
          tester,
          port: port,
          locale: locale,
          twoStepSetup: true,
          telemetry: telemetry,
          setupSignIn: () async {
            port.facts = facts();
            return null;
          },
        );
        Future<void> tap(String key) async {
          await tester.tap(find.byKey(Key('onboarding-$key')));
          await tester.pumpAndSettle();
        }

        void step(int i) {
          expect(
            find.text(
              locale.languageCode == 'en' ? 'Step $i of 3' : '第 $i 步，共 3 步',
            ),
            findsOneWidget,
          );
          expect(port.finishes, 0);
          expect(controller.value.completed, isFalse);
        }

        step(1);
        await tap('next');
        step(2);
        expect(find.byKey(const Key('onboarding-sign-in')), findsOneWidget);
        await tap(skip ? 'next' : 'sign-in');
        step(3);
        if (skip) {
          await tap('back');
          step(2);
          await tap('next');
          step(3);
        }
        final copy = GameTelemetryCopy.of(locale);
        for (final line in [
          title,
          copy.serviceOff,
          copy.recommended,
          ...copy.onboardingBenefits,
          copy.worksWithout,
        ]) {
          expect(find.text(line), findsOneWidget);
        }
        if (locale.countryCode == 'TW') {
          expect(copy.worksWithout, contains('上線'));
        }
        telemetry.state.value = const GameTelemetryState(
          status: GameTelemetryStatus.connected,
        );
        await tester.pumpAndSettle();
        expect(find.text(copy.connected), findsOneWidget);
        final how = find.text(copy.showHow);
        await tester.ensureVisible(how);
        await tester.pumpAndSettle();
        await tester.tap(how);
        await tester.pumpAndSettle();
        for (final line in copy.steps) {
          expect(find.text(line), findsOneWidget);
        }
        for (final type in [Switch, SwitchListTile, StarBridgeSwitch]) {
          expect(find.byType(type), findsNothing);
        }
        await tap(skip ? 'skip-telemetry' : 'next');
        expect(port.finishes, 1);
        expect(controller.value.completed, isTrue);
      });
    }
  }
}
