import '../../app/menu_overlay/tools/menu_tools.dart';
import 'menu_tool_preferences_wire.dart';

/// Local presentation only. Tool visibility never grants or revokes authority.
final class MenuToolbarPreferences {
  const MenuToolbarPreferences({
    this._order,
    this.hidden = const [],
    this.density = 'standard',
    this.labels = 'auto',
    this.showUnreadBadges = true,
    this.position = 'bottom',
  });

  static final ids = List<String>.unmodifiable(menuToolsById.keys);
  final List<String>? _order;
  List<String> get order => _order ?? ids;
  final List<String> hidden;
  final String density, labels;
  final bool showUnreadBadges;

  /// D378: 'bottom' (default, as in 0.7.3) or 'top'. Not in the frozen 0.7.3
  /// toolbar shape; the wire carries it in the top-level tools object.
  final String position;
  bool get atTop => position == 'top';
  static MenuToolbarPreferences? parse(Object? raw) {
    if (raw == null) return const MenuToolbarPreferences();
    if (raw is! Map ||
        raw.length < 4 ||
        raw.length > 6 ||
        raw.keys.any(
          (key) => !const {
            'order',
            'hidden',
            'density',
            'labels',
            'showUnreadBadges',
            'position',
          }.contains(key),
        ) ||
        !raw.containsKey('order') ||
        !raw.containsKey('hidden') ||
        !raw.containsKey('density') ||
        !raw.containsKey('labels') ||
        (raw.containsKey('position') &&
            !const {'bottom', 'top'}.contains(raw['position'])) ||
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
    final order = parseMenuToolIds(raw['order']);
    final hidden = parseMenuToolIds(raw['hidden'], hidden: true);
    if (order == null || hidden == null) return null;
    return MenuToolbarPreferences(
      order: List<String>.unmodifiable(completeMenuToolOrder(order)),
      hidden: hidden,
      density: raw['density'] as String,
      labels: raw['labels'] as String,
      showUnreadBadges: raw['showUnreadBadges'] as bool? ?? true,
      position: raw['position'] as String? ?? 'bottom',
    );
  }

  Map<String, Object?> toMap() => {
    'order': order,
    'hidden': hidden,
    'density': density,
    'labels': labels,
    'showUnreadBadges': showUnreadBadges,
    if (atTop) 'position': position,
  };
  MenuToolbarPreferences copyWith({
    List<String>? order,
    List<String>? hidden,
    String? density,
    String? labels,
    bool? showUnreadBadges,
    String? position,
  }) => MenuToolbarPreferences(
    order: order ?? this.order,
    hidden: hidden ?? this.hidden,
    density: density ?? this.density,
    labels: labels ?? this.labels,
    showUnreadBadges: showUnreadBadges ?? this.showUnreadBadges,
    position: position ?? this.position,
  );
}
