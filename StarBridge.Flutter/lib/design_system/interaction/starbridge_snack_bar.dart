import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../controls/semantic_action_style.dart';
import '../tokens/starbridge_tokens.dart';
import 'starbridge_activation_origin.dart';
import 'starbridge_dialog_surface.dart';
import 'starbridge_interaction_theme.dart';
import 'starbridge_snack_bar_content_region.dart';
import 'starbridge_snack_bar_readout.dart';

/// Timed bars also support callers that already hold a ScaffoldMessenger.
SnackBar presentStarBridgeTimedSnackBar(SnackBar original) => _SuiteSnackBar(
  original: original,
  key: original.key,
  source: currentStarBridgeActivationSource,
);

/// The real ScaffoldMessenger retains its queue, timer, actions, swipe and
/// closed reason. Only the surface presentation changes; there is no new timer.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
showStarBridgeSnackBar(
  BuildContext context,
  SnackBar snackBar, {
  InteractionSource? source,
  ActionTone? tone,
}) => ScaffoldMessenger.of(context).showSnackBar(
  starBridgeSnackBarFromContext(context, snackBar, source: source, tone: tone),
);

/// Capture presentation before an awaited native resize can unmount the opener.
/// The caller still owns its original mounted ScaffoldMessenger and queue.
SnackBar starBridgeSnackBarFromContext(
  BuildContext context,
  SnackBar snackBar, {
  InteractionSource? source,
  ActionTone? tone,
}) => _SuiteSnackBar(
  original: snackBar is _SuiteSnackBar ? snackBar.original : snackBar,
  source: source ?? StarBridgeActivationOrigin.sourceOf(context),
  data:
      InteractionScope.maybeOf(context) ??
      resolveStarBridgeInteraction(context),
  link: InteractionScope.linkOf(context),
  tone: tone,
  key: snackBar is _SuiteSnackBar ? snackBar.key : null,
);

class _SuiteSnackBar extends SnackBar {
  _SuiteSnackBar({
    required this.original,
    this.source,
    this.data,
    this.link,
    this.tone,
    super.animation,
    super.key,
  }) : super(
         content: original.content,
         backgroundColor: original.backgroundColor,
         elevation: original.elevation,
         padding: original.padding,
         // Scaffold derives its horizontal offset from the declared width.
         // A readout needs the full slot to center its surface in the current
         // content region, including when the surface has an explicit width.
         width: original.content is StarBridgeTimedSnackBarContent
             ? double.infinity
             : original.width ??
                   (original.margin != null ||
                           original.behavior == SnackBarBehavior.fixed
                       ? double.infinity
                       : null),
         shape: original.shape,
         hitTestBehavior: original.hitTestBehavior,
         behavior: original.content is StarBridgeTimedSnackBarContent
             ? SnackBarBehavior.floating
             : original.behavior,
         action: original.action,
         actionOverflowThreshold: original.actionOverflowThreshold,
         showCloseIcon: original.showCloseIcon,
         closeIconColor: original.closeIconColor,
         duration: original.duration,
         persist: original.persist,
         onVisible: original.onVisible,
         dismissDirection: original.dismissDirection,
         clipBehavior: original.clipBehavior,
       );

  final SnackBar original;
  final InteractionSource? source;
  final InteractionData? data;
  final ValueListenable<InteractionData>? link;
  final ActionTone? tone;

  @override
  SnackBar withAnimation(Animation<double> newAnimation, {Key? fallbackKey}) =>
      _SuiteSnackBar(
        original: original,
        source: source,
        data: data,
        link: link,
        animation: newAnimation,
        tone: tone,
        key: key ?? fallbackKey,
      );

  @override
  State<SnackBar> createState() => _SuiteSnackBarState();
}

class _SuiteSnackBarState extends State<SnackBar> {
  @override
  Widget build(BuildContext context) {
    final config = widget as _SuiteSnackBar;
    final original = config.original;
    final timed = original.content;
    final body = _SnackBarBody(
      original: original,
      animation: config.animation! as AnimationController,
      source: config.source ?? InteractionSource.pointer,
      tone:
          config.tone ??
          (timed is StarBridgeTimedSnackBarContent ? timed.tone : null) ??
          ActionTone.info,
    );
    final link = config.data == null
        ? InteractionScope.linkOf(context)
        : config.link;
    return link == null
        ? InteractionScope(
            data:
                config.data ??
                InteractionScope.maybeOf(context) ??
                resolveStarBridgeInteraction(context),
            child: body,
          )
        : InteractionScope.follow(link, child: body);
  }
}

class _SnackBarBody extends StatefulWidget {
  const _SnackBarBody({
    required this.original,
    required this.animation,
    required this.source,
    required this.tone,
  });
  final SnackBar original;
  final AnimationController animation;
  final InteractionSource source;
  final ActionTone tone;
  @override
  State<_SnackBarBody> createState() => _SnackBarBodyState();
}

