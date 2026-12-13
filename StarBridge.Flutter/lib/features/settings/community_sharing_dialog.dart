import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import 'community_sharing.dart';
import 'event_scope_editor.dart';
import 'help_support_action.dart';
import 'help_support_waiting.dart';

class CommunitySharingDialog extends StatefulWidget {
  const CommunitySharingDialog({
    required this.target,
    required this.onSave,
    this.onSaveHangar,
    this.onSaveEvents,
    this.eventConflictReadback,
    this.onChoicesConfirmed,
    this.initialFields = 15,
    this.initialHangar = true,
    this.scopeAlreadySaved = false,
    this.initialEvents = const EventSharingChoice(
      enabled: true,
      selectedTypes: EventSharingChoice.allTypes,
    ),
    this.legacyTransition = false,
    this.sharingEnabled = true,
    this.onDefer,
    this.automaticRetry = false,
    super.key,
  });
  final CommunitySharingTarget target;
  final Future<bool> Function(CommunitySharingScope) onSave;
  final Future<bool> Function(bool)? onSaveHangar;
  final Future<bool> Function(EventSharingChoice)? onSaveEvents;
  final EventSharingChoice? Function()? eventConflictReadback;
  final void Function(EventSharingChoice?, bool?)? onChoicesConfirmed;
  final EventSharingChoice initialEvents;
  final int initialFields;
  final bool initialHangar, scopeAlreadySaved;
  final bool legacyTransition, sharingEnabled, automaticRetry;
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
  final _savedChoices = <String, Object>{};
  Map<String, bool>? _results;
  bool _eventConflict = false;
  InteractionSource _waitSource = InteractionSource.programmatic;
  int _waitPhase = 0;

  @override
  void dispose() {
    _contentScroll.dispose();
    super.dispose();
  }

  Future<void> _save(
    int fields, {
    bool? shareHangar,
    bool noEvents = false,
    required InteractionSource source,
  }) async {
    if (_busy) return;
    if (_contentScroll.hasClients) _contentScroll.jumpTo(0);
    setState(() {
      _busy = true;
      _waitSource = source;
      _waitPhase++;
      _results = null;
      _eventConflict = false;
      _fields = fields;
      _shareHangar = shareHangar ?? _shareHangar;
      if (noEvents) _events = _events.copyWith(enabled: false);
    });
    final results = <String, bool>{};
    Future<void> save(
      String label,
      Object choice,
      Future<bool> Function() action,
    ) async {
      if (_savedChoices[label] == choice) {
        results[label] = true;
        return;
      }
      _savedChoices.remove(label);
      try {
        results[label] = await action();
      } on Object {
        results[label] = false;
      }
      if (results[label] == true) _savedChoices[label] = choice;
    }

    widget.onChoicesConfirmed?.call(
      widget.onSaveEvents == null ||
              _savedChoices['settings.privacy.events.title'] == _events
          ? null
          : _events,
      widget.onSaveHangar == null ||
              _savedChoices['privacy.local.hangar'] == _shareHangar
          ? null
          : _shareHangar,
    );
    if (!widget.scopeAlreadySaved) {
      await save(
        'privacy.community.scopeLabel',
        fields,
        () => widget.onSave(widget.target.choice(fields: fields)),
      );
    }
    if (!mounted) return;
    final scopeSaved = results['privacy.community.scopeLabel'] != false;
    if (scopeSaved && widget.onSaveEvents != null) {
      await save(
        'settings.privacy.events.title',
        _events,
        () => widget.onSaveEvents!(_events),
      );
      if (!mounted) return;
      if (results['settings.privacy.events.title'] == false) {
        final actual = widget.eventConflictReadback?.call();
        if (actual != null) {
          _events = actual;
          _eventConflict = true;
        }
      }
    }
    if (scopeSaved && widget.onSaveHangar != null) {
      await save(
        'privacy.local.hangar',
        _shareHangar,
        () => widget.onSaveHangar!(_shareHangar),
      );
      if (!mounted) return;
    }
    if (results.values.every((saved) => saved)) {
      dismissStarBridgeDialog<void>(context, source: _waitSource);
      return;
    }
    setState(() {
      _busy = false;
      _results = results;
    });
  }

