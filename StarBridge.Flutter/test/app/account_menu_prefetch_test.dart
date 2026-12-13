import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_menu.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_prefetch.dart';

import 'tray_quick_panel_test.dart' show app;

void main() {
  Future<void> showMenu(
    WidgetTester tester,
    Future<void> Function() prefetch,
  ) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Localizations.override(
            context: context,
            delegates: const [AppStringsDelegate()],
            child: Align(
              alignment: Alignment.topRight,
              child: AccountMenu(
                destinations: [
                  FeatureDescriptor(
                    id: 'warm-hangar',
                    route: '/warm-hangar',
                    labelKey: 'navigation.hangar',
                    descriptionKey: 'navigation.hangar.description',
                    icon: StarBridgeIconSemantic.hangar,
                    navigationRegion: NavigationRegion.accountMenu,
                    order: 0,
                    prefetch: prefetch,
                    buildDestination: (_) => const SizedBox(),
                  ),
                ],
                projection: InMemoryShellChrome.connectedProjection,
                expanded: true,
                onSelect: (_) {},
                onLogin: () {},
                onLogout: () {},
                onIssueAction: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  for (final leaveEarly in [false, true]) {
    testWidgets('account row hover prefetch, leaveEarly=$leaveEarly', (
      tester,
    ) async {
      var calls = 0;
      await showMenu(tester, () async {
        calls++;
      });
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(0, 599));
      addTearDown(mouse.removePointer);
      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationPrefetch), findsOneWidget);
      final row = tester.getRect(
        find.byKey(const Key('account-menu-warm-hangar')),
      );
      // The padding at the far edge belongs to the row, outside its label.
      await mouse.moveTo(Offset(row.left + 2, row.center.dy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 349));
      expect(calls, 0);
      if (leaveEarly) {
        // Moving onto another row also releases the menu's hover-owned focus.
        await mouse.moveTo(
          tester.getCenter(find.byKey(const Key('account-menu-login'))),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(calls, 0);
      } else {
        await tester.pump(const Duration(milliseconds: 1));
        expect(calls, 1);
        await tester.pump(const Duration(milliseconds: 400));
        expect(calls, 1);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('account row keyboard focus prefetch after 350ms', (
    tester,
  ) async {
    var calls = 0;
    await showMenu(tester, () async {
      calls++;
    });
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('account-menu-warm-hangar')), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'cascade-account-menu-warm-hangar',
    );
    await tester.pump(const Duration(milliseconds: 349));
    expect(calls, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
