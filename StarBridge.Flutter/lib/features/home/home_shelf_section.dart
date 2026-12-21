import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_shelf_carousel.dart';
import 'home_shelf_context_menu.dart';
import 'home_shelf_data.dart';

String homeShelfLabel(AppStrings strings, HomeShelfId id) =>
    strings.text('home.shelf.${id.name}');

enum HomeShelfAction { up, down, hide }

class HomeShelfSection extends StatelessWidget {
  const HomeShelfSection({
    super.key,
    required this.data,
    required this.cards,
    required this.onSwapCards,
    required this.inset,
    required this.compact,
    required this.reduceMotion,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.canHide,
    required this.onArrange,
  });

  final HomeShelfData data;
  final List<HomeShelfCard> cards;
  final void Function(String first, String second)? onSwapCards;
  final double inset;
  final bool compact, reduceMotion, canMoveUp, canMoveDown, canHide;
  final ValueChanged<HomeShelfAction> onArrange;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final important = data.importantCount;
    // The signs row draws its own rarity edges and counts (activity line);
    // its important cards only lead the row.
    final signs = data.id == HomeShelfId.signs;
    final primary =
        data.headline ??
        (important == 0 || signs || !data.countImportant
            ? null
            : strings
                  .text(
                    data.id == HomeShelfId.today
                        ? 'home.today.important'
                        : 'home.shelf.important',
                  )
                  .replaceFirst('{n}', '$important'));
    final total = strings
        .text('home.shelf.total')
        .replaceFirst('{n}', '${data.cards.length}');
    final detail = [?data.countDetail, if (data.countTotal) total].join(' · ');
    final textStyle = TextStyle(fontSize: 12, color: colors.textSecondary);
    final scale = compact ? .85 : 1.0;
    var highlights = 0;
    Widget frame(int index, HomeShelfCard card) {
      final child = _ShelfCardFrame(
        card: card,
        square: signs,
        highlight: card.important && !signs && highlights++ < 3,
      );
      if (data.id != HomeShelfId.today) return child;
      final swap = onSwapCards;
      return HomeShelfCardMenu(
        id: card.id,
        onLeft: swap == null || index == 0
            ? null
            : () => swap(card.id, cards[index - 1].id),
        onRight: swap == null || index == cards.length - 1
            ? null
            : () => swap(card.id, cards[index + 1].id),
        child: child,
      );
    }

