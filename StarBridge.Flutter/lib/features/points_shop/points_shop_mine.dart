import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import '../common/chat_bubble_skins.dart';
import '../../app/localization/app_strings.dart';
import 'points_chat_bubbles.dart';
import 'points_shop_art.dart';
import 'points_shop_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_deep_space.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

typedef PointsItemAction = void Function(
  BuildContext context,
  PointsCatalogItem item,
  InteractionSource source,
);

/// The visor the user wears, switched from 我的 (D415). The app wires it to
/// the overlay settings, the same switch as the appearance page and
/// "立即装备" after a redemption.
abstract interface class PointsVisorSwitch implements Listenable {
  /// Shop item id of the visor worn now (`visor.default` for the plain one).
  String? get worn;

  /// Null when [itemId] can be worn now; otherwise a points string key
  /// saying why not (shown under the greyed card).
  String? blockedReason(String itemId);

  void wear(String itemId);
}

const pointsDefaultVisorId = 'visor.default';

/// Owned looks that 我的 lists, read from the shop's catalog and ownership.
/// Ids the catalog no longer carries (retired items) never show here.
final class PointsMineItems {
  PointsMineItems(PointsShopController controller, BuildContext context)
    : visors = [
        pointsDefaultVisorId,
        for (final item in controller.catalog?.items ?? const [])
          if (item.kind == PointsItemKind.visor &&
              pointsItemPresentations.containsKey(item.id) &&
              controller.owns(item))
            item.id,
      ],
      bubbles = [
        for (final item in controller.catalog?.items ?? const [])
          if (item.kind == PointsItemKind.chatBubble &&
              !pointsRetiredItems.contains(item.id) &&
              controller.owns(item) &&
              resolveChatBubbleSkin(item.id, context) != null)
            item,
      ],
      slot = _first(controller, PointsItemKind.slot),
      celebration = _first(controller, PointsItemKind.celebration);

  final List<String> visors;
  final List<PointsCatalogItem> bubbles;
  final PointsCatalogItem? slot, celebration;

  /// Visors and bubbles you own, plus the showcase and celebration.
  int get count =>
      visors.length +
      bubbles.length +
      (slot == null ? 0 : 1) +
      (celebration == null ? 0 : 1);

  static PointsCatalogItem? _first(
    PointsShopController controller,
    PointsItemKind kind,
  ) {
    for (final item in controller.catalog?.items ?? const []) {
      if (item.kind == kind &&
          pointsItemPresentations.containsKey(item.id) &&
          // A showcase counts once you hold a slot; it is never "owned".
          (kind == PointsItemKind.slot
              ? (controller.slotTotal(item.id) ?? 0) > 0
              : pointsOwnedLike(controller.stateFor(item).status))) {
        return item;
      }
    }
    return null;
  }
}

/// 我的 (D415): everything you own, one click to wear. Each switch is the
/// same one as its settings page, so either side shows the other's change.
class PointsMineView extends StatelessWidget {
  const PointsMineView({
    required this.controller,
    required this.onUse,
    required this.onBrowse,
    this.visors,
    super.key,
  });

  final PointsShopController controller;
  final PointsVisorSwitch? visors;

  /// Opens where an owned item is set up (外观设置 / 展柜 / 成就页).
  final PointsItemAction onUse;

  /// Shows a shelf when nothing of that kind is owned yet.
  final ValueChanged<PointsItemKind> onBrowse;

