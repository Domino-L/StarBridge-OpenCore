import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../tokens/starbridge_tokens.dart';
import 'starbridge_action_button.dart';
import 'starbridge_activation_origin.dart';
import 'starbridge_compact_select.dart';
import 'starbridge_field_frame.dart';

/// Localized words of the pagination bar. `pageOf` uses {n} and {total};
/// `page` (total unknown) uses {n}.
@immutable
class StarBridgePaginationLabels {
  const StarBridgePaginationLabels({
    required this.first,
    required this.previous,
    required this.next,
    required this.page,
    required this.pageOf,
    required this.pageNumber,
    required this.jump,
    required this.pageSize,
  });

  final String first, previous, next, page, pageOf, pageNumber, jump;
  final String pageSize;
}

/// The one pagination bar (D791): [first] [previous] 第 n / total 页 [next]
/// [page no.] [jump]  每页 [size ▾]. Every part is optional: leave its
/// callback null and it is not shown (previous / next stay, greyed, while
/// the other one is live so the bar does not shift).
///
/// Wraps onto a second line when narrow. [namespace] prefixes the control
/// keys: `<namespace>-previous-page`, `-next-page`, `-first-page`,
/// `-jump-input`, `-jump`, `-page-size`.
class StarBridgePaginationBar extends StatefulWidget {
  const StarBridgePaginationBar({
    required this.namespace,
    required this.labels,
    this.page,
    this.totalPages,
    this.onFirst,
    this.onPrevious,
    this.onNext,
    this.onJump,
    this.pageSize,
    this.pageSizes = const [],
    this.onPageSize,
    this.enabled = true,
    this.buttonStyle,
    this.decorateField,
    super.key,
  });

  final String namespace;
  final StarBridgePaginationLabels labels;
  final int? page, totalPages, pageSize;
  final VoidCallback? onFirst, onPrevious, onNext;
  final ValueChanged<int>? onJump, onPageSize;
  final List<int> pageSizes;
  final bool enabled;

  /// Surface skin hooks (e.g. organization holo); defaults are standard.
  final ButtonStyle? buttonStyle;
  final InputDecoration Function(InputDecoration base)? decorateField;

  @override
  State<StarBridgePaginationBar> createState() =>
      _StarBridgePaginationBarState();
}

class _StarBridgePaginationBarState extends State<StarBridgePaginationBar> {
  final _jump = TextEditingController();

  @override
  void dispose() {
    _jump.dispose();
    super.dispose();
  }

  void _go() {
    final w = widget;
    if (!w.enabled) return;
    final page = int.tryParse(_jump.text.trim());
    if (page == null || page < 1) return;
    if (w.totalPages != null && page > w.totalPages!) return;
    w.onJump?.call(page);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final l = w.labels;
    final tokens = context.tokens;
    final enabled = w.enabled;
    final ns = w.namespace;
    final navigation = w.onPrevious != null || w.onNext != null;
    final sizes = w.onPageSize != null && w.pageSizes.isNotEmpty;
    if (w.page == null && !navigation && w.onFirst == null && !sizes) {
      return const SizedBox.shrink();
    }
    Widget button(String id, String label, VoidCallback? action) =>
        StarBridgeActionButton(
          controlKey: Key('$ns-$id'),
          nativeStyle: w.buttonStyle,
          onActivate: action == null || !enabled ? null : (_) => action(),
          child: Text(label),
        );
    final base = InputDecoration(hintText: l.pageNumber);
    return Wrap(
      spacing: tokens.space.sm,
      runSpacing: tokens.space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (w.onFirst != null) button('first-page', l.first, w.onFirst),
        if (navigation) button('previous-page', l.previous, w.onPrevious),
        if (w.page case final page?)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tokens.space.xs),
            child: Text(
              (w.totalPages == null ? l.page : l.pageOf)
                  .replaceAll('{n}', '$page')
                  .replaceAll('{total}', '${w.totalPages}'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        if (navigation) button('next-page', l.next, w.onNext),
        if (w.onJump != null) ...[
          SizedBox(
            width: 72,
            child: StarBridgeFieldFrame(
              enabled: enabled,
              builder: (_, focus) => TextField(
                key: Key('$ns-jump-input'),
                controller: _jump,
                enabled: enabled,
                focusNode: focus,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                decoration: w.decorateField?.call(base) ?? base,
                onSubmitted: (_) => unawaited(
                  runStarBridgeActivation<void>(
                    InteractionSource.keyboard,
                    _go,
                  ),
                ),
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            ),
          ),
          button('jump', l.jump, _go),
        ],
        if (sizes)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l.pageSize),
              SizedBox(width: tokens.space.sm),
              StarBridgeCompactSelect<int>(
                identity: '$ns-page-size',
                controlKey: Key('$ns-page-size'),
                semanticLabel: l.pageSize,
                value: w.pageSize,
                options: [
                  for (final size in w.pageSizes)
                    StarBridgeSelectOption(value: size, label: '$size'),
                ],
                onSelected: enabled ? (value, _) => w.onPageSize!(value) : null,
              ),
            ],
          ),
      ],
    );
  }
}
