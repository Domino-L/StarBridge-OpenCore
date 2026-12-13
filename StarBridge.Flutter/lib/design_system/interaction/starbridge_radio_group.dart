import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../tokens/starbridge_tokens.dart';
import 'starbridge_activation_origin.dart';
import 'starbridge_action_row.dart';
import 'starbridge_interaction_theme.dart';
import 'starbridge_tooltip.dart';

/// One choice in a [StarBridgeRadioGroup].
class StarBridgeRadioOption<T> {
  const StarBridgeRadioOption({
    required this.value,
    required this.title,
    this.subtitle,
    this.trailing,
    this.enabled = true,
    this.disabledReason,
    this.controlKey,
  });

  final T value;
  final String title;
  final String? subtitle;

  /// Extra inline content after the title (e.g. a "recommended" tag).
  final Widget? trailing;
  final bool enabled;

  /// Shown under the option and as its hint while unavailable (grey, never
  /// hidden).
  final String? disabledReason;
  final Key? controlKey;
}

/// Single choice from a short list, the StarBridge replacement for Material
/// `Radio` / `RadioListTile` outside the design system. Every suite uses the
/// same row target (keyboard focus frame only for the keyboard), a painted
/// ring, and mutually-exclusive selected semantics. Selecting changes colour
/// only, never size or position (D584).
class StarBridgeRadioGroup<T> extends StatelessWidget {
  const StarBridgeRadioGroup({
    required this.options,
    required this.value,
    this.onChanged,
    this.spacing = 4,
    this.tileLayout = false,
    super.key,
  });

  final List<StarBridgeRadioOption<T>> options;
  final T? value;

  /// Null: the whole group shows disabled.
  final ValueChanged<T>? onChanged;
  final double spacing;

  /// Keep the themed list-tile geometry when replacing a row in an existing form.
  final bool tileLayout;

  static KeyEventResult _handleTab(FocusNode groupNode, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final backward = const SingleActivator(
      LogicalKeyboardKey.tab,
      shift: true,
    ).accepts(event, keyboard);
    if (!backward &&
        !const SingleActivator(LogicalKeyboardKey.tab)
            .accepts(event, keyboard)) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus!;

    // RadioGroup can expose both the focused and newly selected rows after an
    // external value change. Keep only the current node as the traversal origin
    // for this key press, then restore the selected row as the entry stop.
    final wasTraversable = groupNode.descendantsAreTraversable;
    groupNode.descendantsAreTraversable = false;
    try {
      final moved = backward ? focused.previousFocus() : focused.nextFocus();
      return moved
          ? KeyEventResult.handled
          : KeyEventResult.skipRemainingHandlers;
    } finally {
      groupNode.descendantsAreTraversable = wasTraversable;
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    includeSemantics: false,
    onKeyEvent: _handleTab,
    child: RadioGroup<T>(
      groupValue: value,
      onChanged: (next) => runStarBridgeSynchronousActivation(
        InteractionSource.keyboard,
        () => onChanged?.call(next as T),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, option) in options.indexed) ...[
            if (index > 0) SizedBox(height: spacing),
            _RadioRow<T>(
              key: ValueKey(('starbridge-radio-row', option.value)),
              option: option,
              selected: option.value == value,
              onChanged: onChanged,
              tileLayout: tileLayout,
            ),
          ],
        ],
      ),
    ),
  );
}

class _RadioRow<T> extends StatefulWidget {
  const _RadioRow({
    required this.option,
    required this.selected,
    required this.onChanged,
    required this.tileLayout,
    super.key,
  });

  final StarBridgeRadioOption<T> option;
  final bool selected;
  final ValueChanged<T>? onChanged;
  final bool tileLayout;

  @override
  State<_RadioRow<T>> createState() => _RadioRowState<T>();
}

class _RadioRowState<T> extends State<_RadioRow<T>> with RadioClient<T> {
  @override
  final focusNode = FocusNode();

  @override
  T get radioValue => widget.option.value;

  @override
  bool get enabled => widget.option.enabled && widget.onChanged != null;

