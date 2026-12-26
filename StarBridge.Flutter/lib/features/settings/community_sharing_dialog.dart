import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import 'community_join_answer.dart';
import 'community_sharing.dart';
import 'event_scope_editor.dart';
import 'help_support_action.dart';
import 'help_support_waiting.dart';

class CommunitySharingDialog extends StatefulWidget {
  const CommunitySharingDialog({
    required this.target,
    required this.shown,
    required this.onConfirm,
    this.offersHangar = false,
    this.offersEvents = false,
    this.suggested = true,
    this.limited = false,
    this.initialFields = 15,
    this.initialHangar = true,
    this.initialEvents = const EventSharingChoice(
      enabled: true,
      selectedTypes: EventSharingChoice.allTypes,
    ),
    this.sharingEnabled = true,
    this.onDefer,
    this.retries,
    super.key,
  });
  final CommunitySharingTarget target;

  /// What there is now, asked each time the dialog is drawn.
  final JoinShown Function() shown;

  /// Saves what is ticked, for exactly what was drawn. Null when that ended.
  final Future<JoinResult?> Function(JoinAnswer, JoinShown) onConfirm;
  final bool offersHangar, offersEvents;
  final EventSharingChoice initialEvents;
  final int initialFields;

  /// Whether the usual items are ticked for him, and whether he had limited who
  /// can see him in an earlier membership.
  final bool suggested, limited;
  final bool initialHangar;
  final bool sharingEnabled;

  /// Whether a choice that could not be saved is being tried again.
  final bool Function(String lane)? retries;
  final VoidCallback? onDefer;
  @override
  State<CommunitySharingDialog> createState() => _CommunitySharingDialogState();
}

class _CommunitySharingDialogState extends State<CommunitySharingDialog> {
  final _contentScroll = ScrollController();
  // Preselection is only a draft; opening the dialog never saves consent.
  late int _fields = widget.initialFields;
  bool _busy = false;
  late bool _shareHangar = widget.initialHangar;
  late EventSharingChoice _events = widget.initialEvents;
  late JoinShown _shown;
  JoinResult? _result;
  InteractionSource _waitSource = InteractionSource.programmatic;
  int _waitPhase = 0;
  bool _refused = false, _replaced = false;

  @override
  void dispose() {
    _contentScroll.dispose();
    super.dispose();
  }

  Future<void> _save({
    required bool nothing,
    required InteractionSource source,
  }) async {
    if (_busy) return;
    if (_contentScroll.hasClients) _contentScroll.jumpTo(0);
    final shown = _shown;
    setState(() {
      _busy = true;
      _waitSource = source;
      _waitPhase++;
      _result = null;
      _refused = nothing;
      if (nothing) {
        _fields = 0;
        _shareHangar = false;
        _events = _events.copyWith(enabled: false);
      }
    });
    JoinResult? result;
    try {
      result = await widget.onConfirm(
        JoinAnswer(fields: _fields, hangar: _shareHangar, events: _events),
        shown,
      );
    } on Object {
      // Nobody knows what became of it, so nothing is called saved.
      final rest = widget.offersHangar || widget.offersEvents;
      result = JoinResult()
        ..scope = shown.locked && rest ? null : false
        ..hangar = widget.offersHangar ? false : null
        ..events = widget.offersEvents ? false : null;
    }
    if (!mounted) return;
    if (result != null && result.saved) {
      dismissStarBridgeDialog<void>(context, source: _waitSource);
      return;
    }
    setState(() {
      _busy = false;
      _result = result;
      _replaced |=
          (result?.fields ?? result?.eventsNow ?? result?.hangarNow) != null;
      _fields = result?.fields ?? _fields;
      _shareHangar = result?.hangarNow ?? _shareHangar;
      _events = result?.eventsNow ?? _events;
    });
  }

  bool _retriesAutomatically(String label) => switch (label) {
    'privacy.community.scopeLabel' =>
      _fields == 0 && widget.retries?.call('scope') == true,
    'settings.privacy.events.title' =>
      _events.effectiveTypes == 0 && widget.retries?.call('events') == true,
    'privacy.local.hangar' =>
      !_shareHangar && widget.retries?.call('hangar') == true,
    _ => false,
  };

