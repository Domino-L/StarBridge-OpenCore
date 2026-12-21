import '../../shared/visible_surface.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../app/presence/account_presence_scope.dart';
import '../../design_system/appearance/appearance_scope.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'official_fleet_rally.dart';
import 'official_fleet_activity_rally.dart';
import 'official_fleet_rally_compose.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

export 'official_fleet_rally_notice.dart';

String _failure(AppStrings strings, String code) => strings.text(
  'officialFleet.rally.failed.${const {'conflict', 'rateLimited', 'notAllowed'}.contains(code) ? code : 'unavailable'}',
);

/// Owner-only header action. Hidden while a rally runs (the strip owns it).
class OfficialFleetRallyStartButton extends StatelessWidget {
  const OfficialFleetRallyStartButton({required this.controller, super.key});
  final OfficialFleetRallyController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final running = controller.current?.activeAt(controller.now()) == true;
      if (!controller.canStart || running) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 8),
        child: StarBridgeActionButton(
          kind: StarBridgeActionKind.primary,
          controlKey: const Key('official-fleet-rally-start'),
          onActivate: controller.busy
              ? null
              : (source) => showStarBridgeDialog<void>(
                  context,
                  useRootNavigator: false,
                  source: source,
                  builder: (_) =>
                      OfficialFleetRallyDialog(controller: controller),
                ),
          child: Text(AppStrings.of(context).text('officialFleet.rally.start')),
        ),
      );
    },
  );
}

class OfficialFleetRallyDialog extends StatefulWidget {
  const OfficialFleetRallyDialog({required this.controller, super.key});
  final OfficialFleetRallyController controller;

  @override
  State<OfficialFleetRallyDialog> createState() =>
      _OfficialFleetRallyDialogState();
}

