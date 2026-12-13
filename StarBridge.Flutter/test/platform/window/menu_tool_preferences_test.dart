import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_layout_sync.dart';
import 'package:starbridge_flutter/platform/window/menu_toolbar_preferences.dart';
import 'package:starbridge_flutter/platform/window/menu_window_preferences.dart';

import '../../_support/menu_toolbar_preferences_073.dart';
import '../../_support/menu_window_preferences_073.dart';

const _extra = ['newTool', 'otherTool', 'nextTool', 'extraTool'];
final _legacy = MenuToolbarPreferences073.ids;
final _legacyOrder = ['browser', ..._legacy.where((id) => id != 'browser')];

Map<String, Object?> _panel(String id) => {
  'id': id,
  'bounds': [3, 4, 800, 500],
};

Map<String, Object?> _document({
  int legacyCount = 11,
  Map<String, Object?>? tools,
}) => {
  'revision': 7,
  'layout': {
    'version': 1,
    'panels': [_panel('friends')],
    'open': ['friends', 'settings'],
  },
  'settings': {
    'showClock': false,
    'showContext': true,
    'dimming': .5,
    'restoreDesktop': true,
    'toolbar': {
      'order': _legacyOrder.take(legacyCount).toList(),
      'hidden': ['image'],
      'density': 'compact',
      'labels': 'iconsOnly',
    },
  },
  'tools': ?tools,
};

MenuToolbarPreferences _toolbar(MenuWindowPreferences value) =>
    MenuToolbarPreferences.parse(value.settings['toolbar'])!;

