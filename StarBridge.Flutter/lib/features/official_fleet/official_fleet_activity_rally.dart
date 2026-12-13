import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_activity_copy.dart';
import '../common/organization_activity_layout.dart';
import 'official_fleet_rally.dart';

class OfficialFleetActivityRally extends StatelessWidget {
  const OfficialFleetActivityRally({
    required this.rally,
    required this.now,
    required this.actions,
    super.key,
  });
  final OfficialFleetRally rally;
  final DateTime now;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final strings = AppStrings.of(context);
    final pending = rally.pending;
    String count(int people, String state) =>
        '${strings.text('officialFleet.command.count').replaceAll('{count}', '$people')} '
        '${strings.text('officialFleet.rally.$state')}';
    final age = math.max(0, now.difference(rally.startedAt).inMinutes);
    final elapsed = activityText(
      context,
      'minutesAgo',
    ).replaceAll('{count}', '$age');
    final metadata = [
      activityText(context, 'rally'),
      ?rally.starterName,
      elapsed,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final minutes = rally.minutesLeft(now);
        final size = OrganizationActivitySizing.isCompact(context)
            ? 100.0
            : 150.0;
        final fraction = (minutes / rally.minutes).clamp(0.0, 1.0);
        final digits = TextStyle(
          fontSize: size,
          height: 1,
          fontFamily: 'Rajdhani',
          fontWeight: FontWeight.w700,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              metadata.join(' · '),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            Text(
              rally.text,
              key: const Key('official-fleet-rally-text-shown'),
              style: TextStyle(
                fontSize: 44,
                height: 1.1,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            Wrap(
              spacing: 20,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Transform(
                  transform: Matrix4.skewX(-math.pi / 20),
                  alignment: Alignment.center,
                  child: Stack(
                    children: [
                      Text(
                        '$minutes',
                        style: digits.copyWith(
                          foreground: Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = 2.5
                            ..color = colors.textPrimary,
                        ),
                      ),
                      ClipRect(
                        clipper: _CountdownFill(fraction),
                        child: ExcludeSemantics(
                          child: Text(
                            '$minutes',
                            style: digits.copyWith(color: colors.accent),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(activityText(context, 'minutesToClose')),
                    Text(
                      '${count(rally.coming, 'coming')} · ${count(rally.cannot, 'cannot')}',
                    ),
                  ],
                ),
              ],
            ),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
            if (pending != null) ...[
              const SizedBox(height: 12),
              Semantics(
                label: count(pending, 'pending'),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final (number, state) in [
                      (rally.coming, 1),
                      (rally.cannot, -1),
                      (pending, 0),
                    ])
                      for (var i = 0; i < number; i++)
                        SizedBox(
                          width: 12,
                          height: 22,
                          child: CustomPaint(
                            painter: _RallyCell(
                              state,
                              colors.stateAccent,
                              colors.textSecondary,
                            ),
                          ),
                        ),
                  ],
                ),
              ),
              Text(
                count(pending, 'pending'),
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CountdownFill extends CustomClipper<Rect> {
  const _CountdownFill(this.fraction);
  final double fraction;
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, size.height * (1 - fraction), size.width, size.height);
  @override
  bool shouldReclip(_CountdownFill oldClipper) =>
      oldClipper.fraction != fraction;
}

class _RallyCell extends CustomPainter {
  const _RallyCell(this.state, this.accent, this.edge);
  final int state;
  final Color accent, edge;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(.5);
    final paint = Paint()..color = state == 1 ? accent : edge;
    if (state != 1) paint.style = PaintingStyle.stroke;
    canvas.drawRect(rect, paint);
    if (state == -1) canvas.drawLine(rect.topLeft, rect.bottomRight, paint);
  }

  @override
  bool shouldRepaint(_RallyCell oldDelegate) =>
      state != oldDelegate.state ||
      accent != oldDelegate.accent ||
      edge != oldDelegate.edge;
}
