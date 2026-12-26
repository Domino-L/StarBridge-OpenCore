import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog_scope.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/activity_protocol.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_layout.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_person.dart';
import 'organization_activity_source.dart';
import 'organization_activity_time.dart';
import 'organization_poll.dart';
import 'organization_poll_actions.dart';
import 'organization_poll_band_layout.dart';
import 'organization_poll_feedback.dart';
import 'organization_poll_tiles.dart';

export 'organization_activity_time.dart'
    show pollFixedZones, pollOffset, pollZoneId, pollZoneOffset;
export 'organization_poll_band_layout.dart'
    show pollAuthorTime, pollClock, pollOptionLabel;

String _pollDeadline(
  DateTime closesAt,
  DateTime now,
  DateTime Function(DateTime) wall,
  Locale? locale,
) {
  final remaining = closesAt.difference(now);
  if (remaining.inHours < 1) {
    return activityString(locale, 'activity.poll.minutesLeft', {
      'count': math.max(1, remaining.inMinutes),
    });
  }
  final local = wall(now);
  final end = wall(closesAt);
  final wallEnd = DateTime.utc(end.year, end.month, end.day);
  final today = DateTime.utc(local.year, local.month, local.day);
  final tomorrow = DateTime.utc(local.year, local.month, local.day + 1);
  final afterTomorrow = DateTime.utc(local.year, local.month, local.day + 2);
  final day = !wallEnd.isBefore(today) && wallEnd.isBefore(tomorrow)
      ? activityString(locale, 'activity.date.today')
      : wallEnd.isBefore(afterTomorrow)
      ? activityString(locale, 'activity.date.tomorrow')
      : activityWeekday(end.weekday, locale);
  return activityString(locale, 'activity.poll.deadline', {
    'day': day,
    'time': pollClock(end),
  });
}

class OrganizationPollView extends StatefulWidget {
  const OrganizationPollView({
    required this.poll,
    required this.now,
    this.actions,
    this.shelf = false,
    this.inDialog = false,
    this.readOnly = false,
    this.open,
    this.leaderBackground,
    this.scheduleConversion,
    this.onDeleted,
    super.key,
  });

  final OrganizationPoll poll;
  final DateTime now;
  final PollActions? actions;
  final bool shelf, readOnly, inDialog;
  final VoidCallback? open, onDeleted;
  final Widget? leaderBackground, scheduleConversion;

  @override
  State<OrganizationPollView> createState() => _PollViewState();
}

class _PollViewState extends State<OrganizationPollView> {
  Set<String>? _editing;
  String? _expanded;

