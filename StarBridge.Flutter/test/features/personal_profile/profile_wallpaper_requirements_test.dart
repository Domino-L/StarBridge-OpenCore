import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_requirements.dart';

// Board D423 and user 12-04: the requirement copy matches what is granted.
void main() {
  test(
    'Grim HEX names its achievement; QV Logistics promises no way to get it',
    () {
      final zh = AppStrings.resolve(const Locale('zh', 'CN'));
      expect(wallpaperRequirement(zh, 'v3-grimhex'), '完成「法外六角湾」后可用');
      expect(wallpaperRequirement(zh, 'v3-qv-logistics'), '暂未开放');
      final en = AppStrings.resolve(const Locale('en'));
      expect(
        wallpaperRequirement(en, 'v3-grimhex'),
        'Available after completing Lawless Grim HEX',
      );
      expect(wallpaperRequirement(en, 'v3-qv-logistics'), 'Not available yet');
      for (final locale in AppStrings.supportedLocales) {
        final strings = AppStrings.resolve(locale);
        expect(
          strings.text('profile.wallpaper.notOffered'),
          isNot('profile.wallpaper.notOffered'),
        );
        expect(
          wallpaperRequirement(strings, 'v3-grimhex'),
          isNot(contains('{name}')),
        );
      }
    },
  );
}