  @override
  bool get tristate => false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateRegistry();
  }

  @override
  void didUpdateWidget(covariant _RadioRow<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateRegistry();
  }

  void _updateRegistry() {
    final group = RadioGroup.maybeOf<T>(context);
    // The registry uses its clients to choose the Tab stop as well as for
    // arrow navigation. An unavailable selection must not be the Tab stop.
    final nextRegistry = enabled ? group : null;
    if (registry != nextRegistry) registry = nextRegistry;
  }

  @override
  void dispose() {
    registry = null;
    focusNode.dispose();
    super.dispose();
  }

  void _selectFromKeyboard() {
    if (!widget.tileLayout || !widget.selected) registry?.onChanged(radioValue);
  }

  Widget _tileContent(BuildContext context, String? reason) {
    final option = widget.option;
    final theme = Theme.of(context);
    final density = RadioTheme.of(context).visualDensity ?? theme.visualDensity;
    final markSize =
        const Size.square(kMinInteractiveDimension - 8) +
        density.baseSizeAdjustment;
    final mark = SizedBox.fromSize(
      size: markSize,
      child: Center(
        child: StarBridgeRadioMark(selected: widget.selected, enabled: enabled),
      ),
    );
    final markAtEnd =
        ListTileTheme.of(context).controlAffinity ==
        ListTileControlAffinity.trailing;
    final subtitle = [option.subtitle, reason].nonNulls.join('\n');
    return ListTile(
      enabled: enabled,
      leading: markAtEnd ? option.trailing : mark,
      title: Text(option.title),
      subtitle: subtitle.isEmpty && option.subtitle == null
          ? null
          : Text(subtitle),
      trailing: markAtEnd ? mark : option.trailing,
    );
  }

  @override
  Widget build(BuildContext context) {
    final option = widget.option;
    final selected = widget.selected;
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final reason = enabled ? null : option.disabledReason;
    final muted = tokens.colors.textDisabled;
    Widget row = StarBridgeActionRow(
      controlKey: option.controlKey,
      focusNode: focusNode,
      inheritContentStyle: true,
      onActivate: enabled
          ? (_, source) {
              if (!selected ||
                  (!widget.tileLayout &&
                      source != InteractionSource.keyboard)) {
                widget.onChanged!(option.value);
              }
            }
          : null,
      child: ExcludeFocusTraversal(
        child: widget.tileLayout
            ? _tileContent(context, reason)
            : Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tokens.space.sm,
                  vertical: tokens.space.xs,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: StarBridgeRadioMark(
                        selected: selected,
                        enabled: enabled,
                      ),
                    ),
                    SizedBox(width: tokens.space.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Wrap(
                            spacing: tokens.space.sm,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                option.title,
                                style: text.bodyMedium?.copyWith(
                                  color: enabled
                                      ? tokens.colors.textPrimary
                                      : muted,
                                ),
                              ),
                              ?option.trailing,
                            ],
                          ),
                          if (option.subtitle case final subtitle?)
                            Text(
                              subtitle,
                              style: text.bodySmall?.copyWith(
                                color: enabled
                                    ? tokens.colors.textSecondary
                                    : muted,
                              ),
                            ),
                          if (reason != null)
                            Text(
                              reason,
                              style: text.bodySmall?.copyWith(
                                color: tokens.colors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
    if (enabled) {
      row = CallbackShortcuts(
        bindings: {
          for (final key in [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
          ])
            SingleActivator(key): () {
              if (!selected) _selectFromKeyboard();
            },
        },
        child: row,
      );
    }
    if (reason != null) {
      row = StarBridgeTooltip(
        message: reason,
        excludeFromSemantics: true,
        child: row,
      );
    }
    return ListenableBuilder(
      listenable: focusNode,
      child: row,
      builder: (context, child) => Semantics(
        container: true,
        excludeSemantics: true,
        inMutuallyExclusiveGroup: true,
        checked: selected,
        enabled: enabled,
        // Unavailable options carry no focus flags at all (not "false").
        focusable: enabled ? true : null,
        focused: enabled ? focusNode.hasPrimaryFocus : null,
        label: [option.title, ?option.subtitle, ?reason].join(', '),
        onTap: enabled ? _selectFromKeyboard : null,
        child: child,
      ),
    );
  }
}

/// The painted radio ring: a hollow ring, filled with a centre dot when
/// selected. Same 18 px box either way.
class StarBridgeRadioMark extends StatelessWidget {
  const StarBridgeRadioMark({
    required this.selected,
    this.enabled = true,
    super.key,
  });

  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette =
        (InteractionScope.maybeOf(context) ??
                resolveStarBridgeInteraction(context))
            .palette;
    final color = !enabled
        ? palette.textDisabled
        : selected
        ? palette.accent
        : palette.textSecondary;
    return SizedBox.square(
      dimension: 18,
      child: CustomPaint(painter: _RingPainter(color, selected)),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter(this.color, this.selected);
  final Color color;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    if (selected) {
      canvas.drawCircle(center, radius - 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.selected != selected;
}
