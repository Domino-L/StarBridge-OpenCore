import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_announcement_body.dart';
import 'organization_activity_copy.dart';
import 'organization_activity_deck_switch.dart';
import 'organization_activity_frost.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_rows.dart';
import 'organization_holo_art.dart';

class OrganizationActivitySizing extends InheritedWidget {
  const OrganizationActivitySizing({
    required this.compact,
    required super.child,
    super.key,
  });
  final bool compact;
  static bool isCompact(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<OrganizationActivitySizing>()
          ?.compact ??
      false;
  @override
  bool updateShouldNotify(OrganizationActivitySizing oldWidget) =>
      compact != oldWidget.compact;
}

class OrganizationActivityLayout extends StatelessWidget {
  const OrganizationActivityLayout({
    required this.title,
    required this.art,
    required this.clearStage,
    required this.stage,
    this.stageOwnsScroll = false,
    this.halfStage = false,
    this.calendar,
    this.allEvents,
    this.animateClose = false,
    required this.shelves,
    this.optionalShelvesFrom,
    required this.directory,
    super.key,
  });
  final String title;
  final OrganizationHoloArt? art;
  final bool clearStage;
  final Widget stage;
  final bool stageOwnsScroll, halfStage;
  final VoidCallback? calendar;
  final Widget? allEvents;

  /// The viewer left the all-events page: its close plays in reverse.
  final bool animateClose;
  final List<Widget> shelves;