class _SnackBarBodyState extends State<_SnackBarBody> {
  late final _steady = _SteadyAnimation(widget.animation);
  final _hovered = ValueNotifier(false);
  late final Duration? _originalDuration;
  late final Duration? _originalReverseDuration;
  InteractionData? _data;
  bool _queued = false;
  bool _retired = false;
  bool _started = false;
  bool _keyboardEvent = false;
  bool _pointerEvent = false;
  bool _instantExit = false;

  bool get _static =>
      _data!.reduceMotion ||
      widget.source == InteractionSource.keyboard ||
      _instantExit;

  @override
  void initState() {
    super.initState();
    // Capture before this entry changes the messenger's shared timing.
    _originalDuration = widget.animation.duration;
    _originalReverseDuration = widget.animation.reverseDuration;
    widget.animation.addListener(_restoreAtDismissal);
    widget.animation.addStatusListener(_status);
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  void _restoreAtDismissal() {
    final controller = widget.animation;
    if (controller.status == AnimationStatus.dismissed &&
        controller.value == 0) {
      // Value listeners run before status listeners. Restore before the
      // messenger's dismissed handler advances the next queued native entry.
      controller.duration = _originalDuration;
      controller.reverseDuration = _originalReverseDuration;
    }
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is KeyDownEvent &&
        [
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.space,
          LogicalKeyboardKey.escape,
        ].contains(event.logicalKey)) {
      _keyboardEvent = true;
      scheduleMicrotask(() => _keyboardEvent = false);
    }
    return KeyEventResult.ignored;
  }