    final entries = [
      for (final (index, card) in cards.indexed)
        (
          id: card.id,
          important: card.important,
          width: (card.width ?? data.cardWidth) * scale,
          child: frame(index, card),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Row(
            children: [
              // The title, menu and counts share one block; unused space stays
              // inside it, so the link always sits on the right margin.
              Expanded(
                // Right-click: the "⋯" actions (context menu batch 3).
                child: HomeShelfTitleMenu(
                  id: data.id.name,
                  canMoveUp: canMoveUp,
                  canMoveDown: canMoveDown,
                  canHide: canHide,
                  onArrange: onArrange,
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          homeShelfLabel(strings, data.id),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 16 : 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      PopupMenuButton<HomeShelfAction>(
                        key: Key('home-shelf-menu-${data.id.name}'),
                        tooltip: strings.text('home.shelf.menu'),
                        padding: EdgeInsets.zero,
                        popUpAnimationStyle: reduceMotion
                            ? AnimationStyle.noAnimation
                            : null,
                        onSelected: onArrange,
                        itemBuilder: (_) => [
                          for (final action in HomeShelfAction.values)
                            PopupMenuItem(
                              value: action,
                              enabled: switch (action) {
                                HomeShelfAction.up => canMoveUp,
                                HomeShelfAction.down => canMoveDown,
                                HomeShelfAction.hide => canHide,
                              },
                              child: Text(
                                strings.text('home.shelf.${action.name}'),
                              ),
                            ),
                        ],
                        child: Container(
                          width: 27,
                          height: 23,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: context.tokens.surfaces.panel.border,
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('⋯'),
                        ),
                      ),
                      if (primary != null) ...[
                        const SizedBox(width: 10),
                        Text(
                          primary,
                          style: textStyle.copyWith(
                            color: colors.info,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      Expanded(
                        flex: 3,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final text =
                                '${primary == null || detail.isEmpty ? '' : ' · '}$detail';
                            final displayStyle = DefaultTextStyle.of(context)
                                .style
                                .merge(textStyle);
                            final painter = TextPainter(
                              text: TextSpan(text: text, style: displayStyle),
                              textDirection: Directionality.of(context),
                              textScaler: MediaQuery.textScalerOf(context),
                              maxLines: 1,
                            )..layout();
                            final fits =
                                painter.width + 10 <= constraints.maxWidth;
                            painter.dispose();
                            return fits
                                ? Padding(
                                    padding: EdgeInsets.only(
                                      left: primary == null ? 10 : 0,
                                    ),
                                    child: Text(
                                      text,
                                      style: displayStyle,
                                      maxLines: 1,
                                    ),
                                  )
                                : const SizedBox.shrink();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (data.onOpenAll case final openAll?)
                HomeShelfLink(
                  label: strings.text(
                    data.id == HomeShelfId.tools
                        ? 'home.shelf.toolPage'
                        : 'home.shelf.all',
                  ),
                  onPressed: openAll,
                  chevron: true,
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (cards.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: Text(
              data.emptyText ?? strings.text('home.shelf.empty'),
              key: Key('home-shelf-empty-${data.id.name}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            ),
          )
        else
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: _carouselAtHeight(
              data.cardHeight * scale,
              (height) => HomeShelfCarousel(
                key: Key('home-carousel-${data.id.name}'),
                height: height,
                gap: 20 * scale,
                reduceMotion: reduceMotion,
                entries: entries,
              ),
            ),
          ),
      ],
    );
  }

  Widget _carouselAtHeight(double height, Widget Function(double) carousel) {
    // 社交 carries today's sign (12-12), which shrinks from 300 to 252 on
    // the draw as it did in 动态.
    if (data.id != HomeShelfId.today && data.id != HomeShelfId.social) {
      return carousel(height);
    }
    return _TodayHeight(
      height: height,
      reduceMotion: reduceMotion,
      carousel: carousel,
    );
  }
}

class _TodayHeight extends StatefulWidget {
  const _TodayHeight({
    required this.height,
    required this.reduceMotion,
    required this.carousel,
  });

  final double height;
  final bool reduceMotion;
  final Widget Function(double) carousel;

  @override
  State<_TodayHeight> createState() => _TodayHeightState();
}

class _TodayHeightState extends State<_TodayHeight>
    with SingleTickerProviderStateMixin {
  late final _height = AnimationController.unbounded(
    vsync: this,
    value: widget.height,
  );

  @override
  void didUpdateWidget(_TodayHeight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion) {
      _height.value = widget.height;
    } else if (widget.height != oldWidget.height) {
      _height.animateTo(
        widget.height,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _height.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _height,
    builder: (_, _) => widget.carousel(_height.value),
  );
}

class _ShelfCardFrame extends StatelessWidget {
  const _ShelfCardFrame({
    required this.card,
    required this.square,
    required this.highlight,
  });

  final HomeShelfCard card;
  final bool square, highlight;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(square ? 0 : 5),
      side: BorderSide(
        color: highlight ? tokens.colors.info : tokens.surfaces.raised.border,
        width: highlight ? 1.5 : 1,
      ),
    );
    return Material(
      key: Key('home-shelf-card-${card.id}'),
      type: MaterialType.transparency,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        key: highlight ? const Key('home-shelf-highlight') : null,
        decoration: ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [tokens.surfaces.raised.fill, tokens.surfaces.panel.fill],
          ),
        ),
        child: card.onOpen == null
            ? card.builder(context)
            : InkWell(onTap: card.onOpen, child: card.builder(context)),
      ),
    );
  }
}

class HomeShelfLink extends StatelessWidget {
  const HomeShelfLink({
    super.key,
    required this.label,
    required this.onPressed,
    this.chevron = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool chevron;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: context.tokens.colors.info,
      minimumSize: const Size(0, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      // Keep the theme's UI font and fallbacks; only size and weight change.
      textStyle: Theme.of(context).textTheme.labelLarge
          ?.copyWith(fontSize: 12, fontWeight: FontWeight.w700),
    ),
    child: Text(chevron ? '$label ›' : label),
  );
}
