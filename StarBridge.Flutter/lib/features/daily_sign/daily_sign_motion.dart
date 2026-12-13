import 'package:flutter/animation.dart';

import '../../platform/bridge/daily_sign_bridge_models.dart';

const dailySignRarities = [
  'iron',
  'copper',
  'silver',
  'platinum',
  'gold',
  'quantum',
];

int dailySignSeed(String value) {
  // 32-bit portable arithmetic. Fold all 16 hex digits, including leading zeros.
  var seed = 0x811c9dc5;
  for (final digit in value.codeUnits) {
    seed = ((seed ^ digit) * 0x01000193) & 0xffffffff;
  }
  return seed;
}

final class DailySignMotion {
  DailySignMotion(DailySign sign, double force)
    : this._(sign, force.clamp(0.0, 1.0).toDouble(), _cards(sign), null, 0);

  DailySignMotion._(
    this._sign,
    this._force,
    this.cards,
    this._from,
    this._velocity,
  ) : performance = _sign.performance,
      speed = 1.12 - _force * .24;

  static const target = 49;
  static const _brake = Cubic(.08, .58, .15, 1);
  final DailySign _sign;
  final double _force;
  final String? performance;
  final List<String> cards;
  final double speed;
  // Set when the reveal continues a running spin: the first leg starts at
  // [_from] already moving at [_velocity] cards per timeline millisecond.
  final double? _from;
  final double _velocity;

  List<(int, double)> get _stops => switch (performance) {
    'disconnect-30000' => const [(0, 4), (1500, 30), (4700, 30), (5900, 49)],
    'extra-step' => const [
      (300, 4),
      (2900, 48),
      (3300, 48),
      (3450, 47.85),
      (3750, 48),
      (3900, 48),
      (4900, 49),
    ],
    'overshoot' => const [
      (300, 4),
      (2800, 47),
      (3600, 55),
      (3850, 55.15),
      (5900, 49),
    ],
    _ => const [(300, 4), (3000, 49)],
  };

  // A continued reveal skips the idle lead-in before the strip first moves.
  int get _lead => _from == null ? 0 : _stops.first.$1;
  int get _stop => switch (performance) {
    'disconnect-30000' || 'overshoot' => 6050,
    'extra-step' => 5050,
    _ => 3050,
  };
  int get _reveal => _stop + 650;
  int get stopAt => _stop - _lead;
  int get revealAt => _reveal - _lead;
  int get endAt => revealAt + (performance == 'half-reveal' ? 2260 : 300);
  Duration get duration => Duration(milliseconds: (endAt * speed).round());

  /// The same committed result, continuing a spin that is at [position] and
  /// rolling at [rollSpeed] cards per real millisecond.
  ///
  /// The strip keeps the spin's cards (only the result and its seeded hint
  /// neighbour change, out of sight), and the first leg starts at the spin's
  /// speed so the hand-off has no jump. Positions repeat every
  /// [DailySignSpin.period] cards, so the start can move one period back when
  /// that lets the first leg ease out without speeding up first.
  DailySignMotion continueFrom(
    DailySignSpin spin,
    double position,
    double rollSpeed,
  ) {
    final stops = _stops;
    final span = (stops[1].$1 - stops[0].$1).toDouble();
    final end = stops[1].$2;
    var velocity = rollSpeed * speed;
    double fit(double from) => ((end - from) - velocity * span / 2).abs();
    var from = position;
    final earlier = position - DailySignSpin.period;
    if (earlier >= 0 && fit(earlier) < fit(from)) from = earlier;
    // Never start faster than the leg can absorb without passing its stop.
    velocity = velocity.clamp(0.0, 3 * (end - from) / span).toDouble();
    return DailySignMotion._(
      _sign,
      _force,
      _cards(_sign, base: spin.cards),
      from,
      velocity,
    );
  }

  DailySignFrame at(double progress) {
    final t = progress.clamp(0.0, 1.0) * endAt + _lead;
    final position = _path(t, _stops, _from, _velocity);
    final edge = ((t - _reveal) / 112).clamp(0.0, 1.0);
    final cut = t - _reveal - 60;
    final engraving = performance == 'half-reveal'
        ? (cut < 200
              ? .5 * (cut / 200).clamp(0.0, 1.0)
              : .5 + .5 * ((cut - 2000) / 180).clamp(0.0, 1.0))
        : (cut / 200).clamp(0.0, 1.0);
    return DailySignFrame(
      position: position,
      stopped: t >= _stop,
      disconnected: performance == 'disconnect-30000' && t >= 1650 && t < 4000,
      reconnecting: performance == 'disconnect-30000' && t >= 4000 && t < 6000,
      edge: edge,
      engraving: engraving,
    );
  }