  @override
  Widget build(BuildContext context) {
    final equipment = ChatBubbleEquipmentScope.maybeOf(context);
    return ListenableBuilder(
      listenable: Listenable.merge([?visors, ?equipment]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) =>
            _sections(context, constraints.maxWidth, equipment),
      ),
    );
  }

  Widget _sections(
    BuildContext context,
    double width,
    ChatBubbleEquipment? equipment,
  ) {
    final tokens = context.tokens;
    final mine = PointsMineItems(controller, context);
    final gap = tokens.space.lg;
    final wide = width >= 1000;
    final visorWidth = wide ? (width - gap * 2) / 3 : (width - gap) / 2;
    final bubbleWidth = wide ? (width - gap * 3) / 4 : (width - gap) / 2;
    final visorItem = {
      for (final item in controller.catalog?.items ?? const []) item.id: item,
    };
    // A bubble that is no longer listed (D417) shows 不使用 as worn.
    final selected = equipment?.selection.itemId;
    final wornBubble = mine.bubbles.any((bubble) => bubble.id == selected)
        ? selected
        : null;
    final bubbleBlocked = equipment?.canEquip == true
        ? null
        : equipment?.readFailed == true
        ? 'mineBubbleReadFailed'
        : 'mineBubbleBlocked';
    return Column(
      key: const ValueKey('points-mine'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        Text(
          shopText(context, 'mineIntro'),
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
        _Header(
          title: pointsShelfTitle(context, PointsItemKind.visor),
          count: mine.visors.length,
          link: shopText(context, 'mineVisorSettings'),
          onLink: visorItem['visor.verdict-v2'] ?? visorItem.values.firstOrNull,
          onUse: onUse,
        ),
        Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final id in mine.visors)
              _MineTile(
                key: ValueKey('points-mine-visor-$id'),
                id: id,
                width: visorWidth,
                height: 190,
                name: _visorName(context, id),
                art: PointsMineVisorArt(id),
                worn: visors?.worn == id,
                blocked: visors == null
                    ? 'mineVisorBlocked'
                    : visors!.blockedReason(id),
                onWear: () => visors?.wear(id),
              ),
          ],
        ),
        if (mine.bubbles.isEmpty)
          _EmptyStrip(kind: PointsItemKind.chatBubble, onBrowse: onBrowse)
        else ...[
          _Header(
            title: pointsShelfTitle(context, PointsItemKind.chatBubble),
            count: mine.bubbles.length,
            onRetry: equipment?.readFailed == true && !equipment!.canEquip
                ? equipment.retryNow
                : null,
          ),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final id in [null, ...mine.bubbles.map((b) => b.id)])
                _MineTile(
                  key: ValueKey('points-mine-bubble-${id ?? 'none'}'),
                  id: id ?? 'none',
                  width: bubbleWidth,
                  height: 150,
                  name: id == null
                      ? shopText(context, 'mineNoBubble')
                      : pointsText(
                          AppStrings.of(context),
                          pointsItemPresentations[id]?.name ?? 'chatBubble',
                        ),
                  art: _BubbleArt(id),
                  worn: wornBubble == id,
                  blocked:
                      bubbleBlocked ??
                      (equipment!.busy ? 'mineBubbleBusy' : null),
                  onWear: () => equipPointsChatBubble(
                    context,
                    equipment!,
                    id,
                    refreshOwned: controller.refreshOwned,
                  ),
                ),
            ],
          ),
        ],
        if (mine.slot case final slot?)
          _Strip(
            item: slot,
            icon: StarBridgeIconSemantic.columns,
            body: shopText(context, 'slots', {
              'total': controller.slotTotal(slot.id) ?? 0,
              'max': slot.max ?? 5,
            }),
            action: shopText(context, 'mineEditShowcase'),
            onUse: onUse,
          )
        else
          _EmptyStrip(kind: PointsItemKind.slot, onBrowse: onBrowse),
        if (mine.celebration case final celebration?)
          _Strip(
            item: celebration,
            icon: StarBridgeIconSemantic.celebration,
            badge: shopText(context, 'mineCelebrationOn'),
            body: shopText(context, 'mineCelebrationBody'),
            action: shopText(context, 'viewAchievements'),
            onUse: onUse,
          ),
      ],
    );
  }

  static String _visorName(BuildContext context, String id) =>
      id == pointsDefaultVisorId
      ? shopText(context, 'default')
      : pointsText(
          AppStrings.of(context),
          pointsItemPresentations[id]?.name ?? id,
        );
}

/// The visor's key visual, centred; private renders step down to the card
/// art and then the public stand-in (D415: Verdict uses its opening frame).
class PointsMineVisorArt extends StatelessWidget {
  const PointsMineVisorArt(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) {
    final chain = [
      ?PointsShopArt.resolve('$id.hero'),
      ?PointsShopArt.resolve(id),
      ?PointsShopArt.fallback[id],
    ];
    return chain.isEmpty ? const SizedBox.expand() : _image(chain, 0);
  }

  static Widget _image(List<ImageProvider> chain, int at) => Image(
    image: chain[at],
    fit: BoxFit.cover,
    alignment: Alignment.center,
    width: double.infinity,
    height: double.infinity,
    filterQuality: FilterQuality.medium,
    errorBuilder: (_, _, _) =>
        at + 1 < chain.length ? _image(chain, at + 1) : const SizedBox.expand(),
  );
}

class _BubbleArt extends StatelessWidget {
  const _BubbleArt(this.id);

  final String? id;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ColoredBox(
      color: tokens.surfaces.ground.fill.withValues(alpha: 0.6),
      child: Padding(
        padding: EdgeInsets.all(tokens.space.md),
        child: Center(
          child: id == null
              ? Text(
                  shopText(context, 'mineNoBubbleSample'),
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: tokens.colors.textSecondary),
                )
              : PointsChatBubblePreview(itemId: id, single: true),
        ),
      ),
    );
  }
}

class _MineTile extends StatelessWidget {
  const _MineTile({
    required this.id,
    required this.width,
    required this.height,
    required this.name,
    required this.art,
    required this.worn,
    required this.blocked,
    required this.onWear,
    super.key,
  });

  final String id, name;
  final double width, height;
  final Widget art;
  final bool worn;
  final String? blocked;
  final VoidCallback onWear;

