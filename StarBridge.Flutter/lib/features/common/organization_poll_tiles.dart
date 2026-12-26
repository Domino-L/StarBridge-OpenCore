import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_time.dart';
import 'organization_holo.dart';
import 'organization_poll.dart';
import 'organization_poll_band_layout.dart';
import 'organization_poll_tile_details.dart';

export 'organization_poll_tile_details.dart' show PollNames;

/// Measures the complete shelf grid using the same single-line cell styles as
/// the tiles. The caller supplies the space after laying out the shelf chrome.
bool pollShelfGridFits(
  BuildContext context, {
  required List<PollOption> options,
  required String? Function(PollOption) standing,
  required bool names,
  required int columns,
  required double width,
  required double height,
}) {
  final locale = Localizations.maybeLocaleOf(context);
  final s = ActivityMetrics.of(context);
  final gap = s(ActivityPx.gridGap);
  final half = options.length > columns;
  final cellWidth = (width - (columns - 1) * gap) / columns;
  final inner = cellWidth - 2 * s(ActivityPx.gridPadX);
  final number = s(
    half ? ActivityPx.gridHalfNumber : ActivityPx.gridFullNumber,
  );
  final voteStyle = Theme.of(context).textTheme.labelLarge
      ?.copyWith(fontSize: s(ActivityPx.small), fontWeight: FontWeight.w600);
  final vote = pollTextSize(
    context,
    Text(activityString(locale, 'activity.poll.voteFor'), style: voteStyle),
  );
  final voteHeight = math.max(24.0, vote.height);
  double gridHeight = 0;
  for (var first = 0; first < options.length; first += columns) {
    double rowHeight = half ? 74 : 94;
    for (final option in options.skip(first).take(columns)) {
      final count = pollTextSize(
        context,
        pollCountText(
          context,
          option.count,
          standing(option),
          number,
          compact: true,
        ),
      );
      final hasNames = names && pollNamesPreview(option, locale).isNotEmpty;
      if (cellWidth < 145 ||
          (hasNames ? count.width : count.width + vote.width) > inner) {
        return false;
      }
      final title = pollTextSize(
        context,
        Text(
          pollOptionLabel(
            option,
            wall: OrganizationActivityTime.of(context),
            locale: locale,
          ),
          maxLines: 1,
          style: TextStyle(
            fontSize: s(ActivityPx.gridOption),
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      final time = pollAuthorTime(
        option,
        wall: OrganizationActivityTime.of(context),
        locale: locale,
      );
      final timeHeight = time == null
          ? 0.0
          : pollTextSize(
              context,
              Text(
                time,
                maxLines: 1,
                style: TextStyle(fontSize: s(ActivityPx.gridNames)),
              ),
            ).height;
      final namesHeight = hasNames
          ? pollTextSize(
              context,
              Text(
                pollNamesPreview(option, locale),
                maxLines: 1,
                style: TextStyle(fontSize: s(ActivityPx.gridNames)),
              ),
            ).height
          : 0.0;
      rowHeight = math.max(
        rowHeight,
        s(ActivityPx.gridPadY) +
            title.height +
            timeHeight +
            s(ActivityPx.gridCountGap) +
            s(ActivityPx.gridPadBottom) +
            (hasNames
                ? count.height +
                      s(ActivityPx.gridNamesGap) +
                      math.max(voteHeight, namesHeight)
                : math.max(count.height, voteHeight)),
      );
    }
    gridHeight += rowHeight + (first == 0 ? 0 : gap);
  }
  return gridHeight <= height;
}

class PollMetadataInset extends SingleChildRenderObjectWidget {
  const PollMetadataInset({
    required this.edgeAtBottom,
    required super.child,
    super.key,
  });

  final double Function(double height) edgeAtBottom;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderPollMetadataInset(edgeAtBottom);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderPollMetadataInset renderObject,
  ) {
    renderObject.edgeAtBottom = edgeAtBottom;
    renderObject.markNeedsLayout();
  }
}

class RenderPollMetadataInset extends RenderProxyBox {
  RenderPollMetadataInset(this.edgeAtBottom);

  double Function(double height) edgeAtBottom;

  @override
  void performLayout() {
    final row = child!;
    var width = constraints.maxWidth;
    // Wrapping can grow the row and move its bottom farther down the slope.
    while (true) {
      row.layout(
        constraints.loosen().tighten(width: width),
        parentUsesSize: true,
      );
      final nextWidth = math.max(
        0.0,
        edgeAtBottom(row.size.height).floorToDouble(),
      );
      if (nextWidth >= width) break;
      width = nextWidth;
    }
    size = constraints.constrain(Size(constraints.maxWidth, row.size.height));
  }
}

class PollTile extends StatelessWidget {
  const PollTile({
    super.key,
    required this.option,
    required this.height,
    required this.compact,
    required this.halfHeight,
    required this.edgeAt,
    required this.contentInset,
    required this.first,
    required this.fontSize,
    required this.numberSize,
    required this.minNumberSize,
    required this.standing,
    required this.selected,
    required this.uncertain,
    required this.status,
    required this.onVote,
    required this.editing,
    required this.onEdit,
    required this.names,
    required this.onNames,
    required this.background,
  });

  final PollOption option;
  final double height, fontSize, numberSize, minNumberSize, contentInset;
  final double Function(double y)? edgeAt;
  final bool compact, halfHeight, selected, uncertain, names, first;
  final String? standing;
  final String status;
  final bool? editing;
  final ValueChanged<bool?>? onEdit;
  final VoidCallback? onVote;
  final VoidCallback onNames;
  final Widget? background;

  Widget _nameControl(Widget label) {
    final key = ValueKey('poll-names:${option.id}');
    if (!compact) return InkWell(key: key, onTap: onNames, child: label);
    return MenuAnchor(
      menuChildren: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280, maxHeight: 300),
          child: SingleChildScrollView(child: PollNames(option: option)),
        ),
      ],
      builder: (context, controller, child) => InkWell(
        key: key,
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        child: child,
      ),
      child: label,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final s = ActivityMetrics.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final lead = standing != null;
    final primary = lead && onVote != null;
    final voted = status == activityString(locale, 'activity.poll.voted');
    final voteStyle = organizationHoloButton(context, primary: primary);
    bool disabled(Set<WidgetState> states) =>
        states.contains(WidgetState.disabled) && !voted;
    final time = pollAuthorTime(
      option,
      wall: OrganizationActivityTime.of(context),
      locale: locale,
    );
    final nameText = pollNamesPreview(option, locale);
    Text title(int lines) => Text.rich(
      TextSpan(
        text: pollOptionLabel(
          option,
          wall: OrganizationActivityTime.of(context),
          locale: locale,
        ),
        children: [
          if (selected)
            TextSpan(
              text: activityString(locale, 'activity.poll.selectedBadge'),
              style: TextStyle(
                fontSize: s(ActivityPx.selectedText),
                color: colors.stateAccent,
              ),
            ),
        ],
      ),
      style: TextStyle(
        fontSize: compact ? s(ActivityPx.gridOption) : fontSize,
        fontWeight: FontWeight.w700,
      ),
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
    );
    final muted = TextStyle(
      fontSize: s(compact ? ActivityPx.gridNames : ActivityPx.small),
      color: colors.textSecondary,
    );
    final nameLine = names && nameText.isNotEmpty
        ? _nameControl(
            Text(
              nameText,
              style: muted,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          )
        : null;
    Widget titleColumn(int lines) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        title(lines),
        if (time != null)
          Text(
            time,
            style: muted,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        if (!compact && nameLine != null) nameLine,
      ],
    );
    Text countText(double size) =>
        pollCountText(context, option.count, standing, size, compact: compact);
    final button = editing != null
        ? Checkbox(value: editing, onChanged: onEdit)
        : status == activityString(locale, 'activity.poll.closed')
        ? Text(status, style: muted)
        : compact
        ? TextButton(
            key: ValueKey('poll-vote:${option.id}'),
            onPressed: onVote,
            style: TextButton.styleFrom(
              foregroundColor: colors.accent,
              disabledForegroundColor: voted
                  ? colors.textSecondary
                  : colors.textDisabled,
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontSize: s(ActivityPx.small),
                fontWeight: FontWeight.w600,
              ),
              minimumSize: const Size(0, 24),
              side: BorderSide.none,
              backgroundColor: Colors.transparent,
              disabledBackgroundColor: Colors.transparent,
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(status),
          )
        : OrganizationHoloFace(
            outsideSurface: true,
            child: StarBridgeActionButton(
              controlKey: ValueKey('poll-vote:${option.id}'),
              kind: primary
                  ? StarBridgeActionKind.primary
                  : StarBridgeActionKind.secondary,
              minHeight: s(ActivityPx.stageButtonHeight),
              nativeStyle: voteStyle.copyWith(
                minimumSize: WidgetStatePropertyAll(
                  Size(0, s(ActivityPx.stageButtonHeight)),
                ),
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: s(ActivityPx.buttonInset)),
                ),
                shape: WidgetStatePropertyAll(
                  OrganizationHoloBorder(cut: s(ActivityPx.buttonCut)),
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                backgroundColor: WidgetStatePropertyAll(
                  primary ? colors.textPrimary : Colors.transparent,
                ),
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => disabled(states)
                      ? colors.textDisabled
                      : primary
                      ? Colors.black
                      : colors.textPrimary,
                ),
                side: WidgetStateProperty.resolveWith(
                  (states) => disabled(states)
                      ? voteStyle.side!.resolve(states)
                      : primary
                      ? BorderSide.none
                      : BorderSide(
                          color: colors.textPrimary.withValues(alpha: .58),
                        ),
                ),
              ),
              onActivate: onVote == null ? null : (_) => onVote!(),
              child: Text(
                status,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: s(ActivityPx.buttonText),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
    final Widget content;
    if (compact) {
      final titleBox = titleColumn(1);
      final count = countText(
        s(halfHeight ? ActivityPx.gridHalfNumber : ActivityPx.gridFullNumber),
      );
      final shelfAction = Transform.translate(
        offset: Offset(
          s(ActivityPx.gridPadX) - s(ActivityPx.gridRight),
          s(ActivityPx.gridPadBottom) - s(ActivityPx.gridBottom),
        ),
        child: button,
      );
      content = Padding(
        padding: EdgeInsets.fromLTRB(
          s(ActivityPx.gridPadX),
          s(ActivityPx.gridPadY),
          s(ActivityPx.gridPadX),
          s(ActivityPx.gridPadBottom),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            titleBox,
            SizedBox(height: s(ActivityPx.gridCountGap)),
            if (nameLine != null) ...[
              count,
              SizedBox(height: s(ActivityPx.gridNamesGap)),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: nameLine),
                  SizedBox(width: s(ActivityPx.gridNamesGap)),
                  shelfAction,
                ],
              ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: count),
                  shelfAction,
                ],
              ),
          ],
        ),
      );
    } else {
      content = LayoutBuilder(
        builder: (context, box) {
          final gap = s(ActivityPx.stageGap);
          final label = title(1);
          final safeRight =
              (edgeAt?.call(height) ?? box.maxWidth) - s(ActivityPx.stageRight);
          final arrangement = pollBandArrangement(
            context,
            option: option,
            label: label,
            standing: standing,
            selected: selected,
            editing: editing != null,
            status: status,
            safeRight: safeRight,
            contentInset: contentInset,
            numberSize: numberSize,
            minNumberSize: minNumberSize,
            height: height,
            titleHeight: pollBandTitleHeight(
              context,
              label.style!,
              hasTime: time != null,
              hasNames: nameLine != null,
            ),
          );
          final countBox = Padding(
            padding: arrangement.countPadding,
            child: arrangement.count,
          );
          final left = arrangement.left, start = arrangement.start;
          if (arrangement.stacked) {
            return Padding(
              padding: EdgeInsets.only(
                left: contentInset,
                right: box.maxWidth - safeRight,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  titleColumn(2),
                  Wrap(
                    spacing: gap,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (editing != null) button,
                      countBox,
                      if (editing == null) button,
                    ],
                  ),
                ],
              ),
            );
          }
          return Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (editing != null)
                Positioned(left: contentInset, child: button),
              Positioned(
                left: start,
                width: left - start - gap,
                child: titleColumn(2),
              ),
              Positioned(left: left, child: countBox),
              if (editing == null)
                Positioned(right: box.maxWidth - safeRight, child: button),
            ],
          );
        },
      );
    }
    return Container(
      key: ValueKey('poll-option:${option.id}'),
      constraints: compact
          ? BoxConstraints(minHeight: height)
          : BoxConstraints.tightFor(height: height),
      foregroundDecoration: BoxDecoration(
        border: compact
            ? Border.all(
                color: lead
                    ? OrganizationActivityPalette.pollLeaderBorder
                    : colors.textSecondary.withValues(alpha: .30),
                width: lead ? s(ActivityPx.gridLead) : s(ActivityPx.rule),
              )
            : null,
      ),
      child: Stack(
        alignment: Alignment.centerLeft,
        fit: compact ? StackFit.passthrough : StackFit.loose,
        clipBehavior: Clip.hardEdge,
        children: [
          if (lead)
            Positioned.fill(
              key: ValueKey('poll-clear:${option.id}'),
              child: ClipRect(
                child:
                    background ??
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: OrganizationActivityPalette.neutral,
                      ),
                    ),
              ),
            )
          else
            Positioned.fill(
              child: ColoredBox(color: colors.scrim.withValues(alpha: .26)),
            ),
          if (lead && compact)
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: OrganizationActivityPalette.pollLeaderWash,
                ),
              ),
            ),
          if (selected)
            Positioned(
              left: compact
                  ? 0
                  : math.max(0, contentInset - s(ActivityPx.stageGap)),
              top: compact ? 0 : height * .20,
              bottom: compact ? 0 : height * .20,
              width: s(ActivityPx.selectionMark),
              child: CustomPaint(
                key: ValueKey(
                  'poll-selected:${option.id}${uncertain ? ':pending' : ''}',
                ),
                painter: PollVoteMark(colors.stateAccent, uncertain),
              ),
            ),
          content,
          if (!compact)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ColoredBox(
                color: first
                    ? OrganizationActivityPalette.pollFirstBandRule
                    : Colors.white24,
                child: SizedBox(height: s(ActivityPx.rule)),
              ),
            ),
        ],
      ),
    );
  }
}
