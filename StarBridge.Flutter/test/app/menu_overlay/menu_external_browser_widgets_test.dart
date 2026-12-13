import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/browser/menu_browser_choice_prompt.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/browser/menu_external_browser_bar.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_preferences.dart';

import '../../features/friends/social_layout_test.dart' show app;

void main() {
  group('first-use choice prompt', () {
    testWidgets('recommends the default browser window and remembers', (
      tester,
    ) async {
      MenuBrowserChoice? chosen;
      await tester.pumpWidget(
        app(MenuBrowserChoicePrompt(onChosen: (value) => chosen = value)),
      );
      await tester.pumpAndSettle();
      expect(find.text('在哪里打开网页？'), findsOneWidget);
      expect(find.text('推荐'), findsOneWidget);
      // Only the two A options; pulling up an existing window is not offered.
      expect(find.byType(Radio<MenuExternalBrowserMode>), findsNWidgets(2));
      await tester.tap(find.byKey(const Key('menu-browser-choice-confirm')));
      await tester.pump();
      expect(chosen?.mode, MenuExternalBrowserMode.external);
      expect(chosen?.remember, isTrue);
    });

    testWidgets('reports the built-in choice without remembering', (
      tester,
    ) async {
      MenuBrowserChoice? chosen;
      await tester.pumpWidget(
        app(MenuBrowserChoicePrompt(onChosen: (value) => chosen = value)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-browser-choice-builtin')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('menu-browser-choice-remember')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('menu-browser-choice-confirm')));
      await tester.pump();
      expect(chosen?.mode, MenuExternalBrowserMode.builtin);
      expect(chosen?.remember, isFalse);
    });
  });

  group('default-browser window bar', () {
    Future<(List<Uri>, List<int>)> pump(
      WidgetTester tester, {
      MenuExternalBrowserStatus status = MenuExternalBrowserStatus.idle,
      String? browser,
    }) async {
      final opened = <Uri>[], builtin = <int>[];
      await tester.pumpWidget(
        app(
          MenuExternalBrowserBar(
            status: status,
            browser: browser,
            onOpen: opened.add,
            onUseBuiltin: () => builtin.add(1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (opened, builtin);
    }

    testWidgets('addresses open, other input becomes a search', (tester) async {
      final (opened, builtin) = await pump(tester);
      final field = find.byKey(const ValueKey('external-browser-address'));
      await tester.enterText(field, 'robertsspaceindustries.com/spectrum');
      await tester.tap(find.byKey(const ValueKey('external-browser-open')));
      await tester.pump();
      expect(
        opened.single.toString(),
        'https://robertsspaceindustries.com/spectrum',
      );

      await tester.enterText(field, 'star citizen 4.0');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(opened.last.host, 'www.bing.com');
      expect(opened.last.queryParameters['q'], 'star citizen 4.0');

      await tester.enterText(field, 'javascript:alert(1)');
      await tester.tap(find.byKey(const ValueKey('external-browser-open')));
      await tester.pump();
      expect(opened, hasLength(2));
      expect(find.text('请输入 HTTP/HTTPS 地址或搜索词。'), findsOneWidget);

      await tester.enterText(field, 'file:///C:/Windows');
      await tester.tap(find.byKey(const ValueKey('external-browser-open')));
      await tester.pump();
      expect(opened, hasLength(2));

      await tester.tap(
        find.byKey(const ValueKey('external-browser-use-builtin')),
      );
      await tester.pump();
      expect(builtin, [1]);
    });

    testWidgets('status line follows the runner', (tester) async {
      await pump(
        tester,
        status: MenuExternalBrowserStatus.open,
        browser: 'edge',
      );
      expect(find.text('已在 Edge 小窗打开'), findsOneWidget);
      await pump(tester, status: MenuExternalBrowserStatus.open);
      expect(find.text('已在小窗打开'), findsOneWidget);
      await pump(tester, status: MenuExternalBrowserStatus.unsupported);
      expect(find.text('默认浏览器不支持小窗，已用内置浏览器'), findsOneWidget);
      await pump(tester, status: MenuExternalBrowserStatus.notFound);
      expect(find.text('小窗没有出现，请重试或切回内置浏览器'), findsOneWidget);
    });
  });
}
