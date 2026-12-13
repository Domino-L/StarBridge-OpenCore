import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_browser_citizen.dart';

import 'menu_browser_tabs_test.dart'
    show BrowserFake, flush, mount, page, workspace;
import '../../features/friends/social_layout_test.dart' show loadFonts;

/// D163 甲: a visitor's RSI page opens in the menu browser.
void main() {
  setUpAll(loadFonts);
  const url = 'https://robertsspaceindustries.com/citizens/Aster_Lin-7';

  test('only a public handle becomes the fixed citizen address', () {
    expect(rsiCitizenPage('Aster_Lin-7').toString(), url);
    expect(rsiCitizenPage('a' * 60), isNotNull);
    for (final bad in [
      '',
      'a' * 61,
      'a/b',
      '../x',
      'a b',
      'a?b=1',
      'a#b',
      'a%2Fb',
      'https://example.com',
      '星海',
    ]) {
      expect(rsiCitizenPage(bad), isNull, reason: bad);
    }
  });

  test('no entry without local tools or in safe mode', () {
    expect(
      menuOpenRsiCitizen(pages: null, safeMode: false, showBrowser: () => true),
      isNull,
    );
    final pages = MenuBrowserCitizenPages();
    addTearDown(pages.dispose);
    expect(
      menuOpenRsiCitizen(pages: pages, safeMode: true, showBrowser: () => true),
      isNull,
    );
  });

  test('an invalid handle or a panel that cannot open asks nothing', () async {
    final pages = MenuBrowserCitizenPages();
    addTearDown(pages.dispose);
    var shown = 0;
    final entry = menuOpenRsiCitizen(
      pages: pages,
      safeMode: false,
      showBrowser: () {
        shown++;
        return false;
      },
    )!;
    expect(await entry('../admin'), isFalse);
    expect(shown, 0);
    expect(await entry('Aster_Lin-7'), isFalse);
    expect(shown, 1);
    // Nothing is left pending for a panel that starts later; a URL is never
    // accepted where a handle is expected (R2 P3).
    final native = BrowserFake();
    pages.attach(
      native.call,
      failed: (_) => fail('nothing pending'),
      done: () {},
    );
    expect(await pages.request('https://example.com/x'), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(native.calls, isEmpty);
  });

  group('the panel opens the page itself', () {
    Future<(BrowserFake, MenuBrowserCitizenPages)> started(
      WidgetTester tester, {
      BrowserFake? native,
    }) async {
      final fake = native ?? BrowserFake();
      final pages = MenuBrowserCitizenPages();
      addTearDown(pages.dispose);
      await mount(tester, fake, workspace(), citizenPages: pages);
      return (fake, pages);
    }

    Future<bool> ask(WidgetTester tester, MenuBrowserCitizenPages pages) async {
      final entry = menuOpenRsiCitizen(
        pages: pages,
        safeMode: false,
        showBrowser: () => true,
      )!;
      final done = entry('Aster_Lin-7');
      await flush(tester);
      return done;
    }

    testWidgets(
      'R1 P1: a cold browser finishes starting, then opens the page',
      (tester) async {
        final native = _ColdBrowser();
        final pages = MenuBrowserCitizenPages();
        addTearDown(pages.dispose);
        final entry = menuOpenRsiCitizen(
          pages: pages,
          safeMode: false,
          showBrowser: () => true,
        )!;
        // Asked before the panel is mounted, as from a profile window.
        final done = entry('Aster_Lin-7');
        await mount(tester, native, workspace(), citizenPages: pages);
        expect(await done, isTrue);
        final actions = [for (final (action, _) in native.calls) action];
        expect(
          actions.indexOf('browserOpen'),
          lessThan(actions.indexOf('browserNewTab')),
        );
        expect(native.calls.where((c) => c.$1 == 'browserNewTab').single.$2, {
          'url': url,
        });
        expect(native.active, isNot('t1'));
      },
    );

    testWidgets('a tab already on the page is selected, not opened twice', (
      tester,
    ) async {
      final native = BrowserFake()..tabs.add(page('t3', url: url));
      final (_, pages) = await started(tester, native: native);
      native.calls.clear();
      expect(await ask(tester, pages), isTrue);
      expect(native.calls.where((c) => c.$1 == 'browserSelectTab').single.$2, {
        'tabId': 't3',
      });
      expect(native.calls.where((c) => c.$1 == 'browserNewTab'), isEmpty);
    });

    testWidgets('otherwise a new tab, leaving the other tabs alone', (
      tester,
    ) async {
      final (native, pages) = await started(tester);
      native.calls.clear();
      expect(await ask(tester, pages), isTrue);
      expect(native.calls.where((c) => c.$1 == 'browserNewTab').single.$2, {
        'url': url,
      });
      expect(native.tabs.where((t) => t['url'] != url), hasLength(2));
    });

    testWidgets('full tabs replace the current tab page (D163)', (
      tester,
    ) async {
      final native = BrowserFake()..limit = 2;
      final (_, pages) = await started(tester, native: native);
      native.limit = 2;
      native.calls.clear();
      expect(await ask(tester, pages), isTrue);
      expect(native.calls.where((c) => c.$1 == 'browserNavigate').last.$2, {
        'tabId': 't1',
        'url': url,
      });
      expect(native.tabs, hasLength(2));
    });

    testWidgets('R1 P2: a native refusal shows in the panel', (tester) async {
      final (native, pages) = await started(tester);
      native.failure = PlatformException(code: 'menu.browser_tab_stale');
      expect(await ask(tester, pages), isFalse);
      await flush(tester);
      expect(find.text('标签页已变化，请在当前页面重新操作。'), findsOneWidget);
    });

    testWidgets('R2 P1: a click while startup finishes is still opened', (
      tester,
    ) async {
      final native = _ColdBrowser();
      final pages = MenuBrowserCitizenPages();
      addTearDown(pages.dispose);
      // The user opened the browser by hand; its last startup state read is
      // held, and the visitor menu is clicked during it.
      final states = <Completer<Object?>>[];
      native.holdStates = states;
      await mount(tester, native, workspace(), citizenPages: pages);
      final entry = menuOpenRsiCitizen(
        pages: pages,
        safeMode: false,
        showBrowser: () => true,
      )!;
      final done = _result(entry('Aster_Lin-7'));
      for (var i = 0; i < 20 && states.isNotEmpty; i++) {
        states.removeAt(0).complete(native.snapshot());
        await flush(tester);
      }
      native.holdStates = null;
      await flush(tester);
      await tester.pump(const Duration(seconds: 2));
      await flush(tester);
      expect(done.value, isTrue);
      expect(
        native.calls.where((c) => c.$1 == 'browserNewTab').map((c) => c.$2),
        [
          {'url': url},
        ],
      );
    });

    testWidgets('R2 P2: a request given up on is never opened later', (
      tester,
    ) async {
      final pages = MenuBrowserCitizenPages();
      addTearDown(pages.dispose);
      final entry = menuOpenRsiCitizen(
        pages: pages,
        safeMode: false,
        showBrowser: () => true, // shown, but the panel never mounts
      )!;
      final done = _result(entry('Aster_Lin-7'));
      await tester.pump(const Duration(seconds: 46));
      expect(done.value, isFalse);
      // Opening the browser by hand later must not open the old request.
      final native = BrowserFake();
      await mount(tester, native, workspace(), citizenPages: pages);
      await tester.pump(const Duration(seconds: 2));
      await flush(tester);
      expect(native.calls.where((c) => c.$1 == 'browserNewTab'), isEmpty);
    });

    testWidgets('R2 P2: a request left from before safe mode is not opened', (
      tester,
    ) async {
      final pages = MenuBrowserCitizenPages();
      addTearDown(pages.dispose);
      final done = _result(
        menuOpenRsiCitizen(
          pages: pages,
          safeMode: false,
          showBrowser: () => true,
        )!('Aster_Lin-7'),
      );
      final native = BrowserFake();
      await mount(
        tester,
        native,
        workspace(),
        citizenPages: pages,
        safeMode: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await flush(tester);
      expect(native.calls.where((c) => c.$1 == 'browserNewTab'), isEmpty);
      expect(done.value, isFalse);
    });

    testWidgets('R2 P2: two quick clicks open one tab', (tester) async {
      final (native, pages) = await started(tester);
      native.calls.clear();
      final entry = menuOpenRsiCitizen(
        pages: pages,
        safeMode: false,
        showBrowser: () => true,
      )!;
      final first = _result(entry('Aster_Lin-7')),
          second = _result(entry('Aster_Lin-7'));
      await flush(tester);
      await tester.pump(const Duration(seconds: 2));
      await flush(tester);
      expect(first.value, isTrue);
      expect(second.value, isTrue);
      expect(native.calls.where((c) => c.$1 == 'browserNewTab'), hasLength(1));
      expect(native.tabs.where((t) => t['url'] == url), hasLength(1));
    });
  });
}

/// A browser with no native tab yet: state is refused with the real channel
/// error until the panel's own startup opens the first tab.
final class _ColdBrowser extends BrowserFake {
  _ColdBrowser() {
    tabs.clear();
  }

  /// When set, every state read after the first one following browserOpen
  /// (that is, from the panel's final startup status read on) is held here.
  List<Completer<Object?>>? holdStates;
  int _statesAfterOpen = 0;

  @override
  Future<Object?> call(String action, Map<String, Object?> args) async {
    if (action == 'browserState' && tabs.isNotEmpty) {
      if (++_statesAfterOpen >= 2 && holdStates != null) {
        calls.add((action, {...args}));
        final held = Completer<Object?>();
        holdStates!.add(held);
        return held.future;
      }
    }
    if (action == 'browserState' && tabs.isEmpty) {
      calls.add((action, {...args}));
      throw PlatformException(code: 'menu.browser_unavailable');
    }
    if (action == 'browserOpen' && tabs.isEmpty) {
      tabs.add(page('t1', url: args['url'] as String? ?? 'about:blank'));
      active = 't1';
    }
    return super.call(action, args);
  }
}

/// A result read after pumping: awaiting a future that needs frames would
/// never finish inside a widget test.
final class _Result {
  bool? value;
}

_Result _result(Future<bool> future) {
  final result = _Result();
  future.then((v) => result.value = v);
  return result;
}
