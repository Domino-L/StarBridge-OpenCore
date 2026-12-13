import 'package:flutter/material.dart';

import '../../design_system/styles/points_redeem_success_palette.dart';

enum PointsRedeemSuccessEffect { nightshade, verdict, nightfall }

class PointsRedeemSuccessMotion {
  const PointsRedeemSuccessMotion(this.effect, this.progress);

  static const durationMs = 2800;
  static const impactMs = 1300.0;
  static const impactEndMs = 1460.0;
  static const settleMs = 1820.0;
  static const contentMs = 2120.0;
  static const _impactStartMs = 1270.0;

  final PointsRedeemSuccessEffect? effect;
  final double progress;

  // AnimationController advances in microseconds. Preserve exact cue times
  // when converting its normalized value back to the timeline.
  double get ms => (progress * durationMs * 1000).round() / 1000;

  double phase(
    double start,
    double end, [
    Curve curve = Curves.easeInOutCubic,
  ]) => curve.transform(((ms - start) / (end - start)).clamp(0.0, 1.0));

  double get impact => effect == null
      ? 0
      : phase(_impactStartMs, impactMs, Curves.easeInCubic) *
            (1 - phase(impactMs, impactEndMs, Curves.easeOutCubic));

  double get scale => 1 + 0.025 * impact;

  double get nightSweep => phase(180, impactMs, Curves.easeInQuad);

  double get nightRimLock => phase(1460, 1700);

  double get nightTrace =>
      phase(180, 340) * (1 - 0.45 * nightRimLock) * (1 - phase(1700, settleMs));

  double get nightArtFlash =>
      ms < impactMs ? 0 : 1 - phase(impactMs, impactEndMs, Curves.easeOutCubic);

  double get verdictArtReveal => phase(impactMs, 1680, Curves.easeOutCubic);

  double get drop => effect == PointsRedeemSuccessEffect.verdict
      ? 4 * impact - 0.75 * phase(1350, 1400) * (1 - phase(1400, impactEndMs))
      : 0;

  Color get scrim {
    const base = PointsRedeemSuccessPalette.scrim;
    if (effect != PointsRedeemSuccessEffect.nightshade) return base;
    final release = phase(impactMs, 1410) * (1 - phase(1460, settleMs));
    return base.withValues(alpha: base.a + 0.14 * impact - 0.04 * release);
  }

  double get contentOpacity => effect == null
      ? 1
      : phase(contentMs, durationMs.toDouble(), Curves.easeOutCubic);
}