  void _status(AnimationStatus status) {
    if (_retired) return;
    if (status == AnimationStatus.dismissed) {
      _retired = true;
    } else if (status == AnimationStatus.reverse) {
      _instantExit =
          _static ||
          _keyboardEvent ||
          currentStarBridgeActivationSource == InteractionSource.keyboard;
      if (_instantExit) _schedule();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final data = InteractionScope.of(context);
    final previous = _data;
    _data = data;
    // Never use showSnackBar(animationStyle:) per entry: Flutter replaces the
    // shared controller there, invalidating entries already queued on it.
    // Non-zero timings also allow the next, non-reduced entry to animate.
    final durations = surfaceDurations(
      data.copyWith(reduceMotion: false),
      SurfaceKind.toast,
    );
    widget.animation.duration = durations.enter;
    widget.animation.reverseDuration = durations.exit;
    if (!_started || _static || previous?.suite != data.suite) _schedule();
  }

  void _schedule() {
    if (_queued || _retired) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted || _retired) return;
      final controller = widget.animation;
      final first = !_started;
      _started = true;
      if (_static &&
          (controller.status == AnimationStatus.forward ||
              controller.status == AnimationStatus.reverse)) {
        final closing = controller.status == AnimationStatus.reverse;
        if (closing) _retired = true;
        // Complete, rather than cancel, ScaffoldMessenger's reverse future.
        // Its .then completes the original closed reason (including timeout).
        controller.stop(canceled: false);
        controller.value = closing ? 0 : 1;
      } else if (controller.status == AnimationStatus.forward) {
        // Restart only the unawaited entrance, never a pending exit future.
        controller.forward();
      }
      if (mounted && (!first || _instantExit)) setState(() {});
    });
  }

  @override
  void dispose() {
    _hovered.dispose();
    widget.animation.removeListener(_restoreAtDismissal);
    widget.animation.removeStatusListener(_status);
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    // The messenger owns this controller; never dispose it here.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data!.copyWith(reduceMotion: _static);
    final o = widget.original;
    final action = o.action;
    final content = o.content;
    final timed = content is StarBridgeTimedSnackBarContent ? content : null;
    final theme = Theme.of(context);
    final tokens = theme.extension<StarBridgeTokens>();
    final accent = timed != null
        ? starBridgeSnackBarColor(theme, widget.tone)
        : switch (widget.tone) {
            ActionTone.info => starBridgeSnackBarColor(theme, ActionTone.info),
            ActionTone.warning => data.palette.warning,
            ActionTone.success => data.palette.success,
            ActionTone.danger => data.palette.danger,
          };
    final native = action == null && timed == null
        ? o.withAnimation(_steady)
        : SnackBar(
            key: timed == null ? o.key : null,
            content: timed == null
                ? content
                : StarBridgeTimedSnackBarContent(
                    duration: timed.duration,
                    tone: widget.tone,
                    startOnVisible: timed.startOnVisible,
                    hovered: _hovered,
                    animation: widget.animation,
                    child: timed.child,
                  ),
            backgroundColor:
                o.backgroundColor ??
                (timed == null
                    ? null
                    : (tokens?.surfaces.ground.fill ??
                              theme.colorScheme.surface)
                          .withValues(alpha: 0.9)),
            elevation: o.elevation,
            margin: timed == null ? o.margin : EdgeInsets.zero,
            padding:
                o.padding ??
                (timed == null
                    ? null
                    : EdgeInsetsDirectional.fromSTEB(
                        14,
                        10,
                        action == null && o.showCloseIcon != true ? 14 : 0,
                        10,
                      )),
            width: timed == null ? o.width : null,
            shape:
                o.shape ??
                (timed == null ? null : StarBridgeSnackBarBrackets(accent)),
            hitTestBehavior: o.hitTestBehavior,
            behavior: timed == null ? o.behavior : SnackBarBehavior.floating,
            action: action == null
                ? null
                : SnackBarAction(
                    key: action.key,
                    label: action.label,
                    textColor: timed == null ? action.textColor : accent,
                    disabledTextColor: action.disabledTextColor,
                    backgroundColor: action.backgroundColor,
                    disabledBackgroundColor: action.disabledBackgroundColor,
                    onPressed: () {
                      final source = _pointerEvent && !_keyboardEvent
                          ? InteractionSource.pointer
                          : InteractionSource.keyboard;
                      _instantExit = source == InteractionSource.keyboard;
                      runStarBridgeSynchronousActivation(
                        source,
                        action.onPressed,
                      );
                    },
                  ),
            actionOverflowThreshold: o.actionOverflowThreshold,
            showCloseIcon: o.showCloseIcon,
            closeIconColor: o.closeIconColor,
            duration: o.duration,
            persist: o.persist,
            animation: _steady,
            onVisible: o.onVisible,
            dismissDirection: o.dismissDirection,
            clipBehavior: timed == null ? o.clipBehavior : Clip.none,
          );
    final inheritedTheme = SnackBarTheme.of(context);
    final surface =
        timed == null &&
            o.behavior != SnackBarBehavior.fixed &&
            o.margin == null
        ? native
        : SnackBarTheme(
            // A scoped theme without width lets the render tree size the
            // timed bar, and lets raw callers keep explicit fixed/margin mode.
            data: SnackBarThemeData(
              backgroundColor: inheritedTheme.backgroundColor,
              shape: inheritedTheme.shape,
              elevation: timed == null ? inheritedTheme.elevation : 8,
              behavior: inheritedTheme.behavior,
              contentTextStyle: timed == null
                  ? inheritedTheme.contentTextStyle
                  : starBridgeSnackBarTextStyle(
                      theme.textTheme.bodyMedium,
                      tokens?.colors.textPrimary ?? theme.colorScheme.onSurface,
                    ),
              actionTextColor: inheritedTheme.actionTextColor,
              disabledActionTextColor: inheritedTheme.disabledActionTextColor,
              closeIconColor: timed == null
                  ? inheritedTheme.closeIconColor
                  : accent,
              insetPadding: inheritedTheme.insetPadding,
            ),
            child: native,
          );
    final styledSurface = timed == null
        ? surface
        : Theme(
            data: theme.copyWith(
              textTheme: theme.textTheme.copyWith(
                labelLarge: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            child: surface,
          );
    final presentation = Listener(
      onPointerUp: (_) {
        _pointerEvent = true;
        scheduleMicrotask(() => _pointerEvent = false);
      },
      // The native SnackBar retains its Hero, actions and semantics. Its
      // steady animation avoids a second fade or height animation.
      child: timed == null
          ? StarBridgeMeasuredSurface(
              animation: widget.animation,
              kind: SurfaceKind.toast,
              tone: accent,
              child: styledSurface,
            )
          : AnimatedBuilder(
              animation: widget.animation,
              child: styledSurface,
              builder: (_, child) => SuiteSurfaceTransition(
                animation: widget.animation,
                kind: SurfaceKind.toast,
                tone: accent,
                alignment: Alignment.bottomCenter,
                // The transition uses the whole readout while it moves. At
                // rest its own shape supplies the only surface marks.
                surfaceBounds: widget.animation.isCompleted || data.reduceMotion
                    ? Rect.zero
                    : null,
                child: child!,
              ),
            ),
    );
    return InteractionScope(
      data: data,
      child: timed == null ? presentation : _layoutReadout(o, presentation),
    );
  }

  Widget _layoutReadout(SnackBar original, Widget surface) {
    final width = original.width;
    final margin =
        original.margin?.resolve(Directionality.of(context)) ??
        const EdgeInsets.fromLTRB(12, 0, 12, starBridgeSnackBarBottomInset);
    final body = MouseRegion(
      onEnter: (_) => _hovered.value = true,
      onExit: (_) => _hovered.value = false,
      child: surface,
    );
    return Padding(
      padding: EdgeInsets.only(
        left: StarBridgeSnackBarContentRegion.leftInsetOf(context),
      ),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: width == null ? margin : margin.copyWith(left: 0, right: 0),
          child: width == null
              ? ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 240,
                    maxWidth: starBridgeSnackBarMaxWidth,
                  ),
                  child: IntrinsicWidth(child: body),
                )
              : SizedBox(width: width, child: body),
        ),
      ),
    );
  }
}

class _SteadyAnimation extends ProxyAnimation {
  _SteadyAnimation(super.animation);
  @override
  double get value => 1;
}
