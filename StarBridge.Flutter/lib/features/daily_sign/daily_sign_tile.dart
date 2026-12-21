import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

import '../../platform/bridge/daily_sign_bridge_models.dart';
import '../home/home_shelf_data.dart';

import 'daily_sign_controller.dart';
import 'daily_sign_dialogs.dart';
import 'daily_sign_motion.dart';
import 'daily_sign_points_copy.dart';
import '../../design_system/styles/daily_sign_palette.dart';
import 'daily_sign_slip.dart';
import 'daily_sign_stage.dart';
import 'daily_sign_wordbook.dart';

final class DailySignTile extends StatefulWidget {
  const DailySignTile(this.controller, {required this.still, super.key});

  final DailySignController controller;
  final bool still;

  @override
  State<DailySignTile> createState() => _DailySignTileState();
}

// Vertical rhythm of the drawn card's text column (D515: it now also holds
// today's ride and the lucky line, and must fit beside the slip at full size).
const _gap = 3.0;
const _linkPad = 2.0;

final class _DailySignTileState extends State<DailySignTile> {
  // The card follows the app surface, so in a light app theme its text takes
  // the theme's dark ink; the strip and the slip keep their own dark rail.
  // Without the app's tokens (a bare host) it keeps the sign palette.
  ColorTokens? get _ink {
    final theme = Theme.of(context);
    return theme.brightness == Brightness.light
        ? theme.extension<StarBridgeTokens>()?.colors
        : null;
  }

  Color get _text => _ink?.textPrimary ?? DailySignPalette.text;
  Color get _muted => _ink?.textSecondary ?? DailySignPalette.muted;
  Color get _dim => _ink?.textSecondary ?? DailySignPalette.dim;

  double _drag = 0;
  // The last draw the strip has finished showing. Input is accepted only when
  // it equals the controller's count: the count goes up synchronously on an
  // accepted tap, so a second tap before the next frame is refused.
  late final _settled = ValueNotifier(controller.drawCount);
  final _slow = ValueNotifier(false);

