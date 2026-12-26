import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../app/runtime/frame_governor.dart';
import '../icons/icon_semantic.dart';
import '../icons/starbridge_icon.dart';
import '../interaction/starbridge_action_button.dart';
import '../tokens/starbridge_tokens.dart';

/// Which of the four shared page states is shown.
enum StarBridgePageStateKind { empty, signedOut, loading, failed }

/// How much room the state has: a whole page/section, or one panel line.
enum StarBridgePageStateSize { page, inline }

/// The one presentation for "nothing here yet", "sign in to use this",
/// "reading" and "could not read" (12-03 feedback 5/9). Pages used to carry
/// about 80 hand-written versions with different icons, sizes and retry
/// controls. Page size is the frameless centred look the user chose (D1710
/// 乙): tinted icon disc, heading, reason, formal buttons, no decoration.
///
/// The page still owns the read, the reason and the commands; this widget
/// only presents them. The same reason should reach this widget with the
/// same [body] everywhere it appears (feedback 9: one place said "读取失败",
/// another "账号恢复后会自动同步" for the same outage).
///
/// Give it a bounded width: a [FittedBox], a [Row] or a sideways scroll view
/// needs a [SizedBox] with a width around it. The height may be unbounded; it
/// is then as tall as its content, with the actions right under the text.
class StarBridgePageState extends StatefulWidget {
  /// Nothing here yet: what appears here and, optionally, how to add it.
  const StarBridgePageState.empty({
    required String this.title,
    this.body,
    this.note,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.extra,
    this.actionDisabledReason,
    this.icon,
    this.size = StarBridgePageStateSize.page,
    super.key,
  }) : kind = StarBridgePageStateKind.empty,
       leadingAction = false,
       retryAfter = null,
       retryBlocked = false;

  /// Signed out: the feature works once signed in. [onAction] opens sign-in.
  /// Defaults to "登录后可用" and a "登录" button.
  const StarBridgePageState.signedOut({
    this.title,
    this.body,
    this.actionLabel,
    this.onAction,
    this.size = StarBridgePageStateSize.page,
    super.key,
  }) : kind = StarBridgePageStateKind.signedOut,
       leadingAction = false,
       retryAfter = null,
       retryBlocked = false,
       note = null,
       icon = null,
       secondaryLabel = null,
       onSecondary = null,
       extra = null,
       actionDisabledReason = null;

  /// Reading: a breathing placeholder, static under reduced motion.
  const StarBridgePageState.loading({
    this.title,
    this.size = StarBridgePageStateSize.page,
    super.key,
  }) : kind = StarBridgePageStateKind.loading,
       leadingAction = false,
       retryAfter = null,
       retryBlocked = false,
       body = null,
       note = null,
       actionLabel = null,
       onAction = null,
       secondaryLabel = null,
       onSecondary = null,
       icon = null,
       extra = null,
       actionDisabledReason = null;

  /// Could not read: [body] is the real reason; [onAction] retries.
  /// Defaults to "暂时无法读取" and a "重新读取" button.
  /// [leadingAction]: the action is the one way on (get the update), not a
  /// retry, so it is the filled button without the refresh icon.
  const StarBridgePageState.failed({
    required String this.body,
    this.retryAfter,
    this.retryBlocked = false,
    this.leadingAction = false,
    this.title,
    this.note,
    this.actionLabel,
    this.onAction,
    this.size = StarBridgePageStateSize.page,
    super.key,
  }) : kind = StarBridgePageStateKind.failed,
       icon = null,
       secondaryLabel = null,
       onSecondary = null,
       extra = null,
       actionDisabledReason = null;

  final StarBridgePageStateKind kind;
  final Duration? retryAfter;
  final bool retryBlocked;
  final bool leadingAction;
  final StarBridgePageStateSize size;
  final String? title;
  final String? body;

  /// Small muted line under the reason, e.g. "上次成功 08:00 · 正在自动重试".
  /// The page keeps showing what it last read; this only says how old it is.
  final String? note;
  final String? actionLabel;
  final ValueChanged<InteractionSource>? onAction;
  final String? secondaryLabel;
  final ValueChanged<InteractionSource>? onSecondary;

  /// One more control beside the actions, for a command the page draws itself.
  final Widget? extra;

  /// Greys the main action in place and says why, e.g. while it is being sent.
  final String? actionDisabledReason;
  final StarBridgeIconSemantic? icon;

  @override
  State<StarBridgePageState> createState() => _PageState();

