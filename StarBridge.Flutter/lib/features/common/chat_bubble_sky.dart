import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../design_system/styles/chat_bubble_sky_palette.dart';
import 'chat_bubble_skin.dart';

export '../../design_system/styles/chat_bubble_sky_palette.dart'
    show SkyColors, SkySegment, skyColors;

/// 天色 (D957/D963): each message is painted with the sky of the moment it
/// was sent, on the sender's own clock. Seven parts of the day, clouds and
/// light, the real moon phase, a meteor on shower nights. Everything that
/// moves stays in the strip above the text; clouds and stars under the text
/// are still.

/// The sender's wall clock: the instant moved by the sender's UTC offset.
DateTime skySenderClock(DateTime sentAt, Duration offset) =>
    sentAt.toUtc().add(offset);

SkySegment skySegmentAt(DateTime clock) {
  final h = clock.hour + clock.minute / 60;
  if (h >= 5 && h < 7) return SkySegment.dawn;
  if (h >= 7 && h < 11) return SkySegment.morning;
  if (h >= 11 && h < 14) return SkySegment.noon;
  if (h >= 14 && h < 17) return SkySegment.afternoon;
  if (h >= 17 && h < 19) return SkySegment.dusk;
  if (h >= 19 && h < 22) return SkySegment.evening;
  return SkySegment.night;
}

/// 0 new, 0.5 full: synodic months since the new moon of 2000-01-06 18:14 UTC.
double skyMoonAge(DateTime instant) {
  final days =
      instant.toUtc().difference(DateTime.utc(2000, 1, 6, 18, 14)).inMinutes /
      1440;
  final age = (days / 29.530588) % 1;
  return age < 0 ? age + 1 : age;
}

/// Peak nights of the Quadrantids, Perseids and Geminids, by the sender's date.
bool skyMeteorNight(DateTime clock) => switch ((clock.month, clock.day)) {
  (1, 3 || 4) || (8, 12 || 13) || (12, 13 || 14) => true,
  _ => false,
};

/// Height of the strip above the text where the sun, moon and meteors run.
const skyStrip = 19.0;

/// The 天色 skin for one message. [incoming] bubbles are mirrored toward the
/// avatar by forOther(); the sky is drawn pre-mirrored so east stays left.
ChatBubbleSkin skyBubbleSkin({
  required bool dark,
  required DateTime sentAt,
  required Duration offset,
  required bool incoming,
  required Color timeColor,
}) {
  final clock = skySenderClock(sentAt, offset);
  final segment = skySegmentAt(clock);
  final colors = skyColors(segment, dark);
  final seed = sentAt.millisecondsSinceEpoch ~/ 60000;
  final edge = Color.lerp(colors.bottom, dark ? _white : _black, .08)!;
  return ChatBubbleSkin(
    ownFill: colors.top,
    ownBorder: edge,
    otherFill: colors.top,
    otherBorder: edge,
    timeColor: timeColor,
    radius: 12,
    tailRadius: 4,
    continuedRadius: 8,
    padding: const EdgeInsets.fromLTRB(13, skyStrip, 13, 7),
    plateGradient: (_) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [colors.top, colors.bottom],
    ),
    paintPlate: (canvas, outline, _) => _mirroredIf(
      incoming,
      canvas,
      outline,
      () => _paintSky(canvas, outline, clock, sentAt, colors, dark, seed),
    ),
    motion: ChatBubbleMotionDescription(
      sweepColor: colors.glow ?? colors.cloud ?? _starColor(dark),
      entranceDuration: const Duration(milliseconds: 700),
      flowColor: colors.glow ?? _starColor(dark),
      flowPaint: (canvas, outline, phase) => _mirroredIf(
        incoming,
        canvas,
        outline,
        () => _paintStrip(canvas, outline, clock, colors, dark, seed, phase),
      ),
    ),
  );
}

const _white = SkyPalette.white;
const _black = SkyPalette.black;

Color _starColor(bool dark) =>
    dark ? SkyPalette.starDark : SkyPalette.starLight;

void _mirroredIf(bool on, Canvas canvas, RRect outline, VoidCallback draw) {
  if (!on) return draw();
  final x = outline.outerRect.center.dx;
  canvas
    ..save()
    ..translate(x * 2, 0)
    ..scale(-1, 1);
  draw();
  canvas.restore();
}

/// The still sky under the text: horizon light, noon light, stars, clouds,
/// and the sun or moon in the strip.
void _paintSky(
  Canvas canvas,
  RRect outline,
  DateTime clock,
  DateTime sentAt,
  SkyColors colors,
  bool dark,
  int seed,
) {
  final r = outline.outerRect;
  final segment = skySegmentAt(clock);
  final rnd = math.Random(seed);
  canvas
    ..save()
    ..clipRRect(outline);
  if (colors.glow case final glow?) {
    canvas.drawRect(
      Rect.fromLTRB(r.left - 10, r.bottom - 12, r.right + 10, r.bottom + 8),
      Paint()
        ..color = glow.withValues(alpha: dark ? .28 : .36)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
    );
  }
  if (segment == SkySegment.noon) {
    canvas.drawRect(
      r,
      Paint()
        ..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, [
          _white.withValues(alpha: dark ? .09 : .35),
          _white.withValues(alpha: 0),
        ]),
    );
  }
  if (colors.stars > 0) {
    final count = (r.width * r.height / 260 * colors.stars).round();
    final star = _starColor(dark);
    for (var i = 0; i < count; i++) {
      final p = Offset(
        r.left + rnd.nextDouble() * r.width,
        r.top + 2 + rnd.nextDouble() * (r.height - 4),
      );
      canvas.drawCircle(
        p,
        rnd.nextDouble() < .12 ? 1.0 : .6,
        Paint()..color = star.withValues(alpha: .2 + rnd.nextDouble() * .4),
      );
    }
  }
  if (colors.cloud case final cloud?) {
    final n = math.max(2, (r.width / 120).round());
    for (var i = 0; i < n; i++) {
      final w = 34 + rnd.nextDouble() * 30;
      final y = r.top + r.height * (.4 + rnd.nextDouble() * .45);
      final x = r.left - w * .3 + rnd.nextDouble() * (r.width + w * .3);
      final paint = Paint()
        ..color = cloud.withValues(alpha: dark ? .2 : .7)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, dark ? 4.5 : 3.5);
      for (final (dx, dy, k) in const [
        (0.0, 0.0, .28),
        (.22, -.12, .24),
        (.45, .02, .30),
        (.68, -.06, .2),
      ]) {
        canvas.drawCircle(Offset(x + dx * w, y + dy * w), k * w * .5, paint);
      }
    }
  }
  _paintBody(canvas, r, clock, sentAt, segment, dark);
  canvas.restore();
}