  /// Rows from this index on are "coming soon" fillers (D204).
  final int? optionalShelvesFrom;
  final Widget Function(int visibleShelves) directory;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final narrow = box.maxWidth < 800;
      final middle = !narrow && box.maxWidth < 1200;
      final visibleShelves = narrow ? shelves.length : (middle ? 2 : 3);
      final height = box.hasBoundedHeight ? box.maxHeight : 550.0;
      if (height < 100) return const SizedBox.shrink();
      final s = ActivityMetrics.forWidth(box.maxWidth);
      final narrowHeadingHeight = s(ActivityPx.stackedHeading);
      final footerHeight = s(ActivityPx.footerHeight);
      final bodyHeight = height - narrowHeadingHeight - footerHeight;
      final narrowStageHeight = shelves.isEmpty ? bodyHeight : bodyHeight * .59;
      const stackedShelfPadding = EdgeInsets.fromLTRB(20, 28, 20, 16);
      const stackedShelfGap = 18.0;
      final top = height * .059;
      final stageTop = stageOwnsScroll
          ? math.min(s(ActivityPx.stageHeadingTop), height * .15)
          : math.max(38.0, height * .119);
      // The diagonal ends on the footer rule, not above it.
      final bottom = math.max(top + 1, height - footerHeight);
      final geometry = _DeckGeometry(middle, top, bottom);
      final stageClip = _PollDeckClip(geometry, box.maxWidth, stageTop);
      final colors = context.tokens.colors;
      final optionalShelvesFrom = this.optionalShelvesFrom ?? shelves.length;
      final heading = Padding(
        padding: EdgeInsets.fromLTRB(
          s(ActivityPx.headingInset),
          s(ActivityPx.headingTop),
          s(ActivityPx.headingInset),
          0,
        ),
        child: Row(
          children: [
            // The organisation name heads the activity page (D204).
            Expanded(
              child: Text(
                title.trim().isEmpty ? activityText(context, 'heading') : title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: s(ActivityPx.panelHeading),
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (calendar != null)
              OutlinedButton(
                key: const Key('activity-calendar'),
                onPressed: calendar,
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textPrimary,
                  side: const BorderSide(color: Colors.white38),
                  shape: const RoundedRectangleBorder(),
                  minimumSize: Size(0, s(ActivityPx.stageButtonHeight)),
                  padding: EdgeInsets.symmetric(
                    horizontal: s(ActivityPx.footerItemInset),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  // Keep the theme's family and CJK fallback.
                  textStyle:
                      (Theme.of(context).textTheme.labelLarge ??
                              const TextStyle())
                          .copyWith(
                            fontSize: s(ActivityPx.small),
                            fontWeight: FontWeight.w600,
                          ),
                ),
                child: Text(
                  activityStringOf(context, 'activity.directory.calendar'),
                ),
              ),
          ],
        ),
      );
      final footer = SizedBox(
        height: footerHeight,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: s(ActivityPx.footerInset)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: Colors.white38,
                  width: s(ActivityPx.rule),
                ),
              ),
            ),
            child: directory(visibleShelves),
          ),
        ),
      );
      return OrganizationActivitySizing(
        compact: narrow || middle,
        child: ActivityMetrics(
          width: box.maxWidth,
          child: ClipRect(
            child: SizedBox(
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  OrganizationActivityFrost(
                    art: art,
                    clearStage: clearStage,
                    halfStage: halfStage,
                    verticalShadesOnly: allEvents != null,
                    stageClip: narrow || allEvents != null ? null : geometry,
                    stackedStageEnd: narrow && allEvents == null
                        ? narrowHeadingHeight + narrowStageHeight
                        : null,
                  ),
                  Positioned.fill(
                    child: ActivityDeckSwitch(
                      history: allEvents,
                      footerHeight: footerHeight,
                      animateClose: animateClose,
                      deck: narrow
                          ? Column(
                              key: const Key('activity-layout-stacked'),
                              children: [
                                SizedBox(
                                  height: narrowHeadingHeight,
                                  child: heading,
                                ),
                                SizedBox(
                                  height: narrowStageHeight,
                                  child: stageOwnsScroll
                                      ? ActivityPollDeck(
                                          height: narrowStageHeight,
                                          edgeAt: (_) => box.maxWidth,
                                          inset: 20,
                                          panelTop: narrowHeadingHeight,
                                          child: stage,
                                        )
                                      : ActivityStageViewport(
                                          height: narrowStageHeight - 32,
                                          child: SingleChildScrollView(
                                            padding: const EdgeInsets.fromLTRB(
                                              20,
                                              20,
                                              20,
                                              12,
                                            ),
                                            child: stage,
                                          ),
                                        ),
                                ),
                                if (shelves.isNotEmpty)
                                  Expanded(
                                    child: SingleChildScrollView(
                                      padding: stackedShelfPadding,
                                      // Real rows scroll; a "coming soon"
                                      // filler shows whole or not at all.
                                      child: ActivityStackedRows(
                                        optionalFrom: optionalShelvesFrom,
                                        viewport:
                                            bodyHeight -
                                            narrowStageHeight -
                                            stackedShelfPadding.vertical,
                                        gap: stackedShelfGap,
                                        children: [
                                          for (final shelf in shelves)
                                            ActivityShelfViewport(
                                              height:
                                                  bodyHeight -
                                                  narrowStageHeight -
                                                  stackedShelfPadding.vertical -
                                                  stackedShelfGap,
                                              child: shelf,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                SizedBox(height: footerHeight),
                              ],
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                CustomPaint(
                                  key: Key(
                                    middle
                                        ? 'activity-layout-compact'
                                        : 'activity-layout-wide',
                                  ),
                                  painter: _Glass(
                                    geometry,
                                    shelves.isEmpty ? 0 : visibleShelves,
                                    footerHeight: footerHeight,
                                    // D501: the glass meets the frame.
                                    rightInset: 0,
                                    stroke: s(ActivityPx.diagonalStroke),
                                    rule: s(ActivityPx.rule),
                                    topRule: s(ActivityPx.glassHighlight),
                                  ),
                                ),
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  child: heading,
                                ),
                                Positioned(
                                  left: 0,
                                  top: stageTop,
                                  right: box.maxWidth - stageClip.edgeAt(0),
                                  bottom: footerHeight,
                                  child: stageOwnsScroll
                                      ? ClipPath(
                                          clipper: stageClip,
                                          child: ActivityPollDeck(
                                            height: math.max(
                                              0,
                                              height - stageTop - footerHeight,
                                            ),
                                            edgeAt: stageClip.edgeAt,
                                            inset: s(ActivityPx.stageInset),
                                            panelTop: stageTop,
                                            child: stage,
                                          ),
                                        )
                                      : Padding(
                                          padding: EdgeInsets.only(
                                            left: 44,
                                            right:
                                                box.maxWidth *
                                                    (geometry.xAt(stageTop) -
                                                        geometry.endX) +
                                                24,
                                          ),
                                          child: ActivityStageViewport(
                                            height: math.max(
                                              0,
                                              height - stageTop - footerHeight,
                                            ),
                                            child: SingleChildScrollView(
                                              child: stage,
                                            ),
                                          ),
                                        ),
                                ),
                                for (final (index, shelf)
                                    in shelves.take(visibleShelves).indexed)
                                  Builder(
                                    builder: (context) {
                                      final rowHeight =
                                          (math.max(
                                                top,
                                                height - footerHeight,
                                              ) -
                                              top) /
                                          visibleShelves;
                                      final y = top + (index + .5) * rowHeight;
                                      return Positioned(
                                        top: top + index * rowHeight,
                                        height: rowHeight,
                                        left:
                                            geometry.xAt(y) * box.maxWidth +
                                            s(ActivityPx.shelfOffset),
                                        right: s(ActivityPx.shelfRight),
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: SingleChildScrollView(
                                            primary: false,
                                            child: ActivityShelfViewport(
                                              height: rowHeight,
                                              child: shelf,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: narrow ? Align(child: footer) : footer,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _DeckGeometry extends CustomClipper<Path> {
  const _DeckGeometry(this.middle, this.top, this.bottom);
  final bool middle;
  final double top, bottom;
  double get startX => middle ? ActivityPx.middleDeckStart : .565;
  double get endX => middle ? ActivityPx.middleDeckEnd : .357;
  double xAt(double y) =>
      startX + (endX - startX) * ((y - top) / (bottom - top)).clamp(0, 1);

  /// The diagonal carried past the glass on the same slope: it starts on the
  /// panel's top edge and ends on the footer rule ([bottom]), so neither end
  /// floats and no dark corner shows under it.
  double get panelStartX => startX + (endX - startX) * (-top / (bottom - top));

  @override
  Path getClip(Size size) => Path()
    ..lineTo(size.width * panelStartX, 0)
    ..lineTo(size.width * endX, bottom)
    ..lineTo(size.width * endX, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_DeckGeometry oldClipper) =>
      oldClipper.middle != middle ||
      oldClipper.top != top ||
      oldClipper.bottom != bottom;
}

const activityGlassTopColor = Color.from(
  alpha: .34,
  red: 235 / 255,
  green: 246 / 255,
  blue: 1,
);
const activityGlassShelfDividerColor = Color.from(
  alpha: .2,
  red: 220 / 255,
  green: 235 / 255,
  blue: 248 / 255,
);

LinearGradient organizationActivityGlassGradient(Size size) {
  // CSS 175° points down and slightly toward the right.
  final dx = math.sin(math.pi / 36);
  final dy = math.cos(math.pi / 36);
  final length = size.width * dx + size.height * dy;
  final edge = Alignment(dx * length / size.width, dy * length / size.height);
  return LinearGradient(
    begin: -edge,
    end: edge,
    colors: const [
      Color.from(alpha: .085, red: 225 / 255, green: 240 / 255, blue: 1),
      Color.from(alpha: .03, red: 150 / 255, green: 185 / 255, blue: 215 / 255),
      Color.from(alpha: .3, red: 6 / 255, green: 11 / 255, blue: 17 / 255),
    ],
    stops: const [0, .35, 1],
  );
}

class _Glass extends CustomPainter {
  const _Glass(
    this.geometry,
    this.rows, {
    required this.footerHeight,
    required this.rightInset,
    required this.stroke,
    required this.rule,
    required this.topRule,
  });
  final double footerHeight, rightInset, stroke, rule, topRule;
  final _DeckGeometry geometry;
  final int rows;

  @override
  void paint(Canvas canvas, Size size) {
    final top = geometry.top;
    final end = math.max(top, size.height - footerHeight);
    final right = size.width - rightInset;
    final shape = Path()
      ..moveTo(size.width * geometry.startX, top)
      ..lineTo(right, top)
      ..lineTo(right, end)
      ..lineTo(size.width * geometry.xAt(end), end);
    if (end > geometry.bottom) {
      shape.lineTo(size.width * geometry.endX, geometry.bottom);
    }
    shape.close();
    canvas.drawPath(
      shape,
      Paint()
        ..shader = organizationActivityGlassGradient(size)
            .createShader(Offset.zero & size),
    );
    canvas.drawLine(
      Offset(size.width * geometry.startX, top),
      Offset(right, top),
      Paint()
        ..color = activityGlassTopColor
        ..strokeWidth = topRule,
    );
    for (var i = 1; i < rows; i++) {
      final y = top + (end - top) * i / rows;
      canvas.drawLine(
        Offset(size.width * geometry.xAt(y), y),
        Offset(right, y),
        Paint()
          ..color = activityGlassShelfDividerColor
          ..strokeWidth = rule,
      );
    }
    canvas.drawLine(
      Offset(size.width * geometry.panelStartX, 0),
      Offset(size.width * geometry.endX, geometry.bottom),
      Paint()
        ..color = Colors.white.withValues(alpha: .9)
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_Glass oldDelegate) =>
      oldDelegate.rows != rows ||
      oldDelegate.footerHeight != footerHeight ||
      oldDelegate.rightInset != rightInset ||
      oldDelegate.stroke != stroke ||
      oldDelegate.rule != rule ||
      oldDelegate.topRule != topRule ||
      geometry.shouldReclip(oldDelegate.geometry);
}

/// Gives the staged poll the same edge and vertical budget as the activity deck.
class ActivityPollDeck extends InheritedWidget {
  const ActivityPollDeck({
    required this.height,
    required this.edgeAt,
    required this.inset,
    required this.panelTop,
    required super.child,
    super.key,
  });

  final double height, inset, panelTop;
  final double Function(double y) edgeAt;

  static ActivityPollDeck? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ActivityPollDeck>();

  @override
  bool updateShouldNotify(ActivityPollDeck oldWidget) =>
      height != oldWidget.height ||
      inset != oldWidget.inset ||
      panelTop != oldWidget.panelTop ||
      edgeAt != oldWidget.edgeAt;
}

/// Carries the shelf's viewport height through its unbounded scroll content.
class ActivityShelfViewport extends InheritedWidget {
  const ActivityShelfViewport({
    required this.height,
    required super.child,
    super.key,
  });

  final double height;

  static double? heightOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ActivityShelfViewport>()
      ?.height;

  @override
  bool updateShouldNotify(ActivityShelfViewport oldWidget) =>
      height != oldWidget.height;
}

class _PollDeckClip extends CustomClipper<Path> {
  const _PollDeckClip(this.geometry, this.width, this.offset);
  final _DeckGeometry geometry;
  final double width, offset;

  double edgeAt(double y) => width * geometry.xAt(offset + y);

  @override
  Path getClip(Size size) {
    final bend = (geometry.bottom - offset).clamp(0.0, size.height);
    return Path()
      ..lineTo(edgeAt(0), 0)
      ..lineTo(edgeAt(bend), bend)
      ..lineTo(edgeAt(size.height), size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_PollDeckClip oldClipper) =>
      geometry.shouldReclip(oldClipper.geometry) ||
      width != oldClipper.width ||
      offset != oldClipper.offset;
}
