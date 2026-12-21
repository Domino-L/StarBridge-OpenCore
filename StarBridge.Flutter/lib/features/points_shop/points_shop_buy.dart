import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'points_shop_presentation.dart';

class PointsOfferTiming extends StatefulWidget {
  const PointsOfferTiming({
    required this.period,
    required this.end,
    required this.now,
    this.style,
    super.key,
  });

  final String period;
  final DateTime? end;
  final DateTime Function() now;
  final TextStyle? style;

  @override
  State<PointsOfferTiming> createState() => _PointsOfferTimingState();
}

class _PointsOfferTimingState extends State<PointsOfferTiming> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant PointsOfferTiming oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.end != oldWidget.end || widget.now != oldWidget.now) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final remaining = widget.end?.difference(widget.now()) ?? Duration.zero;
    if (remaining <= Duration.zero) return;
    const minute = Duration(minutes: 1);
    _timer = Timer(remaining < minute ? remaining : minute, () {
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String? _countdown(BuildContext context) {
    final remaining = widget.end?.difference(widget.now()) ?? Duration.zero;
    if (remaining <= Duration.zero) return null;
    final (key, values) = switch (remaining) {
      _ when remaining.inDays > 0 => (
        'discountDaysHours',
        {'days': remaining.inDays, 'hours': remaining.inHours % 24},
      ),
      _ when remaining.inHours > 0 => (
        'discountHoursMinutes',
        {'hours': remaining.inHours, 'minutes': remaining.inMinutes % 60},
      ),
      _ => ('discountMinutes', {'minutes': math.max(1, remaining.inMinutes)}),
    };
    return shopText(context, key, values);
  }

  @override
  Widget build(BuildContext context) {
    final countdown = _countdown(context);
    return Text(
      [widget.period, ?countdown].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
  }
}