  DailySignController get controller => widget.controller;
  bool get _still => HomeShelfMotion.liveStillOf(context) ?? widget.still;
  int get language => dailySignLanguage(Localizations.localeOf(context));
  String copy(String cn, String tw, String en) =>
      dailySignText(language, cn, tw, en);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = language;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && language == next) controller.setLanguage(next);
    });
  }

  @override
  void dispose() {
    final owner = controller;
    if (owner.motion case final ticket?) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => owner.finishReveal(ticket),
      );
    }
    _settled.dispose();
    _slow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => LayoutBuilder(
      builder: (context, bounds) {
        final scale = (bounds.maxWidth / 420).clamp(.60, 1.0);
        final phase = controller.phase;
        final result = controller.presentation(language);
        final motion = controller.motion;
        final shown =
            phase == DailySignPhase.shown || widget.still && result != null;
        final ready = phase == DailySignPhase.ready;
        final headerStatus = shown
            ? copy(
                '你今天抽过了 · 北京时间 0 点换新签',
                '你今天抽過了 · 北京時間 0 點換新籤',
                'Drawn today · Resets at midnight Beijing time',
              )
            : ready
            ? copy(
                '你今天还没抽 · 北京时间 0 点换新签',
                '你今天還沒抽 · 北京時間 0 點換新籤',
                'Draw once a day · Resets at midnight Beijing time',
              )
            : '';
        if (widget.still && motion != null) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => controller.finishReveal(motion),
          );
        }
        return DefaultTextStyle(
          style: DefaultTextStyle.of(context).style.copyWith(
            color: _text,
            fontSize: 15.36 * scale,
            height: 1.25,
          ),
          child: Padding(
            padding: EdgeInsets.all(16 * scale),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: copy('今日签', '今日籤', 'Daily sign'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.6,
                        ),
                      ),
                      if (headerStatus.isNotEmpty)
                        TextSpan(
                          text: '  $headerStatus',
                          style: TextStyle(color: _muted),
                        ),
                      TextSpan(
                        text: copy('  仅供娱乐', '  僅供娛樂', '  For fun'),
                        style: TextStyle(color: _dim),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 10 * scale),
                if (phase == DailySignPhase.failed ||
                    phase == DailySignPhase.unavailable)
                  _status(phase == DailySignPhase.failed, scale)
                else if (shown && result != null)
                  Expanded(child: _summary(result, scale))
                else if (phase != DailySignPhase.hidden &&
                    phase != DailySignPhase.loading)
                  Expanded(child: _drawArea(ready, motion, result, scale)),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _status(bool failed, double scale) => Padding(
    padding: EdgeInsets.only(top: 20 * scale),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: EdgeInsets.only(top: 6 * scale, right: 10 * scale),
          width: 7 * scale,
          height: 7 * scale,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: failed ? DailySignPalette.failure : _dim,
          ),
        ),
        Expanded(
          child: Text(
            failed
                ? copy('今日签读取失败', '今日籤讀取失敗', 'Could not read today’s sign')
                : copy(
                    '今日签暂时用不了，过一会儿自动再试',
                    '今日籤暫時用不了，過一會兒自動再試',
                    'Daily sign is temporarily unavailable. Retrying soon.',
                  ),
          ),
        ),
        if (failed)
          _link(
            copy('重试', '重試', 'Retry'),
            () => unawaited(controller.refresh()),
            scale,
          ),
      ],
    ),
  );

  Widget _drawArea(
    bool ready,
    DailySignMotion? motion,
    DailySignPresentation? result,
    double scale,
  ) => ValueListenableBuilder<int>(
    valueListenable: _settled,
    builder: (context, settled, _) {
      // One draw at a time: the strip must have stopped before the next tap.
      final idle = ready && controller.drawCount == settled;
      final canDraw = idle && controller.canDraw;
      void draw(double force) {
        // Checked live: callbacks built before a fast failure must not fire.
        if (controller.phase != DailySignPhase.ready ||
            controller.drawCount != _settled.value) {
          return;
        }
        unawaited(
          controller.draw(
            force,
            still: _still,
            canAnimate: () => mounted && !_still,
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: 161.28 * scale),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: canDraw ? (_) => _drag = 0 : null,
                  onHorizontalDragUpdate: canDraw
                      ? (event) => _drag += event.primaryDelta ?? 0
                      : null,
                  onHorizontalDragEnd: canDraw
                      ? (event) {
                          final velocity = event.primaryVelocity ?? 0;
                          if (_drag > -24 * scale && velocity > -300) return;
                          draw(
                            ((-_drag + (-velocity).clamp(0.0, 2800.0) / 12) /
                                    240)
                                .clamp(0.0, 1.0),
                          );
                        }
                      : null,
                  child: SizedBox.expand(
                    child: DailySignStage(
                      controller: controller,
                      language: language,
                      scale: scale,
                      still: widget.still,
                      settled: _settled,
                      slow: _slow,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (motion == null) ...[
            SizedBox(height: 7 * scale),
            Wrap(
              spacing: 9 * scale,
              runSpacing: 1,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    enableFeedback: false,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: Size(0, 33 * scale),
                    padding: EdgeInsets.symmetric(horizontal: 12 * scale),
                    backgroundColor: DailySignPalette.blue,
                    foregroundColor: DailySignPalette.blueInk,
                    shape: BeveledRectangleBorder(
                      borderRadius: BorderRadius.only(
                        bottomRight: Radius.circular(7 * scale),
                      ),
                    ),
                    // Keep the theme's family and CJK fallbacks; only size and weight change.
                    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontSize: 14 * scale,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: canDraw ? () => draw(.5) : null,
                  child: Text(
                    idle && controller.drawError != null
                        ? copy('再抽一次', '再抽一次', 'Try again')
                        : copy('抽一支', '抽一支', 'Draw a sign'),
                  ),
                ),
                _caption(idle, scale),
                _odds(scale),
              ],
            ),
          ],
          SizedBox(height: 12 * scale),
        ],
      );
    },
  );

  Widget _caption(bool ready, double scale) {
    if (!ready) {
      return ValueListenableBuilder<bool>(
        valueListenable: _slow,
        builder: (context, slow, _) => Text(
          slow
              ? copy(
                  '网络有点慢，还在等…',
                  '網路有點慢，還在等…',
                  'The network is slow. Still waiting…',
                )
              : copy('正在抽签…', '正在抽籤…', 'Drawing…'),
          style: TextStyle(color: _muted),
        ),
      );
    }
    return switch (controller.drawError) {
      DailySignDrawError.network => Text(
        copy(
          '这次没抽成：网络没连上。不算次数，可以再抽一次',
          '這次沒抽成：網路沒連上。不算次數，可以再抽一次',
          'That draw didn’t go through: no connection. It doesn’t count, so try again.',
        ),
        style: TextStyle(
          fontSize: 13.5 * scale,
          color: DailySignPalette.warning,
        ),
      ),
      DailySignDrawError.failed => Text(
        copy(
          '这次没抽成，不算次数，可以再抽一次',
          '這次沒抽成，不算次數，可以再抽一次',
          'That draw didn’t go through. It doesn’t count, so try again.',
        ),
        style: TextStyle(
          fontSize: 13.5 * scale,
          color: DailySignPalette.warning,
        ),
      ),
      null => Text(
        copy(
          '或者按住卡带，往左拨出一支',
          '或者按住卡帶，往左撥出一支',
          'Or hold the strip and flick left',
        ),
        style: TextStyle(fontSize: 13.5 * scale),
      ),
    };
  }

  Widget _summary(DailySignPresentation result, double scale) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 110 * scale,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 220 * scale),
          child: DailySignSlip(
            rarityKey: result.sign.rarity,
            rarity: result.rarity,
            language: language,
            fortune: result.sign.blank ? null : result.fortune,
            engraved: true,
            edge: 1,
            engraving: 1,
          ),
        ),
      ),
      SizedBox(width: 18 * scale),
      Expanded(
        // The text column spans the slip's height: the sign at the top, the
        // links on the slip's bottom edge, so short and long signs fill the
        // card the same way. Only a column taller than the slip scales down.
        child: LayoutBuilder(
          builder: (context, box) => FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: box.maxWidth,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: box.maxHeight.clamp(0.0, 220 * scale),
                ),
                child: IntrinsicHeight(
                  // A slightly tighter rhythm than the draw area, so the sign,
                  // today's ride and the lucky line fit at full size (D515).
                  child: DefaultTextStyle.merge(
                    style: const TextStyle(height: 1.15),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: result.rarity,
                                style: TextStyle(
                                  color: DailySignPalette.rarity(
                                    result.sign.rarity,
                                  ),
                                ),
                              ),
                              TextSpan(
                                text: ' · ${result.fortune}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (result.sign.points case final points?)
                                TextSpan(
                                  text:
                                      '   ${dailySignPointsBadge(points, copy)}',
                                  style: TextStyle(
                                    fontSize: 13 * scale,
                                    color: points.pending
                                        ? _muted
                                        : _pointsColor(points),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        SizedBox(height: _gap * 1.5 * scale),
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: copy('今日外号  ', '今日外號  ', 'Nickname  '),
                                style: TextStyle(
                                  color: _muted,
                                ),
                              ),
                              TextSpan(
                                text: result.nickname ?? result.neutral,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: _gap * scale),
                        if (result.sign.blank)
                          Text(
                            copy(
                              '签上什么也没写，今天没有宜忌',
                              '籤上什麼也沒寫，今天沒有宜忌',
                              'The slip is blank. No dos or don’ts today.',
                            ),
                            style: TextStyle(
                              color: _muted,
                            ),
                          ),
                        if (!result.sign.blank)
                          for (final (label, color, actions) in [
                            (
                              copy('宜', '宜', 'Do'),
                              DailySignPalette.good,
                              result.sign.good,
                            ),
                            (
                              copy('忌', '忌', 'Avoid'),
                              DailySignPalette.warning,
                              result.sign.bad,
                            ),
                          ])
                            if (actions.isNotEmpty)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '$label  ',
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    TextSpan(
                                      text: actions
                                          .map(result.action)
                                          .join(' · '),
                                    ),
                                  ],
                                ),
                              ),
                        if (result.items.isNotEmpty) ...[
                          SizedBox(height: _gap * scale),
                          _labelled(
                            copy('幸运物品', '幸運物品', 'Lucky items'),
                            dailySignItemLine(result.items),
                          ),
                        ],
                        // D515: today's ride, lucky hour and number, so the card
                        // answers "what do I fly, and when" without opening it.
                        if (result.vehicleName case final ride?) ...[
                          SizedBox(height: _gap * scale),
                          _labelled(copy('今日座驾', '今日座駕', 'Today’s ride'), ride),
                        ],
                        if ([
                              if (result.hour case final hour?)
                                (copy('吉时', '吉時', 'Lucky hour'), hour),
                              if (result.sign.number case final number?)
                                (copy('幸运数字', '幸運數字', 'Lucky number'), number),
                            ]
                            case final luck when luck.isNotEmpty) ...[
                          SizedBox(height: _gap * scale),
                          // Each item is one unbreakable piece: side by side when
                          // both fit, otherwise the whole second item moves down.
                          Wrap(
                            spacing: 12 * scale,
                            children: [
                              for (final (label, value) in luck)
                                _labelled(label, value, softWrap: false),
                            ],
                          ),
                        ],
                        const Spacer(),
                        // Both links use the link text style and padding, so they
                        // share one baseline whether they sit side by side or wrap.
                        Wrap(
                          spacing: 12 * scale,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [
                            Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: _linkPad * scale,
                              ),
                              child: Text(
                                copy('看整支签 ›', '看整支籤 ›', 'View full sign ›'),
                                style: _linkStyle(scale)?.copyWith(
                                  color: _text,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            _odds(scale, pad: _linkPad),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Color _pointsColor(DailySignPoints points) => points.highlight
      ? DailySignPalette.rarity('gold')
      : _text;

  Widget _odds(double scale, {double pad = 5}) => _link(
    copy('稀有度概率公开 ›', '稀有度機率公開 ›', 'Rarity odds ›'),
    controller.canReadOdds
        ? () => unawaited(showDailySignOdds(context, controller, language))
        : null,
    scale,
    pad: pad,
  );

  // 12-03: the label takes the nickname label's muted colour and the value keeps
  // the body colour, so label and value read apart at a glance.
  Widget _labelled(String label, String value, {bool softWrap = true}) =>
      Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label  ',
              style: TextStyle(color: _muted),
            ),
            TextSpan(text: value),
          ],
        ),
        softWrap: softWrap,
      );

  TextStyle? _linkStyle(double scale) =>
      Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 14 * scale);

  Widget _link(
    String title,
    VoidCallback? action,
    double scale, {
    double pad = 5,
  }) => TextButton(
    style: TextButton.styleFrom(
      enableFeedback: false,
      foregroundColor: _muted,
      textStyle: _linkStyle(scale),
      padding: EdgeInsets.symmetric(vertical: pad * scale),
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: action,
    child: Text(title),
  );
}