  /// He pressed 不共享 and what is left is tried again by itself, so there is
  /// nothing more for him to do here.
  bool get _onlyRetries {
    final result = _result;
    return _refused &&
        result != null &&
        !result.saved &&
        _fields == 0 &&
        !_shareHangar &&
        _events.effectiveTypes == 0 &&
        [
          ('privacy.community.scopeLabel', result.scope),
          ('settings.privacy.events.title', result.events),
          ('privacy.local.hangar', result.hangar),
        ].every((lane) => lane.$2 != false || _retriesAutomatically(lane.$1));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final shown = _shown = widget.shown();
    final locked = shown.locked;
    final fields = locked ? shown.row.fields : _fields;
    final limited = widget.limited && shown.limited;
    final onlyRetries = _onlyRetries;
    // What was ticked for him is not what is ticked any more.
    final suggested = widget.suggested && !onlyRetries && !_replaced;
    final dialog = StarBridgeAlertDialog(
      key: const Key('community-sharing-dialog'),
      title: s.text('privacy.community.title'),
      // Fixed in the title row so it stays reachable while the body scrolls
      // (review P2).
      titleTrailing: widget.onDefer == null
          ? null
          : HelpSupportAction(
              controlKey: const Key('community-sharing-later'),
              onActivate: _busy
                  ? null
                  : (source) {
                      widget.onDefer!();
                      dismissStarBridgeDialog<void>(context, source: source);
                    },
              child: Text(
                s.text(
                  onlyRetries ? 'window.close' : 'privacy.community.later',
                ),
              ),
            ),
      maxWidth: 460,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: HelpSupportWaiting(
                  key: ValueKey(('community-sharing-wait', _waitPhase)),
                  label: s.text('privacy.local.saving'),
                  source: _waitSource,
                ),
              ),
            if (_result case final result?)
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (label, saved, now) in [
                      (
                        'privacy.community.scopeLabel',
                        result.scope,
                        result.fields,
                      ),
                      (
                        'settings.privacy.events.title',
                        result.events,
                        result.eventsNow,
                      ),
                      ('privacy.local.hangar', result.hangar, result.hangarNow),
                    ])
                      if (saved != null || now != null)
                        Text(
                          // What shows how it is now was not kept as he chose.
                          '${s.text(label)} · ${s.text(now != null
                              ? 'privacy.community.itemNow'
                              : saved!
                              ? 'privacy.community.itemSaved'
                              : _retriesAutomatically(label)
                              ? 'privacy.community.itemRetry'
                              : 'privacy.community.failed')}',
                        ),
                  ],
                ),
              ),
            Text(
              widget.target.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(
              s.text(
                suggested
                    ? 'privacy.community.body'
                    : 'privacy.community.choose',
              ),
            ),
            if (suggested || limited) ...[
              const SizedBox(height: 8),
              Text(
                s.text(
                  suggested
                      ? 'privacy.community.suggested'
                      : 'privacy.community.limits',
                ),
              ),
            ],
            if (!widget.sharingEnabled) ...[
              const SizedBox(height: 8),
              Text(s.text('privacy.community.disabled')),
            ],
            const SizedBox(height: 12),
            for (final entry in const {
              1: 'presence',
              2: 'ship',
              4: 'location',
              8: 'server',
            }.entries)
              _checkbox(
                key: Key('community-sharing-${entry.key}'),
                contentPadding: EdgeInsets.zero,
                dense: false,
                label: s.text('privacy.local.${entry.value}'),
                value: fields & entry.key != 0,
                onChanged: _busy || locked
                    ? null
                    : (checked) => setState(() {
                        _result?.clearScope();
                        _fields = checked == true
                            ? _fields | entry.key
                            : _fields & ~entry.key;
                      }),
              ),
            if (shown.opensTo case final whom? when fields != 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(s.text('privacy.community.opensTo.$whom')),
              ),
            _checkbox(
              key: const Key('community-sharing-hangar'),
              contentPadding: EdgeInsets.zero,
              dense: false,
              label: s.text('privacy.local.hangar'),
              subtitle: s.text(
                !widget.offersHangar
                    ? 'privacy.community.hangarUnavailable'
                    : 'privacy.community.hangarHint',
              ),
              value: widget.offersHangar && _shareHangar,
              onChanged: _busy || !widget.offersHangar
                  ? null
                  : (checked) => setState(() {
                      _result?.clearHangar();
                      _shareHangar = checked == true;
                    }),
            ),
            const Divider(),
            _checkbox(
              key: const Key('community-sharing-events'),
              contentPadding: EdgeInsets.zero,
              dense: false,
              label: s.text('settings.privacy.events.title'),
              subtitle: s.text(
                !widget.offersEvents
                    ? 'privacy.community.eventsUnavailable'
                    : 'privacy.community.eventsHint',
              ),
              value: widget.offersEvents && _events.enabled,
              onChanged: _busy || !widget.offersEvents
                  ? null
                  : (checked) => setState(() {
                      _result?.clearEvents();
                      _events = _events.copyWith(enabled: checked == true);
                    }),
            ),
            for (final entry in const {
              'presence': 1,
              'server': 2,
              'ship': 4,
              'location': 8,
              'life': 32,
            }.entries)
              _checkbox(
                key: Key('community-sharing-event-${entry.key}'),
                contentPadding: const EdgeInsets.only(left: 16),
                dense: false,
                label: s.text('settings.privacy.events.${entry.key}'),
                value:
                    widget.offersEvents &&
                    _events.enabled &&
                    _events.selectedTypes & entry.value != 0,
                onChanged: _busy || !widget.offersEvents || !_events.enabled
                    ? null
                    : (checked) => setState(() {
                        _result?.clearEvents();
                        _events = _events.copyWith(
                          selectedTypes: checked == true
                              ? _events.selectedTypes | entry.value
                              : _events.selectedTypes & ~entry.value,
                        );
                      }),
              ),
          ],
        ),
      ),
      actions: [
        StarBridgeDialogAction(
          controlKey: const Key('community-sharing-none'),
          onActivate: _busy || locked
              ? null
              : (source) => _save(nothing: true, source: source),
          label: s.text('privacy.community.none'),
        ),
        StarBridgeDialogAction(
          controlKey: const Key('community-sharing-confirm'),
          kind: StarBridgeActionKind.primary,
          onActivate:
              _busy ||
                  !locked &&
                      _fields == 0 &&
                      (!widget.offersHangar || !_shareHangar) &&
                      (!widget.offersEvents || _events.effectiveTypes == 0)
              ? null
              : (source) => _save(nothing: false, source: source),
          label: s.text(
            widget.sharingEnabled || widget.offersHangar && _shareHangar
                ? 'privacy.community.confirm'
                : 'privacy.community.save',
          ),
        ),
      ],
    );
    return PopScope(
      canPop: false,
      child: DialogTheme(
        data: DialogTheme.of(context).copyWith(
          insetPadding: MediaQuery.sizeOf(context).width < 480
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 16)
              : null,
        ),
        // Use the dialog's body scroller so saving can still return to the top.
        child: PrimaryScrollController(
          controller: _contentScroll,
          automaticallyInheritForPlatforms: {
            ScrollConfiguration.of(context).getPlatform(context),
          },
          child: dialog,
        ),
      ),
    );
  }

  Widget _checkbox({
    required Key key,
    required String label,
    required bool value,
    required ValueChanged<bool>? onChanged,
    required EdgeInsetsGeometry contentPadding,
    required bool dense,
    String? subtitle,
  }) {
    // CheckboxListTile uses a shrink-wrapped native checkbox. Keep its public
    // leading geometry in every suite, without changing the shared adapter.
    final adjustment =
        (CheckboxTheme.of(context).visualDensity ??
                Theme.of(context).visualDensity)
            .baseSizeAdjustment;
    return StarBridgeCheckboxTile(
      key: key,
      label: label,
      value: value,
      onChanged: onChanged,
      subtitle: subtitle,
      contentPadding: contentPadding,
      dense: dense,
      rowBuilder: (control) => ListTile(
        dense: dense,
        contentPadding: contentPadding,
        enabled: onChanged != null,
        leading: SizedBox(
          width: 40 + adjustment.dx,
          height: 40 + adjustment.dy,
          child: control,
        ),
        title: Text(label),
        subtitle: subtitle == null ? null : Text(subtitle),
      ),
    );
  }
}
