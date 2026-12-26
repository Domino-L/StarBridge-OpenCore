import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/user_background_preference.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/window_controls.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_calendar.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_fireworks.dart';
import 'package:starbridge_flutter/design_system/appearance/shell_frame_snow.dart';
import 'package:starbridge_flutter/design_system/appearance/user_backdrop.dart';
import 'package:starbridge_flutter/design_system/appearance/user_backdrop_tone.dart';
import 'package:starbridge_flutter/design_system/appearance/user_background.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_caption_action.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

/// Test-owned files stay inside this Flutter workspace, never user data.
final _dir = Directory('build/user-background-test');

/// 亮暗反差很大的测试图：上半白、下半黑，中间撒一些纯色块。
Future<File> _picture(String name, Color top, Color bottom) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 640, 180), Paint()..color = top);
  canvas.drawRect(
    const Rect.fromLTWH(0, 180, 640, 180),
    Paint()..color = bottom,
  );
  for (var i = 0; i < 12; i++) {
    canvas.drawRect(
      Rect.fromLTWH(i * 55.0, (i % 4) * 90.0, 30, 40),
      Paint()..color = i.isEven ? Colors.white : Colors.black,
    );
  }
  final image = await recorder.endRecording().toImage(640, 360);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  await _dir.create(recursive: true);
  final file = File('${_dir.path}/$name.png');
  await file.writeAsBytes(bytes.buffer.asUint8List());
  return file;
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 60; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 50));
    if (find.byKey(const Key('user-backdrop')).evaluate().isNotEmpty) break;
  }
  await t.pumpAndSettle();
}

