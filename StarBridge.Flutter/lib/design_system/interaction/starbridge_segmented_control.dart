import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'starbridge_interaction_theme.dart';
import 'starbridge_activation_origin.dart';
import 'starbridge_native_ink.dart';
import '../surfaces/light_visual_text.dart';

@immutable
class StarBridgeSegment<T> {
  const StarBridgeSegment({
    required this.value,
    required this.label,
    this.icon,
    this.enabled = true,
  });
  final T value;
  final String label;
  final Widget? icon;

  /// A choice that does not apply right now: shown greyed, never activated.
  /// The owner says why next to the control (not applicable → grey + reason).
  final bool enabled;
}

/// Single-choice presentation. The preferences owner supplies its projection
/// and all enabled/busy rules; this widget never commits a selection itself.
class StarBridgeSegmentedControl<T> extends StatefulWidget {
  const StarBridgeSegmentedControl({
    required this.segments,
    required this.value,
    this.onChanged,
    this.onActivate,
    this.controlKey,
    this.nativeStyle,
    this.showSelectedIcon = false,
    this.adaptiveDirection,
    super.key,
  });

  final List<StarBridgeSegment<T>> segments;
  final T value;
  final ValueChanged<T>? onChanged;

  /// Source-aware delegate. When supplied it takes precedence over [onChanged].
  final void Function(T value, InteractionSource source)? onActivate;
  final Key? controlKey;

  /// The consumer's original [SegmentedButton] style (density, shape…), kept
  /// for the standard suite so adopting this control never changes the
  /// native geometry. Suite feedback overrides only its own properties.
  final ButtonStyle? nativeStyle;

  /// Standard suite only: keep the native selected checkmark for consumers
  /// whose original [SegmentedButton] showed it (its width is part of the
  /// equal segment widths). Suites keep their approved segment face.
  final bool showSelectedIcon;

  /// Opt in to directional, numbered single-choice text segments.
  /// Null preserves the original layout and keyboard bindings.
  final Axis? adaptiveDirection;

  @override
  State<StarBridgeSegmentedControl<T>> createState() =>
      _StarBridgeSegmentedControlState<T>();
}

