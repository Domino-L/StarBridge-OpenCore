import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import 'notification_save_queue.dart';
import 'v2/settings_layout.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/interaction/starbridge_slider.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import 'privacy_page_drafts.dart';

import 'notification_audio_controller.dart';
import 'notification_editor_frame.dart';

class NotificationAudioPanel extends StatefulWidget {
  const NotificationAudioPanel({required this.controller, super.key});
  final NotificationAudioController controller;
  @override
  State<NotificationAudioPanel> createState() => _NotificationAudioPanelState();
}

class _NotificationAudioPanelState extends State<NotificationAudioPanel>
    with
        WidgetsBindingObserver,
        AutomaticKeepAliveClientMixin<NotificationAudioPanel> {
  double? _volume;
  int _binding = 0, _completed = 0, _phase = 0;
  bool _wasBusy = false;
  PrivacyPageDrafts? _drafts;
  int? _draftEpoch;
  InteractionSource _source = InteractionSource.programmatic;
  InteractionSource? _waitSource;
  NotificationAudioController get audio => widget.controller;
  // The fallback is a lazy list. Scrolling its item out of cache must not
  // invalidate a draft's in-flight commit; actual removal still disposes it.
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attach();
    if (audio.value == null) unawaited(audio.refresh());
  }

  void _attach() {
    _wasBusy = audio.busy;
    _waitSource = null;
    audio.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (!_wasBusy && audio.busy) {
        _phase++;
        _source = captureStarBridgeActivationSource()();
        _waitSource = null;
      }
      if (_wasBusy && !audio.busy) _completed++;
      _wasBusy = audio.busy;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = NotificationDraftScope.of(context);
    if (!identical(next, _drafts) || next?.epoch != _draftEpoch) {
      _binding++;
      _volume = null;
      _drafts = next;
      _draftEpoch = next?.epoch;
    }
  }

  @override
  void didUpdateWidget(NotificationAudioPanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_changed);
      _binding++;
      _volume = null;
      _completed = 0;
      _source = InteractionSource.programmatic;
      unawaited(old.controller.stop());
      _attach();
      if (audio.value == null) unawaited(audio.refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(audio.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    audio.removeListener(_changed);
    _binding++;
    unawaited(audio.stop());
    super.dispose();
  }

  String t(String key) => AppStrings.of(context).text('audio.$key');
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        final owner = audio, binding = _binding;
        final value = owner.value;

        final queue = NotificationSaveScope.of(context);
        final pending = queue?.intent<(bool, double)>(owner);
        String label(String key) =>
            AppStrings.of(context).text('settings.notification.v2.$key');
        final drafts = NotificationDraftScope.of(context);
        final epoch = drafts?.epoch;
        bool current() =>
            mounted &&
            binding == _binding &&
            identical(owner, audio) &&
            identical(drafts, _drafts) &&
            epoch == drafts?.epoch;
        void command(InteractionSource source, Future<void> Function() action) {
          if (!current()) return;
          setState(() => _source = source);
          unawaited(runStarBridgeActivation<void>(source, action));
        }

        final desired = value == null
            ? null
            : pending ??
                  drafts?.value('notification-audio', (
                    value.enabled,
                    value.volume,
                  )) ??
                  (value.enabled, value.volume);
        final blocked =
            pending != null || owner.busy || (drafts?.saving ?? false);
        Future<void> change({bool? enabled, double? volume}) async {
          if (!current() ||
              owner.busy ||
              (drafts?.saving ?? false) ||
              value == null ||
              desired == null) {
            return;
          }
          setState(() => _source = currentStarBridgeActivationSource);
          if (queue != null) {
            await queue.submit(
              owner,
              (enabled ?? desired.$1, volume ?? desired.$2),
              () async {
                if (!current() ||
                    owner.busy ||
                    owner.value?.revision != value.revision) {
                  return false;
                }
                await owner.save(enabled: enabled, volume: volume);
                return current() && owner.error == null;
              },
            );
            return;
          }
          if (drafts == null) {
            await owner.save(enabled: enabled, volume: volume);
            return;
          }
          drafts.edit(
            'notification-audio',
            (value.enabled, value.volume),
            (enabled ?? desired.$1, volume ?? desired.$2),
            (next) async {
              if (!current() ||
                  owner.busy ||
                  owner.value?.revision != value.revision) {
                return false;
              }
              await owner.save(enabled: next.$1, volume: next.$2);
              return current() &&
                  owner.error == null &&
                  owner.value?.enabled == next.$1 &&
                  owner.value?.volume == next.$2;
            },
          );
        }

        return Material(
          key: const Key('notification-audio-panel'),
          type: MaterialType.transparency,
          child: StarBridgeInteractionRegion(
            child: Builder(
              builder: (context) {
                final data = InteractionScope.of(context);
                final warning = context.tokens.colors.warning;
                // Missing sound files: the listen row's own hint line.
                final assetsHint = value != null && !value.previewAvailable
                    ? t('assets')
                    : null;
                const assetsKey = Key('audio-assets');
                // Resolve this task's opening fact once. Keep live settings,
                // but never relabel a held request after an unrelated rebuild.
                final waitSource = _waitSource ??=
                    resolveStarBridgeInitialReadSource(context, _source);
                final effective = data.copyWith(
                  reduceMotion:
                      data.reduceMotion ||
                      waitSource == InteractionSource.keyboard,
                );
                return Stack(
                  children: [
                    SettingsGroup(
                      title: label('audio'),
                      footnote: t('local'),
                      rows: [
                        if (value != null) ...[
                          SettingsRow(
                            title: t('enabled'),
                            hint: t('automatic'),
                            enabled: !blocked,
                            trailing: StarBridgeSwitch(
                              label: t('enabled'),
                              controlKey: const Key('audio-enabled'),
                              value: desired!.$1,
                              onChanged: blocked
                                  ? null
                                  : (v) => change(enabled: v),
                            ),
                          ),
                          SettingsRow(
                            title: label('volume'),
                            enabled: !blocked,
                            hint: '${((_volume ?? desired.$2) * 100).round()}%',
                            trailing: SizedBox(
                              width: 240,
                              child: StarBridgeSlider(
                                key: ValueKey((binding, epoch)),
                                controlKey: const Key('audio-volume'),
                                semanticLabel: t('volume'),
                                value: _volume ?? desired.$2,
                                divisions: 100,
                                valueLabel: (value) =>
                                    '${(value * 100).round()}%',
                                onChanged: blocked
                                    ? null
                                    : (v) {
                                        if (current() &&
                                            !owner.busy &&
                                            !(drafts?.saving ?? false)) {
                                          setState(() => _volume = v);
                                        }
                                      },
                                onChangeCancel: () {
                                  if (current()) setState(() => _volume = null);
                                },
                                onChangeEnd: (v) async {
                                  await change(volume: v);
                                  if (current()) setState(() => _volume = null);
                                },
                              ),
                            ),
                          ),
                          LayoutBuilder(
                            builder: (context, box) {
                              final previews = Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final (key, cue, name) in const [
                                    (
                                      'audio-preview',
                                      notificationSoftCue,
                                      'normal',
                                    ),
                                    (
                                      'audio-preview-invite',
                                      notificationInviteCue,
                                      'invite',
                                    ),
                                    (
                                      'audio-preview-message',
                                      notificationMessageCue,
                                      'message',
                                    ),
                                  ])
                                    StarBridgeActionButton(
                                      controlKey: Key(key),
                                      onActivate: !blocked && owner.canPreview
                                          ? (source) => command(
                                              source,
                                              () => owner.preview(cue),
                                            )
                                          : null,
                                      child: Text(label(name)),
                                    ),
                                  StarBridgeActionButton(
                                    controlKey: const Key('audio-stop'),
                                    onActivate: owner.status == 'played'
                                        ? (source) =>
                                              command(source, owner.stop)
                                        : null,
                                    child: Text(t('stop')),
                                  ),
                                ],
                              );
                              return box.maxWidth < 570 ||
                                      MediaQuery.textScalerOf(context)
                                              .scale(14) >
                                          17
                                  ? SettingsRow(
                                      title: label('listen'),
                                      hint: assetsHint,
                                      hintKey: assetsKey,
                                      hintColor: warning,
                                      below: previews,
                                    )
                                  : SettingsRow(
                                      title: label('listen'),
                                      hint: assetsHint,
                                      hintKey: assetsKey,
                                      hintColor: warning,
                                      trailing: previews,
                                    );
                            },
                          ),
                        ],

                        // Status lines: one in-card block on the row inset.
                        if (owner.busy ||
                            pending != null ||
                            audio.error != null ||
                            audio.status != null)
                          SettingsGroupNote(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (owner.busy || pending != null)
                                  InteractionScope(
                                    data: effective,
                                    child: Semantics(
                                      liveRegion: true,
                                      child: SuiteBusyLabel(t('pending')),
                                    ),
                                  ),
                                if (audio.error != null) ...[
                                  Text(
                                    t(audio.error!),
                                    key: const Key('audio-error'),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(color: warning),
                                  ),
                                  const SizedBox(height: 8),
                                  StarBridgeActionButton(
                                    controlKey: const Key('audio-retry'),
                                    onActivate: owner.busy
                                        ? null
                                        : (source) =>
                                              command(source, owner.refresh),
                                    child: Text(t('retry')),
                                  ),
                                ] else if (audio.status != null)
                                  Text(
                                    t(audio.status!),
                                    key: const Key('audio-status'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ExcludeSemantics(
                          child: InteractionScope(
                            data: effective,
                            child: SuiteBusyFrame(
                              key: ValueKey((binding, _phase)),
                              busy: owner.busy,
                              doneToken: _completed,
                              doneOutcome: owner.error == null
                                  ? TaskOutcome.success
                                  : TaskOutcome.failure,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
