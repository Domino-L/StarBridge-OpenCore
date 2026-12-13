// Build124 feedback 11-29: the menu settings row "打开网页用" kept saying it
// could not read the setting. One slow relay greeting failed the only read.
// Now the row and the browser read again, and the menu preview (no relay)
// says why it cannot change this here.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/browser/menu_browser_mode_gate.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_external_browser_mode_field.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_reach.dart';

import '../../features/friends/social_layout_test.dart' show app;

final class _ReachPort extends ChangeNotifier
    implements MenuExternalBrowserPreferencesPort, MenuExternalBrowserReach {
  _ReachPort(this.saved);

  /// Null reads as "could not read".
  MenuExternalBrowserPreferences? saved;
  bool readable = false;
  bool _reachable = true, _shown = true;
  int reads = 0;
  final updates = <MenuExternalBrowserMode?>[];

  @override
  bool get reachable => _reachable;
  set reachable(bool value) {
    _reachable = value;
    notifyListeners();
  }

  @override
  bool get shown => _shown;
  @override
  String? problem;
  @override
  bool stopped = false;
  int retries = 0;
  @override
  void retry() => retries++;
  set shown(bool value) {
    _shown = value;
    notifyListeners();
  }

  @override
  Listenable get changes => this;

  @override
  Future<MenuExternalBrowserPreferences> read() async =>
      await readSaved() ?? MenuExternalBrowserPreferences.defaults;

  @override
  Future<MenuExternalBrowserPreferences?> readSaved() async {
    reads++;
    return readable ? saved : null;
  }

  @override
  Future<MenuExternalBrowserPreferences> update({
    MenuExternalBrowserMode? mode,
    bool? fallbackNoticeShown,
    MenuExternalBrowserBounds? bounds,
    bool clearBounds = false,
  }) async {
    updates.add(mode);
    return saved = MenuExternalBrowserPreferences(
      mode: mode ?? saved?.mode ?? MenuExternalBrowserMode.unset,
    );
  }
}

const _unreadable = '客户端暂时没有回应，正在重新读取';
const _previewOnly = '菜单预览里改不了这项，在游戏里打开菜单后再改';
const _external = MenuExternalBrowserPreferences(
  mode: MenuExternalBrowserMode.external,
);

void main() {
  group('settings row', () {
    testWidgets('an unreadable setting is read again and then shown', (
      tester,
    ) async {
      final port = _ReachPort(_external);
      await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
      await tester.pumpAndSettle();
      expect(find.text(_unreadable), findsOneWidget);
      expect(port.reads, 1);

      port.readable = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(port.reads, 2);
      expect(find.text(_unreadable), findsNothing);
      expect(find.text('我的默认浏览器'), findsOneWidget);
      expect(port.updates, isEmpty, reason: 'reading never writes');
    });

    testWidgets('retries back off and stop while the menu is hidden', (
      tester,
    ) async {
      final port = _ReachPort(_external);
      await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(port.reads, 2);
      await tester.pump(const Duration(seconds: 3));
      expect(port.reads, 2, reason: 'the second wait is 4 s');
      await tester.pump(const Duration(seconds: 1));
      expect(port.reads, 3);

      port.shown = false;
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, 3, reason: 'a hidden menu reads nothing');
      port.readable = true;
      port.shown = true;
      await tester.pump();
      expect(port.reads, 4, reason: 'shown again: read at once');
      expect(
        find.text(_unreadable),
        findsOneWidget,
        reason: 'a retry keeps the reason until it succeeds',
      );
      await tester.pump();
      expect(find.text(_unreadable), findsNothing);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, 4, reason: 'nothing more once read');
    });

    testWidgets('the menu preview says why, reads nothing and never retries', (
      tester,
    ) async {
      final port = _ReachPort(_external)..reachable = false;
      await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
      await tester.pumpAndSettle();
      expect(find.text(_previewOnly), findsOneWidget);
      expect(find.text(_unreadable), findsNothing);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, 0);

      port.readable = true;
      port.reachable = true;
      await tester.pump();
      expect(port.reads, 1);
      expect(find.text(_previewOnly), findsNothing);
      expect(find.text('我的默认浏览器'), findsOneWidget);
    });

    testWidgets('a port without reach still retries', (tester) async {
      final port = _PlainPort();
      await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
      await tester.pumpAndSettle();
      expect(find.text(_unreadable), findsOneWidget);
      port.saved = _external;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(find.text(_unreadable), findsNothing);
    });
  });

  group('browser', () {
    Future<List<String>> pumpGate(WidgetTester tester, _ReachPort port) async {
      final calls = <String>[];
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 800,
            height: 600,
            child: MenuBrowserModeGate(
              call: (action, _) async {
                calls.add(action);
                return switch (action) {
                  'externalBrowserDetect' => {
                    'supported': true,
                    'browser': 'edge',
                  },
                  _ => {'phase': 'none'},
                };
              },
              preferences: port,
              pollInterval: const Duration(seconds: 1),
              builtin: (_) => const SizedBox(key: Key('builtin-browser')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return calls;
    }

    testWidgets('a small window choice read later never swaps a page in use', (
      tester,
    ) async {
      final port = _ReachPort(_external);
      final calls = await pumpGate(tester, port);
      expect(find.byKey(const Key('builtin-browser')), findsOneWidget);
      port.readable = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(port.reads, 2);
      expect(calls, isEmpty, reason: 'no detection, no switch this time');
      expect(find.byKey(const Key('builtin-browser')), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, 2, reason: 'remembered; nothing more is read');
      expect(port.updates, isEmpty);

      // The next time the browser opens it follows the saved choice.
      await tester.pumpWidget(const SizedBox());
      final next = await pumpGate(tester, port);
      expect(next, contains('externalBrowserDetect'));
      expect(find.byKey(const Key('builtin-browser')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nothing saved, read later: no question mid-use', (
      tester,
    ) async {
      final port = _ReachPort(const MenuExternalBrowserPreferences());
      await pumpGate(tester, port);
      port.readable = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(port.reads, 2);
      expect(find.byKey(const Key('builtin-browser')), findsOneWidget);
      expect(find.text('在哪里打开网页？'), findsNothing);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, 2);
    });

    testWidgets('the menu preview: built-in, no retries', (tester) async {
      final port = _ReachPort(_external)..reachable = false;
      await pumpGate(tester, port);
      expect(find.byKey(const Key('builtin-browser')), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, 1);
    });
  });

  test('retry stops after dispose', () async {
    var reads = 0;
    final retry = MenuExternalBrowserReadRetry(null, () => reads++);
    retry.failed();
    retry.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(reads, 0);
  });
}

final class _PlainPort implements MenuExternalBrowserPreferencesPort {
  MenuExternalBrowserPreferences? saved;
  @override
  Future<MenuExternalBrowserPreferences> read() async =>
      saved ?? MenuExternalBrowserPreferences.defaults;
  @override
  Future<MenuExternalBrowserPreferences?> readSaved() async => saved;
  @override
  Future<MenuExternalBrowserPreferences> update({
    MenuExternalBrowserMode? mode,
    bool? fallbackNoticeShown,
    MenuExternalBrowserBounds? bounds,
    bool clearBounds = false,
  }) async => throw UnimplementedError();
}
