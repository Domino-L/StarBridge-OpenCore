import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_form_field.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_nightfall_settings.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_controls.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_page.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_schema.dart';

import '../friends/social_layout_test.dart' show loadFonts, size;
import 'overlay_appearance_preview_page_test.dart' show Workspace;

// D243: Windows 10 cannot listen to one app. 夜幕之声 then follows all audio,
// and the setting says so in the three languages.
final _lines = {
  const Locale('zh', 'CN'): '当前系统不支持只听单个软件，现在听的是全部声音，游戏和语音的声音也会带动律动',
  const Locale('zh', 'TW'): '目前系統不支援只聽單一軟體，現在聽的是全部聲音，遊戲和語音的聲音也會帶動律動',
  const Locale('en'):
      "This version of Windows can't listen to a single app, so all audio is "
      'used. Game and voice sound also drives the rhythm.',
};
const _field = Key('overlay-nightfall-audioSource');

OverlayWorkspaceAppearance _look(
  String id,
  String zh,
  String en,
  String primary, {
  bool available = true,
}) => OverlayWorkspaceAppearance(
  id: id,
  displayNameZh: zh,
  displayNameEn: en,
  summaryZh: '',
  summaryEn: '',
  traitsZh: const [],
  traitsEn: const [],
  previewSurface: '#081722',
  previewPrimary: primary,
  previewSecondary: '#EBF7FF',
  locksTheme: false,
  supportsBloom: false,
  startupTransition: 'BridgeTerminal',
  requiresEntitlement: false,
  isReleased: true,
  isAvailable: available,
  isPreviewAvailable: true,
);

Future<OverlayWorkspaceModule> _module({
  required bool supported,
  String skin = 'NightfallSignal',
}) async {
  final port = Workspace(
    appearances: [
      _look('Visor', '面罩投影', 'Visor Projection', '#53BEFF'),
      _look('NightShadow', '夜影', 'Night Shadow', '#8FA8FF'),
      _look('NightfallSignal', '夜幕之声', 'Nightfall Signal', '#FF4FB0'),
    ],
  );
  final s = port.snapshot;
  port.snapshot = OverlayWorkspaceSnapshot.available(
    revision: s.revision!,
    storageState: s.storageState!,
    activePresetId: s.activePresetId!,
    renderMode: s.renderMode!,
    appearances: s.appearances,
    hotkey: s.hotkey!,
    settings: s.settings!.withValue('skin', skin),
    layout: s.layout,
    presets: s.presets,
    appearanceOptionsEnabled: true,
    appearanceOptions: s.appearanceOptions,
    appAudioSupported: supported,
  );
  final module = OverlayWorkspaceModule(port);
  await module.initialize();
  return module;
}

Widget _app(Locale locale, Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: locale,
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildStarBridgeTheme(
    StyleRegistry().resolve('future-restraint-a', AppearanceMode.dark).tokens,
    locale,
  ),
  home: Scaffold(body: child),
);

Widget _settings(OverlayWorkspaceModule module, double width) => Align(
  alignment: Alignment.topLeft,
  child: SizedBox(
    width: width,
    child: ValueListenableBuilder(
      valueListenable: module.projection,
      builder: (_, _, _) => SingleChildScrollView(
        child: OverlayNightfallSettings(module: module),
      ),
    ),
  ),
);

