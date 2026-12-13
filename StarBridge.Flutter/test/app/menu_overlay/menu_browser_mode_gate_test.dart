import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_relay_external_browser_preferences.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/browser/menu_browser_mode_gate.dart';
import 'package:starbridge_flutter/platform/window/menu_hotkey_port.dart';
import 'package:starbridge_flutter/platform/window/menu_window_reports.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_external_browser_mode_field.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_preferences.dart';

import '../../features/friends/social_layout_test.dart' show app;

final class _Port implements MenuExternalBrowserPreferencesPort {
  _Port(this.saved);
  MenuExternalBrowserPreferences? saved;
  final updates = <Map<String, Object?>>[];
  bool failWrites = false;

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
  }) async {
    updates.add({
      'mode': ?mode,
      'fallbackNoticeShown': ?fallbackNoticeShown,
      'bounds': ?bounds,
    });
    if (failWrites) throw const FormatException('synthetic');
    final current = saved ?? MenuExternalBrowserPreferences.defaults;
    return saved = MenuExternalBrowserPreferences(
      mode: mode ?? current.mode,
      fallbackNoticeShown: fallbackNoticeShown ?? current.fallbackNoticeShown,
      bounds: bounds ?? current.bounds,
    );
  }
}

final class _ShownPort extends _Port implements MenuShownSignal {
  _ShownPort(super.saved);
  final shownNotifier = ValueNotifier<bool>(true);
  @override
  bool get shown => shownNotifier.value;
  @override
  Listenable get shownChanges => shownNotifier;
}

final class _Reporter implements MenuHotkeyPort, MenuCompanionReporter {
  final log = <String>[];
  @override
  void initialize(
    int Function() nextClient,
    Future<void> Function(MenuHotkeyIntent) onIntent,
    void Function() onRevoked,
  ) {}
  @override
  Future<void> window(int request, String phase, int handle) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    log.add('window:$request:$phase');
  }

  @override
  Future<void> companion(int request, int handle) async =>
      log.add('companion:$request:$handle');
  @override
  void dispose() {}
}

final class _Native {
  bool supported = true;
  String phase = 'none';
  Map<String, Object?>? bounds;
  String? openError;
  final calls = <(String, Map<String, Object?>)>[];

  Future<Object?> call(String action, Map<String, Object?> arguments) async {
    calls.add((action, arguments));
    switch (action) {
      case 'externalBrowserDetect':
        return {'supported': supported, 'browser': supported ? 'edge' : ''};
      case 'externalBrowserOpen':
        if (openError case final code?) throw PlatformException(code: code);
        phase = 'launching';
        return {'phase': phase};
      case 'externalBrowserState':
        return {
          'phase': phase,
          'browser': 'edge',
          'window': 1,
          'bounds': bounds,
        };
      case 'externalBrowserClose':
        phase = 'none';
        return {'phase': phase};
    }
    throw PlatformException(code: 'unexpected');
  }

  Iterable<String> get actions => calls.map((call) => call.$1);
}

const _builtinKey = Key('builtin-browser');

