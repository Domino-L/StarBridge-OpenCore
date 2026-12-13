import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_frame.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_surface_app_frame.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_frame.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/platform/window/menu_interaction_presentation.dart';

import '../../_support/restricted_files.dart';
import '../friends/social_layout_test.dart' show loadFonts, size;
import '../home/home_test_fixture.dart' show homeTestApp;
import 'daily_sign_fakes.dart';
import 'daily_sign_widget_test.dart' show signFixture, tileKey;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final mode = menuOverlayEnabled ? 'menu-enabled' : 'menu-disabled';
  setUpAll(loadFonts);
  for (final (scene, dimensions, kind) in [
    ('ready', const Size(420, 300), null),
    ('drawn', const Size(420, 252), 'drawn'),
    ('blank', const Size(357, 214.2), 'blank'),
    ('failed', const Size(420, 252), 'failed'),
    ('unavailable', const Size(420, 252), 'unavailable'),
  ]) {
    final golden = 'goldens/daily-sign-$scene-$mode.png';
    final name = 'daily sign $scene · $mode';
    final skip = restrictedFileSkip(name, 'data', signWordbookAsset);
    if (skip != null) {
      test(name, () {}, skip: skip);
      continue;
    }
    restrictedTestWidgets(name, (tester) async {
      expect(
        autoUpdateGoldenFiles,
        isFalse,
        reason: 'Daily-sign baseline updates require a separate review.',
      );
      size(tester, const Size(1280, 720));
      final harness = DailySignHarness(
        (_) => switch (kind) {
          'failed' => fakeReply(status: 'failed'),
          'unavailable' => fakeReply(status: 'unavailable'),
          'drawn' || 'blank' => fakeReply(
            sign: fakeSign(fortune: kind == 'blank' ? 'blank' : 'blessing'),
          ),
          _ => fakeReply(),
        },
      );
      try {
        await tester.pumpWidget(
          signFixture(
            harness.home,
            dimensions,
            locale: const Locale('zh', 'CN'),
            still: true,
            carrier: menuOverlayEnabled
                ? (card) => MenuSurfaceAppFrame(
                    observer: NavigatorObserver(),
                    interaction: const MenuInteractionPresentation(
                      language: 'zh-CN',
                      reduceMotion: true,
                    ),
                    child: Material(
                      child: MenuOverlayFrame(
                        contextLabel: '星桥',
                        returnLabel: '返回',
                        settingsLabel: '设置',
                        onReturn: () {},
                        tools: const [],
                        workspace: card,
                      ),
                    ),
                  )
                : (card) => homeTestApp(
                    ShellWindowFrame(child: card),
                    reduceMotion: true,
                  ),
          ),
        );
        await tester.pumpAndSettle();
        expect(harness.controller.phase, switch (kind) {
          'drawn' || 'blank' => DailySignPhase.shown,
          'failed' => DailySignPhase.failed,
          'unavailable' => DailySignPhase.unavailable,
          _ => DailySignPhase.ready,
        });
        expect(tester.takeException(), isNull);
        final finder = find.byKey(tileKey);
        expect(finder, findsOneWidget);
        expect(
          find.ancestor(of: finder, matching: find.byType(MenuOverlayFrame)),
          menuOverlayEnabled ? findsOneWidget : findsNothing,
        );
        expect(
          find.ancestor(of: finder, matching: find.byType(ShellWindowFrame)),
          menuOverlayEnabled ? findsNothing : findsOneWidget,
        );
        final output = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
        if (output != null && output.isNotEmpty) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              final file = File(
                '$output/daily-sign/daily-sign-$scene-$mode.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(
                bytes.buffer.asUint8List(
                  bytes.offsetInBytes,
                  bytes.lengthInBytes,
                ),
              );
            } finally {
              image.dispose();
            }
          });
        }
        expect(
          File('test/features/daily_sign/$golden').existsSync(),
          isTrue,
          reason: 'Approved daily-sign baseline missing: $golden',
        );
        await expectLater(finder, matchesGoldenFile(golden));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.close);
      }
    }, kind: 'golden', path: 'test/features/daily_sign/$golden');
  }
}
