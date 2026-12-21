import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'notification_editor_frame.dart';
import 'notification_save_queue.dart';
import 'notification_settings_activity.dart';
import 'notification_settings_comparison.dart';
import 'notification_settings_models.dart';
import 'player_activity_controller.dart';
import 'player_activity_dialog_body.dart';
import 'privacy_page_drafts.dart';
import 'v2/settings_layout.dart';

Future<void> showPlayerActivityDialog(
  BuildContext context,
  BridgeClientSession session,
) async {
  final controller = PlayerActivityController.bridge(session);
  try {
    await showStarBridgeDialog<void>(
      context,
      builder: (context) => Dialog(
        key: const Key('settings-entry-player-activity'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: StarBridgeSurface(
          role: SurfaceRole.floating,
          child: SizedBox(
            width: 760,
            child: PlayerActivityConnectedPanel(controller: controller),
          ),
        ),
      ),
    );
  } finally {
    controller.dispose();
  }
}

class PlayerActivityConnectedPanel extends StatefulWidget {
  const PlayerActivityConnectedPanel({
    required this.controller,
    this.showClose = true,
    super.key,
  });
  final PlayerActivityController controller;
  final bool showClose;
  @override
  State<PlayerActivityConnectedPanel> createState() =>
      _PlayerActivityConnectedPanelState();
}

class _PlayerActivityConnectedPanelState
    extends State<PlayerActivityConnectedPanel> {
  int form = 0;
  int _binding = 0, _completed = 0;
  int _feedbackCompletion = 0;
  bool _wasBusy = false;
  PrivacyPageDrafts? _drafts;
  int? _draftEpoch;
  InteractionSource _source = InteractionSource.programmatic;
  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _wasBusy = widget.controller.busy;
    widget.controller.addListener(_changed);
    unawaited(widget.controller.refresh());
  }

  @override
  void didUpdateWidget(PlayerActivityConnectedPanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_changed);
      _binding++;
      form++;
      _completed = 0;
      _source = InteractionSource.programmatic;
      _attach();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = NotificationDraftScope.of(context);
    if (!identical(next, _drafts) || next?.epoch != _draftEpoch) {
      _binding++;
      _drafts = next;
      _draftEpoch = next?.epoch;
    }
  }

  void _changed() {
    if (mounted) {
      setState(() {
        if (_wasBusy && !widget.controller.busy) {
          _feedbackCompletion++;
          if (widget.controller.testResult != 'suppressed') _completed++;
        }
        _wasBusy = widget.controller.busy;
        if (!widget.controller.busy) form++;
      });
    }
  }

  @override
  void dispose() {
    _binding++;
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, current = c.current;
    final binding = _binding, generation = c.generation();
    final drafts = NotificationDraftScope.of(context);
    final epoch = drafts?.epoch;
    bool active() =>
        mounted &&
        identical(c, widget.controller) &&
        binding == _binding &&
        c.generation() == generation &&
        identical(drafts, _drafts) &&
        epoch == drafts?.epoch;
    void command(InteractionSource source, Future<bool> Function() action) {
      if (!active() || c.busy) return;
      setState(() => _source = source);
      unawaited(runStarBridgeActivation<bool>(source, action));
    }

    final queue = NotificationSaveScope.of(context);
    final pending = queue?.intent<(PlayerActivityNotificationSettings, int)>(c);
    final desired = current == null
        ? null
        : pending ??
              drafts?.value('notification-activity', (
                current.settings,
                current.position,
              )) ??
              (current.settings, current.position);
    final editable = pending == null && c.canEdit && !(drafts?.saving ?? false);
    Future<bool> stage(
      PlayerActivityNotificationSettings settings,
      int position,
    ) async {
      if (!active() || !c.canEdit || (drafts?.saving ?? false)) return false;
      setState(() => _source = currentStarBridgeActivationSource);
      if (queue != null) {
        return queue.submit(c, (settings, position), () async {
          if (!active() || c.current?.revision != current?.revision) {
            return false;
          }
          return c.save(settings, position);
        });
      }
      if (drafts == null) return c.save(settings, position);
      if (current == null) return false;
      drafts.edit(
        'notification-activity',
        (current.settings, current.position),
        (
          playerActivityKey(settings) == playerActivityKey(current.settings)
              ? current.settings
              : settings,
          position,
        ),
        (next) async {
          if (!active() || c.current?.revision != current.revision) {
            return false;
          }
          final ok = await c.save(next.$1, next.$2);
          return active() && ok;
        },
      );
      return true;
    }

    final locale = Localizations.localeOf(context);
    String copy(String cn, String tw, String en) => locale.languageCode == 'en'
        ? en
        : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
        ? tw
        : cn;
    final tokens = context.tokens;
    final failureText = c.failed
        ? copy(
            '暂时无法完成操作，请重新读取设置。',
            '暫時無法完成操作，請重新讀取設定。',
            'Unable to complete the request. Reload settings.',
          )
        : null;
    final failure = failureText == null
        ? null
        : Semantics(
            liveRegion: true,
            child: Text(
              failureText,
              style: TextStyle(color: tokens.colors.warning),
            ),
          );
    final reload = c.failed
        ? StarBridgeActionButton(
            controlKey: const Key('player-activity-reload'),

            onActivate: c.busy ? null : (source) => command(source, c.refresh),
            child: Text(copy('重新读取', '重新讀取', 'Reload settings')),
          )
        : null;
    final test = current != null
        ? StarBridgeActionButton(
            controlKey: const Key('player-activity-test'),
            onActivate: editable ? (source) => command(source, c.test) : null,
            child: Text(copy('发一条测试提醒', '發一則測試提醒', 'Send a test notification')),
          )
        : null;
    final resultText = current == null
        ? null
        : switch (c.testResult) {
            null => null,
            'submitted' => copy(
              '测试提醒已发送。',
              '測試提醒已傳送。',
              'Test notification sent.',
            ),
            'unavailable' => copy(
              '测试提醒暂时未能发送，请稍后再试。设置仍可编辑。',
              '測試提醒暫時未能傳送，請稍後再試。設定仍可編輯。',
              'Test notification could not be sent. Try again shortly. Settings remain editable.',
            ),
            _ => copy(
              '当前提醒设置或系统状态阻止了显示。',
              '目前提醒設定或系統狀態阻止了顯示。',
              'Current notification settings or system state prevent display.',
            ),
          };
    final result = resultText == null
        ? null
        : Semantics(liveRegion: true, child: Text(resultText));
    final padding = widget.showClose
        ? EdgeInsets.all(tokens.space.md)
        : EdgeInsets.zero;
    return StarBridgeInteractionRegion(
      child: Builder(
        builder: (context) {
          final data = InteractionScope.of(context);
          final effective = data.copyWith(
            reduceMotion:
                data.reduceMotion ||
                resolveStarBridgeInitialReadSource(context, _source) ==
                    InteractionSource.keyboard,
          );

          final embedded = queue != null && !widget.showClose;
          final title = copy(
            '玩家动态提醒位置',
            '玩家動態提醒位置',
            'Player activity position',
          );
          final frequency = copy(
            '好友、房间和组织列表刷新时，动态才会更新。',
            '好友、房間和組織列表更新時，動態才會更新。',
            'Activity updates when friend, room or organization lists refresh.',
          );
          final position = desired == null
              ? null
              : StarBridgeSelectFormField<int>(
                  identity: ('activity-position', form, drafts?.epoch),
                  controlKey: const Key('activity-position-control'),
                  key: ValueKey((
                    'activity-position',
                    form,
                    drafts?.epoch,
                    queue?.reverts(c),
                  )),
                  initialValue: desired.$2,
                  semanticLabel: title,
                  isExpanded: embedded,
                  decoration: InputDecoration(
                    labelText: embedded ? null : title,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 0,
                      child: Text(copy('左上角', '左上角', 'Top left')),
                    ),
                    DropdownMenuItem(
                      value: 1,
                      child: Text(copy('左下角', '左下角', 'Bottom left')),
                    ),
                    DropdownMenuItem(
                      value: 2,
                      child: Text(copy('右上角', '右上角', 'Top right')),
                    ),
                    DropdownMenuItem(
                      value: 3,
                      child: Text(copy('右下角', '右下角', 'Bottom right')),
                    ),
                  ],
                  onChanged: editable
                      ? (v) {
                          if (v != null && v != desired.$2) {
                            stage(desired.$1, v);
                          }
                        }
                      : null,
                );
          final formBody = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (c.busy)
                InteractionScope(
                  data: effective,
                  child: SuiteBusyLabel(
                    copy(
                      '正在处理提醒请求…',
                      '正在處理提醒請求…',
                      'Processing notification request…',
                    ),
                  ),
                ),
              if (!widget.showClose && failure != null) failure,
              if (!widget.showClose && reload != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: reload,
                ),
              if (current != null) ...[
                PlayerActivityNotificationPanel(
                  key: ValueKey((c, generation)),
                  reloadDirectory: () =>
                      command(currentStarBridgeActivationSource, c.refresh),
                  // Only playerActivity is read by the reused panel; the rest is
                  // a presentation envelope, never submitted as notification settings.
                  settings: NotificationSettingsValue(
                    localInAppOnly: true,
                    channels: NotificationChannelSettings.newDevice(),
                    sourceRules: const [],
                    previewMode: NotificationPreviewMode.hiddenDetails,
                    playerActivity: desired!.$1,
                    continuousPlay:
                        ContinuousPlayReminderSettings.migratedDefault(),
                  ),
                  communityAudienceLabel: copy(
                    '社区组织成员',
                    '社區組織成員',
                    'Community members',
                  ),
                  enabled: editable,
                  onSave: (value) => stage(value.playerActivity, desired.$2),

                  connectedRows: [
                    if (embedded) ...[
                      SettingsRow(
                        title: title,
                        hint: frequency,
                        enabled: editable,
                        trailing: SizedBox(width: 165, child: position),
                      ),
                      SettingsRow(
                        title: copy('试一下', '試一下', 'Try it'),
                        trailing: test,
                        below: result,
                      ),
                    ],
                  ],
                ),
                if (!embedded) ...[
                  Text(frequency, style: Theme.of(context).textTheme.bodySmall),
                  SizedBox(height: tokens.space.md),
                  ?position,
                  if (!widget.showClose) ...[
                    SizedBox(height: tokens.space.sm),
                    if (test != null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: test,
                      ),
                    ?result,
                  ],
                ],
              ],
            ],
          );
          final content = widget.showClose
              ? PlayerActivityDialogBody(
                  form: formBody,
                  feedbackCompletion: _feedbackCompletion,
                  feedbackScrollDuration:
                      effective.reduceMotion ||
                          MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : tokens.motion.pointerMicro,
                  feedback: failure == null && result == null
                      ? null
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [?failure, ?result],
                        ),
                  footer: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: tokens.space.sm),
                      OverflowBar(
                        alignment: MainAxisAlignment.end,
                        spacing: tokens.space.sm,
                        children: [
                          ?reload,
                          ?test,
                          StarBridgeActionButton(
                            controlKey: const Key('player-activity-close'),
                            kind: StarBridgeActionKind.secondary,
                            onActivate: (source) {
                              if (!active() ||
                                  ModalRoute.of(context)?.isCurrent != true) {
                                return;
                              }
                              dismissStarBridgeDialog(context, source: source);
                            },
                            child: Text(copy('关闭', '關閉', 'Close')),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              : formBody;
          final framed = Padding(
            padding: padding,
            child: Stack(
              children: [
                content,
                Positioned.fill(
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: InteractionScope(
                        data: effective,
                        child: SuiteBusyFrame(
                          key: ValueKey(binding),
                          busy: c.busy,
                          doneToken: _completed,
                          doneOutcome: c.failed || c.testResult == 'unavailable'
                              ? TaskOutcome.failure
                              : TaskOutcome.success,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          return widget.showClose
              ? framed
              : SingleChildScrollView(child: framed);
        },
      ),
    );
  }
}
