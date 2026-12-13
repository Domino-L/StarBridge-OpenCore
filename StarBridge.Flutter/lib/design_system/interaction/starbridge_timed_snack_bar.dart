import 'package:flutter/material.dart';

import '../controls/semantic_action_style.dart';
import 'starbridge_snack_bar.dart';
import 'starbridge_snack_bar_readout.dart';

export 'starbridge_snack_bar_readout.dart' show StarBridgeTimedSnackBarContent;

/// How long a transient message ("已复制", "已取消关注 · 撤销") stays up.
const starBridgeTransientDuration = Duration(milliseconds: 2500);

/// QualityPass ② (user 2026-10-29): transient bars leave on their own after
/// [duration], with a thin line showing the time left. Pointing at the bar
/// pauses the countdown, so an "撤销" can still be reached; leaving resumes it.
///
/// The bar itself is marked `persist` so ScaffoldMessenger's own timer never
/// closes it; [StarBridgeTimedSnackBarContent] closes it with
/// [SnackBarClosedReason.timeout]. With accessible navigation on, the bar
/// stays until dismissed, like Flutter's own bars.
/// An omitted [tone] uses the public entry's tone or defaults to info.
/// Use [startOnVisible] when retaining the timing of a native SnackBar.
SnackBar starBridgeTimedSnackBar({
  required Widget content,
  Key? key,
  SnackBarAction? action,
  Duration duration = starBridgeTransientDuration,
  ActionTone? tone,
  bool startOnVisible = false,
  SnackBarBehavior? behavior,
  double? width,
  EdgeInsetsGeometry? margin,
  EdgeInsetsGeometry? padding,
  Color? backgroundColor,
  ShapeBorder? shape,
  bool? showCloseIcon,
  VoidCallback? onVisible,
  DismissDirection? dismissDirection,
}) => presentStarBridgeTimedSnackBar(
  SnackBar(
    key: key,
    persist: true,
    duration: duration,
    content: StarBridgeTimedSnackBarContent(
      duration: duration,
      tone: tone,
      startOnVisible: startOnVisible,
      child: content,
    ),
    action: action,
    behavior: behavior,
    width: width,
    margin: margin,
    padding: padding,
    backgroundColor: backgroundColor,
    shape: shape,
    showCloseIcon: showCloseIcon,
    onVisible: onVisible,
    dismissDirection: dismissDirection,
  ),
);
