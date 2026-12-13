import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_hud_placement_bars.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';

void main() {
  testWidgets('placement greys out the module opacity tools with a reason', (
    tester,
  ) async {
    final squads = OverlayWorkspaceLayoutItem.fromMap({
      'key': 'Squads',
      'x': 0.0,
      'y': 0.0,
      'width': 0.2,
      'height': 0.1,
      'horizontalAnchor': 'Left',
      'verticalAnchor': 'Middle',
      'isLocked': false,
      'textOpacity': 1.0,
      'backgroundOpacity': 0.35,
      'decorationOpacity': 1.0,
    });
    for (final canSetOpacity in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: MenuHudModuleTools(
              text: (key, [args = const {}]) => key.split('.').last,
              moduleKey: 'Squads',
              item: squads,
              opacityOpen: true,
              canSetOpacity: canSetOpacity,
              onLock: () {},
              onOpacityOpen: () {},
              onOpacity: (_, _) {},
              onReset: () {},
              onHide: () {},
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('menu-hud-place-lock')), findsOneWidget);
      // greyed out with the reason, never hidden
      expect(
        find.byKey(const ValueKey('menu-hud-place-opacity')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<MenuHudBarButton>(
              find.byKey(const ValueKey('menu-hud-place-opacity')),
            )
            .onPressed,
        canSetOpacity ? isNotNull : isNull,
      );
      expect(
        find.byKey(const ValueKey('menu-hud-place-opacity-reason')),
        canSetOpacity ? findsNothing : findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('menu-hud-place-opacity-panel')),
        canSetOpacity ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('the toolbar grip is a labelled 32 px target that drags', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var drags = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MenuHudPlacementToolbar(
            text: (key, [args = const {}]) => key.split('.').last,
            presetName: 'P',
            changed: false,
            grid: true,
            align: false,
            canUndo: false,
            canRedo: false,
            hidden: const {},
            hiddenOpen: false,
            busy: false,
            onDrag: (_) => drags++,
            onGrid: () {},
            onAlign: () {},
            onUndo: () {},
            onRedo: () {},
            onHiddenOpen: () {},
            onShow: (_) {},
            onCancel: () {},
            onDone: () {},
          ),
        ),
      ),
    );
    final grip = find.byKey(const ValueKey('menu-hud-place-toolbar-grip'));
    final size = tester.getSize(grip);
    expect(size.width, greaterThanOrEqualTo(32));
    expect(size.height, greaterThanOrEqualTo(32));
    expect(find.bySemanticsLabel('moveToolbar'), findsOneWidget);
    // Away from the icon, near the grip's edge, still grabs.
    final edge = tester.getTopLeft(grip) + const Offset(3, 3);
    await tester.dragFrom(edge, const Offset(30, 0));
    expect(drags, greaterThan(0));
    expect(find.text('✓ grid'), findsOneWidget);
    expect(find.text('align'), findsOneWidget);
  });
}
