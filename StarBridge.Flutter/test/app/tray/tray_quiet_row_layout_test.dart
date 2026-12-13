import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/tray/tray_quick_panel.dart';
import 'package:starbridge_flutter/app/tray/tray_quiet_row.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../../_support/visual_output_dir.dart';
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

const _visualKey = Key('tray-dnd-visual');
const _deadline = Key('tray-quiet-deadline');
const _remaining = Key('tray-quiet-remaining');

void main() {
  setUpAll(loadFonts);

  // The quick card is 336 DIP wide (tray_surface_bridge.cpp Position()).
  for (final (locale, name) in const [
    (Locale('zh', 'CN'), 'zh'),
    (Locale('zh', 'TW'), 'tw'),
    (Locale('en'), 'en'),
  ]) {
    testWidgets(
      'quiet row keeps its detail on one line at card width ($name)',
      (tester) async {
        await _mountPanel(tester, locale: locale, width: 336);
        await _capture(tester, 'tray-dnd-row-$name.png');
        _expectWholeSegments(tester);
        expect(
          _rect(tester, _remaining).top,
          _rect(tester, _deadline).top,
          reason: 'deadline and remaining time share one line at 336 DIP',
        );
        if (name == 'zh') {
          expect(find.textContaining('剩 8 小时'), findsOneWidget);
          expect(find.textContaining('还有'), findsNothing);
        }
      },
    );
  }

  testWidgets('narrow or enlarged text wraps whole segments, never one glyph', (
    tester,
  ) async {
    // Wider system fonts / larger text at the card, and a narrower card.
    for (final (width, scale) in const [
      (336.0, 1.25),
      (336.0, 1.4),
      (272.0, 1.0),
    ]) {
      await _mountPanel(tester, width: width, textScale: scale);
      await _capture(tester, 'tray-dnd-row-narrow-zh-$width-$scale.png');
      _expectWholeSegments(tester);
      final deadline = _rect(tester, _deadline);
      final remaining = _rect(tester, _remaining);
      final sameLine = (remaining.top - deadline.top).abs() < 0.5;
      final nextLine =
          remaining.top >= deadline.bottom - 0.5 &&
          (remaining.left - deadline.left).abs() < 0.5;
      expect(
        sameLine || nextLine,
        isTrue,
        reason: 'scale $scale: $deadline / $remaining',
      );
    }
  });
}

// Each segment is one line, inside the card, clear of the 关闭 button.
void _expectWholeSegments(WidgetTester tester) {
  final card = tester.getRect(find.byType(TrayQuickPanel));
  final button = tester.getRect(find.byKey(const Key('tray-quiet-off')));
  for (final key in const [_deadline, _remaining]) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.byKey(key), matching: find.byType(RichText)),
    );
    final line = paragraph.getFullHeightForCaret(const TextPosition(offset: 0));
    expect(
      paragraph.size.height,
      lessThan(line * 1.5),
      reason: '$key wraps inside itself',
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: '$key cut off');
    final rect = _rect(tester, key);
    expect(rect.left >= card.left && rect.right <= card.right, isTrue);
    expect(rect.overlaps(button), isFalse, reason: '$key under 关闭');
  }
}

Rect _rect(WidgetTester tester, Key key) => tester.getRect(
  find.descendant(of: find.byKey(key), matching: find.byType(RichText)),
);

Future<void> _mountPanel(
  WidgetTester tester, {
  Locale locale = const Locale('zh', 'CN'),
  double width = 336,
  double textScale = 1,
}) async {
  final until = DateTime.now().add(
    const Duration(hours: 8, minutes: 28, seconds: 30),
  );
  size(tester, const Size(800, 900));
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        StyleRegistry()
            .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
            .tokens,
        locale,
      ),
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: _visualKey,
              child: SizedBox(
                width: width,
                child: TrayQuickPanel(
                  state: const TrayQuickPanelState(
                    overlay: TrayOverlayState.enabled,
                  ),
                  onDismiss: () {},
                  onOpen: () async {},
                  onExit: () async {},
                  quietRow: TrayQuietRow(
                    active: true,
                    until: until,
                    onStart: (_, _) async {},
                    onOff: () async {},
                    onSettings: () async {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String filename) async {
  if (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR']?.isNotEmpty != true &&
      const String.fromEnvironment('STARBRIDGE_TEST_VISUAL_DIR').isEmpty) {
    return;
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_visualKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final out = File('${visualOutputDir('tray-dnd-row')}/$filename');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
