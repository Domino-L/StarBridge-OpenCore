import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/appearance/appearance_scope.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/guide/guide_checklist.dart';
import 'home_shelf_data.dart';
import 'home_shelf_preferences.dart';
import 'home_shelf_section.dart';

class HomeShelves extends StatefulWidget {
  const HomeShelves({
    required this.owner,
    required this.store,
    required this.shelves,
    required this.inset,
    required this.compact,
    required this.reduceMotion,
    super.key,
  });

  final String? owner;
  final HomeShelfStore? store;
  final List<HomeShelfData> shelves;
  final double inset;
  final bool compact, reduceMotion;

  @override
  State<HomeShelves> createState() => _HomeShelvesState();
}

class _HomeShelvesState extends State<HomeShelves> {
  HomeShelfLayout _layout = const HomeShelfLayout();
  bool _saveFailed = false;
  bool _loading = false;
  // A saved layout exists but could not be read this time: keep the file
  // untouched until a later read succeeds, so defaults never overwrite it.
  bool _readFailed = false;
  // The last read found a damaged file. Before the first write, read it once
  // more: if it has become whole meanwhile, keep it instead of replacing it.
  bool _damaged = false;
  int _epoch = 0;
  int _save = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(HomeShelves oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owner != widget.owner || oldWidget.store != widget.store) {
      _load();
    }
  }

  void _load() {
    final epoch = ++_epoch;
    _layout = const HomeShelfLayout();
    _saveFailed = false;
    _readFailed = false;
    _damaged = false;
    final owner = widget.owner;
    final store = widget.store;
    _loading = owner != null && store != null;
    if (owner == null || store == null) return;
    unawaited(_read(store, owner, epoch));
  }

  Future<void> _read(
    HomeShelfStore store,
    String owner,
    int epoch, {
    HomeShelfLayout? pending,
  }) async {
    HomeShelfLayout? layout;
    var readFailed = false;
    var damaged = false;
    try {
      layout = await store.read(owner);
    } on FormatException {
      // A damaged file starts over with the default order.
      damaged = true;
    } on Object {
      readFailed = true;
    }
    if (!mounted || epoch != _epoch) return;
    setState(() {
      _loading = false;
      _readFailed = readFailed;
      // A recheck that still finds damage lets the pending change replace it.
      _damaged = damaged && pending == null;
      // A file that became readable wins over the pending change.
      if (layout != null) _layout = layout;
    });
    if (damaged && pending != null) _change(pending);
  }

  /// Hiding a row is undoable, so it is not confirmed; a prompt offers to
  /// bring it back (user D113). The row also stays in "已隐藏 N 排" below.
  void _offerUndo(HomeShelfId id, int epoch) {
    if (!_layout.hidden.contains(id)) return;
    final strings = AppStrings.of(context);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      starBridgeTimedSnackBar(
        key: Key('home-shelf-hidden-${id.name}'),
        content: Text(
          strings
              .text('home.shelf.hiddenOne')
              .replaceFirst('{name}', homeShelfLabel(strings, id)),
        ),
        action: SnackBarAction(
          label: strings.text('home.shelf.undo'),
          onPressed: () {
            if (!mounted || _epoch != epoch) return;
            if (_layout.hidden.contains(id)) _change(_layout.show([id]));
          },
        ),
      ),
    );
  }

  void _change(HomeShelfLayout next) {
    final owner = widget.owner;
    final store = widget.store;
    if (!_canArrange) return;
    if (_damaged && owner != null && store != null) {
      setState(() => _loading = true);
      unawaited(_read(store, owner, _epoch, pending: next));
      return;
    }
    setState(() {
      _layout = next;
      _saveFailed = false;
    });
    if (owner == null || store == null) return;
    final epoch = _epoch;
    final save = ++_save;
    unawaited(
      store.write(owner, next).onError<Object>((error, _) {
        if (!mounted || _epoch != epoch || _save != save) return;
        if (error is HomeShelfFileChanged) {
          // Someone else saved a layout meanwhile: keep theirs and show it.
          setState(() => _loading = true);
          unawaited(_read(store, owner, epoch));
          return;
        }
        setState(() => _saveFailed = true);
      }),
    );
  }

  bool get _canArrange =>
      !_loading &&
      !_readFailed &&
      (widget.store == null || widget.owner != null);

  @override
  Widget build(BuildContext context) {
    final epoch = _epoch;
    final strings = AppStrings.of(context);
    final provided = {for (final shelf in widget.shelves) shelf.id: shelf};
    final visible = [
      for (final id in _layout.order)
        if (provided.containsKey(id) && !_layout.hidden.contains(id)) id,
    ];
    final hidden = [
      for (final id in _layout.order)
        if (provided.containsKey(id) && _layout.hidden.contains(id)) id,
    ];
    final gap = widget.compact ? 29.0 : 40.0;
    return ColoredBox(
      color: context.pageGroundFill,
      child: Padding(
        padding: EdgeInsets.only(top: widget.compact ? 18 : 24, bottom: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: widget.inset),
              child: guideChecklist(context, fallback: const SizedBox.shrink()),
            ),
            for (var i = 0; i < visible.length; i++)
              Padding(
                key: ValueKey((widget.owner, visible[i])),
                padding: EdgeInsets.only(
                  bottom: i == visible.length - 1 ? 0 : gap,
                ),
                child: HomeShelfSection(
                  key: Key('home-shelf-${visible[i].name}'),
                  data: provided[visible[i]]!,
                  cards: _layout.cardsFor(provided[visible[i]]!),
                  onSwapCards: visible[i] == HomeShelfId.today && _canArrange
                      ? (first, second) {
                          if (_epoch != epoch) return;
                          _change(
                            _layout.swapCards(
                              provided[visible[i]]!,
                              first,
                              second,
                            ),
                          );
                        }
                      : null,
                  inset: widget.inset,
                  compact: widget.compact,
                  reduceMotion: widget.reduceMotion,
                  canMoveUp: _canArrange && i > 0,
                  canMoveDown: _canArrange && i + 1 < visible.length,
                  canHide: _canArrange,
                  onArrange: (action) {
                    if (_epoch != epoch) return;
                    _change(switch (action) {
                      HomeShelfAction.up => _layout.swap(
                        visible[i],
                        visible[i - 1],
                      ),
                      HomeShelfAction.down => _layout.swap(
                        visible[i],
                        visible[i + 1],
                      ),
                      HomeShelfAction.hide => _layout.hide(visible[i]),
                    });
                    if (action == HomeShelfAction.hide) {
                      _offerUndo(visible[i], epoch);
                    }
                  },
                ),
              ),
            if (_saveFailed || _readFailed)
              Padding(
                padding: EdgeInsets.fromLTRB(widget.inset, 12, widget.inset, 0),
                child: Text(
                  key: const Key('home-shelves-layout-notice'),
                  strings.text(
                    _readFailed
                        ? 'home.shelf.readFailed'
                        : 'home.shelf.saveFailed',
                  ),
                ),
              ),
            if (hidden.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  widget.inset,
                  visible.isEmpty ? 0 : gap,
                  widget.inset,
                  0,
                ),
                child: _HiddenShelves(
                  ids: hidden,
                  onShow: () => _change(_layout.show(hidden)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HiddenShelves extends StatelessWidget {
  const _HiddenShelves({required this.ids, required this.onShow});

  final List<HomeShelfId> ids;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final count = strings
        .text('home.shelf.hidden')
        .replaceFirst('{n}', '${ids.length}');
    return Container(
      key: const Key('home-shelves-hidden'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: context.tokens.surfaces.panel.border),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Row(
        children: [
          Text(
            count,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              ids
                  .map((id) => homeShelfLabel(strings, id))
                  .join(
                    Localizations.localeOf(context).languageCode == 'zh'
                        ? '、'
                        : ', ',
                  ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: context.tokens.colors.textSecondary,
              ),
            ),
          ),
          HomeShelfLink(
            label: strings.text('home.shelf.show'),
            onPressed: onShow,
          ),
        ],
      ),
    );
  }
}
