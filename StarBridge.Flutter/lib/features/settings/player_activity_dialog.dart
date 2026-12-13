import 'dart:async';

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/dialog_fixed_feedback.dart';
import 'notification_settings_activity.dart';
import 'notification_settings_models.dart';
import 'player_activity_controller.dart';
import 'notification_editor_frame.dart';
import 'notification_settings_comparison.dart';
import 'privacy_page_drafts.dart';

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

    final desired = current == null
        ? null
        : drafts?.value('notification-activity', (
                current.settings,
                current.position,
              )) ??
              (current.settings, current.position);
    final editable = c.canEdit && !(drafts?.saving ?? false);
    Future<bool> stage(
      PlayerActivityNotificationSettings settings,
      int position,
    ) async {
      if (!active() || !c.canEdit || (drafts?.saving ?? false)) return false;
      setState(() => _source = currentStarBridgeActivationSource);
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
            kind: StarBridgeActionKind.quiet,
            onActivate: c.busy ? null : (source) => command(source, c.refresh),
            child: Text(copy('重新读取', '重新讀取', 'Reload settings')),
          )
        : null;
    final test = current != null
        ? StarBridgeActionButton(
            controlKey: const Key('player-activity-test'),
            onActivate: editable ? (source) => command(source, c.test) : null,
            child: Text(copy('测试玩家提醒', '測試玩家提醒', 'Test player notification')),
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
    final padding = EdgeInsets.all(tokens.space.md);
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
                ),
                Text(
                  copy(
                    '目前随好友、房间及组织列表刷新。',
                    '目前隨好友、房間及組織列表更新。',
                    'Activity updates when friends, room or community lists refresh.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                SizedBox(height: tokens.space.md),
                StarBridgeSelectFormField<int>(
                  identity: ('activity-position', form, drafts?.epoch),
                  controlKey: const Key('activity-position-control'),
                  key: ValueKey(('activity-position', form, drafts?.epoch)),
                  initialValue: desired.$2,
                  decoration: InputDecoration(
                    labelText: copy(
                      '玩家动态提醒位置',
                      '玩家動態提醒位置',
                      'Player activity position',
                    ),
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
                ),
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
          );
          final content = widget.showClose
              ? _PlayerActivityDialogBody(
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
                            kind: StarBridgeActionKind.quiet,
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

class _PlayerActivityDialogBody extends StatefulWidget {
  const _PlayerActivityDialogBody({
    required this.form,
    required this.feedback,
    required this.feedbackCompletion,
    required this.feedbackScrollDuration,
    required this.footer,
  });

  final Widget form;
  final Widget? feedback;
  final int feedbackCompletion;
  final Duration feedbackScrollDuration;
  final Widget footer;

  @override
  State<_PlayerActivityDialogBody> createState() =>
      _PlayerActivityDialogBodyState();
}

class _PlayerActivityDialogBodyState extends State<_PlayerActivityDialogBody> {
  final _feedbackKey = GlobalKey();
  late final _outerScroll = ScrollController(
    onAttach: (position) =>
        position.isScrollingNotifier.addListener(_onOuterScrollActivityChanged),
    onDetach: (position) => position.isScrollingNotifier.removeListener(
      _onOuterScrollActivityChanged,
    ),
  );
  final _pressedPointers = <int>{};
  int _previousFeedbackCompletion = 0;
  bool _wasWholeDialogScrollable = false;
  bool _feedbackRevealPending = false;

  @override
  void dispose() {
    _feedbackRevealPending = false;
    _pressedPointers.clear();
    for (final position in _outerScroll.positions) {
      position.isScrollingNotifier.removeListener(
        _onOuterScrollActivityChanged,
      );
    }
    _outerScroll.dispose();
    super.dispose();
  }

  void _onOuterScrollActivityChanged() {
    if (!mounted ||
        !_feedbackRevealPending ||
        _pressedPointers.isNotEmpty ||
        !_outerScroll.hasClients ||
        _outerScroll.position.isScrollingNotifier.value) {
      return;
    }
    final binding = WidgetsBinding.instance;
    // Feedback and scroll metrics may both change before the next layout.
    binding.addPostFrameCallback(_revealFeedbackAfterLayout);
    binding.ensureVisualUpdate();
  }

  void _onPointerReleased(PointerEvent event) {
    _pressedPointers.remove(event.pointer);
    _onOuterScrollActivityChanged();
  }

  void _revealFeedbackAfterLayout(Duration _) {
    if (!mounted || !_outerScroll.hasClients) return;
    final position = _outerScroll.position;
    final wholeDialogScrollable =
        position.maxScrollExtent - position.minScrollExtent >
        precisionErrorTolerance;
    final enteredWholeDialogScroll =
        wholeDialogScrollable && !_wasWholeDialogScrollable;
    final feedbackCompleted =
        widget.feedbackCompletion != _previousFeedbackCompletion;
    _wasWholeDialogScrollable = wholeDialogScrollable;
    _previousFeedbackCompletion = widget.feedbackCompletion;
    if (!wholeDialogScrollable || widget.feedback == null) {
      _feedbackRevealPending = false;
      return;
    }
    if (enteredWholeDialogScroll || feedbackCompleted) {
      _feedbackRevealPending = true;
    }
    if (!_feedbackRevealPending ||
        _pressedPointers.isNotEmpty ||
        position.isScrollingNotifier.value) {
      return;
    }
    _feedbackRevealPending = false;

    final feedback = _feedbackKey.currentContext?.findRenderObject();
    if (feedback == null) return;
    final viewport = RenderAbstractViewport.of(feedback);
    final leading = viewport.getOffsetToReveal(feedback, 0).offset;
    final trailing = viewport.getOffsetToReveal(feedback, 1).offset;
    if (leading >= position.pixels - precisionErrorTolerance &&
        trailing <= position.pixels + precisionErrorTolerance) {
      return;
    }
    unawaited(
      position.ensureVisible(
        feedback,
        alignment: trailing > position.pixels ? 1 : 0,
        duration: widget.feedbackScrollDuration,
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      WidgetsBinding.instance.addPostFrameCallback(_revealFeedbackAfterLayout);
      return Listener(
        onPointerDown: (event) => _pressedPointers.add(event.pointer),
        onPointerUp: _onPointerReleased,
        onPointerCancel: _onPointerReleased,
        child: ListView(
          controller: _outerScroll,
          primary: false,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            _PlayerActivityDialogSlots(
              viewportHeight: constraints.maxHeight,
              form: SingleChildScrollView(primary: false, child: widget.form),
              bottom: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.feedback case final feedback?)
                    DialogFixedFeedback(
                      key: _feedbackKey,
                      availableHeight: constraints.maxHeight,
                      child: feedback,
                    ),
                  widget.footer,
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _PlayerActivityDialogSlots extends MultiChildRenderObjectWidget {
  _PlayerActivityDialogSlots({
    required this.viewportHeight,
    required Widget form,
    required Widget bottom,
  }) : super(children: [form, bottom]);

  final double viewportHeight;

  @override
  _RenderPlayerActivityDialogSlots createRenderObject(BuildContext context) =>
      _RenderPlayerActivityDialogSlots(viewportHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPlayerActivityDialogSlots renderObject,
  ) => renderObject.viewportHeight = viewportHeight;
}

class _PlayerActivitySlotData extends ContainerBoxParentData<RenderBox> {}

class _RenderPlayerActivityDialogSlots extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PlayerActivitySlotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PlayerActivitySlotData> {
  _RenderPlayerActivityDialogSlots(this._viewportHeight);

  double _viewportHeight;

  set viewportHeight(double value) {
    if (_viewportHeight == value) return;
    _viewportHeight = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PlayerActivitySlotData) {
      child.parentData = _PlayerActivitySlotData();
    }
  }

  @override
  void performLayout() {
    const minimumFormHeight = 120.0;
    final form = firstChild!;
    final bottom = lastChild!;
    final width = BoxConstraints.tightFor(width: constraints.maxWidth);
    bottom.layout(width, parentUsesSize: true);
    final formHeight = _viewportHeight - bottom.size.height;
    // If fixed feedback and actions leave too little room for a field,
    // let the outer viewport scroll the form, feedback and actions together.
    form.layout(
      formHeight < minimumFormHeight
          ? width
          : width.copyWith(maxHeight: formHeight),
      parentUsesSize: true,
    );
    (bottom.parentData! as _PlayerActivitySlotData).offset = Offset(
      0,
      form.size.height,
    );
    size = constraints.constrain(
      Size(constraints.maxWidth, form.size.height + bottom.size.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
