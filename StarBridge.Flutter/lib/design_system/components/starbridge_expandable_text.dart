import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../interaction/starbridge_action_button.dart';

/// Body text that uses the room it has (user 12-05: "with this much space,
/// why stop?").
///
/// - Natural height (a list row, a card, a scrolling page): up to
///   [collapsedLines] lines; when the text is longer, "Show full text"
///   expands it in place and "Show less" folds it again.
/// - Bounded height ([fitHeight] and a parent that bounds the height, such
///   as `Expanded`): as many lines as fit beside the toggle, never fewer
///   than one; the toggle expands in place, so the parent must allow it to
///   grow (a scroll view) or offer [onOpenDetails] instead.
/// - [onOpenDetails]: the toggle opens the place that already shows the
///   whole text (details page or dialog) rather than expanding in place.
///
/// No toggle appears when the whole text fits. [maxExpandedHeight] caps the
/// expanded text for surfaces with a height limit (the in-game overlay);
/// beyond it the text scrolls inside that height.
class StarBridgeExpandableText extends StatefulWidget {
  const StarBridgeExpandableText(
    this.text, {
    super.key,
    this.style,
    this.collapsedLines = 3,
    this.fitHeight = false,
    this.onOpenDetails,
    this.maxExpandedHeight,
    this.viewportShare,
    this.maxFitLines,
    this.onExpandedChanged,
    this.toggleKey,
    this.textKey,
  });

  final String text;
  final TextStyle? style;
  final int collapsedLines;
  final bool fitHeight;
  final VoidCallback? onOpenDetails;
  final double? maxExpandedHeight;

  /// For a single body on a page (not a repeated row): before folding, the
  /// text may take this share of the window height, so a page with room
  /// shows more than [collapsedLines] (user 12-05). Never fewer lines than
  /// [collapsedLines].
  final double? viewportShare;

  /// With [fitHeight]: text whose whole height fits shows whole (user
  /// 12-05: use the room). When it must be cut, fold at no more than this
  /// many lines even if the room holds more (a notice stays a notice).
  final int? maxFitLines;

  /// Told when the reader expands or folds the text in place, e.g. so a
  /// notice that hides itself after a few seconds stays while being read.
  final ValueChanged<bool>? onExpandedChanged;
  final Key? toggleKey, textKey;

  @override
  State<StarBridgeExpandableText> createState() =>
      _StarBridgeExpandableTextState();
}

class _StarBridgeExpandableTextState extends State<StarBridgeExpandableText> {
  bool _expanded = false;

  void _set(bool expanded) {
    setState(() => _expanded = expanded);
    widget.onExpandedChanged?.call(expanded);
  }

  @override
  void didUpdateWidget(StarBridgeExpandableText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _expanded = false;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Looked up only when a toggle shows: text that fits needs no strings.
      String t(String key) => AppStrings.of(context).text(key);
      Widget text(int? lines) => Text(
        widget.text,
        key: widget.textKey,
        maxLines: lines,
        overflow: lines == null ? null : TextOverflow.ellipsis,
        style: widget.style,
      );
      // The toggle sits where the text lines start: centred under centred
      // text, at the start edge otherwise.
      final centred =
          DefaultTextStyle.of(context).textAlign == TextAlign.center;
      Widget toggle(String label, VoidCallback onPressed) => Align(
        alignment: centred
            ? AlignmentDirectional.center
            : AlignmentDirectional.centerStart,
        child: StarBridgeActionButton(
          controlKey: widget.toggleKey,
          kind: StarBridgeActionKind.quiet,
          onActivate: (_) => onPressed(),
          // Same geometry in every suite, so the measured height holds.
          padding: EdgeInsets.zero,
          minHeight: _toggleMinimum,
          nativeStyle: ButtonStyle(
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            textStyle: WidgetStatePropertyAll(_labelStyle(context)),
            minimumSize: const WidgetStatePropertyAll(Size(0, _toggleMinimum)),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(label),
        ),
      );
      if (_expanded) {
        final collapse = t('common.text.collapse');
        // The cap (and a bounded parent, e.g. a capped notice) covers the
        // whole expanded block, "show less" included.
        final limit = [
          ?widget.maxExpandedHeight,
          if (box.hasBoundedHeight) box.maxHeight,
        ].fold<double?>(null, (a, b) => a == null ? b : math.min(a, b));
        final room = limit == null
            ? null
            : math.max(0.0, limit - _toggleHeight(context, collapse));
        final full = room != null
            ? ConstrainedBox(
                constraints: BoxConstraints(maxHeight: room),
                child: SingleChildScrollView(child: text(null)),
              )
            : text(null);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [full, toggle(collapse, () => _set(false))],
        );
      }
      if (!box.hasBoundedWidth) return text(widget.collapsedLines);
      final style = DefaultTextStyle.of(context).style.merge(widget.style);
      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: box.maxWidth);
      final metrics = painter.computeLineMetrics();
      final needed = painter.height;
      painter.dispose();
      String label() => t('common.text.expand');
      int lines;
      if (widget.fitHeight && box.hasBoundedHeight) {
        if (needed <= box.maxHeight || metrics.isEmpty) return text(null);
        final line = needed / metrics.length;
        final fit = ((box.maxHeight - _toggleHeight(context, label())) / line)
            .floor();
        // Not even one line beside the toggle: the toggle alone still
        // leads to the whole text (expanded, it scrolls in the room left).
        if (fit < 1) {
          return toggle(label(), widget.onOpenDetails ?? () => _set(true));
        }
        lines = math.min(fit, widget.maxFitLines ?? fit);
      } else {
        var allowed = widget.collapsedLines;
        if (widget.viewportShare case final share? when metrics.isNotEmpty) {
          final line = needed / metrics.length;
          final room = MediaQuery.sizeOf(context).height * share;
          allowed = math.max(allowed, (room / line).floor());
        }
        if (metrics.length <= allowed) return text(null);
        lines = allowed;
      }
      if (lines >= metrics.length) return text(null);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          text(lines),
          toggle(label(), widget.onOpenDetails ?? () => _set(true)),
        ],
      );
    },
  );

  static const _toggleMinimum = 32.0;

  /// The label style the button renders with: the text button theme's,
  /// else labelLarge. The button is given this same style, so the measured
  /// and the drawn height agree.
  static TextStyle _labelStyle(BuildContext context) =>
      TextButtonTheme.of(context).style?.textStyle?.resolve(const {}) ??
      Theme.of(context).textTheme.labelLarge ??
      const TextStyle();

  /// The toggle's real height at the current text size.
  static double _toggleHeight(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(_labelStyle(context)),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height > _toggleMinimum ? height : _toggleMinimum;
  }
}
