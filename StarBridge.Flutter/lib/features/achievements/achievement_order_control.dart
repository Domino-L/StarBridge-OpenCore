import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_select_field.dart';

/// The filter and order switches of the achievement centre: a segmented control
/// while it fits, a labelled drop-down when it does not. Neither shows a check
/// mark; the choice is marked by the segment face alone (user 12-04).
class AchievementOrderControl<T> extends StatefulWidget {
  const AchievementOrderControl({
    required this.label,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.compact = false,
    this.controlKey,
    super.key,
  });

  /// What is being chosen, shown on the drop-down.
  final String label;
  final List<StarBridgeSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;

  /// The owner has no room for the segments in its row.
  final bool compact;
  final Key? controlKey;

  // Padding and border around one segment's label, all interaction suites.
  static const _segmentChrome = 48.0;
  static const compactWidth = 148.0;
  // Label padding, the border and the drop-down arrow around the chosen text.
  static const _compactChrome = 64.0;

  static double textWidth(BuildContext context, String text, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// The drop-down is never narrower than [compactWidth] and always wide enough
  /// for its longest option, so no label is cut off in any language.
  static double compactWidthFor(BuildContext context, Iterable<String> labels) {
    final style = Theme.of(context).textTheme.bodyLarge;
    var widest = 0.0;
    for (final label in labels) {
      widest = math.max(widest, textWidth(context, label, style));
    }
    return math.max(
      MediaQuery.textScalerOf(context).scale(compactWidth),
      widest + _compactChrome,
    );
  }

  /// A segmented control gives every segment the width of the widest one.
  static double segmentedWidth(BuildContext context, Iterable<String> labels) {
    final style = Theme.of(context).textTheme.labelLarge;
    var widest = 0.0;
    var count = 0;
    for (final label in labels) {
      widest = math.max(widest, textWidth(context, label, style));
      count++;
    }
    return count * (widest + _segmentChrome);
  }

  @override
  State<AchievementOrderControl<T>> createState() =>
      _AchievementOrderControlState<T>();
}

class _AchievementOrderControlState<T>
    extends State<AchievementOrderControl<T>> {
  final _group = FocusNode(canRequestFocus: false, skipTraversal: true);
  bool? _segmented;

  @override
  void dispose() {
    _group.dispose();
    super.dispose();
  }

  /// The two layouts share no focus node: when one replaces the other, keyboard
  /// focus that was in the group moves to the current choice in the new one.
  void _keepFocus(bool segmented) {
    final switched = _segmented != null && _segmented != segmented;
    _segmented = segmented;
    if (!switched || !_group.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final nodes = _group.traversalDescendants.toList();
      if (nodes.isEmpty) return;
      final selected = widget.segments.indexWhere(
        (s) => s.value == widget.value,
      );
      nodes[nodes.length == widget.segments.length ? selected : 0]
          .requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _group,
    includeSemantics: false,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final segmented =
            !widget.compact &&
            AchievementOrderControl.segmentedWidth(
                  context,
                  widget.segments.map((s) => s.label),
                ) <=
                constraints.maxWidth;
        _keepFocus(segmented);
        return _control(context, constraints, segmented);
      },
    ),
  );

  Widget _control(
    BuildContext context,
    BoxConstraints constraints,
    bool segmented,
  ) {
    final AchievementOrderControl<T>(
      :label,
      :segments,
      :value,
      :onChanged,
      :controlKey,
    ) = widget;
    return segmented
        ? StarBridgeSegmentedControl<T>(
            controlKey: controlKey,
            value: value,
            onChanged: onChanged,
            segments: segments,
          )
        : SizedBox(
            width: math.min(
              constraints.maxWidth,
              AchievementOrderControl.compactWidthFor(
                context,
                segments.map((s) => s.label),
              ),
            ),
            child: StarBridgeSelectField<T>(
              key: controlKey,
              identity: (label, controlKey),
              value: value,
              decoration: InputDecoration(
                labelText: label,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              options: [
                for (final segment in segments)
                  StarBridgeSelectOption(
                    value: segment.value,
                    label: segment.label,
                  ),
              ],
              onSelected: (next, _) {
                if (next != value) onChanged(next);
              },
            ),
          );
  }
}
