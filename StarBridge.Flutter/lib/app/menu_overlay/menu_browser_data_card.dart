import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/window/menu_browser_favorites.dart';
import '../localization/app_strings.dart';
import 'menu_bridge_style.dart';
import 'menu_compact_controls.dart';
import 'menu_local_call.dart';

/// D344: the in-game browser card — favourites, the password and sign-in
/// notes, and clearing the built-in browser's sign-in data (调度 rules: ask
/// first and say the usual browser is untouched; the runner closes the
/// browser, deletes only its own data folder and reports a failure).
class MenuBrowserDataCard extends StatefulWidget {
  const MenuBrowserDataCard({
    super.key,
    required this.favorites,
    required this.onFavorites,
    this.call,
  });
  final MenuBrowserFavorites favorites;
  final ValueChanged<MenuBrowserFavorites> onFavorites;

  /// The native local-tools channel; null where the browser does not exist.
  final MenuLocalCall? call;

  @override
  State<MenuBrowserDataCard> createState() => _MenuBrowserDataCardState();
}

enum _Clear { idle, confirming, busy, done, failed }

class _MenuBrowserDataCardState extends State<MenuBrowserDataCard> {
  _Clear _clear = _Clear.idle;
  String? _renaming;
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _runClear() async {
    setState(() => _clear = _Clear.busy);
    var ok = false;
    try {
      await widget.call!('browserClearData', const {}).timeout(
        const Duration(seconds: 20),
      );
      ok = true;
    } catch (_) {
      ok = false;
    }
    if (mounted) setState(() => _clear = ok ? _Clear.done : _Clear.failed);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text(key);
    final ink = MenuBridgeColors.of(context);
    final favorites = widget.favorites;
    Widget small(String text, VoidCallback? onPressed, {Key? key}) =>
        BridgeMenuAction(
          key: key,
          label: text,
          onPressed: onPressed,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              color: onPressed == null ? ink.muted : ink.blue,
            ),
          ),
        );
    return MenuCompactCard(
      framed: false,
      title: t('menu.browserData.title'),
      children: [
        Text(
          t('menu.browserFav.title'),
          style: TextStyle(fontSize: 13.5, color: ink.text),
        ),
        BridgeCaption(t('menu.browserFav.hint')),
        const SizedBox(height: 6),
        if (favorites.items.isEmpty) BridgeCaption(t('menu.browserFav.empty')),
        for (final (index, item) in favorites.items.indexed)
          Container(
            key: ValueKey('menu-browser-favorite-row-${item.url}'),
            constraints: const BoxConstraints(minHeight: 33),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ink.divider)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _renaming == item.url
                      ? TextField(
                          key: const ValueKey('menu-browser-favorite-name'),
                          controller: _name,
                          autofocus: true,
                          maxLength: MenuBrowserFavorite.titleLimit,
                          style: TextStyle(fontSize: 13.5, color: ink.text),
                          decoration: const InputDecoration(
                            isDense: true,
                            counterText: '',
                          ),
                          onSubmitted: (value) {
                            widget.onFavorites(
                              favorites.rename(item.url, value),
                            );
                            setState(() => _renaming = null);
                          },
                        )
                      : Text.rich(
                          TextSpan(
                            text: item.title,
                            style: TextStyle(fontSize: 13.5, color: ink.text),
                            children: [
                              TextSpan(
                                text: '  ${item.url}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: ink.muted,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
                if (_renaming == item.url)
                  small(t('menu.browserFav.save'), () {
                    widget.onFavorites(favorites.rename(item.url, _name.text));
                    setState(() => _renaming = null);
                  })
                else
                  small(t('menu.browserFav.rename'), () {
                    _name.text = item.title;
                    setState(() => _renaming = item.url);
                  }),
                small(
                  t('menu.browserFav.earlier'),
                  index == 0
                      ? null
                      : () =>
                            widget.onFavorites(favorites.moveEarlier(item.url)),
                ),
                small(
                  t('menu.browserFav.remove'),
                  () => widget.onFavorites(favorites.remove(item.url)),
                  key: ValueKey('menu-browser-favorite-remove-${item.url}'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              t('menu.browserData.passwords'),
              style: TextStyle(fontSize: 13.5, color: ink.text),
            ),
            BridgeCaption(t('menu.browserData.passwordsValue')),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          color: ink.tile,
          child: Text(
            t('menu.browserData.separate'),
            style: TextStyle(fontSize: 12.5, height: 1.6, color: ink.muted),
          ),
        ),
        const SizedBox(height: 10),
        // Greyed with its reason where the browser does not exist, never hidden.
        ..._clearRow(t, ink),
      ],
    );
  }

  List<Widget> _clearRow(String Function(String) t, MenuBridgeColors ink) {
    Widget button(String text, VoidCallback? onPressed, Color color, Key key) =>
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: onPressed == null ? ink.muted : color),
          ),
          child: BridgeMenuAction(
            key: key,
            label: text,
            onPressed: onPressed,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                color: onPressed == null ? ink.muted : color,
              ),
            ),
          ),
        );
    return switch (_clear) {
      _Clear.confirming => [
        Text(
          t('menu.browserData.confirmTitle'),
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: ink.text,
          ),
        ),
        const SizedBox(height: 4),
        BridgeCaption(t('menu.browserData.confirmBody')),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          children: [
            button(
              t('menu.browserData.confirm'),
              () => unawaited(_runClear()),
              ink.danger,
              const ValueKey('menu-browser-clear-confirm'),
            ),
            button(
              t('menu.browserData.cancel'),
              () => setState(() => _clear = _Clear.idle),
              ink.line,
              const ValueKey('menu-browser-clear-cancel'),
            ),
          ],
        ),
      ],
      _ => [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            button(
              t('menu.browserData.clear'),
              _clear == _Clear.busy || widget.call == null
                  ? null
                  : () => setState(() => _clear = _Clear.confirming),
              ink.danger,
              const ValueKey('menu-browser-clear'),
            ),
            BridgeCaption(
              switch (_clear) {
                _Clear.busy => t('menu.browserData.busy'),
                _Clear.done => t('menu.browserData.done'),
                _Clear.failed => t('menu.browserData.failed'),
                _ when widget.call == null => t('menu.browserData.unavailable'),
                _ => t('menu.browserData.clearHint'),
              },
              key: const ValueKey('menu-browser-clear-status'),
              color: _clear == _Clear.failed ? ink.amber : null,
            ),
          ],
        ),
      ],
    };
  }
}