  static const _panel = 48.0;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final accent = tokens.colors.accent;
    final grey = blocked != null;
    final card = PointsHoverFrame(
      width: width,
      height: height,
      edge: worn ? accent : null,
      builder: (hover) => Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            bottom: _panel,
            child: Opacity(opacity: grey && !worn ? 0.4 : 1, child: art),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _panel,
            child: ColoredBox(
              color: tokens.surfaces.panel.fill.withValues(alpha: 0.96),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: tokens.space.md),
                child: Row(
                  spacing: tokens.space.sm,
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: grey && !worn
                                  ? tokens.colors.textSecondary
                                  : tokens.colors.textPrimary,
                            ),
                          ),
                          if (blocked case final reason?)
                            Text(
                              shopText(context, reason),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(
                                color: tokens.colors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (worn)
                      PointsTag(
                        shopText(context, 'mineWorn'),
                        color: accent,
                        solid: true,
                      )
                    else
                      StarBridgeActionButton(
                        controlKey: ValueKey('points-mine-wear-$id'),
                        kind: hover && !grey
                            ? StarBridgeActionKind.primary
                            : StarBridgeActionKind.secondary,
                        onActivate: grey ? null : (_) => onWear(),
                        child: Text(shopText(context, 'mineSwitch')),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (!worn) return card;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: tokens.shape.medium,
        boxShadow: [
          BoxShadow(color: accent.withValues(alpha: 0.3), blurRadius: 18),
        ],
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: tokens.shape.medium,
          border: Border.all(color: accent, width: 1.6),
        ),
        child: card,
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.count,
    this.link,
    this.onLink,
    this.onUse,
    this.onRetry,
  });

  final String title;
  final int count;
  final VoidCallback? onRetry;
  final String? link;
  final PointsCatalogItem? onLink;
  final PointsItemAction? onUse;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final target = onLink;
    return Row(
      spacing: tokens.space.md,
      children: [
        Expanded(child: PointsDeepSectionTitle(title)),
        Text(
          shopText(context, 'mineCount', {'count': count}),
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
        if (link != null && target != null && onUse != null)
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: (source) => onUse!(context, target, source),
            child: Text('$link ›'),
          ),
        if (onRetry case final retry?)
          StarBridgeActionButton(
            controlKey: const ValueKey('points-mine-bubble-retry'),
            kind: StarBridgeActionKind.secondary,
            onActivate: (_) => retry(),
            child: Text(shopText(context, 'mineBubbleRetry')),
          ),
      ],
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.item,
    required this.icon,
    required this.body,
    required this.action,
    required this.onUse,
    this.badge,
  });

  final PointsCatalogItem item;
  final StarBridgeIconSemantic icon;
  final String body, action;
  final String? badge;
  final PointsItemAction onUse;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final look = PointsItemPresentation.forItem(item, AppStrings.of(context));
    return Container(
      key: ValueKey('points-mine-strip-${item.id}'),
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.lg,
        vertical: tokens.space.md,
      ),
      decoration: BoxDecoration(
        color: tokens.surfaces.panel.fill,
        borderRadius: tokens.shape.medium,
        border: Border.all(color: tokens.surfaces.panel.border),
      ),
      child: Row(
        spacing: tokens.space.md,
        children: [
          StarBridgeIcon(icon, size: 22, color: tokens.colors.accent),
          Text(
            look.name,
            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (badge case final badge?)
            PointsTag(badge, color: tokens.colors.accent, solid: true),
          Expanded(
            child: Text(
              body,
              style: text.bodyMedium?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ),
          StarBridgeActionButton(
            controlKey: ValueKey('points-mine-use-${item.id}'),
            onActivate: (source) => onUse(context, item, source),
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

class _EmptyStrip extends StatelessWidget {
  const _EmptyStrip({required this.kind, required this.onBrowse});

  final PointsItemKind kind;
  final ValueChanged<PointsItemKind> onBrowse;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    return Container(
      key: ValueKey('points-mine-empty-${kind.name}'),
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.lg,
        vertical: tokens.space.sm,
      ),
      decoration: BoxDecoration(
        borderRadius: tokens.shape.medium,
        border: Border.all(color: tokens.surfaces.panel.border),
      ),
      child: Row(
        spacing: tokens.space.md,
        children: [
          Text(
            pointsShelfTitle(context, kind),
            style: text.titleSmall?.copyWith(
              color: tokens.colors.textSecondary,
            ),
          ),
          Expanded(
            child: Text(
              shopText(context, 'mineNone'),
              style: text.bodyMedium?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ),
          StarBridgeActionButton(
            controlKey: ValueKey('points-mine-browse-${kind.name}'),
            kind: StarBridgeActionKind.secondary,
            onActivate: (_) => onBrowse(kind),
            child: Text('${shopText(context, 'mineBrowse')} ›'),
          ),
        ],
      ),
    );
  }
}