  bool _retriesAutomatically(String label) =>
      widget.automaticRetry &&
      switch (label) {
        'privacy.community.scopeLabel' => _fields == 0,
        'settings.privacy.events.title' => _events.effectiveTypes == 0,
        'privacy.local.hangar' => !_shareHangar,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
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
              child: Text(s.text('privacy.community.later')),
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
            if (_results case final results?)
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in results.entries)
                      Text(
                        '${s.text(entry.key)} · ${s.text(entry.value
                            ? 'privacy.community.itemSaved'
                            : _retriesAutomatically(entry.key)
                            ? 'privacy.community.itemRetry'
                            : 'privacy.community.failed')}',
                      ),
                  ],
                ),
              ),
            if (_eventConflict)
              Semantics(
                liveRegion: true,
                child: Text(
                  s.text('settings.privacy.events.settlementConflict'),
                ),
              ),

            Text(
              widget.target.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(s.text('privacy.community.body')),
            const SizedBox(height: 8),
            Text(s.text('privacy.community.suggested')),
            if (widget.legacyTransition) ...[
              const SizedBox(height: 8),
              Text(s.text('privacy.community.legacy')),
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
                value: _fields & entry.key != 0,
                onChanged: _busy || widget.scopeAlreadySaved
                    ? null
                    : (checked) => setState(
                        () => _fields = checked == true
                            ? _fields | entry.key
                            : _fields & ~entry.key,
                      ),
              ),
            _checkbox(
              key: const Key('community-sharing-hangar'),
              contentPadding: EdgeInsets.zero,
              dense: false,
              label: s.text('privacy.local.hangar'),
              subtitle: s.text(
                widget.onSaveHangar == null
                    ? 'privacy.community.hangarUnavailable'
                    : 'privacy.community.hangarHint',
              ),
              value: widget.onSaveHangar != null && _shareHangar,
              onChanged: _busy || widget.onSaveHangar == null
                  ? null
                  : (checked) => setState(() => _shareHangar = checked == true),
            ),
            const Divider(),
            _checkbox(
              key: const Key('community-sharing-events'),
              contentPadding: EdgeInsets.zero,
              dense: false,
              label: s.text('settings.privacy.events.title'),
              subtitle: s.text(
                widget.onSaveEvents == null
                    ? 'privacy.community.eventsUnavailable'
                    : 'privacy.community.eventsHint',
              ),
              value: widget.onSaveEvents != null && _events.enabled,
              onChanged: _busy || widget.onSaveEvents == null
                  ? null
                  : (checked) => setState(
                      () =>
                          _events = _events.copyWith(enabled: checked == true),
                    ),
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
                    widget.onSaveEvents != null &&
                    _events.enabled &&
                    _events.selectedTypes & entry.value != 0,
                onChanged:
                    _busy || widget.onSaveEvents == null || !_events.enabled
                    ? null
                    : (checked) => setState(
                        () => _events = _events.copyWith(
                          selectedTypes: checked == true
                              ? _events.selectedTypes | entry.value
                              : _events.selectedTypes & ~entry.value,
                        ),
                      ),
              ),
          ],
        ),
      ),
      actions: [
        StarBridgeDialogAction(
          controlKey: const Key('community-sharing-none'),
          onActivate: _busy || widget.scopeAlreadySaved
              ? null
              : (source) => _save(
                  0,
                  shareHangar: false,
                  noEvents: true,
                  source: source,
                ),
          label: s.text('privacy.community.none'),
        ),
        StarBridgeDialogAction(
          controlKey: const Key('community-sharing-confirm'),
          kind: StarBridgeActionKind.primary,
          onActivate:
              _busy ||
                  !widget.scopeAlreadySaved &&
                      _fields == 0 &&
                      (widget.onSaveHangar == null || !_shareHangar) &&
                      (widget.onSaveEvents == null ||
                          _events.effectiveTypes == 0)
              ? null
              : (source) => _save(_fields, source: source),
          label: s.text(
            widget.sharingEnabled || widget.onSaveHangar != null && _shareHangar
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
