import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/runtime/frame_governor.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

class MarketStillChanges extends InheritedWidget {
  const MarketStillChanges({
    required this.still,
    required super.child,
    super.key,
  });
  final bool still;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MarketStillChanges>()?.still ==
      true;

  @override
  bool updateShouldNotify(MarketStillChanges oldWidget) =>
      still != oldWidget.still;
}

bool marketAnimateChanges(BuildContext context) =>
    TickerMode.valuesOf(context).enabled &&
    !MarketStillChanges.of(context) &&
    !resolveStarBridgeInteraction(context).reduceMotion &&
    !lightVisuals().value &&
    decorativeMotion().value;

/// Text stays a single label for accessibility. Numeric labels roll only their
/// changed positions, from the right; ordinary labels push up in two phases.
class MarketChangeText extends StatefulWidget {
  const MarketChangeText(
    this.text, {
    this.style,
    this.numeric = false,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.softWrap,
    this.settledLabel,
    super.key,
  });
  final String text;
  final TextStyle? style;
  final bool numeric;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final bool? softWrap;
  final WidgetBuilder? settledLabel;

  @override
  State<MarketChangeText> createState() => _MarketChangeTextState();
}

class _MarketChangeTextState extends State<MarketChangeText>
    with SingleTickerProviderStateMixin {
  static const _digitTime = 240;
  static const _stagger = 18;
  static const _outTime = 110;
  static const _inTime = 150;
  static final _number = RegExp(r'-?\d(?:[\d,.]*\d)?');
  late final AnimationController _time = AnimationController(vsync: this);
  late String _old = widget.text;
  TextStyle? _oldStyle;
  List<(String, String)>? _parts;

  @override
  void initState() {
    super.initState();
    lightVisuals().addListener(_policyChanged);
    decorativeMotion().addListener(_policyChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _policyChanged();
  }

  void _policyChanged() {
    if (_time.isAnimating && !marketAnimateChanges(context)) _time.value = 1;
  }

  @override
  void didUpdateWidget(MarketChangeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    _old = oldWidget.text;
    _oldStyle = oldWidget.style;
    _parts = widget.numeric ? _numericParts(_old, widget.text) : null;
    final parts = _parts;
    var duration = _outTime + _inTime;
    if (parts != null) {
      var lastChanged = 0;
      for (final (before, next) in parts) {
        if (before == next) continue;
        final slots = math.max(before.length, next.length);
        final last =
            Iterable<int>.generate(slots)
                .where((i) => _fromRight(before, i) != _fromRight(next, i))
                .lastOrNull ??
            0;
        lastChanged = math.max(lastChanged, last);
      }
      duration = _digitTime + lastChanged * _stagger;
    }
    if (marketAnimateChanges(context)) {
      _time.duration = Duration(milliseconds: duration);
      _time.forward(from: 0);
    } else {
      _time.value = 1;
    }
  }

  static List<(String, String)>? _numericParts(String before, String after) {
    final a = _number.allMatches(before).toList(),
        b = _number.allMatches(after).toList();
    if (a.isEmpty || a.length != b.length) return null;
    final parts = <(String, String)>[];
    var endA = 0, endB = 0;
    for (final (index, first) in a.indexed) {
      final second = b[index];
      final separator = before.substring(endA, first.start);
      if (separator != after.substring(endB, second.start)) return null;
      if (separator.isNotEmpty) parts.add((separator, separator));
      parts.add((first[0]!, second[0]!));
      endA = first.end;
      endB = second.end;
    }
    final suffix = before.substring(endA);
    if (suffix != after.substring(endB)) return null;
    if (suffix.isNotEmpty) parts.add((suffix, suffix));
    return parts;
  }

  static String _fromRight(String value, int index) =>
      index < value.length ? value[value.length - 1 - index] : '';

  @override
  void dispose() {
    lightVisuals().removeListener(_policyChanged);
    decorativeMotion().removeListener(_policyChanged);
    _time.dispose();
    super.dispose();
  }

  Widget _label(String content, TextStyle? style) => Text(
    content,
    style: style,
    maxLines: widget.maxLines,
    overflow: widget.overflow,
    textAlign: widget.textAlign,
    softWrap: widget.softWrap,
  );

  @override
  Widget build(BuildContext context) {
    final motion = context.tokens.motion;
    return AnimatedBuilder(
      animation: _time,
      builder: (context, _) {
        if (!_time.isAnimating || !marketAnimateChanges(context)) {
          return widget.settledLabel?.call(context) ??
              _label(widget.text, widget.style);
        }
        final millis = _time.value * _time.duration!.inMilliseconds;
        final parts = _parts;
        return Semantics(
          label: widget.text,
          child: ExcludeSemantics(
            child: parts == null
                ? _push(millis, motion.exitCurve, motion.enterCurve)
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: widget.textAlign == TextAlign.right
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (before, next) in parts)
                          if (before == next)
                            Text(next, style: widget.style)
                          else
                            _roll(
                              context,
                              before,
                              next,
                              millis,
                              motion.enterCurve,
                            ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _push(double millis, Curve exit, Curve enter) {
    final leaving = millis < _outTime;
    final progress = leaving
        ? exit.transform(millis / _outTime)
        : enter.transform(((millis - _outTime) / _inTime).clamp(0, 1));
    return Transform.translate(
      offset: Offset(0, leaving ? -6 * progress : 6 * (1 - progress)),
      child: Opacity(
        opacity: (leaving ? 1 - progress : progress).clamp(0, 1),
        child: _label(
          leaving ? _old : widget.text,
          TextStyle.lerp(_oldStyle, widget.style, (millis / 200).clamp(0, 1)),
        ),
      ),
    );
  }

  Widget _roll(
    BuildContext context,
    String before,
    String next,
    double millis,
    Curve curve,
  ) {
    double value(String text) => double.tryParse(text.replaceAll(',', '')) ?? 0;
    final up = value(next) >= value(before);
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final glyphs = <String, Size>{};
    Size measure(String text) => glyphs.putIfAbsent(text, () {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    });
    final height = measure('0').height;
    Widget slot(int index) {
      final old = _fromRight(before, index), digit = _fromRight(next, index);
      if (old == digit) return Text(digit, style: style);
      final p = curve
          .transform(((millis - index * _stagger) / _digitTime).clamp(0, 1))
          .clamp(0.0, 1.0);
      final width = measure(old).width * (1 - p) + measure(digit).width * p;
      final direction = up ? -1 : 1;
      Widget glyph(String char, double offset, double alpha) => Positioned(
        right: 0,
        top: offset * height,
        child: Opacity(
          opacity: alpha,
          child: Text(char, style: style),
        ),
      );
      return ClipRect(
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (old.isNotEmpty) glyph(old, direction * p, 1 - p),
              if (digit.isNotEmpty) glyph(digit, -direction * (1 - p), p),
            ],
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.ltr,
      children: [
        for (var i = math.max(before.length, next.length) - 1; i >= 0; i--)
          slot(i),
      ],
    );
  }
}
