import 'dart:math' as math;
import 'dart:ui' as ui;

/// 节日装饰的下限和上限（用户 12-11："这种装饰不要太清晰，可以给个模糊下限，
/// 朦胧一点更好，然后距离也不要太近"）。单位是 1280×720 设计坐标像素。
/// 装饰是远景，不是贴在眼前的东西。新装饰照这些写，
/// test/design_system/appearance/holiday_decoration_limits_test.dart 检查。
abstract final class HolidayDecorationLimits {
  /// 装饰元素的高斯模糊下限。彩灯的灯泡和电线例外：太细，糊了就看不出是灯串。
  /// 用户 12-12 选定减半：1.4 时细线和小点只剩一团。
  static const minBlur = .7;

  /// 有形状的元素（六角雪花、大雪团）的半径和不透明度上限。
  static const maxFlakeRadius = 10.0;
  static const maxFlakeOpacity = .5;

  /// 清晰那一种烟花的半径上限。
  static const maxBurstRadius = 64.0;

  /// 两个大元素边缘之间至少隔多远：顶栏里、侧栏里分开定。
  static const topBarMinGap = 150.0;
  static const sidebarMinGap = 130.0;

  /// 白色雪粒（小圆点）之间、雪粒和大元素之间至少隔多远。雪粒比雪花小得多，
  /// 用大元素的间距会几乎一颗不剩。模糊下限和不透明度上限与雪花相同。
  static const grainMinGap = 36.0;
  static const maxGrainRadius = 2.8;

  /// 雪粒离文字和图标区至少多远。
  static const grainTextClearance = 8.0;

  /// 纵坐标在这以内算顶栏。
  static const topBarBand = 72.0;

  /// 按下限取模糊；[scale] 是设计坐标到窗口的缩放。
  static ui.ImageFilter blur(double sigma, double scale) {
    final s = math.max(sigma, minBlur) * scale;
    return ui.ImageFilter.blur(sigmaX: s, sigmaY: s);
  }

  /// 给只能用 MaskFilter 的画笔（形状自身羽化），同一个下限。
  static ui.MaskFilter mask(
    double sigma,
    double scale, [
    ui.BlurStyle style = ui.BlurStyle.normal,
  ]) {
    return ui.MaskFilter.blur(style, math.max(sigma, minBlur) * scale);
  }
}

/// 一个大元素的落点：测试用来核对尺寸和间距。
typedef HolidayShape = ({double x, double y, double radius, double opacity});

/// 一幅装饰里的大元素互相保持距离：放不下就不放。每次绘制新建一个。
class HolidaySpacing {
  HolidaySpacing([this.onPlaced, this.onGrain]);

  final void Function(HolidayShape shape)? onPlaced;
  final void Function(HolidayShape shape)? onGrain;
  final _placed = <HolidayShape>[];
  final _grains = <HolidayShape>[];

  static double gapBetween(HolidayShape a, HolidayShape b) {
    final dx = a.x - b.x, dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy) - a.radius - b.radius;
  }

  /// 两个都在顶栏用顶栏间距，否则用侧栏间距。
  static double requiredGap(HolidayShape a, HolidayShape b) =>
      a.y < HolidayDecorationLimits.topBarBand &&
          b.y < HolidayDecorationLimits.topBarBand
      ? HolidayDecorationLimits.topBarMinGap
      : HolidayDecorationLimits.sidebarMinGap;

  bool tryPlace(double x, double y, double radius, double opacity) {
    final next = (x: x, y: y, radius: radius, opacity: opacity);
    if (_placed.any((p) => gapBetween(p, next) < requiredGap(p, next))) {
      return false;
    }
    _placed.add(next);
    onPlaced?.call(next);
    return true;
  }

  /// 雪粒：在大元素都放好之后调用，和已放下的一切隔开
  /// [HolidayDecorationLimits.grainMinGap]。
  bool tryPlaceGrain(double x, double y, double radius, double opacity) {
    final next = (x: x, y: y, radius: radius, opacity: opacity);
    bool near(HolidayShape p) =>
        gapBetween(p, next) < HolidayDecorationLimits.grainMinGap;
    if (_placed.any(near) || _grains.any(near)) return false;
    _grains.add(next);
    onGrain?.call(next);
    return true;
  }
}
