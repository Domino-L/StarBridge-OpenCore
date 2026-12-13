import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/window_message_health.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import '../../_support/idle_timer_probe.dart';
import 'window_message_health_test.dart' show HealthyPort;
import 'social_window_test.dart' as fixtures;

void main() {
  testWidgets('health renewals stop while hidden or inactive and resume now', (
    t,
  ) async {
    final probe = IdleTimerProbe();
    await probe.run(() async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final packets = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'activityHealth') packets.add(call.arguments as Map);
        return true;
      });
      final port = HealthyPort();
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: port,
        inbox: inbox,
        navigate: (_) async {},
      );
      addTearDown(() {
        binding.dispose();
        inbox.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      const period = Duration(seconds: 2);
      expect(probe.active(period), 0);
      await binding.open();
      Future<void> active(bool value) async {
        await fixtures.native(channel.name, 'viewportActive', {
          'opening': binding.snapshot['opening'],
          'active': value,
        });
        await t.pump();
      }

      await active(true);
      expect(probe.active(period), 1);
      expect(packets.length, 1);
      expect(
        packets.last['leaseMilliseconds'],
        WindowMessageHealth.leaseMilliseconds,
      );
      await t.pump(period);
      expect(packets.length, 2);
      await active(false);
      expect(probe.active(period), 0);
      await t.pump(const Duration(seconds: 10));
      expect(packets.length, 2);
      port.healthy = false;
      await active(true);
      expect(packets.length, 3);
      await active(false);
      await active(true);
      expect(
        packets.length,
        4,
        reason: 'Even an unchanged unhealthy state is sent on resume.',
      );
      await fixtures.native(channel.name, 'hidden', {
        'opening': binding.snapshot['opening'],
      });
      expect(probe.active(period), 0);
      binding.dispose(); // Cancel the dormant D634 one-shot in its owner zone.
      await t.pumpWidget(const SizedBox());
    });
  });
}
