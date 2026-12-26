import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_page.dart';

import '../features/friends/social_layout_test.dart' show app, loadFonts, size;
import '../features/tools/key_bindings_sample.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final capture = Platform.environment['STARBRIDGE_CAPTURE_SOCIAL'] == '1';
  if (capture) setUpAll(loadFonts);
  const full = Size(1920, 1080);
  for (final (name, mode, window, expanded) in const [
    ('expanded-light', AppearanceMode.light, full, true),
    ('expanded-dark', AppearanceMode.dark, full, true),
    ('compact-light', AppearanceMode.light, full, false),
    ('short-light', AppearanceMode.light, Size(1600, 800), true),
    ('help', AppearanceMode.light, Size(1400, 1800), false),
  ]) {
    testWidgets('capture key bindings $name', (tester) async {
      final previous = debugDisableShadows;
      try {
        debugDisableShadows = false;
        size(tester, window);
        final boundary = GlobalKey();
        final help = name == 'help';
        await tester.pumpWidget(
          app(
            RepaintBoundary(
              key: boundary,
              child: Scaffold(
                body: help
                    ? keyBindingsHelp()
                    : KeyBindingsPage(port: SampleKeyBindings()),
              ),
            ),
            mode,
          ),
        );
        await tester.pumpAndSettle();
        if (expanded) {
          await tester.tap(find.byKey(const Key('key-bindings-expand')));
          await tester.pumpAndSettle();
        }
        if (!help) {
          await tester.tap(
            find.byKey(const Key('key-binding-v_toggle_landing_system')),
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<Text>(find.byKey(const Key('key-bindings-detail-name')))
                .data,
            '收放起落架',
          );
        } else {
          expect(find.textContaining('2. 按键设置'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        final target = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary),
        );
        await tester.runAsync(() async {
          final image = await target.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final root =
                Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ??
                '../_visual';
            final file = File('$root/keybind-$name.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      } finally {
        debugDisableShadows = previous;
      }
    }, skip: !capture);
  }
}
