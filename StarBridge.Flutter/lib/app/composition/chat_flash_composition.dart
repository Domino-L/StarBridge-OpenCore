import '../../features/settings/notification_settings_module.dart';
import '../preferences/chat_flash_preference.dart';

// One device preference per notification settings owner, i.e. per
// application composition; app_composition.dart has no room for a field.
final _preferences = Expando<ChatFlashPreference>('ChatFlashPreference');

/// The "来私信时任务栏闪烁" preference (ChatFlash074) belonging to [owner]'s
/// composition: the taskbar binding and Settings › Notifications share it.
ChatFlashPreference chatFlashPreferenceFor(NotificationSettingsModule owner) =>
    _preferences[owner] ??= ChatFlashPreference(
      ChatFlashPreference.deviceFile(),
    );
