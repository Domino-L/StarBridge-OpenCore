import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'organization_activity_strings.dart';
import 'organization_poll.dart';

class PollVoteMark extends CustomPainter {
  const PollVoteMark(this.color, this.dashed);
  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    if (!dashed) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    for (var y = 0.0; y < size.height; y += 8) {
      canvas.drawRect(
        Rect.fromLTWH(0, y, size.width, math.min(4, size.height - y)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(PollVoteMark oldDelegate) =>
      oldDelegate.color != color || oldDelegate.dashed != dashed;
}

class PollNames extends StatefulWidget {
  const PollNames({required this.option, super.key});
  final PollOption option;

  @override
  State<PollNames> createState() => _PollNamesState();
}

class _PollNamesState extends State<PollNames> {
  int _limit = 20;

  @override
  Widget build(BuildContext context) {
    final option = widget.option;
    final locale = Localizations.maybeLocaleOf(context);
    final names = option.displayNames(locale);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(names.take(_limit).join(activityNameSeparator(locale))),
          if (!option.namesComplete)
            Text(activityStringOf(context, 'activity.common.loading')),
          if (names.length > _limit)
            TextButton(
              onPressed: () => setState(() => _limit += 20),
              child: Text(
                activityStringOf(context, 'activity.poll.moreVoters'),
              ),
            ),
        ],
      ),
    );
  }
}
