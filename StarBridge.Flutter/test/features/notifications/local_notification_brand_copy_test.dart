import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/notifications/local_notification_content.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_settings_adapter.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';

void main() {
  for (final (locale, message) in [
    (const Locale('zh', 'CN'), '星海舰桥有新提醒'),
    (const Locale('zh', 'TW'), '星海艦橋有新提醒'),
  ]) {
    test('$locale hidden system notification matches settings copy', () {
      final strings = AppStrings.resolve(locale);
      final content = localNotificationContent(
        strings,
        const LocalRoomReminder(1, 2, 3),
        NotificationPreviewMode.hiddenDetails,
      );
      expect(content.message, message);
      expect(
        strings.text('settings.notification.preview.hidden.description'),
        contains(content.message),
      );
      expect(content.message, isNot(contains('StarBridge')));
    });
  }

  test('English product name and notification copy stay unchanged', () {
    final strings = AppStrings.resolve(const Locale('en', 'US'));
    expect(
      strings.text('settings.notification.preview.hidden.description'),
      'External alerts only say that StarBridge has a new update.',
    );
    expect(
      localNotificationContent(
        strings,
        const LocalRoomReminder(1, 2, 3),
        NotificationPreviewMode.hiddenDetails,
      ).message,
      'You have new notifications. Open Notifications to view them.',
    );
  });
}
