import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_exec_hangar_widget.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/platform/window/menu_desktop_widgets.dart';
import 'package:starbridge_flutter/platform/window/menu_exec_hangar_summary.dart';

import '../../_support/idle_timer_probe.dart';
import '../../features/tools/exec_hangar_test.dart' show app, origin;
import 'menu_exec_hangar_widget_test.dart' show SummaryPort;

void main() {
  testWidgets(
    'unavailable hangar stays still while refresh scheduling remains alive',
    (t) async {
      final probe = IdleTimerProbe();
      final port = SummaryPort()
        ..value = MenuExecHangarSummary(
          origin,
          false,
          null,
          const [],
          const [],
        );
      await probe.run(() async {
        await t.pumpWidget(
          app(
            MenuExecHangarWidget(
              port: port,
              preferences: const MenuDesktopWidgets(),
              editing: false,
              onOpen: () {},
              onEdit: () {},
              onChanged: (_, _) {},
            ),
            const Locale('en'),
            AppearanceMode.dark,
          ),
        );
        await t.pumpAndSettle();
        final card = find.byKey(const Key('menu-hangar-widget'));
        final before = t.widget(card);
        await t.pump(const Duration(seconds: 1));
        expect(identical(t.widget(card), before), isTrue);
        expect(
          probe.active(const Duration(seconds: 1)),
          1,
          reason: 'Keep the existing read budget even with no countdown.',
        );
        await t.pumpWidget(const SizedBox());
      });
    },
  );
}
