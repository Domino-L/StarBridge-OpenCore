import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/ships/ship_catalog_display.dart';
import '../../shared/ships/ship_category_colors.dart';
import '../../shared/ships/ship_vehicle_icon.dart';
import '../hangar/local_hangar_manufacturers.dart';
import '../hangar/local_hangar_wall_card.dart';
import '../hangar/ship_specifications_port.dart';
import 'ship_display_names.dart';
import 'ship_info_art_cap.dart';
import 'ship_info_copy.dart';
import 'ship_info_view.dart';

const shipInfoImageAlignment = Alignment(0, .25);

class ShipInfoHero extends StatelessWidget {
  const ShipInfoHero({required this.view, super.key});

  final ShipInfoView view;

  @override
  Widget build(BuildContext context) {
    final copy = ShipInfoCopy(context);
    final theme = Theme.of(context).textTheme;
    final role = view.role;
    final size = view.size;
    final status = copy.status(view.status);
    final scrim = context.tokens.colors.scrim.withValues(alpha: 1);
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        key: view.heroKey,
        height: (box.maxWidth / 2.4).clamp(156.0, double.infinity),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (view.hero case final hero?)
              ShipInfoArtCap(alignment: shipInfoImageAlignment, child: hero)
            else
              ShipInfoPlaceholder(model: view.model),
            // Both scrims use the theme's scrim token, so the white text on
            // the art stays readable in light and dark styles alike.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      scrim.withValues(alpha: .79),
                      scrim.withValues(alpha: 0),
                    ],
                    stops: const [0, .36],
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      scrim.withValues(alpha: 0),
                      scrim.withValues(alpha: .9),
                      scrim,
                    ],
                    stops: const [.42, .82, 1],
                  ),
                ),
              ),
            ),
            if (view.manufacturer case final manufacturer?
                when manufacturer.trim().isNotEmpty)
              PositionedDirectional(
                top: 9,
                start: 16,
                end: 54,
                child: _ShipInfoMaker(manufacturer: manufacturer),
              ),
            if (view.close case final close?)
              PositionedDirectional(top: 6, end: 8, child: close),
            PositionedDirectional(
              start: 16,
              end: 16,
              bottom: 9,
              child: DefaultTextStyle(
                style: const TextStyle(color: Colors.white),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      copy.title,
                      style: theme.labelSmall?.copyWith(color: Colors.white70),
                    ),
                    Text(
                      view.name,
                      key: view.nameKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        height: 1.12,
                      ),
                    ),
                    if (view.subtitle case final subtitle?)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.bodySmall?.copyWith(color: Colors.white70),
                      ),
                    if (role != null ||
                        size != null ||
                        status != null ||
                        view.formerlyOwned)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Wrap(
                          spacing: 5,
                          runSpacing: 3,
                          children: [
                            if (view.formerlyOwned)
                              _HeroTag(
                                copy.hangar.formerlyOwned,
                                color: Color.lerp(
                                  context.tokens.colors.warning,
                                  Colors.white,
                                  .45,
                                )!,
                              ),
                            if (role != null)
                              _HeroTag(
                                role,
                                color: Color.lerp(
                                  shipCategoryColor(
                                    context,
                                    view.category ?? 'unknown',
                                  ),
                                  Colors.white,
                                  .32,
                                )!,
                              ),
                            if (size != null) _HeroTag(size),
                            if (status != null) _HeroTag(status),
                          ],
                        ),
                      ),
                    ?view.heroControl,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ShipInfoPlaceholder extends StatelessWidget {
  const ShipInfoPlaceholder({required this.model, super.key});

  final String model;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const Key('ship-info-placeholder'),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          context.tokens.surfaces.raised.fill,
          context.tokens.surfaces.ground.fill,
        ],
      ),
    ),
    child: Align(
      alignment: const Alignment(0, -.25),
      child: ExcludeSemantics(
        child: ShipVehicleIcon(
          names: [model],
          size: 58,
          fallback: const StandardIcon(
            StandardIconSemantic.rocketLaunch,
            size: 46,
            color: Colors.white54,
          ),
        ),
      ),
    ),
  );
}

