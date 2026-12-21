import '../localization/app_strings.dart';

/// Bounded display data. No opaque account references or arbitrary shared fields.
class MenuFriendDetails {
  const MenuFriendDetails(this.values, this.labels, {this.sameServer});
  static const fields = ['serverId', 'serverRegion', 'ship', 'location'];
  static const _locales = ['en', 'zhHans', 'zhHant'];
  final Map<String, String> values;
  final Map<String, Map<String, String>> labels;

  /// Same or other server than the viewer (11-27); null when not shared.
  final bool? sameServer;

  static final _controls = RegExp(r'[\x00-\x1f\x7f]');

  static String? _displayText(Object? value) {
    if (value is! String || value.length > 512 || _controls.hasMatch(value)) {
      return null;
    }
    return value;
  }

  /// The friends list includes unrelated fields. Select each shared game
  /// value independently and never display a label without its original.
  static MenuFriendDetails? fromSharedGame(
    Map<String, Object?> shared,
    Map<String, Map<String, String>> names,
  ) {
    final same = shared['sameServer'];
    final values = <String, String>{};
    final labels = <String, Map<String, String>>{};
    for (final key in const ['serverRegion', 'ship', 'location']) {
      final value = _displayText(shared[key]);
      if (value == null || value.isEmpty) continue;
      values[key] = value;
      if (key == 'serverRegion') continue;
      if (names[key] case final locales?) {
        labels[key] = {
          for (final locale in _locales)
            if (_displayText(locales[locale]) case final text?
                when text.isNotEmpty)
              locale: text,
        };
      }
    }
    if (same is! bool && values.isEmpty) return null;
    return MenuFriendDetails(
      values,
      labels,
      sameServer: same is bool ? same : null,
    );
  }

  static MenuFriendDetails? parse(Object? raw, Object? names) {
    if (raw == null) return null;
    if (raw is! Map ||
        raw.keys.any((key) => key != 'sameServer' && !fields.contains(key))) {
      throw const FormatException();
    }
    final same = raw['sameServer'];
    if (same != null && same is! bool) throw const FormatException();
    String checked(Object? value) =>
        _displayText(value) ?? (throw const FormatException());
    final values = {
      for (final entry in raw.entries)
        if (entry.key != 'sameServer') entry.key as String: checked(entry.value),
    };
    final labels = <String, Map<String, String>>{};
    if (names != null) {
      if (names is! Map || names.keys.any((key) => !const ['ship', 'location'].contains(key))) {
        throw const FormatException();
      }
      for (final entry in names.entries) {
        final locales = entry.value;
        if (locales is! Map ||
            locales.keys.any((key) => !_locales.contains(key))) {
          throw const FormatException();
        }
        if (values.containsKey(entry.key)) {
          labels[entry.key as String] = {
            for (final name in locales.entries) name.key as String: checked(name.value),
          };
        }
      }
    }
    return MenuFriendDetails(
      Map.unmodifiable(values),
      Map.unmodifiable(labels),
      sameServer: same as bool?,
    );
  }

  List<String> localized(AppStrings strings) => [
    for (final key in const ['sameServer', ...fields])
      ?localizedValue(key, strings),
  ];

  String? localizedValue(String key, AppStrings strings) {
    if (key == 'sameServer') {
      return switch (sameServer) {
        true => strings.text('settings.privacy.friends.sameServer'),
        false => strings.text('settings.privacy.friends.otherServer'),
        null => null,
      };
    }
    final original = values[key];
    if (original == null || original.isEmpty) return null;
    if (key == 'serverRegion' && const ['US', 'EU', 'AU', 'ASIA'].contains(original.toUpperCase())) {
      return strings.text('gameLog.region${original.toUpperCase()}');
    }
    final names = labels[key] ?? const {};
    final locale = strings.locale;
    final traditional = locale.countryCode == 'TW' || locale.countryCode == 'HK' || locale.scriptCode == 'Hant';
    return locale.languageCode == 'zh'
        ? names[traditional ? 'zhHant' : 'zhHans'] ?? names['zhHans'] ?? names['en'] ?? original
        : names['en'] ?? original;
  }
}
