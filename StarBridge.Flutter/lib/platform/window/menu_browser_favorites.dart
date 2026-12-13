/// D344: the in-game browser's favourites bar. Local to this computer, never
/// per account and never uploaded. Not part of the frozen 0.7.3
/// `settings.browser` shape (an extra key there resets all menu settings in
/// 0.7.3), so the wire carries it in the top-level `tools` object.
final class MenuBrowserFavorite {
  const MenuBrowserFavorite(this.title, this.url);
  final String title, url;

  static const titleLimit = 40;
  static const urlLimit = 2048;

  static bool validUrl(String url) {
    if (url.length > urlLimit) return false;
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  static MenuBrowserFavorite? parse(Object? raw) {
    if (raw is! Map || raw.length != 2) return null;
    final title = raw['title'], url = raw['url'];
    if (title is! String ||
        url is! String ||
        title.trim().isEmpty ||
        title.length > titleLimit ||
        !validUrl(url)) {
      return null;
    }
    return MenuBrowserFavorite(title, url);
  }

  Map<String, Object?> toMap() => {'title': title, 'url': url};

  @override
  bool operator ==(Object other) =>
      other is MenuBrowserFavorite && other.title == title && other.url == url;
  @override
  int get hashCode => Object.hash(title, url);
}

final class MenuBrowserFavorites {
  const MenuBrowserFavorites([this.items = defaults]);
  final List<MenuBrowserFavorite> items;

  static const limit = 12;

  /// New installs (nothing saved yet). Removing them all saves an empty list;
  /// the defaults never come back on their own (D344).
  static const defaults = [
    MenuBrowserFavorite('RSI 官网', 'https://robertsspaceindustries.com/'),
    MenuBrowserFavorite(
      'RSI Spectrum',
      'https://robertsspaceindustries.com/spectrum/',
    ),
    // The SCM website's overseas root, also the host's fallback when region
    // discovery is unavailable (ScmWebsiteRouting.OverseasRoot).
    MenuBrowserFavorite('SCM', 'https://scm.flowcld.com/'),
  ];

  bool get full => items.length >= limit;
  bool contains(String url) => items.any((item) => item.url == url);

  /// Null when the stored value is malformed (the whole file is then
  /// rejected, as for every other menu preference).
  static MenuBrowserFavorites? parse(Object? raw) {
    if (raw == null) return const MenuBrowserFavorites();
    if (raw is! List || raw.length > limit) return null;
    final items = <MenuBrowserFavorite>[];
    for (final entry in raw) {
      final item = MenuBrowserFavorite.parse(entry);
      if (item == null || items.any((seen) => seen.url == item.url)) {
        return null;
      }
      items.add(item);
    }
    return MenuBrowserFavorites(List.unmodifiable(items));
  }

  static MenuBrowserFavorites fromSettings(Map settings) =>
      parse(settings['browserFavorites']) ?? const MenuBrowserFavorites();

  List<Map<String, Object?>> toList() => [for (final i in items) i.toMap()];
  Map<String, Object?> toSettingsPatch() => {'browserFavorites': toList()};

  MenuBrowserFavorites add(String title, String url) =>
      full || contains(url) || !MenuBrowserFavorite.validUrl(url)
      ? this
      : MenuBrowserFavorites(
          List.unmodifiable([
            ...items,
            MenuBrowserFavorite(
              title.trim().isEmpty
                  ? Uri.parse(url).host
                  : title.trim().characters40,
              url,
            ),
          ]),
        );

  MenuBrowserFavorites remove(String url) => MenuBrowserFavorites(
    List.unmodifiable(items.where((item) => item.url != url)),
  );

  MenuBrowserFavorites rename(String url, String title) {
    final clean = title.trim();
    if (clean.isEmpty) return this;
    return MenuBrowserFavorites(
      List.unmodifiable([
        for (final item in items)
          item.url == url
              ? MenuBrowserFavorite(clean.characters40, item.url)
              : item,
      ]),
    );
  }

  MenuBrowserFavorites moveEarlier(String url) {
    final at = items.indexWhere((item) => item.url == url);
    if (at <= 0) return this;
    final next = [...items];
    next.insert(at - 1, next.removeAt(at));
    return MenuBrowserFavorites(List.unmodifiable(next));
  }
}

extension on String {
  /// Titles keep at most 40 UTF-16 units (a page title can be very long).
  String get characters40 {
    if (length <= MenuBrowserFavorite.titleLimit) return this;
    var end = MenuBrowserFavorite.titleLimit;
    // never split a surrogate pair
    final last = codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return substring(0, end);
  }
}

/// D402: an SCM favourite opens on the website root of the user's region.
/// Only links on one of the two SCM website hosts are rewritten (scheme and
/// host; path, query and fragment kept); anything else opens as saved, and so
/// does everything when the root is unknown.
String menuScmRegionalUrl(String url, String? root) {
  const hosts = {'scm.flowcld.com', 'flowcld.xyz'};
  final target = root == null ? null : Uri.tryParse(root);
  final link = Uri.tryParse(url);
  if (target == null ||
      link == null ||
      !hosts.contains(target.host) ||
      !hosts.contains(link.host.toLowerCase())) {
    return url;
  }
  // Scheme, host and port all come from the root; path, query and fragment
  // stay. (Uri.replace(port: null) would keep the link's own port.)
  return Uri(
    scheme: target.scheme,
    host: target.host,
    port: target.hasPort ? target.port : null,
    path: link.path,
    query: link.hasQuery ? link.query : null,
    fragment: link.hasFragment ? link.fragment : null,
  ).toString();
}
