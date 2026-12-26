import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_choice_navigation.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_holo_choice.dart';
import 'key_bindings_layouts.dart';

/// The bar between the keyboard and the list. Dragging it, or the arrow keys while it
/// has focus, shares the height between them; the button folds the list to one line.
final class KeyBindingsSplitter extends StatelessWidget {
  const KeyBindingsSplitter({
    required this.open,
    required this.onToggle,
    required this.onResize,
    required this.onSettled,
    super.key,
  });
  final bool open;
  final VoidCallback onToggle;

  /// How far the list grows, in pixels; negative gives the room to the keyboard.
  final ValueChanged<double> onResize;

  /// A drag or a key press is over: the height is worth remembering.
  final VoidCallback onSettled;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.$key');
    final tokens = context.tokens;
    return Focus(
      key: const Key('key-bindings-splitter'),
      canRequestFocus: open,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final step = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowUp => 24.0,
          LogicalKeyboardKey.arrowDown => -24.0,
          _ => null,
        };
        if (step == null) return KeyEventResult.ignored;
        onResize(step);
        onSettled();
        return KeyEventResult.handled;
      },
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return Semantics(
            label: t('split.label'),
            onIncrease: open
                ? () {
                    onResize(24);
                    onSettled();
                  }
                : null,
            onDecrease: open
                ? () {
                    onResize(-24);
                    onSettled();
                  }
                : null,
            child: MouseRegion(
              cursor: open ? SystemMouseCursors.resizeRow : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: open ? () => Focus.of(context).requestFocus() : null,
                onVerticalDragUpdate: open
                    ? (details) => onResize(-details.delta.dy)
                    : null,
                onVerticalDragEnd: open ? (_) => onSettled() : null,
                child: SizedBox(
                  height: 32,
                  child: Row(
                    children: [
                      Expanded(
                        child: Center(
                          child: Container(
                            width: 64,
                            height: 4,
                            decoration: BoxDecoration(
                              color: focused
                                  ? tokens.colors.focusRing
                                  : tokens.surfaces.panel.border,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                      StarBridgeActionButton(
                        kind: StarBridgeActionKind.quiet,
                        controlKey: const Key('key-bindings-fold'),
                        onActivate: (_) => onToggle(),
                        child: Text(t(open ? 'split.fold' : 'split.unfold')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Past the size the words were checked at, the keyboard is laid out there and scaled up
/// whole: the key text grows with the key and wraps exactly as it did.
final class KeyBindingsScaledKeyboard extends StatelessWidget {
  const KeyBindingsScaledKeyboard({
    required this.size,
    required this.unit,
    required this.builder,
    super.key,
  });
  static const checkedUnit = 70.0;
  final KeyBindingsKeyboardSize size;
  final double unit;
  final Widget Function(double unit) builder;

  @override
  Widget build(BuildContext context) {
    if (unit <= checkedUnit) return builder(unit);
    final layout = keyboardLayouts[size]!;
    return SizedBox(
      width: layout.width * unit,
      height: layout.height * unit,
      child: FittedBox(child: builder(checkedUnit)),
    );
  }
}

/// The opened key's panel, beside the key and toward the keyboard's middle.
final class KeyBindingsKeyPopover extends StatelessWidget {
  const KeyBindingsKeyPopover({
    required this.link,
    required this.size,
    required this.keyToken,
    required this.unit,
    required this.child,
    super.key,
  });
  final LayerLink link;

  /// The key size: past the checked size the keyboard, and so the link, is scaled.
  final double unit;
  final KeyBindingsKeyboardSize size;
  final String keyToken;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final layout = keyboardLayouts[size]!;
    final specs = layout.keys.where((k) => k.token == keyToken);
    final spec = specs.isEmpty ? null : specs.first;
    final toLeft = spec != null && spec.x + spec.width / 2 > layout.width * .55;
    final upward = spec == null || spec.y > layout.height * .5;
    // A key on the scaled keyboard hands the follower its scale; the panel keeps its own
    // size. A key the layout lacks opens from the line under it, which is not scaled.
    final scale = spec == null
        ? 1.0
        : math.max(1.0, unit / KeyBindingsScaledKeyboard.checkedUnit);
    final corner = toLeft
        ? (upward ? Alignment.bottomRight : Alignment.topRight)
        : (upward ? Alignment.bottomLeft : Alignment.topLeft);
    return CompositedTransformFollower(
      link: link,
      showWhenUnlinked: false,
      targetAnchor: toLeft
          ? (upward ? Alignment.bottomLeft : Alignment.topLeft)
          : (upward ? Alignment.bottomRight : Alignment.topRight),
      followerAnchor: toLeft
          ? (upward ? Alignment.bottomRight : Alignment.topRight)
          : (upward ? Alignment.bottomLeft : Alignment.topLeft),
      offset: Offset((toLeft ? -14 : 14) / scale, 0),
      child: Align(
        alignment: corner,
        child: Transform.scale(
          scale: 1 / scale,
          alignment: corner,
          child: child,
        ),
      ),
    );
  }
}

/// The words under the keyboard, coloured like the keys they describe.
final class KeyBindingsLegend extends StatelessWidget {
  const KeyBindingsLegend({required this.style, super.key});
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('keyBindings.legend.$key');
    final colors = context.tokens.colors;
    TextSpan strong(String key, Color color) => TextSpan(
      text: t(key),
      style: TextStyle(color: color, fontWeight: FontWeight.w600),
    );
    return Text.rich(
      key: const Key('key-bindings-legend'),
      TextSpan(
        children: [
          strong('lit', colors.stateAccent),
          TextSpan(text: t('litRest')),
          strong('changed', colors.warning),
          TextSpan(text: t('changedRest')),
          strong('shared', colors.warning),
          TextSpan(text: t('sharedRest')),
          TextSpan(text: t('rest')),
        ],
      ),
      textAlign: TextAlign.center,
      style: style,
    );
  }
}

/// Reports its child's height after layout, when it changed by more than a pixel: the
/// controls above the keyboard wrap with the width, and their height sets its room.
final class KeyBindingsMeasured extends StatefulWidget {
  const KeyBindingsMeasured({
    required this.onHeight,
    required this.child,
    super.key,
  });
  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<KeyBindingsMeasured> createState() => _KeyBindingsMeasuredState();
}

final class _KeyBindingsMeasuredState extends State<KeyBindingsMeasured> {
  double? _reported;

  void _measure(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final height = box.size.height;
    if (_reported != null && (height - _reported!).abs() <= 1) return;
    _reported = height;
    widget.onHeight(height);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_measure);
    return widget.child;
  }
}

/// Reserve a fixed heading, a group and six actions before growing the keys.
/// A saved splitter position only applies inside the currently usable range.
({double most, double least, double lower, double unit}) keyBindingsRoom({
  required double window,
  required double above,
  required double across,
  required double rows,
  required double? list,
  bool keyboard = true,
  double between = 108,
  double chrome = 56,
  double folded = 56,
}) {
  final free = window - above - between;
  if (!keyboard) {
    final most = math.max(160.0, window - 360);
    return (
      most: most,
      least: 160.0,
      lower: (list ?? 476).clamp(160.0, most),
      unit: 0.0,
    );
  }
  final maxUnit = across.clamp(28.0, window <= 1100 ? 52.0 : 120.0);
  if (list == null) {
    return (
      most: 160.0,
      least: 160.0,
      lower: 0.0,
      unit: ((free - folded) / rows).clamp(28.0, maxUnit),
    );
  }
  final reserve = chrome + 28 + 28 + 6 * 34;
  final minUnit = math.min(
    maxUnit,
    ((free - reserve) / rows).clamp(24.0, window > 1100 ? 70.0 : 34.0),
  );
  final most = math.max(reserve, free - rows * minUnit);
  final least = math.max(reserve, free - rows * maxUnit);
  final lower = list.clamp(least, most);
  return (
    most: most,
    least: least,
    lower: lower,
    unit: ((free - lower) / rows).clamp(minUnit, maxUnit),
  );
}

/// What sits between the keyboard and the list (the missing keys, the legend, the
/// splitter), measured as one: the page shares the window by its real height.
Widget keyBindingsBetween(
  ValueChanged<double> onHeight,
  List<Widget> children,
) => KeyBindingsMeasured(
  onHeight: onHeight,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  ),
);

/// A splitter step from the height the list really shows, kept where the keyboard
/// follows, so the splitter stays under the pointer and stops at the ends.
double keyBindingsResized(
  double wished,
  double by,
  double least,
  double most,
) => (wished.clamp(least, most) + by).clamp(least, most);

/// A row of choices in the page's own holo look.
Widget keyBindingsChoices(
  String id,
  List<(String, String, bool)> items,
  String selected,
  ValueChanged<String> onSelected,
) => StarBridgeChoiceNavigation(
  key: Key('key-bindings-$id'),
  selected: selected,
  onSelected: onSelected,
  faceBuilder: organizationHoloNavigationFace,
  choices: [
    for (final (value, label, enabled) in items)
      StarBridgeNavigationChoice(
        id: value,
        // Screen readers say the word, not the sign.
        label: label.replaceFirst('~', 'about '),
        enabled: enabled,
        controlKey: Key('key-bindings-$id-$value'),
        child: Text(label),
      ),
  ],
);
