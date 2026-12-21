import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../design_system/icons/standard_icon.dart';
import '../journal_models.dart';
import 'journal_copy.dart';
import 'journal_parts.dart';

const journalTopShipCards = 6;
const journalShipRows = 15;
const journalPlaceTiles = 6;
const journalPlaceChips = 8;
const journalMomentTiles = 6;

/// A ship's figures. Hours are only shown as the headline when they cover
/// every day the ship was driven.
({String value, String note}) journalShipLine(
  JournalCopy copy,
  JournalShip ship,
) {
  final seconds = ship.secondsEstimate;
  final days = copy.t('driveDays', {'count': ship.activeDays});
  if (ship.partial || seconds == null) {
    return (value: days, note: seconds == null ? '' : copy.about(seconds));
  }
  final boardings = ship.boardings ?? 0;
  final destroyed = ship.destroyed ?? 0;
  return (
    value: copy.about(seconds),
    note: [
      if (boardings > 0) copy.t('boardings', {'count': boardings}),
      if (destroyed > 0) copy.t('destroyed', {'count': destroyed}),
    ].join(' · '),
  );
}

String journalPlaceLine(JournalCopy copy, JournalPlace place, DateTime month) {
  final first =
      place.firstKnownVisit.year == month.year &&
      place.firstKnownVisit.month == month.month;
  if (place.visits == 1) {
    return copy.t(first ? 'firstVisit' : 'visits', {'count': 1});
  }
  return copy.t('visits', {'count': place.visits});
}

/// Picture, date and words for a moment.
class JournalMomentTile extends StatelessWidget {
  const JournalMomentTile({
    required this.copy,
    required this.month,
    required this.moment,
    super.key,
  });

