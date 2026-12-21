import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart';

/// 用户自己选的一张图片背景。只支持图片，不提供纯色和渐变。
///
/// 外框（顶栏 + 侧栏）和内容区各有一档模糊；压暗按图片亮度自动算
/// （见 user_backdrop_tone.dart），用户只能在此基础上压得更暗。
@immutable
final class UserBackgroundImage {
  const UserBackgroundImage({
    required this.path,
    this.alignment = Alignment.center,
    this.frameBlur = defaultFrameBlur,
    this.coreBlur = defaultCoreBlur,
    this.extraDim = 0,
  }) : assert(frameBlur >= 0 && frameBlur <= maxFrameBlur),
       assert(coreBlur >= 0 && coreBlur <= maxCoreBlur),
       assert(extraDim >= 0 && extraDim <= maxExtraDim);

  static const defaultFrameBlur = 6.0;
  static const maxFrameBlur = 12.0;
  static const defaultCoreBlur = 6.0;
  static const maxCoreBlur = 20.0;
  static const maxExtraDim = .3;

  /// 本机文件路径。
  final String path;

  /// 按显示尺寸裁剪时，保留图片的哪一部分。
  final Alignment alignment;

  /// 模糊半径（按 1280 宽的窗口计）；0 表示不模糊。
  final double frameBlur;
  final double coreBlur;

  /// 在自动压暗之上再压多少（0 到 [maxExtraDim]）。
  final double extraDim;

  UserBackgroundImage copyWith({
    String? path,
    Alignment? alignment,
    double? frameBlur,
    double? coreBlur,
    double? extraDim,
  }) => UserBackgroundImage(
    path: path ?? this.path,
    alignment: alignment ?? this.alignment,
    frameBlur: frameBlur ?? this.frameBlur,
    coreBlur: coreBlur ?? this.coreBlur,
    extraDim: extraDim ?? this.extraDim,
  );

  @override
  bool operator ==(Object other) =>
      other is UserBackgroundImage &&
      other.path == path &&
      other.alignment == alignment &&
      other.frameBlur == frameBlur &&
      other.coreBlur == coreBlur &&
      other.extraDim == extraDim;

  @override
  int get hashCode =>
      Object.hash(path, alignment, frameBlur, coreBlur, extraDim);
}
