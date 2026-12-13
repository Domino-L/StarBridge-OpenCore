import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

/// 性能规则：首页静止时不出帧（CPU 接近 0）。旧基线曾每 2–4 秒起一次动画，
/// 这条测试防止回退。
void main() {
  testWidgets('首页启动后静止 20 秒内不再调度任何帧', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      StarBridgeApp(
        composition: AppComposition.forShellReview(
          windowChrome: InMemoryWindowChrome(),
          preferences: InMemoryAppPreferences(),
        ),
      ),
    );
    // 开场淡入等一次性动画先跑完。
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    for (var second = 0; second < 20; second++) {
      await tester.pump(const Duration(seconds: 1));
      expect(
        SchedulerBinding.instance.transientCallbackCount,
        0,
        reason: '第 $second 秒有动画回调',
      );
      expect(tester.binding.hasScheduledFrame, isFalse, reason: '第 $second 秒');
    }
    expect(tester.takeException(), isNull);
  });
}
