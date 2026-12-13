import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

/// How a menu row reads. [danger] is for actions that remove, block, cancel
/// or otherwise cannot be taken back; such rows sit in the last group and
/// their label ends with "…" because they always ask for confirmation.
enum StarBridgeMenuTone { normal, danger }

/// A flat action menu row. Identity survives insertion/reordering; the caller
/// owns enabled/selected values and the business result, including failures.
@immutable
class StarBridgeMenuEntry {
  const StarBridgeMenuEntry({
    required this.id,
    required this.label,
    required this.child,
    this.onActivate,
    this.selected,
    this.controlKey,
    this.tone = StarBridgeMenuTone.normal,
    this.group,
    this.shortcut,
    this.disabledReason,
  });
  final Object id;
  final String label;
  final Widget child;
  final ValueChanged<InteractionSource>? onActivate;
  final bool? selected;

  /// Optional original render identity; the stable action/focus id stays [id].
  final Key? controlKey;

  /// Danger rows are drawn in the danger colour while they are enabled.
  final StarBridgeMenuTone tone;

  /// Rows with different groups are separated by a divider. Null everywhere
  /// (the default) draws no divider, so existing menus look the same. A row
  /// hidden by its caller simply drops out; the boundaries stay correct.
  final Object? group;

  /// A trailing keyboard hint such as "Ctrl+C". Display only: the menu does
  /// not bind it.
  final String? shortcut;

  /// Why a row without [onActivate] cannot be used right now. Shown at the
  /// trailing edge in place of [shortcut] and read by screen readers.
  final String? disabledReason;

  bool get decorated =>
      tone != StarBridgeMenuTone.normal ||
      shortcut != null ||
      disabledReason != null;

  /// The same row with a different activation (null disables it). Wrappers
  /// such as the overlay popup use this so no field is lost on the way.
  StarBridgeMenuEntry withActivation(
    ValueChanged<InteractionSource>? onActivate,
  ) => StarBridgeMenuEntry(
    id: id,
    label: label,
    child: child,
    onActivate: onActivate,
    selected: selected,
    controlKey: controlKey,
    tone: tone,
    group: group,
    shortcut: shortcut,
    disabledReason: disabledReason,
  );
}
