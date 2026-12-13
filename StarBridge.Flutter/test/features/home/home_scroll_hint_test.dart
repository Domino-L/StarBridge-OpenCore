import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/home/home_scroll_cues.dart';

// The scroll hint keeps pulsing, but without a ticker: it must not draw at the
// display's full rate on an idle home page, and does nothing while still.
void main() {
  Widget app({required bool still}) => MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: Scaffold(
      body: Center(
        child: HomeScrollHint(still: still, onPressed: () {}),
      ),
    ),
  );

  final pulsing = find.byKey(const ValueKey(('home-hint-pulse', 0.0)));

  // Steps through [span] and counts how many pulses started.
  Future<int> pulses(WidgetTester tester, Duration span) async {
    var count = 0;
    var showing = false;
    const step = Duration(milliseconds: 50);
    for (var at = Duration.zero; at < span; at += step) {
      await tester.pump(step);
      final now = pulsing.evaluate().isNotEmpty;
      if (now && !showing) count++;
      showing = now;
    }
    return count;
  }

  testWidgets('pulses go on without a frame ticker', (tester) async {
    await tester.pumpWidget(app(still: false));
    await tester.pump();
    expect(await pulses(tester, const Duration(seconds: 30)), 9);
    // Mid-pulse: only the 30 per second timer asks for frames.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app(still: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2000));
    await tester.pump(const Duration(milliseconds: 200));
    expect(pulsing, findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('still: no pulse; coming back pulses again', (tester) async {
    await tester.pumpWidget(app(still: true));
    await tester.pump();
    expect(await pulses(tester, const Duration(seconds: 15)), 0);
    await tester.pumpWidget(app(still: false));
    expect(await pulses(tester, const Duration(seconds: 10)), 3);
    await tester.pumpWidget(app(still: true));
    expect(await pulses(tester, const Duration(seconds: 15)), 0);
  });
}
