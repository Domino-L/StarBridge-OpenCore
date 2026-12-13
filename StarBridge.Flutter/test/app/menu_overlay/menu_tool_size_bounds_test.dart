import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_panel_specs.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tool_size_bounds.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tools.dart';

void main() {
  const cases = [
    (
      Size(1280, 720),
      Rect.fromLTWH(28, 88, 360, 472),
      Rect.fromLTWH(230, 64, 820, 496),
      Rect.fromLTWH(50, 60, 1180, 600),
    ),
    (
      Size(1920, 1080),
      Rect.fromLTWH(28, 88, 360, 832),
      Rect.fromLTWH(550, 64, 820, 600),
      Rect.fromLTWH(370, 160, 1180, 760),
    ),
    (
      Size(1024, 640),
      Rect.fromLTWH(28, 88, 360, 392),
      Rect.fromLTWH(102, 64, 820, 416),
      Rect.fromLTWH(24, 20, 976, 600),
    ),
    (
      Size(300, 300),
      Rect.fromLTWH(28, 88, 360, 240),
      Rect.fromLTWH(-10, 64, 320, 240),
      Rect.fromLTWH(-300, -150, 900, 600),
    ),
  ];

  for (final (viewport, small, medium, large) in cases) {
    test('size tiers at ${viewport.width} x ${viewport.height}', () {
      expect(menuToolSizeBounds(MenuToolSize.small, viewport), small);
      expect(menuToolSizeBounds(MenuToolSize.medium, viewport), medium);
      expect(menuToolSizeBounds(MenuToolSize.large, viewport), large);
    });
  }

  test(
    'tools and settings use the declared tier with a 1280 x 720 fallback',
    () {
      final specs = menuBridgePanelSpecs(
        hasHangar: true,
        hasLocalTools: true,
        hasFeatures: true,
        profileIds: const ['profile1'],
        relayPages: const {'marketplace', 'officialFleet'},
      );
      final byId = {for (final spec in specs) spec.id: spec};
      const sizes = {
        'friends': MenuToolSize.small,
        'browser': MenuToolSize.medium,
        'screenshot': MenuToolSize.medium,
        'image': MenuToolSize.medium,
        'execHangar': MenuToolSize.medium,
        'rooms': MenuToolSize.medium,
        'hud': MenuToolSize.medium,
        'settings': MenuToolSize.medium,
        'marketplace': MenuToolSize.large,
        'officialFleet': MenuToolSize.large,
      };
      for (final entry in sizes.entries) {
        final spec = byId[entry.key]!;
        expect(
          spec.initialBounds,
          menuToolSizeBounds(entry.value, const Size(1280, 720)),
          reason: entry.key,
        );
        expect(
          spec.viewportBounds!(const Size(1920, 1080)),
          menuToolSizeBounds(entry.value, const Size(1920, 1080)),
          reason: entry.key,
        );
      }
      expect(
        byId['profile1']!.initialBounds,
        const Rect.fromLTWH(108, 132, 900, 620),
      );
      expect(byId['profile1']!.viewportBounds, isNull);
    },
  );

  test(
    'organization keeps its wider relay page and uses medium for legacy',
    () {
      final organization = menuToolsById['organizations']!;
      expect(organization.size, MenuToolSize.large);
      expect(organization.boundsOverride, isNotNull);
      final relayed = menuBridgePanelSpecs(
        hasHangar: false,
        hasLocalTools: false,
        hasFeatures: true,
        profileIds: const [],
        relayPages: const {'organizations'},
      ).singleWhere((panel) => panel.id == 'organizations');
      expect(relayed.minimumSize, const Size(900, 600));
      expect(relayed.initialBounds, const Rect.fromLTWH(24, 60, 1232, 600));
      expect(
        relayed.viewportBounds!(const Size(1920, 1080)),
        const Rect.fromLTWH(230, 140, 1460, 800),
      );
      expect(
        relayed.viewportBounds!(const Size(1024, 640)),
        const Rect.fromLTWH(24, 20, 976, 600),
      );

      final legacy = menuBridgePanelSpecs(
        hasHangar: false,
        hasLocalTools: false,
        hasFeatures: true,
        profileIds: const [],
      ).singleWhere((panel) => panel.id == 'organizations');
      expect(legacy.minimumSize, const Size(320, 200));
      expect(legacy.initialBounds, const Rect.fromLTWH(230, 64, 820, 496));
      expect(
        legacy.viewportBounds!(const Size(1024, 640)),
        const Rect.fromLTWH(102, 64, 820, 416),
      );
    },
  );

  test('comms keeps its two-column geometry across viewports', () {
    final comms = menuToolsById['comms']!;
    expect(comms.size, MenuToolSize.small);
    expect(comms.boundsOverride, isNotNull);
    final spec = menuBridgePanelSpecs(
      hasHangar: false,
      hasLocalTools: false,
      hasComms: true,
      profileIds: const [],
    ).singleWhere((panel) => panel.id == 'comms');
    expect(spec.minimumSize, const Size(320, 180));
    expect(spec.initialBounds, const Rect.fromLTWH(48, 88, 980, 544));
    expect(
      spec.viewportBounds!(const Size(1920, 1080)),
      const Rect.fromLTWH(48, 88, 980, 680),
    );
    expect(
      spec.viewportBounds!(const Size(1024, 640)),
      const Rect.fromLTWH(48, 88, 928, 464),
    );
    expect(
      spec.viewportBounds!(const Size(300, 300)),
      const Rect.fromLTWH(48, 88, 320, 240),
    );
  });
  test('comms without live data keeps the fixed 0.7.3 preview size', () {
    final spec = menuBridgePanelSpecs(
      hasHangar: false,
      hasLocalTools: false,
      profileIds: const [],
    ).singleWhere((panel) => panel.id == 'comms');
    expect(spec.initialBounds, const Rect.fromLTWH(408, 136, 460, 480));
    expect(spec.viewportBounds, isNull);
  });
}
