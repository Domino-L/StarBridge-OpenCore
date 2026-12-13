// Parser copied from 54df1082 (0.7.3).
import 'package:flutter/foundation.dart' show listEquals;

/// Local presentation only. Tool visibility never grants or revokes authority.
final class MenuToolbarPreferences073 {
  const MenuToolbarPreferences073({
    this.order = ids,
    this.hidden = const [],
    this.density = 'standard',
    this.labels = 'auto',
    this.showUnreadBadges = true,
  });
  static const ids = [
    'hud',
    'organizations',
    'friends',
    'comms',
    'rooms',
    'screenshot',
    'image',
    'browser',
    'execHangar',
    'marketplace',
    'officialFleet',
  ];

  /// Tools added after a saved order was written, oldest first; the missing
  /// ones are always the newest, and they join at its end.
  static const _addedLater = ['execHangar', 'marketplace', 'officialFleet'];
  final List<String> order, hidden;
  final String density, labels;
  final bool showUnreadBadges;
  static MenuToolbarPreferences073? parse(Object? raw) {
    if (raw == null) return const MenuToolbarPreferences073();
    if (raw is! Map ||
        (raw.length != 4 && raw.length != 5) ||
        raw.keys.any(
          (key) => !const {
            'order',
            'hidden',
            'density',
            'labels',
            'showUnreadBadges',
          }.contains(key),
        ) ||
        (raw.containsKey('showUnreadBadges') &&
            raw['showUnreadBadges'] is! bool) ||
        raw['order'] is! List ||
        raw['hidden'] is! List ||
        !const {
          'compact',
          'standard',
          'comfortable',
        }.contains(raw['density']) ||
        !const {'auto', 'iconsOnly'}.contains(raw['labels'])) {
      return null;
    }
    final order = raw['order'] as List, hidden = raw['hidden'] as List;
    final added = [
      for (final id in _addedLater)
        if (!order.contains(id)) id,
    ];
    if (order.length + added.length != ids.length ||
        !listEquals(
          added,
          _addedLater.sublist(_addedLater.length - added.length),
        ) ||
        order.toSet().length != order.length ||
        order.any((id) => !ids.contains(id)) ||
        hidden.length >= ids.length ||
        hidden.toSet().length != hidden.length ||
        hidden.any((id) => id == 'hud' || !ids.contains(id))) {
      return null;
    }
    return MenuToolbarPreferences073(
      order: List<String>.unmodifiable([...order, ...added]),
      hidden: List<String>.unmodifiable(hidden),
      density: raw['density'] as String,
      labels: raw['labels'] as String,
      showUnreadBadges: raw['showUnreadBadges'] as bool? ?? true,
    );
  }

  Map<String, Object?> toMap() => {
    'order': order,
    'hidden': hidden,
    'density': density,
    'labels': labels,
    'showUnreadBadges': showUnreadBadges,
  };
  MenuToolbarPreferences073 copyWith({
    List<String>? order,
    List<String>? hidden,
    String? density,
    String? labels,
    bool? showUnreadBadges,
  }) => MenuToolbarPreferences073(
    order: order ?? this.order,
    hidden: hidden ?? this.hidden,
    density: density ?? this.density,
    labels: labels ?? this.labels,
    showUnreadBadges: showUnreadBadges ?? this.showUnreadBadges,
  );
}
