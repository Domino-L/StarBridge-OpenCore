import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3fk_source_test.dart'
    show SourcePort, sourceFrames, sourceProjection, sourceView;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

/// 12-03 feedback 4: a locked overlay source stays a grey, disabled control,
/// but clicking it shows why instead of doing nothing.
void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    testWidgets('$suite locked source answers a click with its reason', (
      t,
    ) async {
      size(t, const Size(1000, 850));
      final port = SourcePort();
      port.owner.replace(
        port.projection.value.copyWith(
          overlay: sourceProjection.copyWith(
            canChange: false,
            fallbackReasonKey: 'overlay.hostUnavailable',
          ),
        ),
      );
      await t.pumpWidget(sourceView(port, suite));
      await sourceFrames(t);
      expect(find.byType(SnackBar), findsNothing);

      await t.tap(find.byKey(const Key('overlay-scene-selector-locked')));
      await sourceFrames(t);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Native Host'), findsWidgets);
      expect(port.calls, isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('$suite locked reason is reachable by reader and keyboard', (
      t,
    ) async {
      size(t, const Size(1000, 850));
      final semantics = t.ensureSemantics();
      final port = SourcePort();
      port.owner.replace(
        port.projection.value.copyWith(
          overlay: sourceProjection.copyWith(
            canChange: false,
            fallbackReasonKey: 'overlay.hostUnavailable',
          ),
        ),
      );
      await t.pumpWidget(sourceView(port, suite));
      await sourceFrames(t);
      final locked = find.byKey(const Key('overlay-scene-selector-locked'));
      // Readers hear the reason as the disabled control's hint.
      final data = t
          .getSemantics(find.bySemanticsLabel(RegExp('Auto source')))
          .getSemanticsData();
      expect(data.hint, contains('Native Host'));

      // Keyboard: Tab reaches the locked control and Enter explains it.
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await sourceFrames(t, 2);
      expect(
        Focus.of(
          t.element(
            find
                .descendant(of: locked, matching: find.byType(GestureDetector))
                .first,
          ),
        ).hasFocus,
        isTrue,
        reason: 'Tab reaches the locked control',
      );
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await sourceFrames(t);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(port.calls, isEmpty);
      semantics.dispose();
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('$suite changeable source has no locked wrapper', (t) async {
      size(t, const Size(1000, 850));
      final port = SourcePort();
      await t.pumpWidget(sourceView(port, suite));
      await sourceFrames(t);
      expect(
        find.byKey(const Key('overlay-scene-selector-locked')),
        findsNothing,
      );
      await t.pumpWidget(const SizedBox());
    });
  }
}
