import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_holiday.dart';
import 'package:starbridge_flutter/app/tray/tray_now_row.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_scope.dart';
import 'package:starbridge_flutter/app/tray/tray_person_row.dart';
import 'package:starbridge_flutter/app/tray/tray_quick_panel.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

// 0.7.4 TODO 24 (tray B): the overlay command is a switch and quit is a text
// button, so these helpers find them by key whatever the suite renders.
StarBridgeSwitch overlaySwitch(WidgetTester tester) =>
    tester.widget<StarBridgeSwitch>(
      find.byWidgetPredicate(
        (w) =>
            w is StarBridgeSwitch &&
            w.controlKey == const Key('tray-overlay-switch'),
      ),
    );

VoidCallback? pressedOf(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed;

Widget app(
  Widget child, {
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode mode = AppearanceMode.dark,
}) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, mode)
      .tokens;
  return MaterialApp(
    locale: locale,
    supportedLocales: const [
      Locale('zh', 'CN'),
      Locale('zh', 'TW'),
      Locale('en'),
    ],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final font in {
      'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
      'Saira': 'assets/fonts/Saira-VF.ttf',
      'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
      'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
      'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });
  for (final mode in AppearanceMode.values) {
    testWidgets('render tray component $mode', (tester) async {
      tester.view.physicalSize = const Size(400, 660);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        app(
          RepaintBoundary(
            key: boundary,
            child: TrayQuickPanel(
              state: const TrayQuickPanelState(
                runtime: TrayRuntimeState.background,
                overlay: TrayOverlayState.enabled,
                scene: '默认场景',
                version: '1.0.0',
              ),
              onDismiss: () {},
              onOpen: () async {},
              onOverlaySettings: () async {},
              onToggleOverlay: () async {},
              onExit: () async {},
            ),
          ),
          mode: mode,
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final asset in [
          'assets/brand/starbridge_taskbar_compact.png',
          'assets/brand/starbridge_taskbar_trails.png',
        ]) {
          await precacheImage(AssetImage(asset), boundary.currentContext!);
        }
      });
      await tester.pumpAndSettle();
      if (Platform.environment['STARBRIDGE_RENDER_TRAY'] == '1') {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final directory = Directory('build/tray-component-review');
          await directory.create(recursive: true);
          await File('${directory.path}/${mode.name}.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('unavailable facts do not invent scene or enable actions', (
    tester,
  ) async {
    var toggles = 0;
    await tester.pumpWidget(
      app(
        TrayQuickPanel(
          state: const TrayQuickPanelState(),
          onDismiss: () {},
          onToggleOverlay: () async {
            toggles++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(overlaySwitch(tester).onChanged, isNull);
    expect(pressedOf(tester, 'tray-exit'), isNull);
    expect(find.text('自动 · 舰队'), findsNothing);
    // No confirmed facts: no person, no "now" row, never "连接待确认".
    expect(find.byKey(const Key('tray-person')), findsNothing);
    expect(find.byKey(const Key('tray-now')), findsNothing);
    expect(find.text('连接待确认'), findsNothing);
    expect(toggles, 0);
  });
  testWidgets('holiday swaps both stars on the tray card, not when off', (
    tester,
  ) async {
    Future<List<String>> assets(String? id) async {
      await tester.pumpWidget(
        AppearanceScope(
          layers: menuAppearanceLayers(id),
          child: app(
            TrayQuickPanel(
              state: const TrayQuickPanelState(),
              onDismiss: () {},
              onToggleOverlay: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return [
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          if (image.image case final AssetImage asset) asset.assetName,
      ];
    }

    final plain = await assets(null);
    expect(plain.where((n) => n.contains('holiday/')), isEmpty);
    final holiday = await assets('xmas');
    // Header lockup star + the open button star.
    expect(holiday.where((n) => n.contains('holiday/xmas_mark')), hasLength(2));
  });
  testWidgets('real projected facts and explicit operations', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(
      app(
        TrayQuickPanel(
          state: const TrayQuickPanelState(
            runtime: TrayRuntimeState.background,
            overlay: TrayOverlayState.enabled,
            scene: '测试组织场景',
            version: '1.2.3',
          ),
          onDismiss: () => calls.add('dismiss'),
          onOpen: () async {
            calls.add('open');
          },
          onToggleOverlay: () async {
            calls.add('toggle');
          },
          onOverlaySettings: () async {
            calls.add('settings');
          },
          onExit: () async {
            calls.add('exit');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1.2.3'), findsOneWidget);
    // The B quick card has no scene line (user picked B, 11-20).
    expect(find.text('测试组织场景'), findsNothing);
    expect(overlaySwitch(tester).value, isTrue);
    // The switch tile's whole row is its single input target, so tap the row
    // label rather than the decorative switch inside it.
    for (final target in [
      find.byKey(const Key('tray-open')),
      find.text('游戏浮层'),
      find.byKey(const Key('tray-settings')),
      find.byKey(const Key('tray-exit')),
    ]) {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(calls, ['open', 'toggle', 'settings', 'exit']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(calls.last, 'dismiss');
  });
  testWidgets(
    'pending action blocks all repeated operations without optimistic state',
    (tester) async {
      final done = Completer<void>();
      var calls = 0;
      await tester.pumpWidget(
        app(
          TrayQuickPanel(
            state: const TrayQuickPanelState(
              overlay: TrayOverlayState.disabled,
            ),
            onDismiss: () {},
            onToggleOverlay: () {
              calls++;
              return done.future;
            },
            onExit: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = overlaySwitch(tester).onChanged!;
      action(true);
      action(true);
      await tester.pump();
      expect(calls, 1);
      expect(pressedOf(tester, 'tray-exit'), isNull);
      // No optimistic state: the switch keeps showing the projected "off".
      expect(overlaySwitch(tester).value, isFalse);
      await tester.pumpWidget(const SizedBox());
      done.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('failure is visible and retryable', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      app(
        TrayQuickPanel(
          state: const TrayQuickPanelState(),
          onDismiss: () {},
          onOpen: () async {
            if (++attempts == 1) throw StateError('private');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tray-open')));
    await tester.pumpAndSettle();
    expect(find.text('未能完成操作，请重试。'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.byKey(const Key('tray-open')));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('未能完成操作，请重试。'), findsNothing);
  });
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en'),
  ]) {
    for (final mode in AppearanceMode.values) {
      testWidgets('narrow tray $locale $mode', (tester) async {
        tester.view.physicalSize = const Size(360, 540);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          app(
            TrayQuickPanel(
              // 0.7.4 tray B: long name, location, rally text and version.
              state: const TrayQuickPanelState(
                overlay: TrayOverlayState.enabled,
                version: '0.7.4-preview.build.108.with.a.very.long.suffix',
                person: TrayPerson(
                  name: 'A very long commander name · 很长很长的舰长名字',
                  presenceKey: 'presence.inGame',
                  location: 'Long location · Area18 · 很长的地点名称',
                ),
                now: TrayNowItem(
                  title: 'Rally: everyone to the hangar now · 现在全员集合',
                  detail: 'Rally · A very long starter name · 召集人',
                ),
              ),
              onDismiss: () {},
            ),
            locale: locale,
            mode: mode,
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('tray-exit')));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
