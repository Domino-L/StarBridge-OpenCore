import 'dart:ui' show Size;

import 'points_coin_mark.dart';
import 'starbridge_icons_v2_spec.dart';

// StarBridge graphic-design award-cup geometry, selected by the user.
// Retains the delivered 24-unit coordinates and compact-detail rule.
final List<IconSpec> achievementIconsV2 = [
  IconSpec('squadLeader', '小队队长', iconGroups[3], ['SB.squadLeader'], (g) {
    g.fp([
      12, 2, 15, 8.5, 22, 9.5, 17, 14.5, 18.2, 21,
      12, 17.7, 5.8, 21, 7, 14.5, 2, 9.5, 9, 8.5,
    ]);
  }),
  IconSpec('achievement', '成就中心', iconGroups[0], ['SB.achievement'], (g) {
    g.p([6.83, 5.7, 3, 5.7, 3, 8.6, 5.2, 10.8, 7.6, 10.8]);
    g.p([17.17, 5.7, 21, 5.7, 21, 8.6, 18.8, 10.8, 16.4, 10.8]);
    g.p([
      6.5,
      3.5,
      17.5,
      3.5,
      16.4,
      10.8,
      13.8,
      13.5,
      10.2,
      13.5,
      7.6,
      10.8,
    ], close: true);
    g.l(12, 13.5, 12, 18.8);
    g.fp([9.5, 18, 14.5, 18, 16.5, 21, 7.5, 21]);
    if (g.fine) g.spark(12, 8.1, 2.45, ry: 2.65, waist: 0.6);
  }, note: '星芒奖杯；小尺寸省略杯内星芒'),
  IconSpec('celebration', '庆祝外观', iconGroups[0], ['SB.celebration'], (g) {
    g.spark(10, 14, 6);
    g.spark(18.5, 6, 3);
    if (g.fine) g.spark(19, 17, 2);
  }),
  IconSpec('points', '公民点数', iconGroups[0], ['SB.points'], (g) {
    paintPointsCoinMark(g.canvas, const Size.square(24), g.fill.color);
  }),
];
