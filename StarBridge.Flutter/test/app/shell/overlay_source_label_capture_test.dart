import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/overlay_scene_selector.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts, capture;

/// User 11-28: the top-bar source choice reads “浮层信息来源” with the overlay
/// icon. Review pictures with STARBRIDGE_CAPTURE_SOCIAL=1; otherwise this
/// checks the longer subtitle neither truncates nor pushes out the arrow.
void main() {
  setUpAll(loadFonts);
  for (final mode in AppearanceMode.values) {
    for (final layout in [ShellLayoutMode.wide, ShellLayoutMode.compact]) {
      testWidgets('overlay source label ${mode.name} ${layout.name}', (
        tester,
      ) async {
        size(tester, const Size(520, 120));
        final chrome = InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection,
        );
        final key = GlobalKey();
        await tester.pumpWidget(
          app(
            RepaintBoundary(
              key: key,
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: OverlaySceneSelector(
                      projection: chrome.projection.value.overlay,
                      port: chrome,
                      mode: layout,
                    ),
                  ),
                ),
              ),
            ),
            mode,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // compact shows the selected source only (the constant subtitle is
        // the wide layout's second line)
        if (layout == ShellLayoutMode.wide) {
          expect(find.text('浮层信息来源'), findsOneWidget);
          final button = tester.getRect(
            find.byKey(const Key('overlay-scene-selector')),
          );
          final subtitle = tester.getRect(find.text('浮层信息来源'));
          expect(button.contains(subtitle.topLeft), isTrue);
          expect(button.contains(subtitle.bottomRight), isTrue);
        }
        await capture(
          tester,
          key,
          'overlay-source-${mode.name}-${layout.name}',
        );
      });
    }

    testWidgets(
      'wide selector in a narrow slot shows the lens only ${mode.name}',
      (tester) async {
        size(tester, const Size(520, 120));
        final key = GlobalKey();
        final chrome = InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection,
        );
        await _pumpWideSlot(tester, mode, chrome, key, 85);

        expect(tester.takeException(), isNull);
        expect(find.text('浮层信息来源'), findsNothing);
        final button = tester.getRect(
          find.byKey(const Key('overlay-scene-selector')),
        );
        expect(button.width, lessThanOrEqualTo(85));
        expect(button.width, button.height);
        await capture(tester, key, 'overlay-source-${mode.name}-wide-slot-85');
      },
    );

    testWidgets('wide selector with room keeps both lines ${mode.name}', (
      tester,
    ) async {
      size(tester, const Size(520, 120));
      final key = GlobalKey();
      final chrome = InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection,
      );
      await _pumpWideSlot(tester, mode, chrome, key, 240);

      expect(tester.takeException(), isNull);
      expect(find.text('浮层信息来源'), findsOneWidget);
      final button = tester.getRect(
        find.byKey(const Key('overlay-scene-selector')),
      );
      final subtitle = tester.getRect(find.text('浮层信息来源'));
      expect(button.contains(subtitle.topLeft), isTrue);
      expect(button.contains(subtitle.bottomRight), isTrue);
      await capture(tester, key, 'overlay-source-${mode.name}-wide-slot-240');
    });

    testWidgets('slot exactly at the threshold ${mode.name}', (tester) async {
      size(tester, const Size(520, 120));
      final key = GlobalKey();
      final chrome = InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection,
      );
      await _pumpWideSlot(tester, mode, chrome, key, 240);
      expect(tester.takeException(), isNull);
      final tokens = tester
          .element(find.byKey(const Key('overlay-scene-selector')))
          .tokens;
      final threshold =
          2 * (tokens.space.sm + tokens.space.xs) +
          tokens.icons.large +
          2 * tokens.space.xs +
          tokens.density.controlHeight +
          tokens.icons.small;

      await _pumpWideSlot(tester, mode, chrome, key, threshold - 1);
      expect(tester.takeException(), isNull);
      expect(find.text('浮层信息来源'), findsNothing);
      final button = tester.getRect(
        find.byKey(const Key('overlay-scene-selector')),
      );
      expect(button.width, lessThanOrEqualTo(threshold - 1));
      expect(button.width, button.height);
      await capture(
        tester,
        key,
        'overlay-source-${mode.name}-wide-slot-below-threshold',
      );

      await _pumpWideSlot(tester, mode, chrome, key, threshold);
      expect(tester.takeException(), isNull);
      expect(find.text('浮层信息来源'), findsOneWidget);
      await capture(
        tester,
        key,
        'overlay-source-${mode.name}-wide-slot-at-threshold',
      );
    });
  }
}

Future<void> _pumpWideSlot(
  WidgetTester tester,
  AppearanceMode mode,
  InMemoryShellChrome chrome,
  GlobalKey key,
  double maxWidth,
) async {
  await tester.pumpWidget(
    app(
      RepaintBoundary(
        key: key,
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: OverlaySceneSelector(
                  projection: chrome.projection.value.overlay,
                  port: chrome,
                  mode: ShellLayoutMode.wide,
                ),
              ),
            ),
          ),
        ),
      ),
      mode,
    ),
  );
  await tester.pumpAndSettle();
}