  final JournalCopy copy;
  final JournalMonth month;
  final JournalMoment moment;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final (asset, fallback) = journalSubjectPicture(copy, month, moment);
    return Container(
      height: 56,
      decoration: BoxDecoration(color: style.fill, borderRadius: style.radius),
      clipBehavior: Clip.antiAlias,
      child: Row(
        spacing: 12,
        children: [
          SizedBox(
            width: 112,
            height: 56,
            child: JournalPicture(asset, fallback: fallback),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(copy.date(moment.date), style: style.note),
                Text(
                  copy.moment(moment, month),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style.size(14, FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

(String?, StandardIconSemantic) journalSubjectPicture(
  JournalCopy copy,
  JournalMonth month,
  JournalStar star,
) {
  final id = star.subjectId ?? '';
  return switch (star.kind) {
    JournalKind.firstShip ||
    JournalKind.returnShip ||
    JournalKind.shipAdded => (month.shipCatalog[id]?.image, journalShipIcon),
    JournalKind.firstPlace || JournalKind.streakPlace => (
      journalPlaceArt(month.placeCatalog[id]),
      journalPlaceIcon,
    ),
    JournalKind.achievement => (copy.achievement(id)?.asset, journalMomentIcon),
    JournalKind.streakOnline ||
    JournalKind.longestDay => (null, journalMomentIcon),
  };
}

/// The month at a glance: most driven ships, most visited places, moments.
class JournalHighlights extends StatelessWidget {
  const JournalHighlights({
    required this.copy,
    required this.month,
    required this.onShips,
    required this.onPlaces,
    required this.onMoments,
    super.key,
  });

  final JournalCopy copy;
  final JournalMonth month;
  final VoidCallback? onShips;
  final VoidCallback? onPlaces;
  final VoidCallback? onMoments;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    Widget title(String words, String? more, VoidCallback? onMore) => SizedBox(
      height: 30,
      child: Row(
        children: [
          Expanded(child: Text(words, style: style.head)),
          if (more != null && onMore != null)
            JournalButton(more, onPressed: onMore),
        ],
      ),
    );
    final since = month.shipHoursSince;
    final first = month.firstRecordedDate;
    // Only months holding days from before per-ship hours need the note.
    final note =
        since != null &&
            first != null &&
            since.isAfter(first) &&
            month.ships.any((ship) => ship.partial)
        ? copy.t('shipHoursSince', {'date': copy.date(since)})
        : null;
    final base = note == null ? 310.0 : 328.0;
    // The leading ship gets a frame close to the shape of the ship pictures.
    double heightFor(double width) {
      final card = width >= 720 ? (width - 12) / 2 : width;
      return base + ((card - 32) / 2.2).clamp(150.0, 240.0) - 150;
    }

    Widget? shipsCard(double height) => month.ships.isEmpty
        ? null
        : JournalCard(
            key: const Key('journal-top-ships'),
            height: height,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                title(
                  copy.t('topShips'),
                  month.ships.length > 3
                      ? copy.t('allShips', {'count': month.ships.length})
                      : null,
                  onShips,
                ),
                const SizedBox(height: 10),
                Expanded(child: _lead(month.ships.first)),
                for (final ship in month.ships.skip(1).take(2))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      spacing: 12,
                      children: [
                        JournalThumb(
                          month.shipCatalog[ship.modelId]?.image,
                          width: 72,
                          height: 36,
                          fallback: journalShipIcon,
                        ),
                        Expanded(
                          child: Text(
                            copy.ship(month.shipCatalog, ship.modelId),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.body,
                          ),
                        ),
                        Text(
                          journalShipLine(copy, ship).value,
                          style: style.size(13, null, style.soft),
                        ),
                      ],
                    ),
                  ),
                if (note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.note,
                    ),
                  ),
              ],
            ),
          );

    Widget? placesCard(double height) => month.places.isEmpty
        ? null
        : JournalCard(
            key: const Key('journal-top-places'),
            height: height,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                title(
                  copy.t('topPlaces'),
                  month.places.length > 3
                      ? copy.t('allPlaces', {'count': month.places.length})
                      : null,
                  onPlaces,
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      for (final place in month.places.take(3))
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) => Row(
                              spacing: 12,
                              children: [
                                // One or two places leave tall rows; the
                                // picture stays a small square.
                                SizedBox.square(
                                  dimension: math.min(box.maxHeight, 96),
                                  child: ClipRRect(
                                    borderRadius: style.radius,
                                    child: JournalPicture(
                                      journalPlaceArt(
                                        month.placeCatalog[place.placeId],
                                      ),
                                      fallback: journalPlaceIcon,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    copy.place(
                                      month.placeCatalog,
                                      place.placeId,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: style.strong,
                                  ),
                                ),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: box.maxWidth * .4,
                                  ),
                                  child: Text(
                                    journalPlaceLine(copy, place, month.month),
                                    maxLines: 2,
                                    textAlign: TextAlign.end,
                                    overflow: TextOverflow.ellipsis,
                                    style: style.size(13, null, style.soft),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );

    final moments = month.moments.length < 2
        ? null
        : JournalCard(
            key: const Key('journal-top-moments'),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                title(
                  copy.t('moments'),
                  month.moments.length > 3
                      ? copy.t('allMoments', {'count': month.moments.length})
                      : null,
                  onMoments,
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, box) {
                    final columns = box.maxWidth < 620 ? 1 : 3;
                    return JournalGrid(
                      columns: columns,
                      children: [
                        for (final moment in month.moments.take(3))
                          JournalMomentTile(
                            copy: copy,
                            month: month,
                            moment: moment,
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          );

    return LayoutBuilder(
      builder: (context, box) {
        final height = heightFor(box.maxWidth);
        final ships = shipsCard(height);
        final places = placesCard(height);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (ships != null && places != null && box.maxWidth >= 720)
              Row(
                spacing: 12,
                children: [
                  Expanded(child: ships),
                  Expanded(child: places),
                ],
              )
            else ...[
              ?ships,
              ?places,
            ],
            ?moments,
          ],
        );
      },
    );
  }

  Widget _lead(JournalShip ship) {
    final line = journalShipLine(copy, ship);
    return JournalCaptioned(
      asset: month.shipCatalog[ship.modelId]?.image,
      name: copy.ship(month.shipCatalog, ship.modelId),
      note: [line.value, line.note].where((e) => e.isNotEmpty).join(' · '),
      fallback: journalShipIcon,
    );
  }
}

/// Every ship of a busy month: pictures for the leaders, rows for the rest.
class JournalShipSection extends StatefulWidget {
  const JournalShipSection({
    required this.copy,
    required this.month,
    super.key,
  });

  final JournalCopy copy;
  final JournalMonth month;

  @override
  State<JournalShipSection> createState() => _JournalShipSectionState();
}

class _JournalShipSectionState extends State<JournalShipSection> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final copy = widget.copy;
    final month = widget.month;
    final ships = month.ships;
    final rest = ships.skip(journalTopShipCards).toList();
    final shown = _all ? rest : rest.take(journalShipRows).toList();
    final longest = ships.fold<int>(
      1,
      (best, ship) => math.max(best, ship.secondsEstimate ?? 0),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JournalHeading(
          copy.t('ships'),
          copy.t('monthShips', {'count': ships.length}),
        ),
        LayoutBuilder(
          builder: (context, box) => JournalGrid(
            columns: box.maxWidth < 620 ? 1 : 2,
            children: [
              for (final ship in ships.take(journalTopShipCards))
                _card(style, ship, longest),
            ],
          ),
        ),
        if (shown.isNotEmpty) ...[
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) => JournalGrid(
              columns: box.maxWidth < 560 ? 1 : (box.maxWidth < 800 ? 2 : 3),
              gap: 16,
              rowGap: 0,
              children: [
                for (final (index, ship) in shown.indexed)
                  _row(style, index + journalTopShipCards + 1, ship),
              ],
            ),
          ),
        ],
        if (rest.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: JournalButton(
                copy.t('moreShips', {'count': rest.length - shown.length}),
                key: const Key('journal-more-ships'),
                onPressed: () => setState(() => _all = true),
              ),
            ),
          ),
      ],
    );
  }

  Widget _card(JournalStyle style, JournalShip ship, int longest) {
    final line = journalShipLine(widget.copy, ship);
    return JournalCard(
      height: 76,
      padding: const EdgeInsets.all(8),
      child: Row(
        spacing: 12,
        children: [
          JournalThumb(
            widget.month.shipCatalog[ship.modelId]?.image,
            width: 116,
            height: 58,
            fallback: journalShipIcon,
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Text(
                        widget.copy.ship(
                          widget.month.shipCatalog,
                          ship.modelId,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.strong,
                      ),
                    ),
                    Text(line.value, style: style.strong),
                    const SizedBox(width: 0),
                  ],
                ),
                Text(
                  line.note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.note,
                ),
                const SizedBox(height: 6),
                // Share of the month's longest, on a full-width track.
                Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: style.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: ((ship.secondsEstimate ?? 0) / longest).clamp(
                      0.0,
                      1.0,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: style.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(JournalStyle style, int rank, JournalShip ship) => Container(
    height: 34,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: style.line)),
    ),
    child: Row(
      spacing: 8,
      children: [
        SizedBox(width: 24, child: Text('$rank', style: style.note)),
        Expanded(
          child: Text(
            widget.copy.ship(widget.month.shipCatalog, ship.modelId),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.size(13),
          ),
        ),
        Text(journalShipLine(widget.copy, ship).value, style: style.note),
      ],
    ),
  );
}

/// Picture tiles for the most visited places, chips for the others.
class JournalPlaceSection extends StatefulWidget {
  const JournalPlaceSection({
    required this.copy,
    required this.month,
    super.key,
  });

  final JournalCopy copy;
  final JournalMonth month;

  @override
  State<JournalPlaceSection> createState() => _JournalPlaceSectionState();
}

class _JournalPlaceSectionState extends State<JournalPlaceSection> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final copy = widget.copy;
    final month = widget.month;
    final places = month.places;
    final rest = places.skip(journalPlaceTiles).toList();
    final shown = _all ? rest : rest.take(journalPlaceChips).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JournalHeading(
          copy.t('places'),
          copy.t('monthPlaces', {'count': places.length}),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth < 700 ? 3 : journalPlaceTiles;
            return JournalGrid(
              columns: columns,
              children: [
                for (final place in places.take(journalPlaceTiles))
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: style.radius,
                          child: JournalPicture(
                            journalPlaceArt(month.placeCatalog[place.placeId]),
                            fallback: journalPlaceIcon,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        copy.place(month.placeCatalog, place.placeId),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.strong,
                      ),
                      Text(
                        journalPlaceLine(copy, place, month.month),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.note,
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
        if (shown.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final place in shown)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: style.fill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${copy.place(month.placeCatalog, place.placeId)} · '
                    '${journalPlaceLine(copy, place, month.month)}',
                    style: style.size(13),
                  ),
                ),
            ],
          ),
        ],
        if (rest.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: JournalButton(
                copy.t('morePlaces', {'count': rest.length - shown.length}),
                key: const Key('journal-more-places'),
                onPressed: () => setState(() => _all = true),
              ),
            ),
          ),
      ],
    );
  }
}

class JournalMomentSection extends StatefulWidget {
  const JournalMomentSection({
    required this.copy,
    required this.month,
    super.key,
  });

  final JournalCopy copy;
  final JournalMonth month;

  @override
  State<JournalMomentSection> createState() => _JournalMomentSectionState();
}

class _JournalMomentSectionState extends State<JournalMomentSection> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final moments = widget.month.moments;
    final shown = _all ? moments : moments.take(journalMomentTiles).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JournalHeading(
          copy.t('moments'),
          copy.t('monthMoments', {'count': moments.length}),
        ),
        LayoutBuilder(
          builder: (context, box) => JournalGrid(
            columns: box.maxWidth < 620 ? 1 : 2,
            children: [
              for (final moment in shown)
                JournalMomentTile(
                  copy: copy,
                  month: widget.month,
                  moment: moment,
                ),
            ],
          ),
        ),
        if (moments.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: JournalButton(
                copy.t('moreMoments', {'count': moments.length - shown.length}),
                key: const Key('journal-more-moments'),
                onPressed: () => setState(() => _all = true),
              ),
            ),
          ),
      ],
    );
  }
}
