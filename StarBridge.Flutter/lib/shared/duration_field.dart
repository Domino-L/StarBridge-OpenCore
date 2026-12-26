import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../design_system/interaction/starbridge_choice_chip.dart';
import '../design_system/interaction/starbridge_tooltip.dart';
import '../design_system/tokens/starbridge_tokens.dart';

/// Finite durations only. Callers supply their own localized units and keys.
typedef DurationPreset = ({Key key, Duration value, String label});

class StarBridgeDurationPresets extends StatelessWidget {
  const StarBridgeDurationPresets({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.fillLoneLastRow = false,
  }) : assert(options.length >= 2);

  final List<DurationPreset> options;
  final Duration? value;
  final ValueChanged<Duration> onChanged;
  final bool fillLoneLastRow;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    Widget chip(DurationPreset option) {
      final selected = value == option.value;
      return StarBridgeTooltip(
        message: option.label,
        excludeFromSemantics: true,
        child: StarBridgeChoiceChip(
          key: option.key,
          expandLabel: true,
          label: option.label,
          selected: selected,
          side: BorderSide(
            color: selected
                ? tokens.colors.accent
                : tokens.surfaces.panel.border,
          ),
          onSelected: (_) => onChanged(option.value),
        ),
      );
    }

    return ChipTheme(
      data: ChipTheme.of(context).copyWith(
        padding: EdgeInsets.symmetric(horizontal: tokens.space.sm, vertical: 8),
        labelPadding: EdgeInsets.zero,
      ),
      child: _PresetGrid(
        gap: tokens.space.xs,
        fillLoneLastRow: fillLoneLastRow,
        children: options.map(chip).toList(),
      ),
    );
  }
}

class _PresetGrid extends MultiChildRenderObjectWidget {
  const _PresetGrid({
    required this.gap,
    required this.fillLoneLastRow,
    required super.children,
  });

  final double gap;
  final bool fillLoneLastRow;

  @override
  _RenderPresetGrid createRenderObject(BuildContext context) =>
      _RenderPresetGrid(gap, fillLoneLastRow);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPresetGrid renderObject,
  ) {
    renderObject.gap = gap;
    renderObject.fillLoneLastRow = fillLoneLastRow;
  }
}

class _PresetData extends ContainerBoxParentData<RenderBox> {}

class _RenderPresetGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _PresetData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _PresetData> {
  _RenderPresetGrid(this._gap, this._fillLoneLastRow);

  bool _fillLoneLastRow;
  set fillLoneLastRow(bool value) {
    if (value == _fillLoneLastRow) return;
    _fillLoneLastRow = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _PresetData) child.parentData = _PresetData();
  }

  Size _measure(BoxConstraints limits, {required bool dry}) {
    final chips = getChildrenAsList();
    if (chips.isEmpty) return limits.smallest;
    // SuiteChoiceChip reserves the check inset and both font weights even
    // when unselected. Standard presets have no check. Measure the complete
    // controls so changing selection never needs a second, hidden chip tree.
    final widest = chips
        .map((chip) => chip.getMaxIntrinsicWidth(double.infinity))
        .reduce(math.max)
        .ceilToDouble();
    final width = limits.constrainWidth(chips.length * (widest + _gap) - _gap);
    final available = limits.hasBoundedWidth ? limits.maxWidth : width;
    final maxColumns = widest > available
        ? 1
        : math.min(
            chips.length,
            ((available + _gap) / (widest + _gap)).floor(),
          );
    final rows = (chips.length / maxColumns).ceil();
    final base = chips.length ~/ rows;
    final extra = chips.length % rows;
    final columns = base + (extra == 0 ? 0 : 1);
    final cell = columns == 1
        ? available
        : (available - (columns - 1) * _gap) / columns;
    final cellConstraints = BoxConstraints.tightFor(width: cell);
    var top = 0.0;
    var index = 0;
    for (var row = 0; row < rows; row++) {
      if (row > 0) top += _gap;
      var rowHeight = 0.0;
      final count = base + (row < extra ? 1 : 0);
      final tight = _fillLoneLastRow && row == rows - 1 && count == 1
          ? BoxConstraints.tightFor(width: available)
          : cellConstraints;
      for (var column = 0; column < count; column++) {
        final chip = chips[index++];
        if (dry) {
          rowHeight = math.max(rowHeight, chip.getDryLayout(tight).height);
        } else {
          chip.layout(tight, parentUsesSize: true);
          (chip.parentData! as _PresetData).offset = Offset(
            column * (cell + _gap),
            top,
          );
          rowHeight = math.max(rowHeight, chip.size.height);
        }
      }
      top += rowHeight;
    }
    return limits.constrain(Size(available, top));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _measure(constraints, dry: true);

  @override
  void performLayout() => size = _measure(constraints, dry: false);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
