import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences_port.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences_projection.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/runtime/application_behavior_prompt.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

final class _Prefs implements AppPreferencesPort {
  _Prefs(AppPreferences initial)
    : _inner = InMemoryAppPreferences(initial: initial);
  final InMemoryAppPreferences _inner;
  bool fail = false;
  int writes = 0;
  @override
  ValueListenable<AppPreferencesProjection> get projection => _inner.projection;
  @override
  Future<bool> setApplicationBehavior(
    ApplicationBehaviorPreferences behavior,
  ) async {
    writes++;
    if (fail) return false;
    return _inner.setApplicationBehavior(behavior);
  }

  @override
  Future<bool> setLocale(Locale locale) => _inner.setLocale(locale);
  @override
  Future<bool> setAppearanceMode(AppearanceMode mode) =>
      _inner.setAppearanceMode(mode);
  @override
  Future<bool> setHolidayAppearance(bool enabled) =>
      _inner.setHolidayAppearance(enabled);

  @override
  Future<bool> setTrayLeftClick(TrayLeftClick target) =>
      _inner.setTrayLeftClick(target);

  @override
  Future<bool> setReadOwnHealth(bool enabled) =>
      _inner.setReadOwnHealth(enabled);
  @override
  Future<bool> setReadOwnHealthInBackground(bool enabled) =>
      _inner.setReadOwnHealthInBackground(enabled);
  @override
  Future<bool> setPerformanceMode(bool enabled) =>
      _inner.setPerformanceMode(enabled);

  @override
  Future<bool> setShowOrganizationPresence(bool enabled) =>
      _inner.setShowOrganizationPresence(enabled);
  @override
  Future<bool> setMotionPreference(MotionPreference preference) =>
      _inner.setMotionPreference(preference);
  @override
  Future<bool> setInteractionStyle(InteractionStyle style) =>
      _inner.setInteractionStyle(style);
  @override
  Future<bool> retry() => _inner.retry();
  @override
  void dispose() => _inner.dispose();
}

ApplicationBehaviorPreferences _b(_Prefs p) =>
    p.projection.value.confirmed!.applicationBehavior;

_Prefs _prefs({bool startupChosen = false, bool closeChosen = false}) {
  final p = _Prefs(
    AppPreferences.defaults.copyWith(
      applicationBehavior: ApplicationBehaviorPreferences.defaults.copyWith(
        launchAtStartup: startupChosen,
        startMinimized: false,
        startupChoiceMade: startupChosen,
        keepRunningInBackground: true,
        closeBehaviorChoiceMade: closeChosen,
      ),
    ),
  );
  addTearDown(p.dispose);
  return p;
}