  Widget _build(BuildContext context, int seconds) {
    final strings = AppStrings.of(context);
    final note = seconds <= 0
        ? this.note
        : seconds < 60
        ? strings
              .text('pageState.failed.retrySeconds')
              .replaceAll('{n}', '$seconds')
        : strings
              .text('pageState.failed.retryMinutes')
              .replaceAll('{n}', '${(seconds + 59) ~/ 60}');
    final tokens = context.tokens;
    if (kind == StarBridgePageStateKind.loading) {
      return _Breathing(
        key: const Key('page-state-loading'),
        label: title ?? strings.text('pageState.loading'),
        inline: size == StarBridgePageStateSize.inline,
      );
    }
    final (glyph, tone) = switch (kind) {
      StarBridgePageStateKind.signedOut => (
        StarBridgeIconSemantic.login,
        tokens.colors.info,
      ),
      StarBridgePageStateKind.failed => (
        StarBridgeIconSemantic.warning,
        tokens.colors.warning,
      ),
      _ => (
        icon ?? StarBridgeIconSemantic.category,
        tokens.colors.textSecondary,
      ),
    };
    final heading =
        title ??
        switch (kind) {
          StarBridgePageStateKind.signedOut => strings.text(
            'pageState.signedOut.title',
          ),
          StarBridgePageStateKind.failed => strings.text(
            'pageState.failed.title',
          ),
          _ => '',
        };
    final action =
        actionLabel ??
        switch (kind) {
          StarBridgePageStateKind.signedOut => strings.text(
            'pageState.signedOut.action',
          ),
          StarBridgePageStateKind.failed => strings.text(
            'pageState.failed.action',
          ),
          _ => null,
        };
    final key = Key('page-state-${kind.name}');
    final button = action == null || onAction == null
        ? null
        : StarBridgeActionButton(
            controlKey: Key('page-state-${kind.name}-action'),
            kind: size == StarBridgePageStateSize.page
                ? (kind == StarBridgePageStateKind.failed && !leadingAction
                      ? StarBridgeActionKind.secondary
                      : StarBridgeActionKind.primary)
                : StarBridgeActionKind.quiet,
            onActivate:
                retryBlocked || seconds > 0 || actionDisabledReason != null
                ? null
                : onAction,
            child: leadingAction
                // The page is empty but for this: 160 x 48 with the padding.
                ? ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 132,
                      minHeight: 48,
                    ),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(action, style: const TextStyle(fontSize: 16)),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (kind == StarBridgePageStateKind.failed) ...[
                        StarBridgeIcon(
                          StarBridgeIconSemantic.refresh,
                          size: tokens.icons.small,
                        ),
                        SizedBox(width: tokens.space.xs),
                      ],
                      // Wraps inside narrow windows instead of overflowing.
                      Flexible(child: Text(action)),
                    ],
                  ),
          );
    final primary = switch ((button, actionDisabledReason)) {
      (final Widget button, final String reason) => Tooltip(
        message: reason,
        child: button,
      ),
      _ => button,
    };
    final secondary = secondaryLabel == null || onSecondary == null
        ? null
        : StarBridgeActionButton(
            controlKey: Key('page-state-${kind.name}-secondary'),
            kind: size == StarBridgePageStateSize.page
                ? StarBridgeActionKind.secondary
                : StarBridgeActionKind.quiet,
            onActivate: onSecondary,
            child: Text(secondaryLabel!),
          );
    final text = Theme.of(context).textTheme;
    if (size == StarBridgePageStateSize.inline) {
      return Padding(
        key: key,
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space.md,
          vertical: tokens.space.sm,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final actions = [?primary, ?secondary, ?extra];
            final words = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [heading, ?body].where((x) => x.isNotEmpty).join(' · '),
                  style: text.bodyMedium?.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
                if (note case final note? when note.isNotEmpty)
                  Text(
                    note,
                    key: const Key('page-state-note'),
                    style: text.bodySmall?.copyWith(
                      color: tokens.colors.textSecondary,
                    ),
                  ),
              ],
            );
            // Narrow panels (or long translations) put the actions under the
            // text instead of squeezing them beside it (review P2).
            final stacked = actions.isNotEmpty && constraints.maxWidth < 480;
            return Row(
              crossAxisAlignment: stacked
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                StarBridgeIcon(glyph, size: tokens.icons.small, color: tone),
                SizedBox(width: tokens.space.sm),
                Expanded(
                  child: stacked
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            words,
                            SizedBox(height: tokens.space.xs),
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: tokens.space.xs,
                              runSpacing: tokens.space.xxs,
                              children: actions,
                            ),
                          ],
                        )
                      : words,
                ),
                if (!stacked && actions.isNotEmpty) ...[
                  SizedBox(width: tokens.space.sm),
                  // Bounded so long labels or large text wrap the actions
                  // instead of pushing the text out (review P2).
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.45,
                    ),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.end,
                      spacing: tokens.space.xs,
                      runSpacing: tokens.space.xxs,
                      children: actions,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      );
    }
    // Centred in whatever room the page gives it; scrolls instead of
    // overflowing in short windows, and sits at the top inside scroll views.
    Widget place(Widget child, Alignment alignment) => LayoutBuilder(
      key: key,
      builder: (context, constraints) {
        final padded = Padding(
          padding: EdgeInsets.all(tokens.space.lg),
          child: child,
        );
        if (!constraints.hasBoundedHeight) {
          return Align(alignment: Alignment.topCenter, child: padded);
        }
        return Align(
          alignment: alignment,
          child: SingleChildScrollView(child: padded),
        );
      },
    );
    final actions = [?primary, ?secondary, ?extra];
    final disc = tokens.icons.large * 2.5;
    return place(
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: disc,
              height: disc,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tone.withValues(alpha: 0.14),
              ),
              child: StarBridgeIcon(
                glyph,
                size: tokens.icons.large * 1.25,
                color: tone,
              ),
            ),
            SizedBox(height: tokens.space.lg),
            Text(
              heading,
              textAlign: TextAlign.center,
              style: text.headlineSmall,
            ),
            if (body case final body? when body.isNotEmpty) ...[
              SizedBox(height: tokens.space.sm),
              Text(
                body,
                textAlign: TextAlign.center,
                style: text.bodyLarge?.copyWith(
                  color: tokens.colors.textSecondary,
                ),
              ),
            ],
            if (note case final note? when note.isNotEmpty) ...[
              SizedBox(height: tokens.space.sm),
              Text(
                note,
                key: const Key('page-state-note'),
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(
                  color: tone == tokens.colors.textSecondary
                      ? tokens.colors.textSecondary
                      : tone,
                ),
              ),
            ],
            if (actions.isNotEmpty) ...[
              SizedBox(height: tokens.space.xl),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.center,
                spacing: tokens.space.sm,
                runSpacing: tokens.space.xs,
                children: actions,
              ),
            ],
          ],
        ),
      ),
      const Alignment(0, -0.15),
    );
  }
}