class _OfficialFleetRallyDialogState extends State<OfficialFleetRallyDialog> {
  static const _presets = ['gather', 'voice', 'support', 'online'];
  final _text = TextEditingController();
  int _minutes = 30;
  String? _error;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(InteractionSource source) async {
    final failure = await widget.controller.start(_text.text, _minutes);
    if (!mounted) return;
    if (failure == null) {
      dismissStarBridgeDialog(context, source: source);
    } else {
      setState(() => _error = failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final controller = widget.controller;
    final message = _text.text.trim();
    final length = message.characters.length;
    final displayName = AccountPresenceScope.maybeOf(context)
        ?.account
        .value
        .profile
        ?.displayName;
    final muted = text.bodySmall?.copyWith(color: tokens.colors.textSecondary);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final rights = controller.eligibility;
        final valid =
            length > 0 && length <= 40 && rights.remainingThisHour > 0;
        return FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: StarBridgeAlertDialog(
            key: const Key('official-fleet-rally-dialog'),
            scrollable: true,
            title: rallyCopy(strings, 'start'),
            maxWidth: 588,
            titleTrailing: Flexible(
              child: Semantics(
                container: true,
                child: Text(
                  rallyCopy(strings, 'comeNow'),
                  textAlign: TextAlign.end,
                  style: muted,
                ),
              ),
            ),
            content: SizedBox(
              key: const Key('official-fleet-rally-content'),
              width: 588,
              child: Builder(
                builder: (context) {
                  // AlertDialog measures intrinsic sizes, which LayoutBuilder cannot answer.
                  final wide =
                      rallyDialogContentWidth(context) >= 520 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 18;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RallyPreview(
                        message: message,
                        fleet: controller.fleetName,
                        displayName: displayName,
                        minutes: _minutes,
                      ),
                      const SizedBox(height: 14),
                      RallyFieldLabel(rallyCopy(strings, 'text')),
                      _messageField(context),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(rallyCopy(strings, 'common'), style: muted),
                          for (final (index, preset) in _presets.indexed)
                            RallyChoice(
                              order: index.toDouble(),
                              controlKey: Key(
                                'official-fleet-rally-preset-$preset',
                              ),
                              label: rallyCopy(strings, 'preset.$preset'),
                              selected:
                                  _text.text ==
                                  rallyCopy(strings, 'preset.$preset'),
                              pill: true,
                              onTap: () => _text.text = rallyCopy(
                                strings,
                                'preset.$preset',
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(rallyCopy(strings, 'useOperations'), style: muted),
                      const SizedBox(height: 16),
                      RallyColumns(
                        wide: wide,
                        gap: 32,
                        first: _duration(context),
                        second: RallyAudience(count: rights.onlineCount),
                      ),
                      const SizedBox(height: 12),
                      if (_error case final error?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            _failure(strings, error),
                            key: const Key('official-fleet-rally-error'),
                            style: muted?.copyWith(color: tokens.colors.danger),
                          ),
                        ),
                      Divider(
                        height: 1,
                        thickness: tokens.stroke.hairline,
                        color: tokens.surfaces.status.border,
                      ),
                      const SizedBox(height: 10),
                      RallyColumns(
                        wide: wide,
                        gap: 12,
                        first: RallyQuota(remaining: rights.remainingThisHour),
                        second: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            FocusTraversalOrder(
                              order: const NumericFocusOrder(8),
                              child: StarBridgeActionButton(
                                kind: StarBridgeActionKind.secondary,
                                controlKey: const Key(
                                  'official-fleet-rally-cancel',
                                ),
                                onActivate: (source) => dismissStarBridgeDialog(
                                  context,
                                  source: source,
                                ),
                                child: Text(
                                  rallyCopy(strings, 'cancel'),
                                  style: TextStyle(
                                    color: tokens.colors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                            FocusTraversalOrder(
                              order: const NumericFocusOrder(9),
                              child: HolidayColorExempt(
                                child: StarBridgeActionButton(
                                  kind: StarBridgeActionKind.primary,
                                  controlKey: const Key(
                                    'official-fleet-rally-send',
                                  ),
                                  onActivate: !valid || controller.busy
                                      ? null
                                      : _send,
                                  child: Text(rallyCopy(strings, 'send')),
                                ),
                              ),
                            ),
                          ],
                        ),
                        expandSecond: false,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _messageField(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final length = _text.text.characters.length;
    return FocusTraversalOrder(
      order: const NumericFocusOrder(4),
      child: TextField(
        key: const Key('official-fleet-rally-text'),
        controller: _text,
        maxLength: 40,
        maxLines: 1,
        decoration: InputDecoration(
          hintText: rallyCopy(strings, 'example'),
          counterText: '',
          fillColor: tokens.surfaces.panel.fill,
          focusedBorder: OutlineInputBorder(
            borderRadius: tokens.shape.small,
            borderSide: BorderSide(
              color: tokens.colors.stateAccent,
              width: tokens.stroke.focusWidth,
            ),
          ),
          suffixIconConstraints: BoxConstraints(
            minHeight: tokens.density.controlHeight,
          ),
          suffixIcon: Padding(
            padding: EdgeInsetsDirectional.only(end: tokens.space.md),
            child: Align(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                '$length/40',
                key: const Key('official-fleet-rally-counter'),
                semanticsLabel: MaterialLocalizations.of(
                  context,
                ).remainingTextFieldCharacterCount((40 - length).clamp(0, 40)),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: length > 40
                      ? tokens.colors.danger
                      : tokens.colors.textSecondary,
                ),
              ),
            ),
          ),
        ),
        contextMenuBuilder: starBridgeTextContextMenu,
      ),
    );
  }

  Widget _duration(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RallyFieldLabel(rallyCopy(strings, 'duration')),
        Container(
          key: const Key('official-fleet-rally-duration-track'),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: tokens.surfaces.panel.fill,
            borderRadius: tokens.shape.small,
            border: Border.all(color: tokens.surfaces.panel.border),
          ),
          child: Row(
            children: [
              for (final (index, minutes) in const [15, 30, 60].indexed)
                Expanded(
                  child: RallyChoice(
                    order: 5 + index.toDouble(),
                    controlKey: Key('official-fleet-rally-minutes-$minutes'),
                    label: rallyCount(
                      strings,
                      'officialFleet.rally.minutes',
                      minutes,
                    ),
                    selected: _minutes == minutes,
                    onTap: () => setState(() => _minutes = minutes),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The page strip: live counts for everyone, answer buttons for members, the
/// end button for the owner. Counts only, never names.
class OfficialFleetRallyStrip extends StatefulWidget {
  const OfficialFleetRallyStrip({
    required this.controller,
    this.activityStage = false,
    super.key,
  });
  final OfficialFleetRallyController controller;
  final bool activityStage;

  @override
  State<OfficialFleetRallyStrip> createState() =>
      _OfficialFleetRallyStripState();
}

class _OfficialFleetRallyStripState extends State<OfficialFleetRallyStrip>
    with VisibleSurface<OfficialFleetRallyStrip> {
  Timer? _minute;
  Object? _paintedClock;
  Object? get _clockContent {
    final rally = widget.controller.current;
    if (rally == null) return null;
    final now = widget.controller.now();
    if (!rally.activeAt(now)) return (false, 0, 0);
    return (
      true,
      rally.minutesLeft(now),
      widget.activityStage
          ? now.difference(rally.startedAt).inMinutes.clamp(0, 2147483647)
          : 0,
    );
  }

  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    _minute?.cancel();
    _minute = null;
    if (!visible) return;
    _minute = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && _clockContent != _paintedClock) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    super.dispose();
  }

  Future<void> _run(
    InteractionSource source,
    Future<String?> Function() action,
  ) async {
    final strings = AppStrings.of(context);
    final failure = await action();
    if (failure == null || !mounted) return;
    showStarBridgeSnackBar(
      context,
      starBridgeTimedSnackBar(content: Text(_failure(strings, failure))),
      source: source,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final rally = controller.current, now = controller.now();
      _paintedClock = _clockContent;
      final owner = controller.canStart;
      if (rally == null || (!rally.activeAt(now) && !owner)) {
        return const SizedBox.shrink();
      }
      final strings = AppStrings.of(context), tokens = context.tokens;
      final text = Theme.of(context).textTheme;
      final live = rally.activeAt(now);
      Widget count(int value, String key) => Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$value ',
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            TextSpan(
              text: strings.text(key),
              style: text.bodySmall?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ],
        ),
      );
      Widget answer(OfficialFleetRallyAnswer value, String key) =>
          StarBridgeActionButton(
            controlKey: Key('official-fleet-rally-answer-${value.name}'),
            kind:
                rally.answer == value ||
                    (widget.activityStage &&
                        rally.answer == null &&
                        value == OfficialFleetRallyAnswer.coming)
                ? StarBridgeActionKind.primary
                : StarBridgeActionKind.secondary,
            onActivate: controller.busy
                ? null
                : (source) => _run(source, () => controller.respond(value)),
            child: Text(strings.text(key)),
          );
      Widget end() => StarBridgeActionButton(
        controlKey: const Key('official-fleet-rally-end'),
        onActivate: controller.busy
            ? null
            : (source) => _run(source, controller.end),
        child: Text(strings.text('officialFleet.rally.end')),
      );
      if (widget.activityStage && live) {
        return OfficialFleetActivityRally(
          key: const Key('official-fleet-rally-strip'),
          rally: rally,
          now: now,
          actions: [
            if (owner)
              end()
            else if (controller.canRespond) ...[
              answer(
                OfficialFleetRallyAnswer.coming,
                'officialFleet.rally.coming',
              ),
              answer(
                OfficialFleetRallyAnswer.cannot,
                'officialFleet.rally.cannot',
              ),
            ],
          ],
        );
      }
      return Container(
        key: const Key('official-fleet-rally-strip'),
        margin: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: live ? tokens.colors.warningSoft : null,
          border: Border.all(
            color: live ? tokens.colors.warning : tokens.colors.textDisabled,
          ),
        ),
        child: Wrap(
          spacing: 18,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              strings.text(
                live
                    ? 'officialFleet.rally.live'
                    : 'officialFleet.rally.closed',
              ),
              style: text.labelLarge?.copyWith(
                color: live
                    ? tokens.colors.warning
                    : tokens.colors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '「${rally.text}」',
              key: const Key('official-fleet-rally-text-shown'),
            ),
            count(rally.coming, 'officialFleet.rally.coming'),
            count(rally.cannot, 'officialFleet.rally.cannot'),
            if (rally.pending case final int pending)
              count(pending, 'officialFleet.rally.pending'),
            if (live)
              Text(
                rallyCount(
                  strings,
                  'officialFleet.rally.left',
                  rally.minutesLeft(now),
                ),
                style: text.bodySmall?.copyWith(
                  color: tokens.colors.textSecondary,
                ),
              ),
            if (live && owner) end(),
            if (controller.canRespond) ...[
              answer(
                OfficialFleetRallyAnswer.coming,
                'officialFleet.rally.coming',
              ),
              answer(
                OfficialFleetRallyAnswer.cannot,
                'officialFleet.rally.cannot',
              ),
            ],
          ],
        ),
      );
    },
  );
}