void main() {
  Future<void> pumpGate(
    WidgetTester tester,
    _Native native,
    MenuExternalBrowserPreferencesPort? port,
  ) async {
    await tester.pumpWidget(
      app(
        SizedBox(
          width: 800,
          height: 600,
          child: MenuBrowserModeGate(
            call: native.call,
            preferences: port,
            pollInterval: const Duration(milliseconds: 100),
            builtin: (_) => const SizedBox(key: _builtinKey),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('nothing saved asks once and remembers the default window', (
    tester,
  ) async {
    final native = _Native(),
        port = _Port(MenuExternalBrowserPreferences.defaults);
    await pumpGate(tester, native, port);
    expect(find.text('在哪里打开网页？'), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu-browser-choice-confirm')));
    await tester.pumpAndSettle();
    expect(port.updates, [
      {'mode': MenuExternalBrowserMode.external},
    ]);
    expect(
      find.byKey(const ValueKey('external-browser-address')),
      findsOneWidget,
    );
    expect(native.actions, contains('externalBrowserDetect'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'an unreadable choice keeps the built-in browser and writes nothing',
    (tester) async {
      final native = _Native(), port = _Port(null);
      await pumpGate(tester, native, port);
      expect(find.byKey(_builtinKey), findsOneWidget);
      expect(find.text('在哪里打开网页？'), findsNothing);
      expect(port.updates, isEmpty);
      expect(native.calls, isEmpty);
    },
  );

  testWidgets('no preferences port: built-in browser, no question', (
    tester,
  ) async {
    final native = _Native();
    await pumpGate(tester, native, null);
    expect(find.byKey(_builtinKey), findsOneWidget);
    expect(native.calls, isEmpty);
  });

  testWidgets('choosing built-in without remembering saves nothing', (
    tester,
  ) async {
    final native = _Native(),
        port = _Port(MenuExternalBrowserPreferences.defaults);
    await pumpGate(tester, native, port);
    await tester.tap(find.byKey(const Key('menu-browser-choice-builtin')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('menu-browser-choice-remember')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('menu-browser-choice-confirm')));
    await tester.pumpAndSettle();
    expect(port.updates, isEmpty);
    expect(find.byKey(_builtinKey), findsOneWidget);
  });

  testWidgets('unsupported default browser falls back with a one-time notice', (
    tester,
  ) async {
    final native = _Native()..supported = false;
    final port = _Port(
      const MenuExternalBrowserPreferences(
        mode: MenuExternalBrowserMode.external,
      ),
    );
    await pumpGate(tester, native, port);
    expect(find.byKey(_builtinKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey('external-browser-fallback-notice')),
      findsOneWidget,
    );
    expect(port.updates, [
      {'fallbackNoticeShown': true},
    ]);
    // Second time: no notice, no write.
    await tester.pumpWidget(const SizedBox());
    await pumpGate(tester, native, port);
    expect(
      find.byKey(const ValueKey('external-browser-fallback-notice')),
      findsNothing,
    );
    expect(port.updates, hasLength(1));
  });

  testWidgets(
    'opens in the small window, follows its state and remembers bounds',
    (tester) async {
      final native = _Native();
      final port = _Port(
        const MenuExternalBrowserPreferences(
          mode: MenuExternalBrowserMode.external,
          bounds: MenuExternalBrowserBounds(10, 20, 900, 640),
        ),
      );
      await pumpGate(tester, native, port);
      await tester.enterText(
        find.byKey(const ValueKey('external-browser-address')),
        'https://example.com',
      );
      await tester.tap(find.byKey(const ValueKey('external-browser-open')));
      await tester.pump();
      final open = native.calls.firstWhere(
        (c) => c.$1 == 'externalBrowserOpen',
      );
      expect(open.$2['url'], 'https://example.com');
      expect(open.$2['bounds'], {
        'x': 10,
        'y': 20,
        'width': 900,
        'height': 640,
      });
      native.phase = 'open';
      native.bounds = {'x': 300, 'y': 200, 'width': 900, 'height': 640};
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text('已在 Edge 小窗打开'), findsOneWidget);
      expect(
        port.saved?.bounds,
        const MenuExternalBrowserBounds(300, 200, 900, 640),
      );
      native.phase = 'closed';
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text('小窗已关闭，输入网址可以重新打开'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('external-browser-use-builtin')),
      );
      await tester.pumpAndSettle();
      expect(native.actions, contains('externalBrowserClose'));
      expect(port.saved?.mode, MenuExternalBrowserMode.builtin);
      expect(find.byKey(_builtinKey), findsOneWidget);
    },
  );

  testWidgets('an open refused as unsupported falls back to built-in', (
    tester,
  ) async {
    final native = _Native()..openError = 'menuExternalBrowser.unsupported';
    final port = _Port(
      const MenuExternalBrowserPreferences(
        mode: MenuExternalBrowserMode.external,
      ),
    );
    await pumpGate(tester, native, port);
    await tester.enterText(
      find.byKey(const ValueKey('external-browser-address')),
      'example.com',
    );
    await tester.tap(find.byKey(const ValueKey('external-browser-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(_builtinKey), findsOneWidget);
  });

  testWidgets('a one-time small window choice is not saved as built-in', (
    tester,
  ) async {
    final native = _Native(),
        port = _Port(MenuExternalBrowserPreferences.defaults);
    await pumpGate(tester, native, port);
    await tester.tap(find.byKey(const Key('menu-browser-choice-remember')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('menu-browser-choice-confirm')));
    await tester.pumpAndSettle();
    expect(port.updates, isEmpty);
    await tester.tap(
      find.byKey(const ValueKey('external-browser-use-builtin')),
    );
    await tester.pumpAndSettle();
    expect(native.actions, contains('externalBrowserClose'));
    expect(port.updates, isEmpty);
    expect(find.byKey(_builtinKey), findsOneWidget);
  });

  testWidgets('a failed bounds save is not retried and never stalls polling', (
    tester,
  ) async {
    final native = _Native()
      ..phase = 'open'
      ..bounds = {'x': 1, 'y': 2, 'width': 900, 'height': 640};
    final port = _Port(
      const MenuExternalBrowserPreferences(
        mode: MenuExternalBrowserMode.external,
      ),
    )..failWrites = true;
    await pumpGate(tester, native, port);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(port.updates, hasLength(1));
    native.phase = 'closed';
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(find.text('小窗已关闭，输入网址可以重新打开'), findsOneWidget);
    expect(port.updates, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('polling pauses while the menu is hidden', (tester) async {
    final native = _Native();
    final port = _ShownPort(
      const MenuExternalBrowserPreferences(
        mode: MenuExternalBrowserMode.external,
      ),
    );
    await pumpGate(tester, native, port);
    port.shownNotifier.value = false;
    final before = native.calls.length;
    await tester.pump(const Duration(milliseconds: 500));
    expect(native.calls.length, before);
    port.shownNotifier.value = true;
    await tester.pump(const Duration(milliseconds: 150));
    expect(native.calls.length, greaterThan(before));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a busy open keeps the status; other errors say not found', (
    tester,
  ) async {
    final native = _Native()..openError = 'menuExternalBrowser.busy';
    final port = _Port(
      const MenuExternalBrowserPreferences(
        mode: MenuExternalBrowserMode.external,
      ),
    );
    await pumpGate(tester, native, port);
    Future<void> open() async {
      await tester.enterText(
        find.byKey(const ValueKey('external-browser-address')),
        'example.com',
      );
      await tester.tap(find.byKey(const ValueKey('external-browser-open')));
      await tester.pump();
      await tester.pump();
    }

    await open();
    expect(find.text('小窗没有出现，请重试或切回内置浏览器'), findsNothing);
    native.openError = 'menuExternalBrowser.launch_failed';
    await open();
    expect(find.text('小窗没有出现，请重试或切回内置浏览器'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('the companion handle is reported after the visible window', () async {
    final reporter = _Reporter();
    final reports = MenuWindowReports(reporter, () => false);
    unawaited(reports.report(7, 'visible', 44));
    await reports.companion(7, 99);
    expect(reporter.log, ['window:7:visible', 'companion:7:99']);
  });

  group('settings row', () {
    testWidgets('shows the saved mode without writing', (tester) async {
      final port = _Port(
        const MenuExternalBrowserPreferences(
          mode: MenuExternalBrowserMode.builtin,
        ),
      );
      await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
      await tester.pumpAndSettle();
      expect(find.text('打开网页用'), findsOneWidget);
      expect(find.text('内置浏览器'), findsOneWidget);
      final state = tester.state(find.byType(MenuExternalBrowserModeField));
      expect(state.mounted, isTrue);
      expect(port.updates, isEmpty);
    });

    testWidgets('unreadable: greyed with a reason, never written', (
      tester,
    ) async {
      final port = _Port(null);
      await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
      await tester.pumpAndSettle();
      expect(find.text('客户端暂时没有回应，正在重新读取'), findsOneWidget);
      expect(port.updates, isEmpty);
    });
  });
}