void main() {
  test('toolbar cap keeps every known id and drops trailing unknown ids', () {
    final unknown = List.generate(54, (i) => 'futureTool$i');
    final document = _document();
    final settings = document['settings'] as Map;
    final toolbar = settings['toolbar'] as Map;
    toolbar['order'] = unknown;
    final expected = [...unknown.take(53), ..._legacy];
    expect(MenuToolbarPreferences.parse(toolbar)!.order, expected);
    final read = MenuWindowPreferences.parse(document)!;
    expect(_toolbar(read).order, expected);
    expect(
      _toolbar(MenuWindowPreferences.parse(read.toMap())!).order,
      expected,
    );

    toolbar['order'] = ['browser', unknown.last];
    document['tools'] = {'version': 1, 'order': unknown.take(53).toList()};
    expect(_toolbar(MenuWindowPreferences.parse(document)!).order, [
      ...unknown.take(53),
      'browser',
      ..._legacy.where((id) => id != 'browser'),
    ]);
  });

  test('0.7.3 edits win after resaving the projected document', () {
    final panels = _legacy.take(10).map(_panel).toList();
    final document =
        _document(
            tools: {
              'version': 1,
              'order': [_extra.first, ..._legacyOrder],
              'hidden': [_extra.first, 'image'],
              'panels': [_panel(_extra.first)],
              'open': [_extra.first],
            },
          )
          ..['layout'] = {
            'version': 1,
            'panels': panels,
            'open': ['friends'],
          };
    final current = MenuWindowPreferences.parse(document)!;
    expect(current.layout['panels'], hasLength(11));
    expect(current.layout['open'], contains(_extra.first));
    final old = MenuWindowPreferences073.parse(jsonDecode(current.encode()))!;
    final oldToolbar = MenuToolbarPreferences073.parse(
      old.settings['toolbar'],
    )!;
    expect(oldToolbar.order, _legacyOrder);
    final editedOrder = [
      'image',
      ...oldToolbar.order.where((id) => id != 'image'),
    ];
    final edited = MenuWindowPreferences073(old.revision + 1, old.layout, {
      ...old.settings,
      'toolbar': {
        ...oldToolbar.toMap(),
        'order': editedOrder,
        'hidden': ['browser'],
      },
    });
    final legacyWire = edited.toMap();
    expect(legacyWire, isNot(contains('tools')));
    expect(MenuWindowPreferences073.parse(legacyWire), isNotNull);
    final reopened = MenuWindowPreferences.parse(legacyWire)!;
    expect(_toolbar(reopened).order, editedOrder);
    expect(_toolbar(reopened).hidden, ['browser']);
    expect(reopened.layout['panels'], panels.take(9).toList());
    expect(reopened.layout['open'], ['friends']);
    expect(reopened.toMap(), isNot(contains('tools')));
  });

  test(
    '0.7.3 and 0.7.2 orders produce the same toolbar and layout as before',
    () {
      for (final count in [11, 8]) {
        final doc = _document(legacyCount: count);
        final before = MenuWindowPreferences073.parse(doc)!;
        final oldToolbar = MenuToolbarPreferences073.parse(
          before.settings['toolbar'],
        )!;
        final now = MenuWindowPreferences.parse(doc)!;
        expect(now.layout, before.layout);
        expect(_toolbar(now).toMap(), oldToolbar.toMap());
        expect(now.toMap(), isNot(contains('tools')));
        expect(MenuWindowPreferences073.parse(now.toMap()), isNotNull);
      }
    },
  );

  test(
    'new writes retain four unknown tools while 0.7.3 reads its projection',
    () {
      final doc = _document(
        tools: {
          'version': 1,
          'order': [_legacyOrder.first, ..._extra, ..._legacyOrder.skip(1)],
          'hidden': [_extra.first, 'image'],
          'panels': [_panel(_extra.first)],
          'panelPositions': [0],
          'open': [_extra.first, _extra.last],
          'openPositions': [0, 2],
        },
      );
      final now = MenuWindowPreferences.parse(doc)!;
      final wire = jsonDecode(now.encode()) as Map;
      final old = MenuWindowPreferences073.parse(wire)!;
      final oldToolbar = MenuToolbarPreferences073.parse(
        old.settings['toolbar'],
      )!;
      expect(oldToolbar.order, _legacyOrder);
      expect(oldToolbar.hidden, ['image']);
      expect(old.layout, _document()['layout']);
      final saved = MenuWindowPreferences.parse(wire)!;
      expect(saved.layout, now.layout);
      expect(_toolbar(saved).toMap(), _toolbar(now).toMap());
      expect(_toolbar(saved).order.skip(1).take(4), _extra);

      final withWorkspaceChange = MenuWindowPreferences.parse(
        jsonDecode(
          MenuLayoutSync.payload(saved, {
            'version': 1,
            'panels': [_panel('settings')],
            'open': ['settings'],
          }),
        ),
      )!;
      expect(withWorkspaceChange.layout['open'], [
        _extra.first,
        'settings',
        _extra.last,
      ]);
      expect(withWorkspaceChange.layout['panels'], [
        _panel(_extra.first),
        _panel('settings'),
      ]);
      expect(_toolbar(withWorkspaceChange).hidden, [_extra.first, 'image']);
    },
  );

  test(
    'tools fields take priority independently and omitted fields fall back',
    () {
      final absent = _toolbar(MenuWindowPreferences.parse(_document())!);
      final partial = _toolbar(
        MenuWindowPreferences.parse(
          _document(
            tools: {
              'version': 1,
              'order': ['hud', _extra.first],
            },
          ),
        )!,
      );
      final present = _toolbar(
        MenuWindowPreferences.parse(
          _document(tools: {'version': 1, 'hidden': <String>[]}),
        )!,
      );
      expect(absent.order, _legacyOrder);
      expect(absent.hidden, ['image']);
      expect(partial.order, [
        'hud',
        _extra.first,
        ..._legacyOrder.where((id) => id != 'hud'),
      ]);
      expect(partial.hidden, absent.hidden);
      expect(present.order, absent.order);
      expect(present.hidden, isEmpty);
    },
  );

  test('format validation accepts unknown ids and rejects invalid values', () {
    for (final invalid in [
      ['Bad'],
      ['abc\n'],
      [List.filled(33, 'a').join()],
      ['with-dash'],
      ['a', 'a'],
      List.generate(65, (index) => 'other$index'),
    ]) {
      expect(
        MenuWindowPreferences.parse(
          _document(tools: {'version': 1, 'order': invalid}),
        ),
        isNull,
      );
    }
    for (final extra in [
      {
        'hidden': ['hud'],
      },
      {
        'open': ['friends'],
      },
      {
        'panels': [_panel('friends')],
      },
      {
        'open': [_extra.first],
        'openPositions': [3],
      },
    ]) {
      expect(
        MenuWindowPreferences.parse(_document(tools: {'version': 1, ...extra})),
        isNull,
      );
    }

    final direct = _document()
      ..['layout'] = {
        'version': 1,
        'panels': _extra.map(_panel).toList(),
        'open': _extra,
      };
    final full = MenuWindowPreferences.parse(direct)!;
    expect(MenuWindowPreferences.parse(full.toMap())!.layout, full.layout);
  });

  test('legacy layout capacity does not lose additional valid geometry', () {
    final document = _document()
      ..['layout'] = {
        'version': 1,
        'panels': [..._legacy, 'settings'].map(_panel).toList(),
        'open': <String>[],
      };
    final now = MenuWindowPreferences.parse(document)!;
    final wire = now.toMap();
    expect(
      MenuWindowPreferences073.parse(wire)!.layout['panels'],
      hasLength(9),
    );
    expect(MenuWindowPreferences.parse(wire)!.layout, now.layout);
  });
  test('workspace write-back at the cap keeps known windows (R2 P1)', () {
    final unknown = [for (var i = 0; i < 63; i++) 'future$i'];
    final saved = MenuWindowPreferences(
      1,
      {
        'version': 1,
        'panels': [],
        'open': ['friends', ...unknown],
      },
      {...MenuWindowPreferences.defaults.settings, 'restoreAfterRestart': true},
    );
    expect(MenuWindowPreferences.parse(saved.toMap()), isNotNull);
    final next = saved.withWorkspaceLayout({
      'version': 1,
      'panels': [
        {
          'id': 'friends',
          'bounds': [40, 20, 340, 500],
        },
      ],
      'open': ['friends', 'settings'],
    });
    final open = next.layout['open'] as List;
    expect(open, hasLength(64));
    expect(open, containsAll(['friends', 'settings']));
    expect(
      open.where((id) => (id as String).startsWith('future')),
      hasLength(62),
    );
    expect((next.layout['panels'] as List).single, {
      'id': 'friends',
      'bounds': [40, 20, 340, 500],
    });
    expect(MenuWindowPreferences.parse(next.toMap()), isNotNull);
  });

  test(
    'D378 toolbar position travels in tools; 0.7.3 still reads the file',
    () {
      final current = MenuWindowPreferences.parse(_document())!;
      expect(_toolbar(current).position, 'bottom');
      final top = MenuWindowPreferences(current.revision, current.layout, {
        ...current.settings,
        'toolbar': _toolbar(current).copyWith(position: 'top').toMap(),
      });
      final wire = jsonDecode(top.encode()) as Map<String, Object?>;
      final legacyToolbar =
          (wire['settings'] as Map<String, Object?>)['toolbar'] as Map;
      expect(legacyToolbar, isNot(contains('position')));
      expect((wire['tools'] as Map)['toolbarPosition'], 'top');
      final old = MenuWindowPreferences073.parse(wire);
      expect(old, isNotNull);
      expect(
        MenuToolbarPreferences073.parse(old!.settings['toolbar']),
        isNotNull,
      );
      final reopened = MenuWindowPreferences.parse(wire)!;
      expect(_toolbar(reopened).position, 'top');
      expect(_toolbar(reopened).order, _toolbar(current).order);
      // Back to the bottom: nothing extra is written.
      final bottom = MenuWindowPreferences(reopened.revision, reopened.layout, {
        ...reopened.settings,
        'toolbar': _toolbar(reopened).copyWith(position: 'bottom').toMap(),
      });
      expect(jsonDecode(bottom.encode()), isNot(contains('tools')));
      expect(
        MenuWindowPreferences.parse(
          _document(tools: {'version': 1, 'toolbarPosition': 'left'}),
        ),
        isNull,
      );
      expect(
        MenuToolbarPreferences.parse({
          ..._toolbar(current).toMap(),
          'position': 'middle',
        }),
        isNull,
      );
    },
  );
}