Future<Future<bool>> _open(
  WidgetTester tester,
  _Prefs prefs, {
  Size size = const Size(1280, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  const locale = Locale('zh', 'CN');
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      locale: locale,
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Covers the root navigator, so the dialog route is in the capture.
      builder: (_, child) =>
          RepaintBoundary(key: const Key('capture'), child: child),
      home: Scaffold(
        body: Builder(
          builder: (c) {
            context = c;
            return const SizedBox.expand();
          },
        ),
      ),
    ),
  );
  final result = showApplicationBehaviorPrompt(context, prefs);
  await tester.pumpAndSettle();
  return result;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

bool _saveEnabled(WidgetTester tester) =>
    tester
        .widget<FilledButton>(find.byKey(const Key('app-behavior-prompt-save')))
        .onPressed !=
    null;

void main() {
  setUpAll(() async {
    for (final font in <String, String>{
      'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
      'Saira': 'assets/fonts/Saira-VF.ttf',
      'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
      'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  testWidgets('both unchosen: one prompt, nothing preselected, saves both', (
    tester,
  ) async {
    final prefs = _prefs();
    final result = await _open(tester, prefs);
    expect(find.text('启动与关闭方式'), findsOneWidget);
    expect(find.byKey(const Key('app-behavior-startup-auto')), findsOneWidget);
    expect(find.byKey(const Key('app-behavior-close-tray')), findsOneWidget);
    expect(
      find.text('当前'),
      findsNWidgets(2),
      reason: 'effective values marked',
    );
    expect(_saveEnabled(tester), isFalse, reason: 'never preselected');
    await _tap(tester, 'app-behavior-startup-auto');
    expect(_saveEnabled(tester), isFalse);
    await _tap(tester, 'app-behavior-close-tray');
    if (!const bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE')) {
      await expectLater(
        find.byKey(const Key('capture')),
        matchesGoldenFile('goldens/behavior-prompt-both-dark.png'),
      );
    }
    await _tap(tester, 'app-behavior-prompt-save');
    expect(prefs.writes, 1);
    final saved = _b(prefs);
    expect(saved.startupChoiceMade && saved.closeBehaviorChoiceMade, isTrue);
    expect(saved.launchAtStartup && saved.startMinimized, isTrue);
    expect(saved.keepRunningInBackground, isTrue);
    expect(find.textContaining('已保存'), findsOneWidget);
    await _tap(tester, 'app-behavior-prompt-save');
    expect(await result, isTrue);
  });

  testWidgets('only the never-chosen question is asked', (tester) async {
    final prefs = _prefs(startupChosen: true);
    final result = await _open(tester, prefs);
    expect(find.text('关闭主窗口时怎么处理？'), findsOneWidget);
    expect(find.byKey(const Key('app-behavior-startup-auto')), findsNothing);
    expect(find.textContaining('开机方式你之前已经选过：随 Windows 启动'), findsOneWidget);
    await _tap(tester, 'app-behavior-close-exit');
    if (!const bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE')) {
      await expectLater(
        find.byKey(const Key('capture')),
        matchesGoldenFile('goldens/behavior-prompt-close-dark.png'),
      );
    }
    await _tap(tester, 'app-behavior-prompt-save');
    final saved = _b(prefs);
    expect(saved.launchAtStartup, isTrue);
    expect(saved.startMinimized, isFalse, reason: 'earlier choice untouched');
    expect(saved.keepRunningInBackground, isFalse);
    expect(saved.closeBehaviorChoiceMade, isTrue);
    await _tap(tester, 'app-behavior-prompt-save');
    expect(await result, isTrue);
  });

  testWidgets('later writes nothing and reports deferred', (tester) async {
    final prefs = _prefs();
    final result = await _open(tester, prefs);
    await _tap(tester, 'app-behavior-startup-manual');
    await _tap(tester, 'app-behavior-prompt-later');
    expect(await result, isFalse);
    expect(prefs.writes, 0);
    expect(_b(prefs).startupChoiceMade, isFalse);
  });

  testWidgets('a failed save keeps the original and offers retry', (
    tester,
  ) async {
    final prefs = _prefs()..fail = true;
    final result = await _open(tester, prefs);
    await _tap(tester, 'app-behavior-startup-manual');
    await _tap(tester, 'app-behavior-close-exit');
    await _tap(tester, 'app-behavior-prompt-save');
    expect(find.text('未能保存，原设置未改变。请重试。'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(_b(prefs).startupChoiceMade, isFalse);
    prefs.fail = false;
    await _tap(tester, 'app-behavior-prompt-save');
    expect(_b(prefs).closeBehaviorChoiceMade, isTrue);
    expect(_b(prefs).launchAtStartup, isFalse);
    await _tap(tester, 'app-behavior-prompt-save');
    expect(await result, isTrue);
  });

  testWidgets('fits the default 1280x720 window; status sits by the buttons', (
    tester,
  ) async {
    final prefs = _prefs();
    await _open(tester, prefs, size: const Size(1280, 720));
    final dialog = find.byKey(const Key('app-behavior-prompt'));
    final scrollables = find.descendant(
      of: dialog,
      matching: find.byType(Scrollable),
    );
    for (final element in scrollables.evaluate()) {
      final position = (element as StatefulElement).state as ScrollableState;
      expect(
        position.position.maxScrollExtent,
        0,
        reason: 'everything fits without scrolling',
      );
    }
    await _tap(tester, 'app-behavior-startup-auto');
    await _tap(tester, 'app-behavior-close-tray');
    final screen = Offset.zero & const Size(1280, 720);
    void besideSave(String text) {
      final status = tester.getRect(find.text(text));
      final save = tester.getRect(
        find.byKey(const Key('app-behavior-prompt-save')),
      );
      expect(screen.contains(status.topLeft), isTrue, reason: text);
      expect(screen.contains(status.bottomRight), isTrue, reason: text);
      expect(
        status.center.dy,
        closeTo(save.center.dy, save.height / 2),
        reason: '$text is on the button row',
      );
      expect(status.right, lessThanOrEqualTo(save.left), reason: text);
    }

    besideSave('这两项只影响本机，不会开启共享，也不会修改隐私设置。');
    await tester.tap(find.byKey(const Key('app-behavior-prompt-save')));
    await tester.pumpAndSettle();
    besideSave(tester.widget<Text>(find.textContaining('已保存')).data!);
  });

  // Laptop review 12-08: on a 1024x768 screen (or 1366x768 / 1080p at 150%)
  // the buttons were below the screen. The window now opens inside the work
  // area (flutter_window.cpp), and the dialog keeps its buttons in any window
  // height: only the questions scroll. 1024x728 = 1024x768 minus a 40 px
  // taskbar; 1280x688 = 1080p at 150 % minus the taskbar;
  // 1366x728 = 1366x768 minus the taskbar; 910x485 = 1366x768 at 150 %.
  for (final size in const [
    Size(1024, 768),
    Size(1024, 728),
    Size(1280, 688),
    Size(1366, 728),
    Size(910, 485),
    Size(1024, 620),
  ]) {
    testWidgets(
      'buttons stay on screen at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await _open(tester, _prefs(), size: size);
        final screen = Offset.zero & size;
        for (final key in const [
          'app-behavior-prompt-later',
          'app-behavior-prompt-save',
          'app-behavior-prompt-status',
        ]) {
          final rect = tester.getRect(find.byKey(Key(key)));
          expect(
            rect.left >= 0 &&
                rect.top >= 0 &&
                rect.right <= size.width &&
                rect.bottom <= size.height,
            isTrue,
            reason: '$key $rect outside $screen',
          );
        }
        final dialog = tester.getRect(
          find.byKey(const Key('app-behavior-prompt')),
        );
        expect(
          dialog.top >= 0 && dialog.bottom <= size.height,
          isTrue,
          reason: '$dialog',
        );
        expect(tester.takeException(), isNull, reason: 'no overflow');
        await _capture(
          tester,
          'behavior-prompt-${size.width.toInt()}x${size.height.toInt()}.png',
        );
      },
    );
  }

  // Before the fix: 1280x720 DIP at (10,10) on a 1024x768 screen. Only the part
  // inside the screen's work area (1014x718 of the window) was visible.
  testWidgets('before: default window on a 1024x768 screen (visual only)', (
    tester,
  ) async {
    await _open(tester, _prefs(), size: const Size(1280, 720));
    await _capture(
      tester,
      'behavior-prompt-before-1024x768.png',
      crop: const Rect.fromLTWH(0, 0, 1014, 718),
    );
  });
}

Future<void> _capture(WidgetTester tester, String name, {Rect? crop}) async {
  const dir = String.fromEnvironment('STARBRIDGE_TEST_VISUAL_DIR');
  final env = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';
  final root = env.isNotEmpty ? env : dir;
  if (root.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('capture')),
  );
  await tester.runAsync(() async {
    var image = await boundary.toImage(pixelRatio: 1);
    if (crop != null) {
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
          .drawImageRect(image, crop, Offset.zero & crop.size, Paint());
      final cropped = await recorder.endRecording().toImage(
        crop.width.toInt(),
        crop.height.toInt(),
      );
      image.dispose();
      image = cropped;
    }
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final out = File('$root/behavior-prompt/$name');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