  static double _path(
    double time,
    List<(int, double)> stops,
    double? from,
    double velocity,
  ) {
    if (time <= stops.first.$1) return from ?? stops.first.$2;
    for (var i = 1; i < stops.length; i++) {
      final (start, origin) = stops[i - 1];
      final (end, to) = stops[i];
      if (time <= end) {
        final u = (time - start) / (end - start);
        if (i == 1 && from != null) {
          // Cubic Hermite: leaves at the spin's speed, arrives at rest.
          final span = (end - start).toDouble();
          return (2 * u * u * u - 3 * u * u + 1) * from +
              (u * u * u - 2 * u * u + u) * velocity * span +
              (-2 * u * u * u + 3 * u * u) * to;
        }
        return origin + (to - origin) * _brake.transform(u);
      }
    }
    return stops.last.$2;
  }

  static List<String> _cards(DailySign sign, {List<String>? base}) {
    var state = dailySignSeed(sign.seed ?? sign.id);
    int next(int modulus) {
      state = (1664525 * state + 1013904223) & 0xffffffff;
      return (state >> 8) % modulus;
    }

    const weights = [40, 29, 15, 10, 4, 2];
    String filler() {
      var n = next(100);
      for (var index = 0; index < weights.length; index++) {
        n -= weights[index];
        if (n < 0) return dailySignRarities[index];
      }
      return 'iron';
    }

    final rarity = sign.rarity ?? 'iron';
    final rank = dailySignRarities.indexOf(rarity);
    final hint = next(100);
    final side = next(2) == 0 ? -1 : 1;
    final cards = base == null
        ? List.generate(60, (_) => filler())
        : List.of(base);
    cards[target] = rarity;
    final hintRank = hint < 10
        ? 5
        : hint < 20
        ? 4
        : -1;
    if (rank >= 0 && hintRank > rank) {
      cards[target + side] = dailySignRarities[hintRank];
    }
    return List.unmodifiable(cards);
  }
}

final class DailySignFrame {
  const DailySignFrame({
    required this.position,
    required this.stopped,
    required this.disconnected,
    required this.reconnecting,
    required this.edge,
    required this.engraving,
  });

  /// A strip that is only moving: no result, no staged performance.
  const DailySignFrame.rolling(this.position)
    : stopped = false,
      disconnected = false,
      reconnecting = false,
      edge = 0,
      engraving = 0;
  final double position, edge, engraving;
  final bool stopped, disconnected, reconnecting;
}

/// The open-ended roll that runs while the draw request is in flight.
///
/// It speeds up from rest, then rolls at a constant speed for as long as the
/// host takes. Cards repeat every [period] up to [_repeatUntil], and the
/// position wraps inside that range, so the roll never runs out of cards and
/// never jumps. A reveal hands off from here with [DailySignMotion.continueFrom].
final class DailySignSpin {
  DailySignSpin({required this.start, List<String>? cards})
    : cards = cards ?? _defaultCards;

  static const period = 12;
  static const velocity = .02; // cards per millisecond at full roll
  static const spinUp = 360; // milliseconds from rest to full roll
  static const minimum = Duration(milliseconds: 1200);
  static const slowAfter = Duration(seconds: 8);
  static const _repeatUntil = 44;
  // The first seven match the resting strip, so the roll starts in place.
  static const _period = [
    'iron',
    'copper',
    'iron',
    'silver',
    'iron',
    'quantum',
    'platinum',
    'copper',
    'iron',
    'silver',
    'iron',
    'copper',
  ];
  static const _tail = [
    'silver',
    'iron',
    'copper',
    'iron',
    'platinum',
    'iron',
    'copper',
    'silver',
    'iron',
    'iron',
    'copper',
    'gold',
    'iron',
    'silver',
    'copper',
    'iron',
  ];
  static final List<String> _defaultCards = List.unmodifiable([
    for (var i = 0; i < _repeatUntil; i++) _period[i % period],
    ..._tail,
  ]);

  final double start;
  final List<String> cards;

  double velocityAt(int ms) =>
      ms <= 0 ? 0 : velocity * (ms < spinUp ? ms / spinUp : 1);

  double _travel(int ms) {
    if (ms <= 0) return 0;
    if (ms < spinUp) return velocity * ms * ms / (2 * spinUp);
    return velocity * (ms - spinUp / 2);
  }

  double positionAt(int ms) => _wrap(start + _travel(ms));

  static double _wrap(double raw) {
    const top = 2.0 * period;
    if (raw < top) return raw;
    return period + (raw - period) % period;
  }

  /// Slows from [ms] to a stop centred on a card, for a failed draw.
  ///
  /// At full roll it eases out at the roll's own speed; a near-standstill
  /// strip is not allowed to creep for long to reach the next card.
  DailySignSettle settle(int ms) {
    final from = positionAt(ms);
    final speed = velocityAt(ms);
    final to = (from + speed * 350).ceilToDouble();
    final distance = to - from;
    final duration = speed <= 0 || distance <= 0
        ? 0
        : (2 * distance / speed).round();
    return DailySignSettle(from, to, duration.clamp(0, 800));
  }
}

final class DailySignSettle {
  const DailySignSettle(this.from, this.to, this.duration);
  final double from, to;
  final int duration;

  double at(int ms) {
    if (duration <= 0 || ms >= duration) return to;
    final u = ms / duration;
    return from + (to - from) * (1 - (1 - u) * (1 - u));
  }
}
