import '../../app/menu_overlay/tools/menu_tools.dart';
import 'menu_browser_favorites.dart';
import 'menu_toolbar_preferences.dart';

const menuToolPreferenceLimit = 64;
final _toolId = RegExp(r'^[a-z][A-Za-z0-9]{0,31}$');

bool isMenuToolId(Object? id) => id is String && _toolId.stringMatch(id) == id;

List<String>? parseMenuToolIds(Object? value, {bool hidden = false}) {
  if (value is! List || value.length > menuToolPreferenceLimit) return null;
  final seen = <String>{};
  for (final id in value) {
    if (!isMenuToolId(id) ||
        (hidden && id == 'hud') ||
        !seen.add(id as String)) {
      return null;
    }
  }
  return List.unmodifiable(seen);
}

List<String> completeMenuToolOrder(Iterable<String> stored) {
  final known = menuToolsById.keys;
  final merged = {...stored, ...known};
  if (merged.length <= menuToolPreferenceLimit) return merged.toList();
  var unknownSlots = menuToolPreferenceLimit - known.length;
  return [
    for (final id in merged)
      if (menuToolsById.containsKey(id) || unknownSlots-- > 0) id,
  ];
}

List<Map<String, Object?>>? parseMenuToolPanels(Object? value) {
  if (value is! List || value.length > menuToolPreferenceLimit) return null;
  final seen = <String>{};
  final panels = <Map<String, Object?>>[];
  for (final panel in value) {
    if (panel is! Map ||
        panel.length != 2 ||
        !isMenuToolId(panel['id']) ||
        !seen.add(panel['id'] as String)) {
      return null;
    }
    final bounds = panel['bounds'];
    if (bounds is! List || bounds.length != 4) return null;
    for (var i = 0; i < 4; i++) {
      final n = bounds[i];
      if (n is! num || !n.isFinite || n.abs() > 1000000 || (i >= 2 && n <= 0)) {
        return null;
      }
    }
    panels.add(Map<String, Object?>.from(panel));
  }
  return panels;
}

final _legacyToolIds = [
  for (final tool in menuTools)
    if (tool.inLegacyPreferences) tool.id,
];
final _legacyPanelIds = {..._legacyToolIds, 'settings'};

/// The public 0.7.3 Dart reader allowed at most nine saved geometries.
const _legacyGeometryLimit = 9;

Map<String, Object?> encodeMenuToolPreferences(
  Map<String, Object?> layout,
  Map<String, Object?> settings,
) {
  final toolbar = settings['toolbar'];
  final tools = <String, Object?>{'version': 1};
  var legacySettings = settings;
  var fullOrder = _legacyToolIds;
  var fullHidden = const <String>[];
  var hasAdditionalTools = false;
  if (toolbar is Map) {
    final order = (toolbar['order'] as List).cast<String>();
    final hidden = (toolbar['hidden'] as List)
        .cast<String>()
        .where((id) => id != 'hud')
        .toList();
    fullOrder = completeMenuToolOrder(order);
    final legacyOrder = fullOrder.where(_legacyToolIds.contains).toList();
    final legacyHidden = hidden.where(_legacyToolIds.contains).toList();
    fullHidden = hidden;
    hasAdditionalTools =
        order.any((id) => !_legacyToolIds.contains(id)) ||
        legacyHidden.length != hidden.length;
    final legacyToolbar = {
      ...toolbar,
      'order': legacyOrder,
      'hidden': legacyHidden,
    }..remove('position');
    if (toolbar['position'] == 'top') tools['toolbarPosition'] = 'top';
    legacySettings = {...settings, 'toolbar': legacyToolbar};
  }
  // D344: the favourites bar is not in the frozen 0.7.3 settings shape.
  if (legacySettings.containsKey('browserFavorites')) {
    tools['browserFavorites'] = legacySettings['browserFavorites'];
    legacySettings = {...legacySettings}..remove('browserFavorites');
  }
  final legacyLayout = {
    'version': 1,
    'panels': _project(
      layout['panels'] as List,
      (row) => (row as Map)['id'] as String,
      'panels',
      tools,
      limit: _legacyGeometryLimit,
    ),
    'open': _project(
      layout['open'] as List,
      (id) => id as String,
      'open',
      tools,
    ),
  };
  if (hasAdditionalTools || tools.length > 1) {
    tools.addAll({'order': fullOrder, 'hidden': fullHidden});
  }
  return {
    'layout': legacyLayout,
    'settings': legacySettings,
    if (tools.length > 1) 'tools': tools,
  };
}