class _StarBridgeSegmentedControlState<T>
    extends State<StarBridgeSegmentedControl<T>> {
  final _labels = <T, GlobalKey>{};
  final _nativeInk = StarBridgeNativeInk();
  final _nativeInkKey = GlobalKey();
  bool _hadNativeFocus = false;
  InteractionSource _nativeSource = InteractionSource.keyboard;
  bool get _enabled => widget.onActivate != null || widget.onChanged != null;

  void _activate(T value, InteractionSource source, {bool native = false}) {
    if (!_enabled || value == widget.value || !_segmentEnabled(value)) return;
    void invoke() {
      if (widget.onActivate case final onActivate?) {
        onActivate(value, source);
      } else {
        widget.onChanged!(value);
      }
    }

    if (native) {
      runStarBridgeSynchronousActivation(source, invoke);
    } else {
      unawaited(runStarBridgeActivation(source, invoke));
    }
  }

  bool _segmentEnabled(T value) => widget.segments.any(
    (segment) => segment.value == value && segment.enabled,
  );

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_updateNativeFocus);
    _nativeInk.states.addListener(_refreshNativeInk);
  }

  void _refreshNativeInk() => setState(() {});

  bool _isFocused(T value) {
    final context = _labels[value]?.currentContext;
    return context != null && (Focus.maybeOf(context)?.hasFocus ?? false);
  }

  void _updateNativeFocus() {
    final focused = widget.segments.any((e) => _isFocused(e.value));
    if (mounted && (focused || _hadNativeFocus)) {
      setState(() => _hadNativeFocus = focused);
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_updateNativeFocus);
    _nativeInk.states.removeListener(_refreshNativeInk);
    _nativeInk.dispose();
    super.dispose();
  }

  ButtonSegment<T> _nativeSegment(StarBridgeSegment<T> segment) =>
      _NativeSegment<T>(
        value: segment.value,
        enabled: segment.enabled,
        icon: segment.icon,
        label: Text(
          segment.label,
          key: _labels.putIfAbsent(segment.value, GlobalKey.new),
        ),
      );

  ButtonStyle _nativeStyle(BuildContext context, {required bool reduceMotion}) {
    final style = widget.nativeStyle ?? const ButtonStyle();
    if (!reduceMotion) return style.copyWith(animationDuration: Duration.zero);

    final colors = Theme.of(context).colorScheme;
    final defaults = SegmentedButton.styleFrom(
      selectedBackgroundColor: colors.secondaryContainer,
      foregroundColor: colors.onSurface,
      selectedForegroundColor: colors.onSecondaryContainer,
    );
    final themeStyle =
        SegmentedButtonTheme.of(context).style ?? const ButtonStyle();
    return _nativeInk.resolveStyle(
      context,
      animated: false,
      style: style,
      themeStyle: themeStyle.merge(defaults),
    );
  }

  void _stepNative(int delta) {
    if (!_enabled) return;
    final segments = widget.segments;
    var index = segments.indexWhere((s) => _isFocused(s.value));
    if (index < 0) return;
    for (var i = 0; i < segments.length; i++) {
      index = (index + delta) % segments.length;
      final next = segments[index];
      if (!next.enabled) continue;
      Focus.of(_labels[next.value]!.currentContext!).requestFocus();
      _activate(next.value, InteractionSource.keyboard, native: true);
      return;
    }
  }

  void _activateFocused() {
    if (!_enabled) return;
    _nativeSource = InteractionSource.keyboard;
    for (final segment in widget.segments) {
      final context = _labels[segment.value]?.currentContext;
      if (context != null && (Focus.maybeOf(context)?.hasFocus ?? false)) {
        if (segment.value != widget.value) {
          _activate(segment.value, InteractionSource.keyboard, native: true);
        }
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      StarBridgeInteractionRegion(child: Builder(builder: _buildControl));

  Widget _buildControl(BuildContext context) {
    assert(widget.segments.length >= 2);
    assert(
      widget.segments.map((e) => e.value).toSet().length ==
          widget.segments.length,
    );
    final selected = widget.segments.indexWhere((e) => e.value == widget.value);
    assert(selected >= 0, 'The owner must supply a valid projected value.');
    _labels.removeWhere(
      (value, _) => !widget.segments.any((segment) => segment.value == value),
    );
    final data = InteractionScope.of(context);
    if (data.suite == InteractionSuite.standard) {
      final stacked = widget.adaptiveDirection == Axis.vertical;
      final forward = stacked || Directionality.of(context) == TextDirection.ltr
          ? 1
          : -1;
      final control = CallbackShortcuts(
        bindings: {
          if (widget.adaptiveDirection != null) ...{
            SingleActivator(
              stacked
                  ? LogicalKeyboardKey.arrowDown
                  : LogicalKeyboardKey.arrowRight,
            ): () =>
                _stepNative(forward),
            SingleActivator(
              stacked
                  ? LogicalKeyboardKey.arrowUp
                  : LogicalKeyboardKey.arrowLeft,
            ): () =>
                _stepNative(-forward),
          },
          for (final key in [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
            LogicalKeyboardKey.space,
          ])
            SingleActivator(key): _activateFocused,
        },
        child: Stack(
          fit: stacked ? StackFit.passthrough : StackFit.loose,
          children: [
            Listener(
              onPointerDown: (_) => _nativeSource = InteractionSource.pointer,
              // InkHighlight has its own ticker even with a transparent overlay.
              // Reparent the native subtree on a motion change to clear old ink
              // features while retaining the segment focus nodes.
              child: TickerMode(
                key: ValueKey(data.reduceMotion),
                enabled: !data.reduceMotion,
                child: ExcludeSemantics(
                  key: _nativeInkKey,
                  child: SegmentedButton<T>(
                    direction: widget.adaptiveDirection ?? Axis.horizontal,
                    key: widget.controlKey,
                    showSelectedIcon: widget.showSelectedIcon,
                    segments: widget.segments.map(_nativeSegment).toList(),
                    selected: {widget.value},
                    onSelectionChanged: !_enabled
                        ? null
                        : (selection) {
                            final source = _nativeSource;
                            _nativeSource = InteractionSource.keyboard;
                            _activate(selection.single, source, native: true);
                          },
                    style: _nativeStyle(
                      context,
                      reduceMotion: data.reduceMotion,
                    ),
                  ),
                ),
              ),
            ),
            // Flutter lays out native segments at equal sizes along the axis.
            // Mirror their full hit rectangles for one accessible action each,
            // bypassing InkWell's semantic tap (which starts a splash).
            Positioned.fill(
              child: Flex(
                direction: widget.adaptiveDirection ?? Axis.horizontal,
                crossAxisAlignment: stacked
                    ? CrossAxisAlignment.stretch
                    : CrossAxisAlignment.center,
                children: [
                  for (final (index, segment) in widget.segments.indexed)
                    Expanded(
                      child: Semantics(
                        container: widget.adaptiveDirection != null,
                        button: true,
                        enabled: _enabled && segment.enabled,
                        selected: segment.value == widget.value,
                        focusable: _enabled && segment.enabled,
                        focused: _isFocused(segment.value),
                        inMutuallyExclusiveGroup: true,
                        value: widget.adaptiveDirection == null
                            ? null
                            : '${index + 1} / ${widget.segments.length}',
                        label: segment.label,
                        onTap: !_enabled || !segment.enabled
                            ? null
                            : () {
                                _activate(
                                  segment.value,
                                  InteractionSource.keyboard,
                                  native: true,
                                );
                              },
                        child: const IgnorePointer(child: SizedBox.expand()),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
      // Native vertical segments fill the cross axis only with a tight width.
      return stacked
          ? SizedBox(width: double.infinity, child: control)
          : control;
    }
    final control = SuiteSelectionTrack(
      key: widget.controlKey,
      style: TrackStyle.segmented,
      adaptiveDirection: widget.adaptiveDirection,
      items: [
        for (var i = 0; i < widget.segments.length; i++)
          TrackItem(
            id: 'segment-$i',
            label: widget.segments[i].label,
            enabled: _enabled && widget.segments[i].enabled,
          ),
      ],
      selected: selected,
      onChanged: (index, source) =>
          _activate(widget.segments[index].value, source),
      // Keep the package's default geometry for existing text-only consumers.
      // Widget icons use the same track anchors and pressables, not a second
      // gesture layer or a locally owned selection.
      layoutBuilder: widget.segments.any((segment) => segment.icon != null)
          ? (context, layout) => LayoutBuilder(
              builder: (context, constraints) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < widget.segments.length; i++)
                    if (constraints.hasBoundedWidth)
                      Expanded(child: _iconTarget(context, data, layout, i))
                    else
                      _iconTarget(context, data, layout, i),
                ],
              ),
            )
          : null,
    );
    final decorated = widget.segments.any((segment) => segment.icon != null)
        ? Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: data.palette.surface,
              border: Border.all(color: data.palette.border),
              borderRadius: suiteRadius(data.suite, 7),
            ),
            child: control,
          )
        : control;
    return !_enabled
        ? IgnorePointer(child: ExcludeFocus(child: decorated))
        : decorated;
  }

  Widget _iconTarget(
    BuildContext context,
    InteractionData data,
    SelectionTrackLayout layout,
    int index,
  ) {
    final segment = widget.segments[index];
    final id = 'segment-$index';
    final selected = segment.value == widget.value;
    return layout.anchor(
      id,
      SuitePressable(
        kind: PressableKind.tab,
        selected: selected,
        semanticSelected: selected,
        semanticLabel: segment.label,
        excludeChildSemantics: true,
        focusNode: layout.focusNode(id),
        minHeight: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        baseRadius: 5,
        onActivate: _enabled && segment.enabled
            ? (source) => layout.activate(id, source)
            : null,
        builder: (context, visual) => Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (segment.icon case final icon?) ...[
              ExcludeSemantics(
                child: IconTheme(
                  data: IconThemeData(color: visual.foreground, size: 18),
                  child: icon,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(
              fit: FlexFit.loose,
              // Bold when selected without changing width (D584).
              child: SuiteSteadyLabel(
                segment.label,
                selected: selected,
                maxLines: 1,
                overflow: fadeOverflow(context),
                softWrap: false,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: visual.foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Keep Flutter's per-segment state controller when labels or icons rebuild.
// The render object also compares segments to update its disabled borders.
class _NativeSegment<T> extends ButtonSegment<T> {
  const _NativeSegment({
    required super.value,
    required super.enabled,
    required super.label,
    super.icon,
  });

  @override
  bool operator ==(Object other) =>
      other is _NativeSegment<T> &&
      other.value == value &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(value, enabled);
}
