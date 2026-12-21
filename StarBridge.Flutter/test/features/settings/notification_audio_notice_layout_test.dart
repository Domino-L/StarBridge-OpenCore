import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/surfaces/starbridge_surface.dart';
import 'package:starbridge_flutter/features/settings/in_memory_notification_settings_adapter.dart';
import 'package:starbridge_flutter/features/settings/notification_audio_controller.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_module.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_page.dart';

import '../friends/social_layout_test.dart' show app, size, loadFonts;
import 'notification_audio_test.dart' show AudioFake;

// 0.7.4.3: the sound-files warning and the save/preview status lines sit
// inside the card, left-aligned with the row titles, never on the card edge.
void main() {
  setUpAll(loadFonts);

  Future<void> pumpPage(
    WidgetTester tester,
    NotificationAudioController audio,
    GlobalKey shot,
  ) async {
    size(tester, const Size(1200, 2400));
    final settings = createNotificationSettingsModule(
      InMemoryNotificationSettingsAdapter.forReview(),
    );
    await settings.initialize();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: app(NotificationSettingsPage(module: settings, audio: audio)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('audio-preview')));
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
    final dir = Platform.environment['STARBRIDGE_AUDIO_NOTICE_SHOTS'];
    if (dir == null || dir.isEmpty) return;
    debugDisableShadows = false;
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      // Crop to the sound group (heading, card, footnote).
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final panel = tester
          .getRect(find.byKey(const Key('notification-audio-panel')))
          .inflate(16)
          .intersect(Offset.zero & boundary.size);
      final image = await (boundary.debugLayer! as OffsetLayer).toImage(panel);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
    debugDisableShadows = true;
  }

  void expectInCardAligned(WidgetTester tester, Finder line) {
    expect(line, findsOneWidget);
    final card = find.ancestor(
      of: line,
      matching: find.byType(StarBridgeSurface),
    );
    expect(card, findsWidgets, reason: 'line must be inside the card');
    final cardRect = tester.getRect(card.first);
    final lineRect = tester.getRect(line);
    final title = tester.getRect(find.text('试听'));
    expect(lineRect.left, title.left, reason: 'aligned with row titles');
    expect(lineRect.bottom, lessThanOrEqualTo(cardRect.bottom - 8));
    expect(lineRect.left - cardRect.left, greaterThanOrEqualTo(12));
  }

  testWidgets('missing sound files: warning inside the card, aligned', (
    tester,
  ) async {
    final shot = GlobalKey();
    final port = AudioFake()
      ..value = const AudioPreferences(0, true, .56, false);
    final audio = NotificationAudioController(port);
    addTearDown(audio.dispose);
    await pumpPage(tester, audio, shot);
    await capture(tester, shot, 'audio-assets-missing');
    expectInCardAligned(tester, find.byKey(const Key('audio-assets')));
    expect(find.text('提示音资源不可用，请更新或修复客户端。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('save failure: message and retry inside the card, aligned', (
    tester,
  ) async {
    final shot = GlobalKey();
    final port = AudioFake()
      ..value = const AudioPreferences(0, true, .56, true)
      ..fail = true;
    final audio = NotificationAudioController(port);
    addTearDown(audio.dispose);
    await pumpPage(tester, audio, shot);
    await audio.save(enabled: false);
    await tester.pumpAndSettle();
    expect(audio.error, isNotNull);
    await capture(tester, shot, 'audio-save-failed');
    final message = find.byKey(const Key('audio-error'));
    expectInCardAligned(tester, message);
    final retry = tester.getRect(find.byKey(const Key('audio-retry')));
    expect(retry.left, tester.getRect(message).left);
    expect(tester.takeException(), isNull);
  });

  testWidgets('played status: line inside the card, aligned', (tester) async {
    final shot = GlobalKey();
    final port = AudioFake()
      ..value = const AudioPreferences(0, true, .56, true);
    final audio = NotificationAudioController(port);
    addTearDown(audio.dispose);
    await pumpPage(tester, audio, shot);
    await tester.tap(find.byKey(const Key('audio-preview')));
    await tester.pumpAndSettle();
    expect(audio.status, 'played');
    await capture(tester, shot, 'audio-played');
    expectInCardAligned(tester, find.byKey(const Key('audio-status')));
    expect(tester.takeException(), isNull);
  });
}