  Widget _pollAction({
    required VoidCallback? onPressed,
    required Widget child,
    Key? controlKey,
    ButtonStyle? style,
  }) => widget.inDialog
      ? StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          controlKey: controlKey,
          nativeStyle: style,
          onActivate: onPressed == null ? null : (_) => onPressed(),
          child: child,
        )
      : TextButton(
          key: controlKey,
          style: style,
          onPressed: onPressed,
          child: child,
        );

  @override
  void didUpdateWidget(OrganizationPollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.poll.revision != oldWidget.poll.revision ||
        widget.poll.ballotRevision != oldWidget.poll.ballotRevision) {
      _editing = null;
    }
  }

  Future<void> _ballot(Set<String> choices) async {
    await widget.actions?.submit(
      activityPollBallot,
      widget.poll.ballot(choices),
    );
    if (mounted) setState(() => _editing = null);
  }

  Future<void> _confirm(String method, String labelKey) async {
    final yes = await showOwnedDialog<bool>(
      context: context,
      builder: (dialog) {
        final label = activityStringOf(dialog, labelKey);
        return AlertDialog(
          title: Text(label),
          content: Text(widget.poll.title),
          actions: [
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => Navigator.pop(dialog),
              child: Text(activityStringOf(dialog, 'activity.compose.cancel')),
            ),
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => Navigator.pop(dialog, true),
              child: Text(label),
            ),
          ],
        );
      },
    );
    if (yes == true && mounted) {
      final saved = await widget.actions?.submit(
        method,
        widget.poll.revisionCommand,
      );
      if (mounted && saved == true && method == activityPollDelete) {
        widget.onDeleted?.call();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = widget.actions;
    return ListenableBuilder(
      listenable: actions ?? const AlwaysStoppedAnimation(0),
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final locale = Localizations.maybeLocaleOf(context);
          final wall = OrganizationActivityTime.of(context);
          final poll = widget.poll;
          final colors = context.tokens.colors;
          final s = ActivityMetrics.of(context);
          final shelfPadX = s(ActivityPx.shelfPadX);
          final shelfPadY = s(ActivityPx.shelfPadY);
          final gridGap = s(ActivityPx.gridGap);
          final deck = widget.shelf ? null : ActivityPollDeck.maybeOf(context);
          final closed = widget.readOnly || poll.closed(widget.now);
          final remaining = poll.closesAt.difference(widget.now);
          final endedBy = poll.localizedEndedBy(locale);
          final closing = !closed
              ? _pollDeadline(poll.closesAt, widget.now, wall, locale)
              : poll.status == 'ENDED'
              ? (endedBy != null
                    ? activityString(locale, 'activity.poll.endedBy', {
                        'name': endedBy,
                      })
                    : activityString(locale, 'activity.poll.endedEarly'))
              : activityString(locale, 'activity.poll.endedAt', {
                  'time': pollClock(wall(poll.closesAt)),
                });
          final tied = poll.leaders.length > 1;
          final writing = actions?.busy == true || actions?.uncertain == true;
          final pending = actions?.isPending(poll.id) == true;
          final choices = pending
              ? actions?.pendingChoices ?? poll.selected
              : poll.selected;
          final enabled =
              !writing && !closed && poll.canVote && actions != null;
          final count = poll.options.length;
          final round = count <= 3
              ? 0
              : count == 4
              ? 1
              : 2;
          final gridWidth = box.maxWidth - 2 * shelfPadX;
          final gridColumns = math.max(1, math.min(count, 3));
          late final bool narrow;
          late final List<PollOption> options;
          late final int columns;
          late final bool halfHeight;
          String? standing(PollOption option) =>
              poll.mostVotes == 0 || option.count != poll.mostVotes
              ? null
              : closed
              ? (tied
                    ? activityString(locale, 'activity.poll.tiedWinner')
                    : activityString(locale, 'activity.poll.winner'))
              : (tied
                    ? activityString(locale, 'activity.poll.tied')
                    : activityString(locale, 'activity.poll.leading'));
          final bandRegionHeight = s(ActivityPx.stageBands);
          final reminder =
              !widget.shelf &&
              !closed &&
              !poll.hasVoted &&
              poll.canVote &&
              actions != null;
          final management = [
            if (!widget.shelf && !widget.readOnly && !closed && poll.canEnd)
              (
                activityString(locale, 'activity.poll.endEarly'),
                activityPollEnd,
                'activity.poll.endEarly',
              ),
            if (!widget.shelf && poll.canDelete && actions != null)
              (
                activityString(locale, 'activity.poll.delete'),
                activityPollDelete,
                'activity.poll.deleteTitle',
              ),
          ];
          final muted = TextStyle(
            color: colors.textSecondary,
            fontSize: s(ActivityPx.small),
          );
          final metadataStyle = deck == null
              ? muted
              : muted.copyWith(height: 1.12);
          final closingStyle = TextStyle(
            color: !closed && remaining.inHours < 1
                ? colors.warning
                : colors.textSecondary,
          );
          final status = poll.hasVoted
              ? activityString(locale, 'activity.poll.yourOptions', {
                  'options': poll.options
                      .where((option) => poll.selected.contains(option.id))
                      .map(
                        (option) =>
                            pollOptionLabel(option, wall: wall, locale: locale),
                      )
                      .join(activityNameSeparator(locale)),
                })
              : activityString(locale, 'activity.poll.youHaveNotVoted');
          Widget tile(
            PollOption option, {
            double? bandHeight,
            double Function(double y)? edgeAt,
          }) {
            final selected = choices.contains(option.id);
            final namesOpen = _expanded == option.id;
            return PollTile(
              option: option,
              height: bandHeight ?? (halfHeight ? 74 : 94),
              compact: widget.shelf,
              halfHeight: halfHeight,
              edgeAt: edgeAt,
              contentInset: deck?.inset ?? 12,
              first: option == options.first,
              fontSize: s(ActivityPx.stageOption[round]),
              numberSize: s(ActivityPx.stageNumber[round]),
              minNumberSize: ActivityPx.stageNumber[round].$1,
              standing: standing(option),
              selected: selected,
              uncertain: pending && actions?.uncertain == true,
              background: widget.leaderBackground,
              status: closed
                  ? activityString(locale, 'activity.poll.closed')
                  : pending && actions?.busy == true && selected
                  ? activityString(locale, 'activity.common.submitting')
                  : selected
                  ? activityString(locale, 'activity.poll.voted')
                  : activityString(locale, 'activity.poll.voteFor'),
              onVote: enabled && !selected && _editing == null
                  ? () {
                      if (poll.multiple) {
                        setState(
                          () => _editing = {...poll.selected, option.id},
                        );
                      } else {
                        unawaited(_ballot({option.id}));
                      }
                    }
                  : null,
              editing: _editing?.contains(option.id),
              onEdit: !enabled
                  ? null
                  : (checked) => setState(
                      () => checked == true
                          ? _editing?.add(option.id)
                          : _editing?.remove(option.id),
                    ),
              names: poll.names,
              onNames: () =>
                  setState(() => _expanded = namesOpen ? null : option.id),
            );
          }

          Text metadata({bool inlineNames = true}) => Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: activityString(locale, 'activity.poll.heading'),
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: widget.shelf ? s(ActivityPx.shelfLabel) : null,
                    letterSpacing: widget.shelf
                        ? s(ActivityPx.shelfTracking)
                        : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (poll.schedule)
                  TextSpan(
                    text: activityString(locale, 'activity.poll.scheduleTag'),
                  ),
                localizedActivityPerson(
                  context,
                  'activity.poll.authorLine',
                  poll.authorName,
                  reference: poll.authorRef,
                  sourceRef: poll.profileSourceRef,
                  activitySource: inlineNames
                      ? poll.activitySource
                      : OrganizationActivitySource.unknown,
                  style: metadataStyle,
                ),
                if (inlineNames &&
                    closed &&
                    poll.status == 'ENDED' &&
                    poll.endedByName != null &&
                    poll.activitySource == OrganizationActivitySource.relay)
                  TextSpan(
                    style: closingStyle,
                    children: [
                      localizedActivityPerson(
                        context,
                        'activity.poll.endedBy',
                        poll.endedByName,
                        personArgument: 'name',
                        activitySource: poll.activitySource,
                        style: metadataStyle.merge(closingStyle),
                      ),
                    ],
                  )
                else
                  TextSpan(text: closing, style: closingStyle),
                if (poll.reportedVoterCount case final voters?)
                  TextSpan(
                    text:
                        ' · ${activityString(locale, 'activity.poll.votedCount', {'count': voters})}',
                  ),
                if (!closed) ...[
                  const TextSpan(text: ' · '),
                  TextSpan(
                    text: status,
                    style: TextStyle(
                      color: poll.hasVoted
                          ? colors.stateAccent
                          : colors.warning,
                    ),
                  ),
                ],
              ],
            ),
            style: metadataStyle,
          );
          final metadataText = metadata();
          final metadataRow = management.isEmpty
              ? metadataText
              : Row(
                  children: [
                    Expanded(child: metadataText),
                    for (final (index, (label, method, confirmation))
                        in management.indexed) ...[
                      if (index > 0) Text('·', style: muted),
                      _pollAction(
                        controlKey: ValueKey('poll-manage:$method'),
                        style:
                            TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              minimumSize: Size(0, s(ActivityPx.small)),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle:
                                  Theme.of(context).textTheme.labelLarge
                                      ?.merge(metadataStyle) ??
                                  metadataStyle,
                            ).copyWith(
                              foregroundColor: WidgetStateProperty.resolveWith(
                                (states) =>
                                    states.contains(WidgetState.disabled)
                                    ? colors.textDisabled
                                    : states.contains(WidgetState.hovered)
                                    ? colors.textPrimary
                                    : colors.textSecondary,
                              ),
                            ),
                        onPressed: writing
                            ? null
                            : () => _confirm(method, confirmation),
                        child: Text(label),
                      ),
                    ],
                  ],
                );
          final deckTopPadding = deck?.inset == 20 ? 20.0 : 0.0;
          final writeNotice =
              actions?.error != null &&
                  (!widget.readOnly || poll.canDelete) &&
                  (actions!.pendingPoll == null ||
                      actions.pendingPoll == poll.id)
              ? PollWriteNotice(actions: actions)
              : null;
          final headingGap = SizedBox(
            height: widget.shelf
                ? s(ActivityPx.gridTop)
                : s(ActivityPx.stageGap),
          );
          final deckRight = s(ActivityPx.headingInset) + 6;
          final title = Text(
            poll.title,
            maxLines: widget.shelf ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: s(
                widget.shelf ? ActivityPx.shelfTitle : ActivityPx.stageTitle,
              ),
              fontWeight: FontWeight.w700,
              height: 1.12,
              color: colors.textPrimary,
            ),
          );
          final empty = Text(
            activityString(locale, 'activity.poll.noVotes'),
            style: muted,
          );
          final shelfHeight =
              ActivityShelfViewport.heightOf(context) ?? box.maxHeight;
          // While a multi-choice change is being picked the shelf keeps every
          // option (it scrolls instead), so nothing ticked can be hidden.
          narrow =
              widget.shelf &&
              count > 1 &&
              _editing == null &&
              (box.maxWidth < 370 ||
                  !pollShelfGridFits(
                    context,
                    options: poll.options,
                    standing: standing,
                    names: poll.names,
                    columns: gridColumns,
                    width: gridWidth,
                    height:
                        shelfHeight -
                        2 * shelfPadY -
                        // TextPainter needs the names as text to measure the line.
                        pollTextSize(
                          context,
                          metadata(inlineNames: false),
                          width: gridWidth,
                        ).height -
                        pollTextSize(context, title, width: gridWidth).height -
                        s(ActivityPx.shelfTitleGap) -
                        s(ActivityPx.gridTop) -
                        (poll.mostVotes == 0
                            ? pollTextSize(context, empty).height
                            : 0) -
                        (poll.multiple && !closed ? 48 : 0),
                  ));
          options = narrow
              ? [poll.leaders.firstOrNull ?? poll.options.first]
              : poll.options;
          columns = narrow ? 1 : gridColumns;
          halfHeight = options.length > columns;
          final heading = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              metadataRow,
              if (widget.shelf) SizedBox(height: s(ActivityPx.shelfTitleGap)),
              if (deck != null) SizedBox(height: s(ActivityPx.stageTitleGap)),
              InkWell(onTap: widget.open, child: title),
              if (poll.mostVotes == 0) empty,
              if (deck == null && writeNotice != null) writeNotice,
              if (deck == null) headingGap,
            ],
          );
          final trailing = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (narrow && count > 1)
                TextButton(
                  onPressed: widget.open,
                  child: Text(
                    activityString(locale, 'activity.poll.moreOptions', {
                      'count': count - 1,
                    }),
                  ),
                ),
              if (_editing != null && !closed)
                Wrap(
                  children: [
                    _pollAction(
                      onPressed: enabled && _editing!.isNotEmpty
                          ? () => _ballot(_editing!)
                          : null,
                      child: Text(
                        activityString(locale, 'activity.common.confirm'),
                      ),
                    ),
                    _pollAction(
                      onPressed: writing
                          ? null
                          : () => setState(() => _editing = null),
                      child: Text(
                        activityStringOf(context, 'activity.compose.cancel'),
                      ),
                    ),
                  ],
                )
              else if (poll.multiple && !closed)
                _pollAction(
                  onPressed: enabled
                      ? () => setState(() => _editing = {...poll.selected})
                      : null,
                  child: Text(
                    poll.hasVoted
                        ? activityString(locale, 'activity.poll.changeVote')
                        : activityString(locale, 'activity.poll.chooseOptions'),
                  ),
                ),
              if (reminder)
                PollReminderSwitch(
                  key: ValueKey((actions.reader.epoch, poll.id)),
                  reminder: () => PollReminder(actions.reader, poll.id),
                ),
              if (!widget.shelf && closed && poll.schedule)
                ?widget.scheduleConversion,
            ],
          );
          final key = ValueKey(
            'poll-${widget.shelf ? 'shelf' : 'stage'}:${poll.id}',
          );
          final stageInsets = (deck?.inset ?? 12) + s(ActivityPx.stageRight);
          final minBandHeight = widget.shelf
              ? 0.0
              : pollBandMinHeight(
                  context,
                  options: options,
                  standing: standing,
                  selected: (option) => choices.contains(option.id),
                  editing: _editing != null,
                  contentInset: deck?.inset ?? 12,
                  numberSize: s(ActivityPx.stageNumber[round]),
                  names: poll.names,
                  fontSize: s(ActivityPx.stageOption[round]),
                  minNumberSize: ActivityPx.stageNumber[round].$1,
                  width:
                      (deck?.edgeAt(deck.height) ?? box.maxWidth) - stageInsets,
                );
          if (deck != null) {
            final footerHeight =
                (reminder ? 48 : 0) +
                (poll.multiple && !closed || widget.scheduleConversion != null
                    ? 48
                    : 0);
            double? measuredRowHeight;
            return CustomScrollView(
              key: key,
              primary: false,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      deck.inset,
                      deckTopPadding,
                      deckRight,
                      0,
                    ),
                    child: PollMetadataInset(
                      edgeAtBottom: (height) =>
                          deck.edgeAt(deckTopPadding + height) -
                          deck.inset -
                          deckRight,
                      child: heading,
                    ),
                  ),
                ),
                if (writeNotice != null)
                  SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final position = Scrollable.of(context).position;
                      final top =
                          constraints.precedingScrollExtent -
                          (position.hasPixels ? position.pixels : 0);
                      return SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: deck.inset,
                            right: deckRight,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              PollMetadataInset(
                                edgeAtBottom: (height) =>
                                    deck.edgeAt(top + height) -
                                    deck.inset -
                                    deckRight,
                                child: Align(
                                  alignment: Alignment.topLeft,
                                  child: writeNotice,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final top = constraints.precedingScrollExtent;
                    final available = deck.height - top - footerHeight;
                    final gap = math.max(
                      s(ActivityPx.stageGap),
                      math.min(
                        s(ActivityPx.stageBandTop) - deck.panelTop - top,
                        available - bandRegionHeight,
                      ),
                    );
                    return SliverToBoxAdapter(child: SizedBox(height: gap));
                  },
                ),
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final top = constraints.precedingScrollExtent;
                    final available = deck.height - top - footerHeight;
                    // Keep the preview region on tall decks. On short decks
                    // shrink together, scrolling if the content needs more.
                    final regionHeight = math.max(
                      minBandHeight * count,
                      math.min(bandRegionHeight, available),
                    );
                    final rowHeight = measuredRowHeight ??= math.max(
                      minBandHeight,
                      regionHeight / math.max(1, count),
                    );
                    final position = Scrollable.of(context).position;
                    final crossAxisExtent = constraints.crossAxisExtent;
                    final namesHeight = s(ActivityPx.stageExpandedNamesHeight);
                    return SliverToBoxAdapter(
                      child: ListenableBuilder(
                        listenable: position,
                        builder: (context, _) {
                          final pixels = position.hasPixels
                              ? position.pixels
                              : 0;
                          var bandTop = top - pixels;
                          final bands = <Widget>[];
                          for (final option in options) {
                            final optionTop = bandTop;
                            double edgeAt(double y) => math.min(
                              crossAxisExtent,
                              deck.edgeAt(
                                (optionTop + y).clamp(0.0, deck.height),
                              ),
                            );
                            bands.add(
                              Align(
                                alignment: Alignment.centerLeft,
                                child: SizedBox(
                                  width: edgeAt(0),
                                  child: tile(
                                    option,
                                    bandHeight: rowHeight,
                                    edgeAt: edgeAt,
                                  ),
                                ),
                              ),
                            );
                            bandTop += rowHeight;
                            if (_expanded == option.id) {
                              // The roster has a fixed slot and scrolls internally.
                              bandTop += namesHeight;
                              bands.add(
                                SizedBox(
                                  height: namesHeight,
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      left: deck.inset,
                                      right:
                                          box.maxWidth -
                                          deck.edgeAt(deck.height) +
                                          deckRight,
                                    ),
                                    child: SingleChildScrollView(
                                      primary: false,
                                      child: PollNames(
                                        key: ValueKey(option.id),
                                        option: option,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }
                          }
                          return Column(children: bands);
                        },
                      ),
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: deck.inset,
                      right:
                          box.maxWidth - deck.edgeAt(deck.height) + deckRight,
                    ),
                    child: trailing,
                  ),
                ),
              ],
            );
          }
          final content = Column(
            key: key,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              if (widget.shelf)
                for (var first = 0; first < options.length; first += columns)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: first + columns < options.length ? gridGap : 0,
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: gridGap,
                        children: [
                          for (var col = 0; col < columns; col++)
                            Expanded(
                              child: first + col < options.length
                                  ? tile(options[first + col])
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                    ),
                  )
              else
                for (final option in options) ...[
                  tile(
                    option,
                    bandHeight: math.max(
                      minBandHeight,
                      bandRegionHeight / math.max(1, count),
                    ),
                  ),
                  if (_expanded == option.id)
                    PollNames(key: ValueKey(option.id), option: option),
                ],
              trailing,
            ],
          );
          if (!widget.shelf) return content;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: shelfPadX,
              vertical: shelfPadY,
            ),
            child: content,
          );
        },
      ),
    );
  }
}