class _ShipInfoMaker extends StatefulWidget {
  const _ShipInfoMaker({required this.manufacturer});

  final String manufacturer;

  @override
  State<_ShipInfoMaker> createState() => _ShipInfoMakerState();
}

class _ShipInfoMakerState extends State<_ShipInfoMaker> {
  @override
  void initState() {
    super.initState();
    LocalHangarMakerLogos.instance.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.manufacturer.trim();
    final maker = LocalHangarManufacturers.find(name);
    return Row(
      children: [
        if (maker != null && LocalHangarMakerLogos.instance.has(maker))
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: LocalHangarMakerMark(
              maker: maker,
              height: 28,
              maxWidth: 74,
              onArt: true,
            ),
          ),
        Flexible(
          child: Text(
            maker?.en ?? name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: Colors.white),
          ),
        ),
      ],
    );
  }
}

class _HeroTag extends StatelessWidget {
  const _HeroTag(this.label, {this.color = Colors.white});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: .44)),
      color: color.withValues(alpha: .12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    ),
  );
}

class ShipInfoSpecs extends StatelessWidget {
  const ShipInfoSpecs({required this.specifications, super.key});

  final ShipInfoSpecifications specifications;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final copy = ShipInfoCopy(context);
    final cells = specifications.cells;
    final line = BorderSide(color: tokens.surfaces.panel.border);
    return Column(
      key: const Key('ship-info-specifications'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surfaces.raised.fill,
            border: Border.all(color: tokens.surfaces.panel.border),
            borderRadius: tokens.shape.small,
          ),
          // One row while every cell has room; a narrow card wraps into even
          // rows (six cells: 3 + 3) instead of squeezing the numbers.
          child: LayoutBuilder(
            builder: (context, box) {
              final columns = shipInfoSpecColumns(cells.length, box.maxWidth);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var start = 0; start < cells.length; start += columns)
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var column = 0; column < columns; column++)
                            Expanded(
                              child: start + column >= cells.length
                                  ? const SizedBox.shrink()
                                  : Container(
                                      key: Key(
                                        'ship-info-spec-${cells[start + column].key}',
                                      ),
                                      decoration: BoxDecoration(
                                        border: BorderDirectional(
                                          start: column == 0
                                              ? BorderSide.none
                                              : line,
                                          top: start == 0
                                              ? BorderSide.none
                                              : line,
                                        ),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 8,
                                      ),
                                      child: _SpecValue(
                                        cell: cells[start + column],
                                      ),
                                    ),
                            ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 5),
        Text(
          copy.specificationsSource(specifications.dataVersion),
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
      ],
    );
  }
}

/// The narrowest a specification cell may be before the row wraps.
const shipInfoSpecMinCellWidth = 112.0;

/// Cells per row: all of them when they fit, else the fewest even rows.
int shipInfoSpecColumns(int cells, double width) {
  if (cells <= 1 || !width.isFinite) return cells < 1 ? 1 : cells;
  final fit = (width / shipInfoSpecMinCellWidth).floor().clamp(1, cells);
  final rows = (cells / fit).ceil();
  return (cells / rows).ceil();
}

class _SpecValue extends StatelessWidget {
  const _SpecValue({required this.cell});

  final ShipInfoSpecCell cell;

