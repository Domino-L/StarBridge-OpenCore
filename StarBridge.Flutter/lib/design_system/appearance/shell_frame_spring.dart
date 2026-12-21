import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../styles/holiday_spring_palette.dart';
import 'holiday_decoration_limits.dart';
import 'shell_frame_fireworks.dart';
import 'shell_frame_spring_plum.dart';

/// 春节外框（D877）：顶栏一枝梅和两盏小灯笼，侧栏鞭炮、梅枝和大灯笼，远处几样
/// 虚的拉出远近。版式是定好的，不随启动变化；画一次缓存成图，没有动画和定时器。
///
/// 按逻辑像素摆放，不随窗口放大：侧栏宽度是固定的，跟着窗口放大就会被内容区
/// 切掉。侧栏下半那一组贴着窗口底边。侧栏收起时换一套窄版，不让大件只露一半。
class ShellFrameSpringPainter extends CustomPainter {
  const ShellFrameSpringPainter({
    required this.dark,
    required this.collapsed,
    required this.cache,
    this.devicePixelRatio = 1,
  });

  /// 侧栏比它窄就用收起的版式。
  static const collapsedBelowWidth = 150.0;

  /// 下半组的坐标是照这个窗口高度定的。
  static const _designHeight = 720.0;

  final bool dark;
  final bool collapsed;
  final ShellFrameFireworksCache cache;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) => cache.paint(
    canvas,
    size,
    devicePixelRatio,
    ('spring', dark, collapsed),
    _draw,
  );

  @override
  bool shouldRepaint(ShellFrameSpringPainter old) =>
      old.dark != dark ||
      old.collapsed != collapsed ||
      old.devicePixelRatio != devicePixelRatio;

  void _draw(Canvas canvas, Size size) {
    // 只决定花瓣朝向、纸屑落点这类细节；固定种子，每次一个样。
    final rng = math.Random(7);
    _topBar(canvas, rng);
    final bottom = size.height - _designHeight;
    if (collapsed) {
      _rail(canvas, rng, bottom);
    } else {
      _sidebar(canvas, rng, bottom);
    }
  }

  void _soft(
    Canvas canvas,
    VoidCallback draw, [
    double sigma = HolidayDecorationLimits.minBlur,
    double alpha = 1,
  ]) {
    canvas.saveLayer(
      null,
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, alpha)
        ..imageFilter = HolidayDecorationLimits.blur(sigma, 1),
    );
    draw();
    canvas.restore();
  }

  /// 宫灯：鼓形灯身、顺着灯身走的竖骨、上下金箍、提绳、结子和流苏。
  /// [w] 灯身宽，[from] 提绳从哪个高度垂下来。
  void _lantern(Canvas canvas, double x, double y, double w, double from) {
    final h = w * .8;
    final capW = w * .46;
    final capH = w * .1;
    final c = Offset(x, y);
    springGlow(
      canvas,
      c,
      w * 1.35,
      HolidaySpringArt.lanternGlow,
      dark ? .17 : .09,
    );
    springGlow(
      canvas,
      c,
      w * .8,
      HolidaySpringArt.lanternGlow,
      dark ? .12 : .06,
    );
    Path rib(double k) => Path()
      ..moveTo(x + k * capW / 2, y - h / 2)
      ..cubicTo(
        x + k * w * .63,
        y - h * .44,
        x + k * w * .63,
        y + h * .44,
        x + k * capW / 2,
        y + h / 2,
      );
    final body = rib(1)
      ..lineTo(x - capW / 2, y + h / 2)
      ..cubicTo(
        x - w * .63,
        y + h * .44,
        x - w * .63,
        y - h * .44,
        x - capW / 2,
        y - h / 2,
      )
      ..close();
    _soft(
      canvas,
      () {
        // 里面的烛光偏上一点，四周向暗红收。
        canvas.drawPath(
          body,
          Paint()
            ..shader = ui.Gradient.radial(
              c.translate(0, -h * .04),
              w * .6,
              HolidaySpringArt.lanternBody,
              const [0, .36, .7, 1],
            ),
        );
        canvas.save();
        canvas.clipPath(body);
        // 每道竖骨一暗一亮，灯面才有起伏。
        final groove = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(.6, w * .02)
          ..color = HolidaySpringArt.lanternRib.withValues(alpha: .6);
        final ridge = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(.4, w * .009)
          ..color = HolidaySpringArt.lanternSheen.withValues(alpha: .34);
        for (final k in const [-.78, -.52, -.24, 0.0, .24, .52, .78]) {
          canvas.drawPath(rib(k), groove);
          canvas.drawPath(rib(k).shift(Offset(w * .022, 0)), ridge);
        }
        // 两侧背光、底部压暗。
        final bounds = Rect.fromCenter(center: c, width: w, height: h);
        canvas.drawRect(
          bounds,
          Paint()
            ..shader = ui.Gradient.linear(
              bounds.centerLeft,
              bounds.centerRight,
              [
                HolidaySpringArt.lanternShade.withValues(alpha: .55),
                HolidaySpringArt.lanternShade.withValues(alpha: 0),
                HolidaySpringArt.lanternShade.withValues(alpha: 0),
                HolidaySpringArt.lanternShade.withValues(alpha: .65),
              ],
              const [0, .3, .68, 1],
            ),
        );
        canvas.drawRect(
          bounds,
          Paint()
            ..shader = ui.Gradient.linear(bounds.center, bounds.bottomCenter, [
              HolidaySpringArt.lanternShade.withValues(alpha: 0),
              HolidaySpringArt.lanternShade.withValues(alpha: .45),
            ]),
        );
        springGlow(
          canvas,
          c.translate(-w * .17, -h * .2),
          w * .24,
          HolidaySpringArt.lanternSheen,
          .42,
        );
        canvas.restore();
        final gold = Paint()
          ..shader = ui.Gradient.linear(
            Offset(x - capW / 2, y),
            Offset(x + capW / 2, y),
            const [
              HolidaySpringArt.goldEdge,
              HolidaySpringArt.goldShine,
              HolidaySpringArt.gold,
              HolidaySpringArt.goldEdge,
            ],
            const [0, .34, .62, 1],
          );
        final trim = Paint()
          ..strokeWidth = math.max(.4, w * .012)
          ..color = HolidaySpringArt.goldDeep;
        final shine = Paint()
          ..strokeWidth = math.max(.4, w * .01)
          ..color = HolidaySpringArt.sparkPale.withValues(alpha: .8);
        for (final top in [y - h / 2 - capH, y + h / 2]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x - capW / 2, top, capW, capH),
              Radius.circular(capH * .34),
            ),
            gold,
          );
          canvas.drawLine(
            Offset(x - capW * .46, top + capH * .26),
            Offset(x + capW * .46, top + capH * .26),
            shine,
          );
          canvas.drawLine(
            Offset(x - capW * .48, top + capH * .72),
            Offset(x + capW * .48, top + capH * .72),
            trim,
          );
        }
        final cord = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(.7, w * .018)
          ..color = HolidaySpringArt.cord;
        canvas.drawLine(Offset(x, from), Offset(x, y - h / 2 - capH), cord);
        final knot = y + h / 2 + capH + w * .1;
        canvas.drawLine(Offset(x, y + h / 2 + capH), Offset(x, knot), cord);
        // 流苏分两层：后面深、前面亮，下摆参差一点。
        final strand = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = math.max(.45, w * .008);
        for (final front in [false, true]) {
          final count = front ? 17 : 14;
          for (var i = 0; i < count; i++) {
            final u = i / (count - 1) - .5;
            final end = knot + w * (.5 - u * u * .12 + ((i * 5) % 7) * .006);
            final p = Path()
              ..moveTo(x + u * w * .05, knot + w * .09)
              ..quadraticBezierTo(
                x + u * w * .17,
                knot + w * .26,
                x + u * w * (front ? .21 : .25),
                end,
              );
            final color = !front
                ? HolidaySpringArt.tasselShade
                : i % 5 == 2
                ? HolidaySpringArt.gold
                : HolidaySpringArt.tasselRed;
            canvas.drawPath(p, strand..color = color);
          }
        }
        canvas.drawCircle(
          Offset(x, knot),
          w * .046,
          Paint()
            ..shader = ui.Gradient.radial(
              Offset(x - w * .016, knot - w * .016),
              w * .06,
              const [HolidaySpringArt.sparkPale, HolidaySpringArt.goldEdge],
            ),
        );
        final collar = Rect.fromCenter(
          center: Offset(x, knot + w * .085),
          width: w * .09,
          height: w * .062,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(collar, Radius.circular(w * .02)),
          gold,
        );
        canvas.drawLine(
          collar.centerLeft,
          collar.centerRight,
          Paint()
            ..strokeWidth = math.max(.4, w * .01)
            ..color = HolidaySpringArt.goldDeep,
        );
      },
      HolidayDecorationLimits.minBlur,
      dark ? .86 : .82,
    );
  }

  /// 远处虚掉的小灯笼。
  void _farLantern(Canvas canvas, double x, double y, double w) {
    canvas.saveLayer(
      null,
      Paint()
        ..color = const Color.fromRGBO(0, 0, 0, .35)
        ..imageFilter = HolidayDecorationLimits.blur(3, 1),
    );
    _lantern(canvas, x, y, w, y - w);
    canvas.restore();
  }

  void _branch(
    Canvas canvas,
    math.Random rng,
    List<(List<Offset>, double, double)> limbs,
    List<(double, double, double)> flowers,
    List<(double, double)> buds, {
    double alpha = .72,
    double sigma = HolidayDecorationLimits.minBlur,
  }) {
    final plum = SpringPlum(dark);
    _soft(
      canvas,
      () {
        for (final (p, w0, w1) in limbs) {
          plum.limb(canvas, rng, p, w0, w1);
        }
        for (final (x, y) in buds) {
          plum.bud(canvas, x, y);
        }
        for (final (x, y, r) in flowers) {
          plum.blossom(canvas, rng, x, y, r);
        }
      },
      sigma,
      alpha,
    );
  }

  /// 鞭炮串：红纸筒成对斜挂在引线上，两头金边；[bang] 时底下炸开一点火星。
  void _crackers(
    Canvas canvas,
    math.Random rng,
    double x,
    double top,
    double length,
    double unit, {
    double sigma = .9,
    double alpha = .72,
    bool bang = true,
  }) {
    _soft(
      canvas,
      () {
        final cord = Paint()
          ..strokeWidth = unit * .14
          ..color = HolidaySpringArt.cord;
        canvas.drawLine(Offset(x, top), Offset(x, top + length), cord);
        final twist = Paint()
          ..strokeWidth = unit * .06
          ..color = HolidaySpringArt.goldDeep;
        for (var y = top; y < top + length; y += unit * .34) {
          canvas.drawLine(
            Offset(x - unit * .07, y + unit * .12),
            Offset(x + unit * .07, y),
            twist,
          );
        }
        canvas.save();
        canvas.translate(x, top);
        canvas.rotate(math.pi / 4);
        final knot = Rect.fromCenter(
          center: Offset.zero,
          width: unit * .8,
          height: unit * .8,
        );
        canvas.drawRect(
          knot,
          Paint()
            ..shader = ui.Gradient.linear(
              knot.topLeft,
              knot.bottomRight,
              const [HolidaySpringArt.goldShine, HolidaySpringArt.goldEdge],
            ),
        );
        canvas.drawRect(
          knot.deflate(unit * .2),
          Paint()..color = HolidaySpringArt.crackerShade,
        );
        canvas.restore();
        var row = 0;
        for (var y = top + unit * .9; y < top + length; y += unit * .5, row++) {
          final side = row.isEven ? -1.0 : 1.0;
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(-side * (.55 + rng.nextDouble() * .2));
          final body = Rect.fromLTWH(
            side < 0 ? -unit * 1.55 : unit * .05,
            -unit * .27,
            unit * 1.5,
            unit * .54,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              body.shift(Offset(0, unit * .16)),
              Radius.circular(unit * .12),
            ),
            Paint()
              ..color = HolidaySpringArt.lanternShade.withValues(alpha: .38),
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(body, Radius.circular(unit * .14)),
            Paint()
              ..shader = ui.Gradient.linear(
                body.topCenter,
                body.bottomCenter,
                const [
                  HolidaySpringArt.crackerShade,
                  HolidaySpringArt.crackerSheen,
                  HolidaySpringArt.crackerFace,
                  HolidaySpringArt.crackerShade,
                ],
                const [0, .28, .55, 1],
              ),
          );
          for (final left in [body.left, body.right - unit * .2]) {
            final band = Rect.fromLTWH(left, body.top, unit * .2, body.height);
            canvas.drawRect(
              band,
              Paint()
                ..shader = ui.Gradient.linear(
                  band.topCenter,
                  band.bottomCenter,
                  const [
                    HolidaySpringArt.goldEdge,
                    HolidaySpringArt.goldShine,
                    HolidaySpringArt.goldEdge,
                  ],
                  const [0, .3, 1],
                ),
            );
          }
          // 朝外那头的筒口。
          canvas.drawOval(
            Rect.fromCenter(
              center: side < 0 ? body.centerLeft : body.centerRight,
              width: unit * .16,
              height: body.height * .72,
            ),
            Paint()..color = HolidaySpringArt.crackerMouth,
          );
          canvas.restore();
        }
      },
      sigma,
      alpha,
    );
    if (!bang) return;
    final end = Offset(x, top + length + unit * .7);
    springGlow(
      canvas,
      end,
      unit * 3,
      HolidaySpringArt.sparkGlow,
      dark ? .5 : .32,
    );
    springGlow(
      canvas,
      end,
      unit * 1.1,
      HolidaySpringArt.sparkPale,
      dark ? .8 : .6,
    );
    _soft(
      canvas,
      () {
        for (var i = 0; i < 26; i++) {
          final a = i * math.pi * 2 / 26 + rng.nextDouble() * .2;
          final far = unit * (1.1 + rng.nextDouble() * 1.5);
          final dir = Offset(math.cos(a), math.sin(a));
          final from = end + dir * (far * .3);
          final to = end + dir * far;
          final color = i % 3 == 0
              ? HolidaySpringArt.sparkPale
              : HolidaySpringArt.spark;
          canvas.drawLine(
            from,
            to,
            Paint()
              ..strokeCap = StrokeCap.round
              ..strokeWidth = unit * (i.isEven ? .12 : .08)
              ..shader = ui.Gradient.linear(from, to, [
                color.withValues(alpha: 0),
                color,
              ]),
          );
          if (i % 2 == 0) {
            canvas.drawCircle(to, unit * .09, Paint()..color = color);
          }
        }
        // 再补几颗飞远的小火星。
        for (var i = 0; i < 9; i++) {
          final a = i * 2.4;
          canvas.drawCircle(
            end +
                Offset(math.cos(a), math.sin(a)) * (unit * (2.3 + i % 3 * .4)),
            unit * .06,
            Paint()..color = HolidaySpringArt.sparkPale,
          );
        }
      },
      HolidayDecorationLimits.minBlur,
      alpha,
    );
  }

  /// 炸开后落下来的红纸屑。
  void _paper(Canvas canvas, math.Random rng, Rect area, int count) {
    _soft(
      canvas,
      () {
        for (var i = 0; i < count; i++) {
          canvas.save();
          canvas.translate(
            area.left + rng.nextDouble() * area.width,
            area.top + rng.nextDouble() * area.height,
          );
          canvas.rotate(rng.nextDouble() * math.pi);
          final w = 3 + rng.nextDouble() * 4;
          final h = 2 + rng.nextDouble() * 2;
          final piece = Path()
            ..moveTo(-w / 2, -h / 2)
            ..quadraticBezierTo(0, -h * .9, w / 2, -h * .35)
            ..lineTo(w * .4, h / 2)
            ..quadraticBezierTo(0, h * .12, -w * .46, h * .45)
            ..close();
          final face = i % 5 == 0
              ? HolidaySpringArt.gold
              : HolidaySpringArt.paperRed;
          final back = i % 5 == 0
              ? HolidaySpringArt.goldEdge
              : HolidaySpringArt.crackerShade;
          canvas.drawPath(
            piece,
            Paint()
              ..shader = ui.Gradient.linear(
                Offset(-w / 2, 0),
                Offset(w / 2, 0),
                [face, face, back],
                const [0, .55, 1],
              ),
          );
          canvas.restore();
        }
      },
      HolidayDecorationLimits.minBlur,
      .55,
    );
  }

  void _petals(Canvas canvas, math.Random rng, List<Offset> at) {
    _soft(
      canvas,
      () {
        for (final p in at) {
          canvas.save();
          canvas.translate(p.dx, p.dy);
          canvas.rotate(rng.nextDouble() * math.pi);
          canvas.drawPath(
            SpringPlum(dark).petal(const Offset(-3.6, 0), 0, 7.2, .72),
            Paint()
              ..shader = ui.Gradient.linear(
                const Offset(-3.6, 0),
                const Offset(3.8, 0),
                const [
                  HolidaySpringArt.petalHeartDark,
                  HolidaySpringArt.fallenPetal,
                ],
              ),
          );
          canvas.restore();
        }
      },
      1,
      .5,
    );
  }

  /// 顶栏：梅枝从上边伸进来，左边挂两盏小灯笼。
  void _topBar(Canvas canvas, math.Random rng) {
    _crackers(canvas, rng, 566, -6, 40, 8, sigma: 2.6, alpha: .36, bang: false);
    _farLantern(canvas, 566, 30, 15);
    _branch(
      canvas,
      rng,
      const [
        (
          [
            Offset(560, -10),
            Offset(522, 14),
            Offset(478, 19),
            Offset(440, 36),
            Offset(410, 34),
          ],
          5,
          1.2,
        ),
        ([Offset(500, 17), Offset(486, 38), Offset(466, 47)], 2.4, .8),
        ([Offset(466, 25), Offset(446, 12), Offset(424, 12)], 2, .7),
      ],
      const [
        (410, 34, 8),
        (442, 36, 5.5),
        (466, 47, 7),
        (424, 12, 7.5),
        (452, 17, 5),
        (500, 17, 8.5),
        (530, 8, 6.5),
      ],
      const [(432, 28), (486, 42), (412, 20)],
    );
    _lantern(canvas, 336, 25, 31, -2);
    _lantern(canvas, 373, 19, 21, -2);
  }

  /// 展开的侧栏。[bottom] 是下半组相对设计高度要下移多少。
  void _sidebar(Canvas canvas, math.Random rng, double bottom) {
    _crackers(canvas, rng, 42, 372, 120, 8, sigma: 3, alpha: .32, bang: false);
    _farLantern(canvas, 136, 196, 22);
    _branch(
      canvas,
      rng,
      const [
        (
          [Offset(-8, 300), Offset(34, 322), Offset(52, 354), Offset(96, 372)],
          4,
          1,
        ),
      ],
      const [(34, 318, 8), (56, 358, 10), (96, 372, 7), (78, 362, 5)],
      const [(70, 345)],
      alpha: .28,
      sigma: 2.6,
    );
    _crackers(canvas, rng, 190, 172, 128, 11);
    _paper(canvas, rng, const Rect.fromLTWH(120, 318, 96, 60), 16);

    canvas.save();
    canvas.translate(0, bottom);
    _farLantern(canvas, 196, 414, 18);
    _farLantern(canvas, 150, 704, 26);
    _branch(
      canvas,
      rng,
      const [
        (
          [
            Offset(236, 452),
            Offset(206, 486),
            Offset(172, 498),
            Offset(146, 522),
            Offset(112, 518),
          ],
          7,
          1.4,
        ),
        ([Offset(186, 494), Offset(168, 468), Offset(140, 456)], 3, .9),
        ([Offset(150, 519), Offset(132, 540), Offset(108, 548)], 2.4, .8),
        ([Offset(212, 478), Offset(208, 446), Offset(190, 424)], 2.6, .8),
      ],
      const [
        (112, 518, 9),
        (140, 456, 10),
        (162, 470, 6.5),
        (108, 548, 7.5),
        (190, 424, 8),
        (206, 452, 6),
        (146, 522, 7),
        (172, 498, 9.5),
        (214, 478, 10),
      ],
      const [(126, 510), (152, 462), (122, 544), (196, 436), (128, 458)],
    );
    _lantern(canvas, 170, 566, 56, 500);
    _lantern(canvas, 207, 540, 30, 478);
    _paper(canvas, rng, const Rect.fromLTWH(40, 650, 180, 62), 26);
    _petals(canvas, rng, const [
      Offset(96, 590),
      Offset(118, 632),
      Offset(206, 636),
      Offset(78, 668),
      Offset(176, 692),
      Offset(136, 700),
      Offset(188, 330),
    ]);
    canvas.restore();
  }

  /// 收起的侧栏只有图标那么宽：一小枝梅、一盏小灯笼和几片纸屑。
  void _rail(Canvas canvas, math.Random rng, double bottom) {
    canvas.save();
    canvas.translate(0, bottom);
    _branch(
      canvas,
      rng,
      const [
        ([Offset(-6, 372), Offset(14, 390), Offset(40, 388)], 3.4, .9),
        ([Offset(14, 390), Offset(20, 408), Offset(34, 418)], 1.8, .7),
      ],
      const [(40, 388, 6.5), (22, 381, 5), (34, 418, 5.5)],
      const [(48, 394), (14, 404)],
    );
    _lantern(canvas, 30, 452, 28, 390);
    _paper(canvas, rng, const Rect.fromLTWH(8, 484, 44, 30), 8);
    _petals(canvas, rng, const [Offset(16, 500), Offset(44, 514)]);
    canvas.restore();
  }
}