/// Sun from 05:00 to 19:00 and moon after, left (east) to right (west).
Offset _bodyAt(Rect r, DateTime clock) {
  final h = clock.hour + clock.minute / 60;
  final day = h >= 5 && h < 19;
  final arc = (day ? (h - 5) / 14 : ((h - 19 + 24) % 24) / 10).clamp(0.0, 1.0);
  return Offset(
    r.left + 14 + arc * (r.width - 28),
    r.top + 10 - 3 * math.sin(arc * math.pi),
  );
}

bool _daytime(DateTime clock) => clock.hour >= 5 && clock.hour < 19;

void _paintBody(
  Canvas canvas,
  Rect r,
  DateTime clock,
  DateTime sentAt,
  SkySegment segment,
  bool dark,
) {
  final body = _bodyAt(r, clock);
  if (_daytime(clock)) {
    final low = segment == SkySegment.dawn || segment == SkySegment.dusk;
    final sun = low ? SkyPalette.sunLow : SkyPalette.sunHigh;
    canvas
      ..drawCircle(
        body,
        13,
        Paint()
          ..color = sun.withValues(alpha: dark ? .34 : .42)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      )
      ..drawCircle(body, low ? 4.8 : 5.2, Paint()..color = sun);
    return;
  }
  final age = skyMoonAge(sentAt);
  final moon = dark ? SkyPalette.moonDark : SkyPalette.moonLight;
  if ((age - .5).abs() < .035) {
    canvas.drawCircle(
      body,
      13,
      Paint()
        ..color = moon.withValues(alpha: .26)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
  }
  const radius = 5.5;
  canvas.saveLayer(Rect.fromCircle(center: body, radius: radius + 2), Paint());
  canvas.drawCircle(body, radius, Paint()..color = moon);
  final lit = age < .5 ? age * 2 : (1 - age) * 2;
  final side = age < .5 ? -1 : 1;
  canvas
    ..drawCircle(
      body + Offset(side * radius * 2 * lit, 0),
      radius,
      Paint()..blendMode = BlendMode.dstOut,
    )
    ..restore();
}

/// The moving layer, drawn above the bubble: only inside the strip, never
/// over the text. Stars in the strip twinkle, the sun's light breathes, and
/// on shower nights one meteor crosses the strip per cycle.
void _paintStrip(
  Canvas canvas,
  RRect outline,
  DateTime clock,
  SkyColors colors,
  bool dark,
  int seed,
  double phase,
) {
  final r = outline.outerRect;
  final strip = Rect.fromLTRB(r.left, r.top, r.right, r.top + skyStrip - 2);
  canvas
    ..save()
    ..clipRRect(outline)
    ..clipRect(strip);
  if (_daytime(clock)) {
    final breath = .5 + .5 * math.sin(phase * 2 * math.pi);
    canvas.drawCircle(
      _bodyAt(r, clock),
      15,
      Paint()
        ..color = SkyPalette.sunBreath.withValues(alpha: .10 + .10 * breath)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
  }
  if (colors.stars > 0) {
    final rnd = math.Random(seed ^ 0x5bd1);
    final star = _starColor(dark);
    final count = math.max(2, (r.width / 40 * colors.stars).round());
    for (var i = 0; i < count; i++) {
      final p = Offset(
        strip.left + 4 + rnd.nextDouble() * (strip.width - 8),
        strip.top + 2 + rnd.nextDouble() * (strip.height - 4),
      );
      final wave = math.sin((phase + rnd.nextDouble()) * 2 * math.pi);
      canvas.drawCircle(
        p,
        .9,
        Paint()..color = star.withValues(alpha: (.45 + .4 * wave).clamp(0, 1)),
      );
    }
  }
  if (skySegmentAt(clock) == SkySegment.night &&
      skyMeteorNight(clock) &&
      phase > .25 &&
      phase < .55) {
    final k = (phase - .25) / .3;
    final head = Offset(
      r.left + r.width * (.12 + .7 * k),
      strip.top + 3 + (strip.height - 6) * k,
    );
    final tail = head - Offset(34, 7) * (1 - (k - .5).abs());
    canvas.drawLine(
      tail,
      head,
      Paint()
        ..shader = ui.Gradient.linear(tail, head, [
          SkyPalette.clear,
          (dark ? _white : SkyPalette.meteorLight).withValues(alpha: .9),
        ])
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );
  }
  canvas.restore();
}
