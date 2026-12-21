import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_form_field.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/achievement_reminder_section.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';

import '../friends/social_layout_test.dart' show app;

void main() {
  testWidgets(
    'card off greys the sound and position and keeps what they were set to',
    (t) async {
      var value =
          NotificationSettingsValue.reviewDefaults(sourceRules: const [])
              .copyWith(
                channels: NotificationChannelSettings.newDevice().copyWith(
                  achievementSound: false,
                  achievementPosition: DesktopNotificationPosition.topLeft,
                ),
              );
      await t.pumpWidget(
        app(
          StatefulBuilder(
            builder: (context, rebuild) => AchievementReminderSection(
              settings: value,
              enabled: true,
              onSave: (next) async {
                rebuild(() => value = next);
                return true;
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      StarBridgeSwitch sound() => t.widget(
        find.byWidgetPredicate(
          (w) =>
              w is StarBridgeSwitch &&
              w.controlKey == const Key('achievement-sound'),
        ),
      );
      StarBridgeSelectFormField<DesktopNotificationPosition> position() =>
          t.widget(
            find.byType(StarBridgeSelectFormField<DesktopNotificationPosition>),
          );

      expect(sound().onChanged, isNotNull);
      expect(position().onChanged, isNotNull);

      await t.tap(find.byKey(const Key('achievement-card')));
      await t.pumpAndSettle();
      expect(value.channels.achievementCard, isFalse);
      expect(sound().onChanged, isNull);
      expect(position().onChanged, isNull);
      expect(value.channels.achievementSound, isFalse);
      expect(
        value.channels.achievementPosition,
        DesktopNotificationPosition.topLeft,
      );
    },
  );
}