void main() {
  for (final MapEntry(key: locale, value: line) in _lines.entries) {
    testWidgets('unsupported: the line follows the chosen source ($locale)', (
      tester,
    ) async {
      await tester.runAsync(loadFonts);
      size(tester, const Size(1000, 1200));
      final module = await _module(supported: false);
      addTearDown(module.dispose);
      await tester.pumpWidget(_app(locale, _settings(module, 280)));
      await tester.pumpAndSettle();
      expect(find.text(line), findsOneWidget, reason: 'music apps, default');
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(line), matching: find.byType(RichText)),
      );
      expect(text.didExceedMaxLines, isFalse, reason: 'never cut at 280 px');
      expect(tester.takeException(), isNull);

      Future<void> choose(String source) async {
        tester
            .widget<StarBridgeSelectFormField<String>>(find.byKey(_field))
            .onChanged!(source);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      await choose('Game');
      expect(find.text(line), findsOneWidget);
      await choose('AllAudio');
      expect(find.text(line), findsNothing);
      await choose('Media');
      expect(find.text(line), findsOneWidget);
    });
  }

  testWidgets('supported: no line', (tester) async {
    size(tester, const Size(1000, 1200));
    final module = await _module(supported: true);
    addTearDown(module.dispose);
    const locale = Locale('zh', 'CN');
    await tester.pumpWidget(_app(locale, _settings(module, 280)));
    await tester.pumpAndSettle();
    expect(find.byKey(_field), findsOneWidget);
    expect(find.text(_lines[locale]!), findsNothing);
  });

  // Board pictures: the real settings page before (supported) and after.
  // Written only with STARBRIDGE_TEST_VISUAL_DIR.
  testWidgets('pictures', (tester) async {
    await _pictures(tester, (shoot) async {
      for (final supported in [true, false]) {
        for (final locale in _lines.keys) {
          await shoot(
            'nightfall-audio-${supported ? 'before' : 'after'}-'
            '${locale.toLanguageTag()}',
            locale,
            await _module(supported: supported),
            find.byKey(_field),
          );
        }
      }
    });
  });

  // D1789: a saved 夜影 that cannot be used draws 面罩投影, so its switch is not
  // listed either.
  for (final available in [true, false]) {
    testWidgets('module atmosphere, 夜影 available: $available', (tester) async {
      final module = await _module(supported: true, skin: 'NightShadow');
      addTearDown(module.dispose);
      await tester.pumpWidget(
        _app(
          const Locale('zh', 'CN'),
          SingleChildScrollView(
            child: OverlayWorkspaceSettingsGroup(
              group: 'appearance',
              fields: [
                for (final spec in overlayWorkspaceFieldSpecs)
                  if (spec.group == 'appearance') spec,
              ],
              settings: module.projection.value.settings!,
              appearances: [
                _look('Visor', '面罩投影', 'Visor Projection', '#53BEFF'),
                _look(
                  'NightShadow',
                  '夜影',
                  'Night Shadow',
                  '#8FA8FF',
                  available: available,
                ),
              ],
              onChanged: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('模块氛围'), available ? findsOneWidget : findsNothing);
    });
  }

  // D1789: 模块氛围 is listed with 夜影 only. One picture for each look.
  testWidgets('atmosphere', (tester) async {
    await _pictures(tester, (shoot) async {
      for (final skin in ['Visor', 'NightShadow', 'NightfallSignal']) {
        await shoot(
          'atmosphere-$skin',
          const Locale('zh', 'CN'),
          await _module(supported: true, skin: skin),
          find.byKey(const Key('overlay-appearance-global-link')),
        );
      }
    });
  });
}

typedef _Shoot = Future<void> Function(
  String name,
  Locale locale,
  OverlayWorkspaceModule module,
  Finder target,
);

Future<void> _pictures(
  WidgetTester tester,
  Future<void> Function(_Shoot shoot) body,
) async {
  final out = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  if (out == null || out.isEmpty) return;
  await tester.runAsync(() async {
    await loadFonts();
    for (final (family, path) in [
      ('Segoe UI Symbol', 'C:/Windows/Fonts/seguisym.ttf'),
      ('Segoe UI', 'C:/Windows/Fonts/segoeui.ttf'),
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      ('Microsoft JhengHei UI', 'C:/Windows/Fonts/msjh.ttc'),
    ]) {
      final bytes = await File(path).readAsBytes();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  size(tester, const Size(1440, 900));
  debugDisableShadows = false;
  try {
    await body((name, locale, module, target) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: _app(locale, OverlayWorkspacePage(module: module)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('overlay-appearance-center-entry')),
      );
      await tester.pumpAndSettle();
      // Card pictures load outside the fake clock.
      await tester.runAsync(() async {
        for (final element in find.byType(Image).evaluate().toList()) {
          await precacheImage((element.widget as Image).image, element);
        }
      });
      await tester.pumpAndSettle();
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final image =
            await (key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('$out/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    });
  } finally {
    debugDisableShadows = true;
  }
}
