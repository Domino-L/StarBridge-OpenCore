import 'package:flutter/material.dart';

import 'v2/settings_layout.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'game_id_visibility_controller.dart';
import 'sharing_consent_view.dart';
import 'sharing_settings_waiting.dart';

class GameIdVisibilitySetting extends StatefulWidget {
  const GameIdVisibilitySetting({
    required this.session,
    this.controllerFactory,
    this.enabled = true,
    super.key,
  });
  final bool enabled;
  final BridgeClientSession session;
  final GameIdVisibilityController Function()? controllerFactory;
  @override
  State<GameIdVisibilitySetting> createState() =>
      _GameIdVisibilitySettingState();
}

class _GameIdVisibilitySettingState extends State<GameIdVisibilitySetting> {
  late final controller =
      widget.controllerFactory?.call() ??
      GameIdVisibilityController(widget.session);
  @override
  void dispose() {
    if (widget.controllerFactory == null) {
      controller.changes.settled.then((_) => controller.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller,
      controller.changes,
      if (sharingConsentViews[widget.session] case final view?) view.changes,
    ]),
    builder: (context, _) {
      final c = controller,
          strings = AppStrings.of(context),
          tokens = context.tokens;
      final locations = c.changes.value(c.locations);
      final blockedKey = sharingConsentViews[widget.session]?.blockedKey;
      final enabled =
          widget.enabled &&
          blockedKey != 'privacy.sharingBlocked.paused' &&
          blockedKey != 'privacy.sharingBlocked.invisible';
      final statusKey = c.changes.busy
          ? 'privacy.local.saving'
          : c.changes.errorKey;
      return DefaultTextStyle.merge(
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: tokens.colors.textSecondary),
        child: Padding(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 11-15 decision 甲: one callsign for SCM accounts, edited here or in
              // the profile editor; the Relay is written first, Hong Kong kept in step.
              if (c.hasCallsign) ...[
                SizedBox(height: tokens.space.sm),
                _CallsignRow(controller: c, enabled: enabled),
                Text(strings.text('settings.privacy.gameId.callsignHint')),
                if (c.needsCallsignToHide)
                  Text(
                    strings.text(
                      locations == 15
                          ? 'settings.privacy.gameId.needCallsign'
                          : 'settings.privacy.gameId.hiddenWithoutCallsign',
                    ),
                    key: const Key('game-id-needs-callsign'),
                  ),
                // Every out-of-step state can be retried by tapping its line.
                if (c.mirror != 'synced')
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      controlKey: Key('game-id-mirror-${c.mirror}'),
                      onActivate: c.busy ? null : (_) => c.retrySync(),
                      child: Text(
                        strings.text(switch (c.mirror) {
                          'restorePending' =>
                            'settings.privacy.gameId.restorePending',
                          'unknown' => 'settings.privacy.gameId.mirrorUnknown',
                          _ => switch (c.lastSave) {
                            'callsign' =>
                              'settings.privacy.gameId.pendingCallsign',
                            'settings' =>
                              'settings.privacy.gameId.pendingSettings',
                            _ => 'settings.privacy.gameId.pendingFound',
                          },
                        }),
                      ),
                    ),
                  ),
                SizedBox(height: tokens.space.sm),
              ],
              Text(
                strings.text(
                  c.error != null
                      ? 'settings.privacy.gameId.unavailable'
                      : c.snapshot == null
                      ? 'settings.privacy.loading'
                      // SCM accounts without a callsign get the decision 乙 notes
                      // above; these two texts are for legacy accounts only.
                      : c.snapshot!['canConfigure'] == false &&
                            !c.needsCallsignToHide
                      ? c.locations == 0
                            ? 'settings.privacy.gameId.unverified'
                            : 'settings.privacy.gameId.required'
                      : 'settings.privacy.gameId.help',
                ),
              ),
              SharingSettingsWaiting(
                owner: c,
                pending: () => c.busy && c.snapshot == null,
                titleKey: 'settings.privacy.gameId.title',
                labelKey: 'settings.privacy.loading',
              ),
              SizedBox(height: tokens.space.sm),
              SettingsGroup(
                rows: [
                  for (final item in const {
                    1: 'organization',
                    2: 'room',
                    4: 'friends',
                    8: 'profile',
                  }.entries)
                    SettingsRow(
                      title: strings.text(
                        'settings.privacy.gameId.${item.value}',
                      ),
                      enabled: enabled && _switchable(c, locations, item.key),
                      trailing: StarBridgeSwitch(
                        controlKey: Key('game-id-${item.value}'),
                        label: strings.text(
                          'settings.privacy.gameId.${item.value}',
                        ),
                        value: locations & item.key != 0,
                        onChanged:
                            enabled && _switchable(c, locations, item.key)
                            ? (value) => c.change(item.key, value)
                            : null,
                      ),
                    ),
                ],
              ),
              SharingSettingsWaiting(
                owner: c,
                pending: () => c.busy && c.snapshot != null && !c.changes.busy,
                titleKey: 'settings.privacy.gameId.title',
                labelKey: 'privacy.local.saving',
              ),
              if (blockedKey != null) Text(strings.text(blockedKey)),
              if (!widget.enabled && blockedKey == null)
                Text(strings.text('privacy.sharingBlocked.paused')),
              Semantics(
                liveRegion: true,
                child: Wrap(
                  spacing: tokens.space.sm,
                  children: [
                    if (!c.changes.busy && statusKey != null)
                      Text(strings.text('settings.v2.privacy.saveFailed')),
                    Text(
                      statusKey == null ? '' : strings.text(statusKey),
                      key: const Key('game-id-status'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

// Decision 乙: without an independent callsign a switch can only be turned on.
bool _switchable(GameIdVisibilityController c, int locations, int bit) =>
    c.editorCanChange(locations ^ bit);

class _CallsignRow extends StatefulWidget {
  const _CallsignRow({required this.controller, required this.enabled});
  final bool enabled;
  final GameIdVisibilityController controller;
  @override
  State<_CallsignRow> createState() => _CallsignRowState();
}

class _CallsignRowState extends State<_CallsignRow> {
  final _text = TextEditingController();
  String? _shown;
  String? _shownFailure;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, strings = AppStrings.of(context);
    // Follow the confirmed value (another device, the profile editor) unless the
    // user has typed a different draft here.
    final current = c.callsign ?? '';
    final failure = c.changes.busy ? null : c.changes.errorKey;
    if (failure != null && failure != _shownFailure) {
      _text.text = current;
    }
    _shownFailure = failure;
    if (_shown != current) {
      if (_text.text == (_shown ?? '')) _text.text = current;
      _shown = current;
    }
    void commit() {
      if (_text.text.trim() != current.trim()) c.changeCallsign(_text.text);
    }

    final draft = _text.text.trim();
    final invalid = !GameIdVisibilityController.validCallsign(_text.text);
    // Clearing the callsign while some place still hides the game ID is refused
    // up front (decision 乙): switch those places to "show" first.
    final clearBlocked =
        draft.isEmpty && current.isNotEmpty && c.locations != 15;
    final error = invalid
        ? 'settings.privacy.gameId.callsignInvalid'
        : clearBlocked
        ? 'settings.privacy.gameId.clearNeedsShow'
        : switch (c.callsignError) {
            'invalid' => 'settings.privacy.gameId.callsignInvalid',
            'conflict' => 'settings.privacy.gameId.callsignConflict',
            'hiddenRequiresCallsign' =>
              'settings.privacy.gameId.clearNeedsShow',
            'unavailable' => 'settings.privacy.gameId.callsignUnavailable',
            _ => null,
          };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          // A callsign is saved when typing ends (Enter or leaving the field),
          // never per keystroke: partial names must not be published.
          child: Focus(
            skipTraversal: true,
            onFocusChange: (focused) {
              if (!focused) commit();
            },
            child: StarBridgeFieldFrame(
              enabled: widget.enabled,
              error: error != null,
              builder: (_, focus) => TextField(
                key: const Key('game-id-callsign-field'),
                focusNode: focus,
                controller: _text,
                enabled: widget.enabled,
                maxLength: 20,
                decoration: InputDecoration(
                  labelText: strings.text('settings.privacy.gameId.callsign'),
                  errorText: error == null ? null : strings.text(error),
                  counterText: '',
                ),
                onChanged: (_) => setState(() {}),
                // Let focus loss commit once, including when Enter ends editing.
                onSubmitted: (_) => focus.unfocus(),
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
