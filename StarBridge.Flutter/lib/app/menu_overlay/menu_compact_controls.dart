import 'package:flutter/material.dart';

import 'menu_bridge_style.dart';

/// D387: light controls for the in-game menu only. The client's own settings
/// page keeps the shared controls; in game they read as bulky (user 11-28:
/// “组件可以升级做一套菜单浮层专用的”). Sizes follow the D378 preview.

/// A raised round-cornered card: 15 px title, 12.5 px hint.
class MenuCompactCard extends StatelessWidget {
  const MenuCompactCard({
    super.key,
    required this.title,
    this.hint,
    this.framed = true,
    this.showTitle = true,
    required this.children,
  });
  final bool framed, showTitle;
  final String title;
  final String? hint;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTitle)
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ink.text,
            ),
          ),
        if (hint case final hint?) ...[
          if (showTitle) const SizedBox(height: 4),
          Text(
            hint,
            style: TextStyle(fontSize: 12.5, height: 1.5, color: ink.muted),
          ),
        ],
        const SizedBox(height: 10),
        ...children,
      ],
    );
    if (!framed) return content;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      // D1040 甲: a raised card with round corners instead of a ruled box.
      decoration: BoxDecoration(
        color: ink.raised,
        borderRadius: BorderRadius.circular(BridgeRadius.plate),
      ),
      child: content,
    );
  }
}

/// A 14 px box with a label; the whole row toggles.
class MenuCompactCheck extends StatelessWidget {
  const MenuCompactCheck({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.text,
    this.trailingBoxWidth,
  });

  /// D398: when set, the text sits in a right-aligned column of this width
  /// to the left of the box, so the box never moves when the text changes.
  final double? trailingBoxWidth;

  /// Spoken label; [text] is what is drawn (defaults to the label).
  final String label;
  final String? text;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final enabled = onChanged != null;
    return Semantics(
      checked: value,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: BridgeMenuAction(
        label: label,
        onPressed: enabled ? () => onChanged!(!value) : null,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: trailingBoxWidth != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: trailingBoxWidth,
                    child: Text(
                      text ?? label,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: enabled ? ink.text : ink.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _Box(checked: value, ink: ink),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Box(checked: value, ink: ink),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      text ?? label,
                      style: TextStyle(
                        fontSize: 13,
                        color: enabled ? ink.text : ink.muted,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.checked, required this.ink});
  final bool checked;
  final MenuBridgeColors ink;
  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: checked ? ink.blue : null,
      border: Border.all(color: checked ? ink.blue : ink.line),
    ),
    child: checked ? CustomPaint(painter: _CheckPainter(ink.onAccent)) : null,
  );
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.square;
    canvas.drawPath(
      Path()
        ..moveTo(size.width * .22, size.height * .52)
        ..lineTo(size.width * .42, size.height * .72)
        ..lineTo(size.width * .78, size.height * .3),
      paint,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.color != color;
}

/// Two or three joined segments, about 26 px high.
class MenuCompactSegments<T> extends StatelessWidget {
  const MenuCompactSegments({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.disabled = const {},
  });
  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T>? onChanged;

  /// Options that do not apply here: shown greyed, never hidden; the caller
  /// says why next to the control.
  final Set<T> disabled;
  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    return Semantics(
      label: label,
      container: true,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(BridgeRadius.control),
          border: Border.all(color: ink.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (option, text) in options)
              ColoredBox(
                // A control that cannot be used now is greyed as a whole,
                // its saved choice included (unusable controls: grey + reason).
                color: option != value
                    ? Colors.transparent
                    : onChanged == null
                    ? ink.selected.withValues(alpha: ink.selected.a * .5)
                    : ink.selected,
                child: BridgeMenuAction(
                  label: '$label · $text',
                  selected: option == value,
                  dimmed: onChanged == null,
                  onPressed:
                      onChanged == null ||
                          option == value ||
                          disabled.contains(option)
                      ? null
                      : () => onChanged!(option),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 13,
                      color: onChanged == null
                          ? (option == value ? ink.blue : ink.muted).withValues(
                              alpha: .45,
                            )
                          : option == value
                          ? ink.blue
                          : disabled.contains(option)
                          ? ink.muted.withValues(alpha: .45)
                          : ink.muted,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
