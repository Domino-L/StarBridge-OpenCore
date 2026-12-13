import '../../platform/bridge/daily_sign_bridge_models.dart';

typedef DailySignCopy = String Function(String cn, String tw, String en);

// Citizen-points wording (D192). The rule is cumulative: never call the
// every-7-draws bonus a streak. Amounts always come from the server reply.

/// Short label after the fortune on the home card.
String dailySignPointsBadge(DailySignPoints points, DailySignCopy copy) => [
  '+${points.base}',
  if (points.bonus > 0)
    copy(
      '· 满 7 次 +${points.bonus}',
      '· 滿 7 次 +${points.bonus}',
      '· 7 draws +${points.bonus}',
    ),
  copy('公民点数', '公民點數', 'Citizen points'),
  if (points.pending) copy('· 稍后到账', '· 稍後到帳', '· arriving soon'),
].join(' ');

/// Section label in the full sign.
String dailySignPointsTitle(DailySignCopy copy) =>
    copy('公民点数', '公民點數', 'Citizen points');

/// Small note under the total in the full sign, or null when there is none.
String? dailySignPointsNote(DailySignPoints points, DailySignCopy copy) {
  final parts = [
    if (points.bonus > 0)
      copy(
        '本签 +${points.base} · 累计满 7 次奖励 +${points.bonus}',
        '本籤 +${points.base} · 累計滿 7 次獎勵 +${points.bonus}',
        'This sign +${points.base} · Every 7 draws +${points.bonus}',
      ),
    if (points.pending) copy('稍后到账', '稍後到帳', 'Arriving soon'),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}
