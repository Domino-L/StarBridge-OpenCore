// 12-03 feedback 8 (D571): toggling a switch on General settings made the
// page jump. The saving line was inserted above every switch and removed
// again when the save finished, and every switch remounted while disabled.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences_projection.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3de_flows_test.dart'
    show SettingsFixture, activate, frames;
import '../friends/social_layout_test.dart' show loadFonts;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    testWidgets('$suite switch save keeps the page still', (t) async {
      final h = SettingsFixture();
      try {
        await h.mount(t, suite);
        final target = find.byKey(const Key('general-reduce-motion'));
        await t.ensureVisible(target);
        await t.pump();
        final before = t.getRect(target);
        final element = t.element(target);

        await activate(t, 'pointer', 'general-reduce-motion');
        await frames(t);
        expect(
          h.owner.projection.value.operation,
          AppPreferencesOperation.saving,
        );
        expect(t.getRect(target), before, reason: 'no shift while saving');
        expect(
          identical(t.element(target), element),
          isTrue,
          reason: 'the switch is not remounted while disabled',
        );

        h.store.accept();
        await t.pumpAndSettle();
        expect(t.getRect(target), before, reason: 'no shift after saving');
        expect(t.takeException(), isNull);
      } finally {
        await h.close(t);
      }
    });
  }
}
