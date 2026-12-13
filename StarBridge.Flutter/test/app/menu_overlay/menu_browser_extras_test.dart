import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_browser_data_card.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_browser_favorites_bar.dart';
import 'package:starbridge_flutter/platform/window/menu_browser_favorites.dart';
import 'package:starbridge_flutter/platform/window/menu_window_preferences.dart';

import '../../_support/menu_window_preferences_073.dart';
import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts;

Map<String, Object?> _document({Map<String, Object?>? tools}) => {
  'revision': 3,
  'layout': {'version': 1, 'panels': const [], 'open': const []},
  'settings': {
    'showClock': true,
    'showContext': true,
    'dimming': .5,
    'restoreDesktop': true,
  },
  'tools': ?tools,
};

void main() {
  setUpAll(loadFonts);

  test('favourites: defaults, limits, http(s) only, no duplicates', () {
    const defaults = MenuBrowserFavorites();
    expect(defaults.items.map((i) => i.title), [
      'RSI 官网',
      'RSI Spectrum',
      'SCM',
    ]);
    expect(MenuBrowserFavorites.parse(const []), isNotNull);
    expect(MenuBrowserFavorites.parse(const [])!.items, isEmpty);
    expect(
      MenuBrowserFavorites.parse([
        {'title': 'x', 'url': 'file:///C:/private'},
      ]),
      isNull,
    );
    expect(
      MenuBrowserFavorites.parse([
        {'title': 'x', 'url': 'https://a.example/'},
        {'title': 'y', 'url': 'https://a.example/'},
      ]),
      isNull,
    );
    expect(
      MenuBrowserFavorites.parse([
        for (var i = 0; i < 13; i++) {'title': '$i', 'url': 'https://e$i.x/'},
      ]),
      isNull,
    );
    var many = const MenuBrowserFavorites([]);
    for (var i = 0; i < 14; i++) {
      many = many.add('page $i', 'https://e$i.example/');
    }
    expect(many.items, hasLength(12));
    expect(many.full, isTrue);
    final long = const MenuBrowserFavorites([]).add('长' * 60, 'https://l.x/');
    expect(long.items.single.title.length, 40);
    expect(
      defaults.moveEarlier('https://scm.flowcld.com/').items[1].title,
      'SCM',
    );
    expect(defaults.remove('https://scm.flowcld.com/').items, hasLength(2));
  });

  test('favourites travel in tools; 0.7.3 still reads the file', () {
    final current = MenuWindowPreferences.parse(_document())!;
    final edited = MenuWindowPreferences(current.revision, current.layout, {
      ...current.settings,
      ...const MenuBrowserFavorites([
        MenuBrowserFavorite('Wiki', 'https://wiki.example/'),
      ]).toSettingsPatch(),
    });
    final wire = jsonDecode(edited.encode()) as Map<String, Object?>;
    expect(wire['settings'] as Map, isNot(contains('browserFavorites')));
    expect((wire['tools'] as Map)['browserFavorites'], [
      {'title': 'Wiki', 'url': 'https://wiki.example/'},
    ]);
    expect(MenuWindowPreferences073.parse(wire), isNotNull);
    // The in-memory settings (what the editor emits) read back, and a bad
    // list there is still refused.
    expect(MenuWindowPreferences.parse(edited.toMap()), isNotNull);
    expect(
      MenuWindowPreferences.parse({
        ..._document(),
        'settings': {
          ...(_document()['settings'] as Map<String, Object?>),
          'browserFavorites': [
            {'title': 'x', 'url': 'file:///C:/private'},
          ],
        },
      }),
      isNull,
    );
    final reopened = MenuWindowPreferences.parse(wire)!;
    expect(
      MenuBrowserFavorites.fromSettings(reopened.settings).items.single.url,
      'https://wiki.example/',
    );
    expect(
      MenuWindowPreferences.parse(
        _document(
          tools: {
            'version': 1,
            'browserFavorites': [
              {'title': 'x', 'url': 'javascript:alert(1)'},
            ],
          },
        ),
      ),
      isNull,
    );
  });

  testWidgets('clearing asks first, then reports success or failure', (
    tester,
  ) async {
    size(tester, const Size(900, 900));
    final calls = <String>[];
    var fail = false;
    await tester.pumpWidget(
      app(
        Material(
          child: SingleChildScrollView(
            child: MenuBrowserDataCard(
              favorites: const MenuBrowserFavorites(),
              onFavorites: (_) {},
              call: (action, _) async {
                calls.add(action);
                if (fail) throw StateError('menu.browser_clear_failed');
                return null;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('不保存。内置浏览器不会记住任何密码，也不自动填表。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.textContaining('你平时用的浏览器不受影响'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear-cancel')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear-confirm')));
    await tester.pumpAndSettle();
    expect(calls, ['browserClearData']);
    expect(find.text('已清除，下次打开网页需要重新登录。'), findsOneWidget);
    fail = true;
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('没能清除，请关闭菜单后再试。'), findsOneWidget);
  });

  testWidgets('the favourites bar opens a link and greys “加入常用” with reason', (
    tester,
  ) async {
    size(tester, const Size(900, 300));
    final notifier = ValueNotifier(0);
    var favorites = const MenuBrowserFavorites();
    final opened = <String>[];
    Widget bar(String url) => app(
      Material(
        child: MenuBrowserFavoritesBar(
          source: notifier,
          read: () => favorites,
          write: (value) {
            favorites = value;
            notifier.value++;
          },
          currentUrl: url,
          currentTitle: 'Galactapedia',
          enabled: true,
          onOpen: opened.add,
        ),
      ),
    );
    await tester.pumpWidget(bar('https://robertsspaceindustries.com/'));
    await tester.pumpAndSettle();
    expect(find.text('已在常用链接里'), findsOneWidget);
    await tester.tap(
      find.byKey(
        const ValueKey(
          'browser-favorite-https://robertsspaceindustries.com/spectrum/',
        ),
      ),
    );
    expect(opened, ['https://robertsspaceindustries.com/spectrum/']);
    await tester.pumpWidget(bar('https://galactapedia.example/'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('browser-favorite-add')));
    await tester.pumpAndSettle();
    expect(favorites.items.last.title, 'Galactapedia');
    expect(find.text('Galactapedia'), findsOneWidget);
    // A blank tab: “加入常用” stays, greyed with its reason.
    await tester.pumpWidget(bar('about:blank'));
    await tester.pumpAndSettle();
    expect(find.text('只有网页能加入常用'), findsOneWidget);
    final before = favorites.items.length;
    await tester.tap(find.byKey(const ValueKey('browser-favorite-add')));
    await tester.pumpAndSettle();
    expect(favorites.items, hasLength(before));
  });

  testWidgets('without the browser the clear button is greyed with a reason', (
    tester,
  ) async {
    size(tester, const Size(900, 900));
    await tester.pumpWidget(
      app(
        Material(
          child: SingleChildScrollView(
            child: MenuBrowserDataCard(
              favorites: const MenuBrowserFavorites(),
              onFavorites: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu-browser-clear')), findsOneWidget);
    expect(find.text('这里没有内置浏览器，只能在游戏菜单里清除。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('menu-browser-clear')));
    await tester.pumpAndSettle();
    expect(find.textContaining('你平时用的浏览器不受影响'), findsNothing);
  });

  test('D402: SCM favourites follow the region; other links never change', () {
    const domestic = 'https://flowcld.xyz/';
    const overseas = 'https://scm.flowcld.com/';
    expect(menuScmRegionalUrl('https://scm.flowcld.com/', domestic), domestic);
    expect(
      menuScmRegionalUrl('https://scm.flowcld.com/ships?id=7#top', domestic),
      'https://flowcld.xyz/ships?id=7#top',
    );
    expect(
      menuScmRegionalUrl('https://flowcld.xyz/a', overseas),
      'https://scm.flowcld.com/a',
    );
    expect(
      menuScmRegionalUrl('https://robertsspaceindustries.com/', domestic),
      'https://robertsspaceindustries.com/',
    );
    expect(
      menuScmRegionalUrl('https://scm.flowcld.com:8443/x', domestic),
      'https://flowcld.xyz/x',
    );
    expect(
      menuScmRegionalUrl('https://scm.flowcld.com.evil.example/', domestic),
      'https://scm.flowcld.com.evil.example/',
    );
    expect(menuScmRegionalUrl('https://scm.flowcld.com/', null), overseas);
    expect(
      menuScmRegionalUrl('https://scm.flowcld.com/', 'https://evil.example/'),
      overseas,
    );
  });

  test('D402: the website root is read-only and reaches the menu surface', () {
    final read = MenuWindowPreferences.parse({
      ..._document(),
      'scmWebsiteRoot': 'https://flowcld.xyz/',
    })!;
    expect(read.scmWebsiteRoot, 'https://flowcld.xyz/');
    // never saved back: the host rejects unknown update properties
    expect(read.toMap(), isNot(contains('scmWebsiteRoot')));
    final patched = read.withSettingsPatch({'dimming': .6});
    expect(patched.scmWebsiteRoot, 'https://flowcld.xyz/');
    final surface = MenuWindowPreferences.parse(
      jsonDecode(patched.encodePresentation()),
    )!;
    expect(surface.scmWebsiteRoot, 'https://flowcld.xyz/');
    expect(
      MenuWindowPreferences.parse({
        ..._document(),
        'scmWebsiteRoot': 'https://evil.example/',
      })!.scmWebsiteRoot,
      isNull,
    );
  });
}
