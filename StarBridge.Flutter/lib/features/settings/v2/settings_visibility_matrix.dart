import 'package:flutter/material.dart';

import '../../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';

/// State of one cell of the 谁能看到什么 grid.
enum VisibilityCell {
  on,
  off,

  /// Saving; shows the new value greyed until the server confirms.
  pending,

  /// Not offered for this audience (e.g. 主舰队 not open yet).
  unavailable,
}

/// "Who can see what": one row per kind of information, one column per
/// audience (好友 / 房间 / 主舰队 / 组织). Sits inside a SettingsGroup.
class SettingsVisibilityMatrix extends StatelessWidget {
  const SettingsVisibilityMatrix({
    required this.columns,
    required this.rows,
    required this.cell,
    required this.onChanged,
    this.pendingValue,
    this.semanticCell,
    super.key,
  });

  /// Audience headings, already localized.
  final List<String> columns;

  /// (id, localized label) per information kind.
  final List<(String id, String label)> rows;
  final VisibilityCell Function(String rowId, int column) cell;

  /// Value drawn for a pending cell (the value being saved).
  final bool Function(String rowId, int column)? pendingValue;
  final void Function(String rowId, int column, bool value)? onChanged;

  /// Screen reader label for a cell, e.g. "好友 · 当前位置".
  final String Function(String rowId, int column)? semanticCell;

  static const _columnWidth = 76.0;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final heading = theme.textTheme.bodySmall?.copyWith(
      color: tokens.colors.textSecondary,
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.space.md,
        tokens.space.sm,
        tokens.space.md,
        tokens.space.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Spacer(),
              for (var column = 0; column < columns.length; column++)
                SizedBox(
                  width: _columnWidth,
                  child: Text(
                    columns[column],
                    textAlign: TextAlign.center,
                    // A column nobody can set yet reads as disabled.
                    style: _columnUnavailable(column)
                        ? heading?.copyWith(color: tokens.colors.textDisabled)
                        : heading,
                  ),
                ),
            ],
          ),
          for (final (id, label) in rows)
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(
                children: [
                  Expanded(
                    child: Text(label, style: theme.textTheme.bodyMedium),
                  ),
                  for (var column = 0; column < columns.length; column++)
                    SizedBox(
                      width: _columnWidth,
                      child: Center(child: _cell(context, id, column)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, String id, int column) {
    final state = cell(id, column);
    final change = onChanged;
    final value = switch (state) {
      VisibilityCell.on => true,
      VisibilityCell.off || VisibilityCell.unavailable => false,
      VisibilityCell.pending => pendingValue?.call(id, column) ?? false,
    };
    final interactive =
        change != null &&
        state != VisibilityCell.pending &&
        state != VisibilityCell.unavailable;
    // The cell is only the box; the row label and column heading say what
    // it is, and the screen reader label joins them.
    final box = StarBridgeCheckboxTile(
      controlKey: Key('visibility-$id-$column'),
      label: semanticCell?.call(id, column) ?? id,
      value: value,
      onChanged: interactive ? (next) => change(id, column, next) : null,
      rowBuilder: (control) => control,
    );
    // Unavailable boxes must not look like empty, clickable ones.
    return state == VisibilityCell.unavailable
        ? Opacity(
            key: Key('visibility-$id-$column-unavailable'),
            opacity: unavailableOpacity,
            child: box,
          )
        : box;
  }

  /// Opacity of a box that cannot be set (D-review 12-11: clearly greyed).
  static const unavailableOpacity = 0.32;

  bool _columnUnavailable(int column) =>
      rows.isNotEmpty &&
      rows.every((row) => cell(row.$1, column) == VisibilityCell.unavailable);
}
