import 'package:flutter/material.dart';

import '../../platform/window/menu_browser_favorites.dart';
import '../localization/app_strings.dart';
import 'menu_bridge_style.dart';

/// D344: one row of favourites under the address field, plus “加入常用” for
/// the current page. It listens to [source] itself because the browser
/// window's content is built once and would otherwise miss later edits.
class MenuBrowserFavoritesBar extends StatelessWidget {
  const MenuBrowserFavoritesBar({
    super.key,
    required this.source,
    required this.read,
    required this.write,
    required this.currentUrl,
    required this.currentTitle,
    required this.enabled,
    required this.onOpen,
  });
  final Listenable source;
  final MenuBrowserFavorites Function() read;
  final ValueChanged<MenuBrowserFavorites>? write;
  final String? currentUrl, currentTitle;
  final bool enabled;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source,
    builder: (context, _) {
      final strings = AppStrings.of(context);
      final ink = MenuBridgeColors.of(context);
      final favorites = read();
      final url = currentUrl;
      final canAddUrl = url != null && MenuBrowserFavorite.validUrl(url);
      final reason = !canAddUrl
          ? strings.text('menu.browserFav.notWeb')
          : favorites.contains(url)
          ? strings.text('menu.browserFav.already')
          : favorites.full
          ? strings.text('menu.browserFav.full')
          : null;
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final item in favorites.items)
              DecoratedBox(
                decoration: BoxDecoration(
                  // D1040 甲: a rounded chip, no side bar.
                  color: ink.raised,
                  borderRadius: BorderRadius.circular(BridgeRadius.control),
                ),
                child: BridgeMenuAction(
                  key: ValueKey('browser-favorite-${item.url}'),
                  label: item.title,
                  onPressed: enabled ? () => onOpen(item.url) : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: ink.text),
                  ),
                ),
              ),
            if (favorites.items.isEmpty)
              BridgeCaption(strings.text('menu.browserFav.empty')),
            if (write != null)
              BridgeMenuAction(
                key: const ValueKey('browser-favorite-add'),
                label: reason == null
                    ? strings.text('menu.browserFav.add')
                    : '${strings.text('menu.browserFav.add')} · $reason',
                onPressed: enabled && reason == null
                    ? () => write!(favorites.add(currentTitle ?? '', url!))
                    : null,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  // Greyed with its reason, never hidden.
                  reason ?? '＋ ${strings.text('menu.browserFav.add')}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: reason == null ? ink.blue : ink.muted,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// Where the browser window reads and writes its favourites.
final class MenuBrowserFavoritesSource {
  const MenuBrowserFavoritesSource({
    required this.source,
    required this.read,
    this.write,
    this.websiteRoot,
  });
  final Listenable source;
  final MenuBrowserFavorites Function() read;
  final ValueChanged<MenuBrowserFavorites>? write;

  /// D402: the region's SCM website root, when the host told the menu.
  final String? Function()? websiteRoot;

  /// The address to open for [url]: SCM links follow the region.
  String open(String url) => menuScmRegionalUrl(url, websiteRoot?.call());
}