List<Object?> _project(
  List rows,
  String Function(Object?) id,
  String key,
  Map<String, Object?> tools, {
  int limit = menuToolPreferenceLimit,
}) {
  final legacy = <Object?>[], extra = <Object?>[], positions = <int>[];
  for (final (index, row) in rows.indexed) {
    if (_legacyPanelIds.contains(id(row)) && legacy.length < limit) {
      legacy.add(row);
    } else {
      extra.add(row);
      positions.add(index);
    }
  }
  if (extra.isNotEmpty) {
    tools[key] = extra;
    tools[key == 'panels' ? 'panelPositions' : 'openPositions'] = positions;
  }
  return legacy;
}

({Map<String, Object?> layout, Map<String, Object?> settings})?
decodeMenuToolPreferences(Map layout, Map settings, Object? raw) {
  if (raw is! Map ||
      raw['version'] != 1 ||
      raw.keys.any(
        (key) => !const {
          'version',
          'order',
          'hidden',
          'panels',
          'open',
          'panelPositions',
          'openPositions',
          'toolbarPosition',
          'browserFavorites',
        }.contains(key),
      ) ||
      (raw.containsKey('toolbarPosition') &&
          !const {'bottom', 'top'}.contains(raw['toolbarPosition']))) {
    return null;
  }

  final panels = _combine(layout['panels'] as List, raw, 'panels');
  final open = _combine(layout['open'] as List, raw, 'open');
  if (panels == null || open == null) return null;
  final legacyToolbar = settings['toolbar'] as Map?;
  final order = raw.containsKey('order')
      ? parseMenuToolIds(raw['order'])
      : null;
  final hidden = raw.containsKey('hidden')
      ? parseMenuToolIds(raw['hidden'], hidden: true)
      : null;
  if ((raw.containsKey('order') && order == null) ||
      (raw.containsKey('hidden') && hidden == null)) {
    return null;
  }
  final fullOrder = <String>{
    ...?order,
    ...?(legacyToolbar?['order'] as List?)?.cast<String>(),
  };
  if (raw.containsKey('browserFavorites') &&
      MenuBrowserFavorites.parse(raw['browserFavorites']) == null) {
    return null;
  }
  return (
    layout: {'version': 1, 'panels': panels, 'open': open},
    settings: {
      ...Map<String, Object?>.from(settings),
      if (raw.containsKey('browserFavorites'))
        'browserFavorites': raw['browserFavorites'],
      if (order != null || hidden != null || raw.containsKey('toolbarPosition'))
        'toolbar': {
          ...const MenuToolbarPreferences().toMap(),
          ...?legacyToolbar,
          'order': order == null
              ? fullOrder.toList()
              : completeMenuToolOrder(fullOrder),
          'hidden': hidden ?? legacyToolbar?['hidden'] ?? const <String>[],
          if (raw['toolbarPosition'] == 'top') 'position': 'top',
        },
    },
  );
}

List<Object?>? _combine(List legacy, Map tools, String key) {
  final extra = tools.containsKey(key) ? tools[key] : const [];
  if (extra is! List ||
      legacy.length + extra.length > menuToolPreferenceLimit) {
    return null;
  }
  final positionsKey = key == 'panels' ? 'panelPositions' : 'openPositions';
  if (!tools.containsKey(positionsKey)) return [...legacy, ...extra];
  final positions = tools[positionsKey];
  final length = legacy.length + extra.length;
  if (positions is! List ||
      positions.length != extra.length ||
      positions.any(
        (position) => position is! int || position < 0 || position >= length,
      ) ||
      positions.toSet().length != positions.length) {
    return null;
  }
  final byPosition = Map<int, Object?>.fromIterables(
    positions.cast<int>(),
    extra,
  );
  var legacyIndex = 0;
  return [
    for (var i = 0; i < length; i++)
      if (byPosition.containsKey(i)) byPosition[i] else legacy[legacyIndex++],
  ];
}
