import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

import '../shell/widgets/attention_badge.dart';

import '../../design_system/icons/menu_bridge_glyph.dart';
import '../../design_system/styles/menu_bridge_palette.dart';
export '../../design_system/icons/menu_bridge_glyph.dart';
export '../../design_system/styles/menu_bridge_palette.dart';

class BridgePlate extends StatelessWidget {
  const BridgePlate({
    super.key,
    required this.child,
    this.framed = true,
    this.padding = const EdgeInsets.all(18),
  });
  final Widget child;
  final bool framed;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    // D1040 甲: a plate is a step of tone with round corners, no edge rule;
    // strong outlines (system or menu setting) still draw a whole ring.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: framed ? ink.panel : Colors.transparent,
        borderRadius: framed ? BorderRadius.circular(BridgeRadius.plate) : null,
        border: framed && ink.highContrast ? Border.all(color: ink.line) : null,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Menu-only desktop control: explicit focus/hover, no Material ink or pill.
class BridgeMenuAction extends StatefulWidget {
  const BridgeMenuAction({
    super.key,
    required this.label,
    required this.child,
    this.onPressed,
    this.focusNode,
    this.selected = false,
    this.dimmed = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    this.cursor,
  });
  final String label;
  final Widget child;
  final VoidCallback? onPressed;

  /// A popup can own its actual trigger focus, including visible return.
  /// Null retains the original locally-owned focus lifecycle.
  final FocusNode? focusNode;
  final bool selected;

  /// A control that cannot be used now: the selected mark stays (still the
  /// saved choice) but is drawn faded with the rest of the control.
  final bool dimmed;
  final EdgeInsetsGeometry padding;

  /// A window's drag strip shows the move cursor instead of the click hand
  /// (feedback 14, 12-03); null keeps the click hand.
  final MouseCursor? cursor;
  @override
  State<BridgeMenuAction> createState() => _BridgeMenuActionState();
}

class _BridgeMenuActionState extends State<BridgeMenuAction> {
  bool hovered = false, focused = false;
  final _ownedFocus = FocusNode();
  FocusNode get _focus => widget.focusNode ?? _ownedFocus;

  void _activate(InteractionSource source) =>
      runStarBridgeSynchronousActivation(
        source,
        () => widget.onPressed?.call(),
      );

  @override
  void dispose() {
    _ownedFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      StarBridgeInteractionRegion(child: Builder(builder: _build));

  /// The suite pressable sets the click hand itself; a nearer region wins.
  Widget _cursor(Widget child) =>
      widget.cursor == null || widget.onPressed == null
      ? child
      : MouseRegion(cursor: widget.cursor!, child: child);

  /// D1052 通透: state is a fill, never a line on one edge. Selected is a
  /// light blue tone, hover a light lift, keyboard focus a whole round ring.
  BoxDecoration _face(
    MenuBridgeColors ink, {
    required bool hovered,
    required bool focused,
  }) {
    return BoxDecoration(
      color: widget.selected
          ? ink.selectedFill.withValues(
              alpha: ink.selectedFill.a * (widget.dimmed ? .4 : 1),
            )
          : hovered || focused
          ? ink.hover
          : Colors.transparent,
      borderRadius: BorderRadius.circular(BridgeRadius.control),
    );
  }

  /// The keyboard focus ring, painted over the face so focusing never
  /// changes the control's size.
  BoxDecoration? _ring(MenuBridgeColors ink, bool focused) => focused
      ? BoxDecoration(
          borderRadius: BorderRadius.circular(BridgeRadius.control),
          border: Border.all(color: ink.blue),
        )
      : null;

  Widget _build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final data = InteractionScope.of(context);
    if (data.suite != InteractionSuite.standard) {
      final action = SuitePressable(
        kind: PressableKind.row,
        focusNode: _focus,
        selected: widget.selected,
        semanticLabel: widget.label,
        semanticSelected: widget.selected,
        excludeChildSemantics: true,
        baseRadius: BridgeRadius.control,
        onActivate: widget.onPressed == null ? null : _activate,
        builder: (context, visual) => _cursor(
          Container(
            padding: widget.padding,
            decoration: _face(
              ink,
              hovered: visual.hover > 0,
              focused: visual.focused,
            ),
            foregroundDecoration: _ring(ink, visual.focused),
            child: widget.child,
          ),
        ),
      );
      return widget.onPressed == null
          ? IgnorePointer(child: ExcludeFocus(child: action))
          : action;
    }
    return Semantics(
      button: true,
      enabled: widget.onPressed != null,
      selected: widget.selected,
      label: widget.label,
      onTap: widget.onPressed == null
          ? null
          : () => _activate(InteractionSource.keyboard),
      child: CallbackShortcuts(
        bindings: {
          for (final key in [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
            LogicalKeyboardKey.space,
          ])
            SingleActivator(key): () {
              if (widget.onPressed != null) {
                _activate(InteractionSource.keyboard);
              }
            },
        },
        child: FocusableActionDetector(
          focusNode: _focus,
          enabled: widget.onPressed != null,
          mouseCursor: widget.onPressed == null
              ? SystemMouseCursors.basic
              : widget.cursor ?? SystemMouseCursors.click,
          onShowHoverHighlight: (value) => setState(() => hovered = value),
          onShowFocusHighlight: (value) => setState(() => focused = value),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _activate(InteractionSource.keyboard);
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed == null
                ? null
                : () => _activate(InteractionSource.pointer),
            child: ExcludeSemantics(
              child: Container(
                padding: widget.padding,
                decoration: _face(ink, hovered: hovered, focused: focused),
                foregroundDecoration: _ring(ink, focused),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BridgeCaption extends StatelessWidget {
  const BridgeCaption(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 13,
      color: color ?? MenuBridgeColors.of(context).muted,
      height: 1.5,
    ),
  );
}

class BridgeBadge extends StatelessWidget {
  const BridgeBadge(this.value, {super.key});
  final String value;
  @override
  Widget build(BuildContext context) =>
      AttentionCount(count: int.tryParse(value) ?? 0);
}

class BridgeLabel extends StatelessWidget {
  const BridgeLabel(this.icon, this.label, {super.key});
  final MenuGlyph icon;
  final String label;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      MenuGlyphView(icon, size: 18, color: BridgeInk.muted),
      Text(label),
    ],
  );
}

class BridgeAvatar extends StatelessWidget {
  const BridgeAvatar(this.letter, {super.key, this.online = true});
  final String letter;
  final bool online;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 40,
    height: 40,
    child: Stack(
      children: [
        Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: BridgeInk.selected,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(letter, style: const TextStyle(fontSize: 18)),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: online ? BridgeInk.green : BridgeInk.blue,
              border: Border.all(color: BridgeInk.ground, width: 2),
            ),
          ),
        ),
      ],
    ),
  );
}