Future<GlobalKey> _app(
  WidgetTester t,
  UserBackgroundPreference background, {
  bool dark = true,
  DateTime? today,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1280, 720);
  addTearDown(t.view.reset);
  final sidebar = NavigationSidebarPreference(null);
  await sidebar.save(
    NavigationSidebarSaved(collapsed: false, hoverPeek: false),
  );
  final preferences = InMemoryAppPreferences();
  await preferences.setAppearanceMode(
    dark ? AppearanceMode.dark : AppearanceMode.light,
  );
  final boundary = GlobalKey();
  await t.pumpWidget(
    ShellFrameFireworksConfig(
      seed: 222,
      child: RepaintBoundary(
        key: boundary,
        child: NavigationSidebarPreferenceScope(
          preference: sidebar,
          child: StarBridgeApp(
            composition: AppComposition.forTest(
              shellChrome: InMemoryShellChrome(
                initial: InMemoryShellChrome.connectedProjection,
              ),
              windowChrome: InMemoryWindowChrome(),
              preferences: preferences,
            ),
            userBackground: background,
            holidayCalendar: BuiltInHolidayCalendar(),
            now: () => today ?? DateTime(2026, 6, 15, 14),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return boundary;
}

UserBackdropPainter _painter(WidgetTester t) =>
    t.widget<CustomPaint>(find.byKey(const Key('user-backdrop'))).painter!
        as UserBackdropPainter;

void main() {
  tearDownAll(() async {
    if (await _dir.exists()) await _dir.delete(recursive: true);
  });

  test(
    'saved choice round-trips; bad or out-of-range files are safe',
    () async {
      await _dir.create(recursive: true);
      final file = File('${_dir.path}/ui-background.json');
      final first = UserBackgroundPreference(file);
      await first.ready;
      const image = UserBackgroundImage(
        path: 'a.png',
        frameBlur: 3,
        coreBlur: 12,
        extraDim: .1,
      );
      await first.save(image);
      final second = UserBackgroundPreference(file);
      await second.ready;
      expect(second.value, image);
      await second.save(null);
      expect(await file.exists(), isFalse);

      expect(UserBackgroundPreference.decode('not json'), isNull);
      expect(UserBackgroundPreference.decode('{"path":""}'), isNull);
      final clamped = UserBackgroundPreference.decode(
        '{"path":"a.png","frameBlur":999,"coreBlur":-4,"extraDim":"x"}',
      )!;
      expect(clamped.frameBlur, UserBackgroundImage.maxFrameBlur);
      expect(clamped.coreBlur, 0);
      expect(clamped.extraDim, 0);
      // D1071：新选的图默认不模糊、只压暗；已经存过的模糊值照旧。
      final fresh = UserBackgroundPreference.decode('{"path":"a.png"}')!;
      expect((fresh.frameBlur, fresh.coreBlur), (0, 0));
      expect(const UserBackgroundImage(path: 'a.png').frameBlur, 0);
      expect(const UserBackgroundImage(path: 'a.png').coreBlur, 0);
      final saved = UserBackgroundPreference.decode(
        '{"path":"a.png","frameBlur":6,"coreBlur":6}',
      )!;
      expect((saved.frameBlur, saved.coreBlur), (6, 6));
      first.dispose();
      second.dispose();
    },
  );

  test(
    'picker result keeps the user settings; cancel changes nothing',
    () async {
      String? answer = 'one.png';
      final preference = UserBackgroundPreference(
        null,
        pickImage: (_) async => answer,
        checkImage: (_) async => UserBackgroundChoice.ok,
      );
      expect(await preference.choose('t'), UserBackgroundChoice.ok);
      expect(preference.value, const UserBackgroundImage(path: 'one.png'));
      await preference.save(preference.value!.copyWith(coreBlur: 15));
      answer = 'two.png';
      await preference.choose('t');
      expect(preference.value!.path, 'two.png');
      expect(preference.value!.coreBlur, 15);
      answer = null;
      await preference.choose('t');
      expect(preference.value!.path, 'two.png');
      preference.dispose();
    },
  );

  testWidgets('a file that is not an image, or too large, changes nothing', (
    t,
  ) async {
    await t.runAsync(() async {
      await _dir.create(recursive: true);
      final good = await _picture('good', Colors.orange, Colors.indigo);
      final text = File('${_dir.path}/not-an-image.png');
      await text.writeAsString('just text');
      final huge = File('${_dir.path}/huge.png');
      final handle = await huge.open(mode: FileMode.write);
      await handle.truncate(userBackgroundMaxBytes + 1);
      await handle.close();

      var answer = good.path;
      final preference = UserBackgroundPreference(
        null,
        pickImage: (_) async => answer,
      );
      expect(await preference.choose('t'), UserBackgroundChoice.ok);
      for (final (path, expected) in [
        (text.path, UserBackgroundChoice.unreadable),
        ('${_dir.path}/gone.png', UserBackgroundChoice.unreadable),
        (huge.path, UserBackgroundChoice.tooLarge),
      ]) {
        answer = path;
        expect(await preference.choose('t'), expected);
        expect(preference.value!.path, good.path);
      }
      preference.dispose();
    });
  });

  test('dimming reaches the text targets on the worst colour', () {
    for (final (under, extreme, primary, secondary, target) in [
      (
        const Color(0xFF08121A),
        Colors.white,
        const Color(0xFFDEE6F0),
        const Color(0xFF96A2B2),
        4.5,
      ),
      (
        const Color(0xFFEAF0F4),
        Colors.black,
        const Color(0xFF1C2634),
        const Color(0xFF5C6878),
        3.5,
      ),
    ]) {
      final dim = requiredBackdropDim(
        under: under,
        extreme: extreme,
        primary: primary,
        secondary: secondary,
        secondaryTarget: target,
        floor: .45,
      );
      final mixed = Color.alphaBlend(under.withValues(alpha: dim), extreme);
      expect(textContrast(primary, mixed), greaterThanOrEqualTo(7));
      expect(textContrast(secondary, mixed), greaterThanOrEqualTo(target));
      expect(dim, lessThan(.98));
    }
  });

  for (final dark in [true, false]) {
    for (final holiday in [
      null,
      DateTime(2026, 12, 20, 14),
      DateTime(2027, 1, 1, 14),
    ]) {
      testWidgets('frame text stays readable ${dark ? 'dark' : 'light'} '
          '${holiday?.month ?? 'no holiday'}', (t) async {
        final file = (await t.runAsync(
          () => _picture(
            'contrast',
            const Color(0xFFEAF6FF),
            const Color(0xFF05070C),
          ),
        ))!;
        final background = UserBackgroundPreference(null);
        addTearDown(background.dispose);
        await background.save(UserBackgroundImage(path: file.path));
        await _app(t, background, dark: dark, today: holiday);
        await _settle(t);
        expect(
          find.byKey(const Key('user-backdrop-decorations')),
          holiday == null ? findsNothing : findsOneWidget,
        );
        expect(find.byKey(const Key('shell-frame-image')), findsNothing);
        // 最小化/最大化/关闭不另铺底色，和标题栏是同一层。
        final captions = t.widgetList<StarBridgeCaptionAction>(
          find.descendant(
            of: find.byType(WindowControls),
            matching: find.byType(StarBridgeCaptionAction),
          ),
        );
        expect(captions, hasLength(3));
        for (final caption in captions) {
          expect(
            caption.style.backgroundColor!.resolve({}),
            Colors.transparent,
          );
        }
        // Only the background layers, without the controls on top.
        final tokens = Theme.of(t.element(find.byType(UserBackdropLayer)))
            .extension<StarBridgeTokens>()!;
        final render = t.renderObject<RenderRepaintBoundary>(
          find
              .descendant(
                of: find.byType(UserBackdropLayer),
                matching: find.byType(RepaintBoundary),
              )
              .first,
        );
        final layers = <RenderRepaintBoundary>[
          render,
          if (holiday != null)
            t.renderObject<RenderRepaintBoundary>(
              find.byKey(const Key('user-backdrop-decorations')),
            ),
        ];
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        for (final layer in layers) {
          final image = (await t.runAsync(layer.toImage))!;
          canvas.drawImage(image, Offset.zero, Paint());
        }
        final composed = (await t.runAsync(
          () => recorder.endRecording().toImage(1280, 720),
        ))!;
        final data = (await t.runAsync(composed.toByteData))!;
        var primary = 99.0, secondary = 99.0;
        for (final zone in shellFrameTextZones) {
          for (var y = zone.top.toInt(); y < zone.bottom; y++) {
            for (
              var x = zone.left.toInt();
              x < math.min(zone.right, 1280);
              x++
            ) {
              if (x >= 224 && y >= 64) continue;
              final i = (y * 1280 + x) * 4;
              final c = Color.fromARGB(
                255,
                data.getUint8(i),
                data.getUint8(i + 1),
                data.getUint8(i + 2),
              );
              primary = math.min(
                primary,
                textContrast(tokens.colors.textPrimary, c),
              );
              secondary = math.min(
                secondary,
                textContrast(tokens.colors.textSecondary, c),
              );
            }
          }
        }
        // ignore: avoid_print
        print(
          'user background contrast dark=$dark holiday=${holiday?.month} '
          '${primary.toStringAsFixed(1)} / ${secondary.toStringAsFixed(1)}',
        );
        expect(primary, greaterThan(7));
        expect(secondary, greaterThan(dark ? 3.8 : 3.3));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      });
    }
  }

  testWidgets('settings: choose, dim on form pages, remove', (t) async {
    final file = (await t.runAsync(
      () => _picture('chosen', Colors.orange, Colors.indigo),
    ))!;
    final background = UserBackgroundPreference(
      null,
      pickImage: (_) async => file.path,
    );
    addTearDown(background.dispose);
    await _app(t, background);
    expect(find.byType(UserBackdropLayer), findsNothing);
    await t.tap(find.text('设置').first);
    await t.pumpAndSettle();
    await _openPersonalization(t);
    final choose = find.byKey(const Key('general-background-choose'));
    await t.ensureVisible(choose);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('general-background-frame')), findsNothing);
    await t.tap(choose);
    await _settle(t);
    // 静止：没有待画的帧，解码出来的原图也不留在缓存里。
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(PaintingBinding.instance.imageCache.currentSize, lessThan(20));
    expect(
      await ResizeImage(
        FileImage(File(file.path)),
        width: 1920,
        height: 1920,
        policy: ResizeImagePolicy.fit,
      ).obtainCacheStatus(configuration: ImageConfiguration.empty),
      isA<ImageCacheStatus>().having((s) => s.tracked, 'tracked', isFalse),
    );
    expect(_painter(t).coreDim, .94);
    expect(find.byKey(const Key('general-background-frame')), findsOneWidget);

    await t.tap(find.text('工具').first);
    await t.pumpAndSettle();
    expect(_painter(t).coreDim, lessThan(.94));

    await background.save(null);
    await t.pumpAndSettle();
    expect(find.byType(UserBackdropLayer), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a missing image leaves the plain ground and says so', (t) async {
    final background = UserBackgroundPreference(null);
    addTearDown(background.dispose);
    await background.save(
      const UserBackgroundImage(path: 'build/no-such-picture.png'),
    );
    await _app(t, background);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const Key('user-backdrop-empty')), findsOneWidget);
    await t.tap(find.text('设置').first);
    await t.pumpAndSettle();
    await _openPersonalization(t);
    expect(find.text('找不到这张图片了，请重新选择。'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });
}

/// Settings v2 opens on 账号与识别; the background group lives on 个性化.
Future<void> _openPersonalization(WidgetTester t) async {
  final section = find.byKey(const Key('settings-section-personalization'));
  await t.ensureVisible(section);
  await t.pumpAndSettle();
  await t.tap(section);
  await t.pumpAndSettle();
}