  @override
  Widget build(BuildContext context) {
    final copy = ShipInfoCopy(context);
    final text = Theme.of(context).textTheme;
    final muted = text.labelSmall?.copyWith(
      color: context.tokens.colors.textSecondary,
    );
    final sameUnit = cell.values.every(
      (field) => field.unit == cell.values.first.unit,
    );
    final details = cell.key == 'dps'
        ? cell.values.map((field) => copy.spec(field.key)).join(' + ')
        : cell.details
              .map((field) => '${copy.spec(field.key)} ${_withUnit(field)}')
              .join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(copy.spec(cell.key), style: muted),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text.rich(
            TextSpan(
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              children: [
                for (var index = 0; index < cell.values.length; index++) ...[
                  if (index != 0) const TextSpan(text: ' + '),
                  TextSpan(text: cell.values[index].value),
                  if ((!sameUnit || index == cell.values.length - 1) &&
                      cell.values[index].unit.isNotEmpty)
                    TextSpan(text: ' ${cell.values[index].unit}', style: muted),
                ],
              ],
            ),
          ),
        ),
        if (details.isNotEmpty)
          StarBridgeTooltip(
            message: details,
            child: Text(
              details,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          ),
      ],
    );
  }

  String _withUnit(ShipSpecificationField field) =>
      [field.value, if (field.unit.isNotEmpty) field.unit].join(' ');
}

class ShipInfoLocalHistory extends StatelessWidget {
  const ShipInfoLocalHistory({
    required this.mine,
    required this.formerlyOwned,
    super.key,
  });

  final ShipInfoMine mine;
  final bool formerlyOwned;

  @override
  Widget build(BuildContext context) {
    final copy = ShipInfoCopy(context);
    final hangar = copy.hangar;
    final from = mine.fromModel;
    final origin = switch (mine.origin) {
      'giftClaimed' => hangar.giftClaimed,
      'upgraded' when from != null => hangar.upgradedFrom(
        ShipDisplayNames.primary(
          hangar.locale,
          original: from.title,
          simplifiedChinese: from.cn,
          traditionalChinese: from.tw,
        ),
      ),
      _ => null,
    };
    final acquired = mine.acquiredOn;
    final removed = formerlyOwned ? mine.removedOn : null;
    if (acquired == null && origin == null && removed == null) {
      return const SizedBox.shrink();
    }
    final date = MaterialLocalizations.of(context).formatCompactDate;
    final tokens = context.tokens;
    final accent = tokens.colors.warning;
    return Container(
      key: const Key('ship-info-mine'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          accent.withValues(alpha: .10),
          tokens.surfaces.panel.fill,
        ),
        border: BorderDirectional(start: BorderSide(color: accent, width: 3)),
      ),
      child: Wrap(
        spacing: 22,
        runSpacing: 8,
        children: [
          Text(copy.mine, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (acquired != null)
            ShipInfoFact(label: hangar.logAcquiredOn, value: date(acquired)),
          if (origin != null) ShipInfoFact(label: copy.origin, value: origin),
          if (removed != null)
            ShipInfoFact(label: hangar.removedAt, value: date(removed)),
        ],
      ),
    );
  }
}

class ShipInfoFact extends StatelessWidget {
  const ShipInfoFact({required this.label, required this.value, super.key});

  final String label, value;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: context.tokens.colors.textSecondary),
      ),
      Text(value),
    ],
  );
}

class ShipInfoFooter extends StatelessWidget {
  const ShipInfoFooter({
    required this.priceCents,
    required this.actions,
    super.key,
  });

  final int? priceCents;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final price = priceCents;
    final buttons = Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 4,
        children: actions,
      ),
    );
    final priceText = price == null
        ? null
        : Wrap(
            key: const Key('ship-info-price'),
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                ShipInfoCopy(context).price,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                '${ShipCatalogDisplay.usd(price)} USD',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.colors.info,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          );
    return Container(
      key: const Key('ship-info-footer'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surfaces.raised.fill,
        border: Border(top: BorderSide(color: tokens.surfaces.panel.border)),
      ),
      child: priceText == null
          ? buttons
          : actions.isEmpty
          ? priceText
          : Row(
              children: [
                Expanded(flex: 2, child: priceText),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: buttons),
              ],
            ),
    );
  }
}
