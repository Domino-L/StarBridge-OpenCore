import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_panel_geometry.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_workspace_controller.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tool_retired_defaults.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tool_size_bounds.dart';

const _viewport = Size(1280, 720);
const _origin = Offset(230, 64);
const _step = Offset(24, 24);

List<MenuPanelSpec> _specs() => [
  for (final id in ['a', 'b', 'c'])
    menuToolPanelSpec(
      id: id,
      size: MenuToolSize.medium,
      minimumSize: const Size(320, 200),
    ),
];

void main() {
  late MenuWorkspaceController workspace;
  late Object scope;

  setUp(() {
    scope = Object();
    workspace = MenuWorkspaceController(scope: scope, panels: _specs());
    addTearDown(workspace.dispose);
  });

  Offset origin(String id) => workspace.boundsFor(id, _viewport).topLeft;

  test('three first opens cascade and export only their open order', () {
    workspace.updateViewport(_viewport);
    workspace
      ..open('a')
      ..open('b')
      ..open('c');
    expect(origin('a'), _origin);
    expect(origin('b'), _origin + _step);
    expect(origin('c'), _origin + _step * 2);
    expect(workspace.exportLayout(), {
      'version': 1,
      'panels': [],
      'open': ['a', 'b', 'c'],
    });
    workspace.activate('b');
    expect(origin('b'), _origin + _step);
  });

  test(
    'saved position wins and closing a transient window allows recalculation',
    () {
      workspace.updateViewport(_viewport);
      workspace
        ..open('a')
        ..open('b');
      final first = workspace.openPanels.first;
      expect(origin('b'), _origin + _step);
      workspace.moveTo(first, const Offset(60, 50), _viewport, snap: false);
      workspace
        ..close('b')
        ..open('b');
      expect(origin('b'), _origin);

      workspace.moveTo(
        workspace.openPanels.last,
        const Offset(60, 50),
        _viewport,
        snap: false,
      );
      workspace
        ..close('b')
        ..open('b');
      expect(origin('b'), const Offset(60, 50));
      expect(workspace.exportLayout()['panels'], [
        {
          'id': 'a',
          'bounds': [60.0, 50.0, 820.0, 496.0],
        },
        {
          'id': 'b',
          'bounds': [60.0, 50.0, 820.0, 496.0],
        },
      ]);
    },
  );

  test('resizing a cascaded window makes its current origin persistent', () {
    workspace.updateViewport(_viewport);
    workspace
      ..open('a')
      ..open('b');
    workspace.resizeTo(
      workspace.openPanels.last,
      const Size(700, 500),
      _viewport,
    );
    expect(workspace.exportLayout()['panels'], [
      {
        'id': 'b',
        'bounds': [254.0, 88.0, 700.0, 500.0],
      },
    ]);
  });

  test(
    'reset, unregister, and scope change clear the transient placements',
    () {
      workspace.updateViewport(_viewport);
      workspace
        ..open('a')
        ..open('b')
        ..resetPlacements();
      expect(origin('b'), _origin);
      workspace
        ..close('b')
        ..open('b');
      expect(origin('b'), _origin + _step);
      workspace.reconcile(
        scope: scope,
        panels: _specs().where((p) => p.id != 'b'),
      );
      workspace.reconcile(scope: scope, panels: _specs());
      expect(origin('b'), _origin);
      workspace.open('b');
      expect(origin('b'), _origin + _step);
      workspace.reconcile(scope: Object(), panels: _specs());
      expect(origin('b'), _origin);
    },
  );

  test('opening before any viewport is reported keeps the tier origins', () {
    workspace
      ..open('a')
      ..open('b')
      ..updateViewport(_viewport);
    expect(origin('a'), _origin);
    expect(origin('b'), _origin);
  });

  test('restore reopens saved and default origins without cascading', () {
    workspace.updateViewport(_viewport);
    workspace
      ..open('a')
      ..open('b');
    expect(origin('b'), _origin + _step);
    expect(
      workspace.restoreLayout(
        {
          'version': 1,
          'panels': [
            {
              'id': 'a',
              'bounds': [230, 96, 500, 400],
            },
          ],
          'open': ['a', 'b', 'c'],
        },
        lease: workspace.captureLayoutLease(),
        reopenPanels: true,
      ),
      isTrue,
    );
    expect(workspace.openPanels.map((lease) => lease.id), ['a', 'b', 'c']);
    expect(
      workspace.boundsFor('a', _viewport),
      const Rect.fromLTWH(230, 96, 500, 400),
    );
    expect(origin('b'), _origin);
    expect(origin('c'), _origin);
  });

  test(
    'cascade wraps into the next column and keeps the title bar visible',
    () {
      const viewport = Size(140, 130);
      const initial = Rect.fromLTWH(8, 58, 80, 100);
      final second = MenuPanelGeometry.cascade(initial, viewport, [
        initial.topLeft,
      ]);
      expect(second.topLeft, const Offset(32, 82));
      final third = MenuPanelGeometry.cascade(initial, viewport, [
        initial.topLeft,
        second.topLeft,
      ]);
      expect(third.topLeft, const Offset(32, 58));
      for (final rect in [second, third]) {
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(viewport.width));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.top + 48, lessThanOrEqualTo(viewport.height));
      }
    },
  );

  test('a full-width window cascades down when no column fits', () {
    const viewport = Size(820, 720);
    workspace.updateViewport(viewport);
    workspace
      ..open('a')
      ..open('b');
    expect(workspace.boundsFor('b', viewport).topLeft, const Offset(0, 88));
  });

  test('cascade uses the 32nd candidate if all attempts collide', () {
    const initial = Rect.fromLTWH(10, 10, 320, 240);
    final occupied = List.generate(
      32,
      (i) => initial.topLeft + _step * i.toDouble(),
    );
    final placed = MenuPanelGeometry.cascade(
      initial,
      const Size(2000, 2000),
      occupied,
    );
    expect(placed.topLeft, occupied.last);
  });

  test('unmoved default rectangles do not pin windows', () {
    final restored = MenuWorkspaceController(
      scope: scope,
      panels: [
        menuToolPanelSpec(
          id: 'friends',
          size: MenuToolSize.small,
          minimumSize: const Size(300, 300),
        ),
        menuToolPanelSpec(
          id: 'browser',
          size: MenuToolSize.medium,
          minimumSize: const Size(320, 200),
        ),
      ],
      retiredDefaults: menuToolRetiredDefaults,
    );
    addTearDown(restored.dispose);
    expect(
      restored.restoreLayout({
        'version': 1,
        'panels': [
          {
            'id': 'friends',
            'bounds': [28, 112, 340, 550],
          },
          {
            'id': 'browser',
            'bounds': [140, 150, 820, 560],
          },
        ],
        'open': <String>[],
      }, lease: restored.captureLayoutLease()),
      isTrue,
    );
    expect(
      restored.boundsFor('friends', _viewport),
      const Rect.fromLTWH(28, 88, 360, 472),
      reason: 'the 0.7.3 default is not a user choice; the small tier applies',
    );
    expect(
      restored.boundsFor('browser', _viewport),
      const Rect.fromLTWH(140, 150, 820, 560),
      reason: 'a moved window keeps its saved bounds',
    );
    expect(restored.exportLayout()['panels'], [
      {
        'id': 'browser',
        'bounds': [140.0, 150.0, 820.0, 560.0],
      },
    ]);
  });
}
