import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';

void main() {
  testWidgets('unified inbox window renders at the supported compact width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(392, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final font in {
      'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
      'Saira': 'assets/fonts/Saira-VF.ttf',
      'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
      'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
      'Source Code Pro': 'assets/fonts/SourceCodeVF-Upright.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
    const channel = MethodChannel('starbridge/notifications-surface');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'view': jsonEncode({'scope': 'activity-review'}),
        };
      }
      if (call.method == 'rpc') {
        return {
          'ready': true,
          'error': null,
          'items': [
            encodeInbox(
              InboxItem(
                'a' * 32,
                'system',
                'normal',
                'Window notification',
                'Fixture',
                DateTime.utc(2026),
                true,
                '',
                '',
                true,
              ),
            ),
          ],
          'scmHasMore': false,
        };
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const Key('activity-review'),
        child: const SocialWindowApp(kind: 'notifications'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NotificationInboxPage), findsOneWidget);
    expect(find.text('Window notification'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('social-window-caption')),
        matching: find.text('通知'),
      ),
      findsOneWidget,
    );
    expect(find.text('房间提醒'), findsNothing);
    expect(tester.takeException(), isNull);
    if (const bool.fromEnvironment('ROOM_REVIEW_PNG')) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('activity-review')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/room-activity-review.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }
    await tester.pumpWidget(const SizedBox());
  });
}
