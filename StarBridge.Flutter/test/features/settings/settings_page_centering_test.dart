import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

/// Settings column: at most [settingsContentMaxWidth] wide and centred in the
/// space right of the rail; narrow panes keep the page padding on both sides.
void main() {
  const probe = Key('settings-centering-probe');

  Future<Rect> column(
    WidgetTester t,
    double width, {
    bool embedded = false,
  }) async {
    size(t, Size(width, 800));
    await t.pumpWidget(
      scopedApp(
        Scaffold(
          body: SettingsPageLayout(
            title: '常规',
            description: '说明',
            embedded: embedded,
            children: const [SizedBox(key: probe, height: 40)],
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pump();
    return t.getRect(find.byKey(probe));
  }

  for (final width in const [1825.0, 1105.0, 860.0]) {
    testWidgets('${width.toInt()} wide pane centres the column', (t) async {
      for (final embedded in const [false, true]) {
        final rect = await column(t, width, embedded: embedded);
        expect(rect.width, settingsContentMaxWidth);
        expect(rect.center.dx, closeTo(width / 2, 0.5));
        final title = t.getRect(find.text('常规'));
        expect(title.left, rect.left, reason: '标题和内容列左边对齐');
      }
    });
  }

  testWidgets('narrow pane keeps padding on both sides', (t) async {
    final rect = await column(t, 700);
    expect(rect.left, settingsPagePadding.start);
    expect(rect.right, 700 - settingsPagePadding.end);
  });
}