class _PageState extends State<StarBridgePageState> {
  Timer? _timer;
  late int _seconds = _initialSeconds;
  bool _visible = true;

  int get _initialSeconds =>
      ((widget.retryAfter?.inMicroseconds ?? 0) /
              Duration.microsecondsPerSecond)
          .ceil();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _syncTimer();
  }

  @override
  void didUpdateWidget(StarBridgePageState oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.retryAfter != oldWidget.retryAfter) {
      _timer?.cancel();
      _timer = null;
      _seconds = _initialSeconds;
      _syncTimer();
    }
  }

  void _syncTimer() {
    if (!_visible || _seconds <= 0) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _seconds--);
      if (_seconds == 0) _syncTimer();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget._build(context, _seconds);
}

/// Grey bars whose opacity breathes slowly; one bar for an inline line.
class _Breathing extends StatefulWidget {
  const _Breathing({required this.label, required this.inline, super.key});

  final String label;
  final bool inline;

  @override
  State<_Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<_Breathing>
    with SingleTickerProviderStateMixin {
  late final ValueListenable<bool> _motion = decorativeMotion();
  bool _animates = true, _visible = true;
  late final _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void initState() {
    super.initState();
    _motion.addListener(_updateMotion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion from the suite, or from the system when no suite scope
    // is present (Codex review P1-3).
    _animates =
        (InteractionScope.maybeOf(context)?.animates ?? true) &&
        !MediaQuery.disableAnimationsOf(context);
    _visible = TickerMode.valuesOf(context).enabled;
    _updateMotion();
  }

  void _updateMotion() {
    if (_animates && _motion.value && _visible && !_breath.isAnimating) {
      _breath.repeat(reverse: true);
    } else if (!_animates || !_motion.value || !_visible) {
      _breath.stop();
      if (!_animates) _breath.value = 0.5;
    }
  }

  @override
  void dispose() {
    _motion.removeListener(_updateMotion);
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fill = tokens.colors.textPrimary;
    Widget bar(double widthFactor, double height) => FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(tokens.shape.radiusSmall),
        ),
      ),
    );
    final bars = widget.inline
        ? [bar(0.6, 12)]
        : [
            bar(0.35, 20),
            SizedBox(height: tokens.space.md),
            bar(0.9, 12),
            SizedBox(height: tokens.space.sm),
            bar(0.75, 12),
            SizedBox(height: tokens.space.sm),
            bar(0.5, 12),
          ];
    return Semantics(
      label: widget.label,
      liveRegion: true,
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.all(
            widget.inline ? tokens.space.md : tokens.space.xl,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: AnimatedBuilder(
              animation: _breath,
              builder: (context, child) => Opacity(
                // 0.06 → 0.14 of the text colour: visible in both themes,
                // never louder than secondary text.
                opacity:
                    0.06 + 0.08 * Curves.easeInOut.transform(_breath.value),
                child: child,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: bars,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
