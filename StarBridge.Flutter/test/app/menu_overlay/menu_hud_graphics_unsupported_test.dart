import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_header.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_hud_quick_panel.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_hud_session.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_models.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';

import '../../features/friends/social_layout_test.dart' show app, size;
import '../../features/overlay_settings/overlay_graphics_unsupported_test.dart'
    show GraphicsRuntimePort, graphicsRuntime;

const reasonKey = 'menu.hudQuick.graphicsUnsupported';

Widget localized(Widget child, Locale locale) => app(Builder(
  builder: (context) => Localizations.override(
    context: context, locale: locale, child: child,
  ),
));

void main() {
  testWidgets('unsupported toggle does not execute even a runtime read', (tester) async {
    final port = GraphicsRuntimePort();
    final owner = OverlayWorkspaceModule(port);
    await owner.initialize();
    final views = <Map<String, Object?>>[];
    final session = MenuHudSession(owner, null, views.add)..show(true);
    await tester.pump();
    final baseline = List.of(port.actions);
    session.act('toggle', '');
    session.act('toggle', '');
    await tester.pump();
    expect(port.actions, baseline);
    final view = MenuFeatureView.parse(views.last);
    expect(view.graphicsUnsupported, true);
    expect(view.hudEnabled, false);
    expect(view.notice, reasonKey);
    expect(port.actions, isNot(contains(OverlayRuntimeAction.retry)));
    session.dispose();
    owner.dispose();
  });

  testWidgets('unsupported discovered by toggle read blocks open and retry', (tester) async {
    final port = GraphicsRuntimePort()..runtime = graphicsRuntime(state: 'closed');
    final owner = OverlayWorkspaceModule(port);
    await owner.initialize();
    final views = <Map<String, Object?>>[];
    final session = MenuHudSession(owner, null, views.add)..show(true);
    await tester.pump();
    final baseline = port.actions.length;
    port.pendingRead = Completer<OverlayRuntimeSnapshot>();
    session.act('toggle', '');
    await tester.pump();
    port.pendingRead!.complete(graphicsRuntime());
    await tester.pump();
    expect(port.actions.skip(baseline), [OverlayRuntimeAction.getState]);
    expect(MenuFeatureView.parse(views.last).graphicsUnsupported, true);
    expect(views.last['notice'], reasonKey);
    session.dispose();
    owner.dispose();
  });

  for (final locale in [const Locale('zh', 'CN'), const Locale('zh', 'TW'), const Locale('en')]) {
    testWidgets('quick switch has neutral graphics caption in $locale', (tester) async {
      size(tester, const Size(1100, 900));
      final port = GraphicsRuntimePort();
      final owner = OverlayWorkspaceModule(port);
      await owner.initialize();
      final views = <Map<String, Object?>>[];
      final session = MenuHudSession(owner, null, views.add)..show(true);
      await tester.pump();
      final view = MenuFeatureView.parse(views.last);
      var calls = 0;
      await tester.pumpWidget(localized(MenuHudQuickPanel(
        view: view, onAction: (_, _) => calls++,
      ), locale));
      await tester.pumpAndSettle();
      final toggle = tester.widget<StarBridgeSwitch>(
        find.byKey(const ValueKey('menu-hud-quick-toggle')),
      );
      expect(toggle.onChanged, isNull);
      final strings = AppStrings.resolve(locale);
      expect(find.text(strings.text(reasonKey)), findsOneWidget);
      expect(find.text(strings.text('menu.hudQuick.unavailable')), findsNothing);
      final caption = tester.widget<BridgeCaption>(find.byWidgetPredicate(
        (w) => w is BridgeCaption && w.text == strings.text(reasonKey),
      ));
      expect(caption.color, isNull, reason: 'unavailable reason uses neutral ink');
      expect(find.text(reasonKey), findsNothing);
      await tester.tap(find.byKey(const ValueKey('menu-hud-quick-toggle')),
          warnIfMissed: false);
      await tester.pump();
      expect(calls, 0);
      session.dispose();
      owner.dispose();
    });
  }

  testWidgets('header disables HUD with tooltip and unchanged geometry', (tester) async {
    size(tester, const Size(1800, 1000));
    var calls = 0;
    Rect? before, iconBefore;
    for (final unsupported in [false, true]) {
      await tester.pumpWidget(app(MenuBridgeHeader(
        onDismiss: () {}, onHud: () => calls++, hudEnabled: false,
        hudGraphicsUnsupported: unsupported,
      )));
      await tester.pumpAndSettle();
      final finder = find.byKey(const ValueKey('menu-toggle-hud'));
      final icon = find.descendant(of: finder, matching: find.byType(BridgeLabel));
      final action = tester.widget<BridgeMenuAction>(finder);
      if (!unsupported) {
        expect(action.onPressed, isNotNull);
        before = tester.getRect(finder);
        iconBefore = tester.getRect(icon);
      } else {
        expect(action.onPressed, isNull);
        expect(tester.getRect(finder), before);
        expect(tester.getRect(icon), iconBefore);
        final tooltip = tester.widget<StarBridgeTooltip>(find.ancestor(
          of: finder, matching: find.byType(StarBridgeTooltip),
        ));
        expect(tooltip.message, AppStrings.resolve(const Locale('zh', 'CN')).text(reasonKey));
        await tester.tap(finder, warnIfMissed: false);
        await tester.pump();
        expect(calls, 0);
      }
    }
  });

  testWidgets('session reason wires through chrome to disabled header without notice', (tester) async {
    size(tester, const Size(1800, 1000));
    final port = GraphicsRuntimePort();
    final owner = OverlayWorkspaceModule(port);
    await owner.initialize();
    final views = <Map<String, Object?>>[];
    final session = MenuHudSession(owner, null, views.add)..show(true);
    await tester.pump();
    var calls = 0;
    await tester.pumpWidget(app(MenuBridgePreview(
      visible: true, onDismiss: () {},
      onFeatureVisible: (_, _) {},
      onFeatureAction: (_, _, _) => calls++,
      features: {'hud': MenuFeatureView.parse(views.last)},
    )));
    await tester.pumpAndSettle();
    expect(tester.widget<BridgeMenuAction>(
      find.byKey(const ValueKey('menu-toggle-hud')),
    ).onPressed, isNull);
    expect(find.byKey(const ValueKey('menu-hud-notice')), findsNothing);
    expect(find.text(reasonKey), findsNothing);
    expect(calls, 0);
    session.dispose();
    owner.dispose();
  });
}
