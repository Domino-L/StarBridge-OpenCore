import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_modules.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_points_redeem_failure.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_read_failure.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_request_operation.dart';

/// 0.7.4 (D187): favorite showcases are bought with citizen points, up to five.
void main() {
  const locales = [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en')];

  test('the client allows up to five favorite showcases', () {
    expect(ProfileFavoriteModules.maxModules, 5);
  });

  test(
    'a refused showcase says the showcases are full, on both save paths',
    () {
      for (final code in [
        'personal_profile.favorite_limit_reached',
        'PERSONAL_PROFILE_FAVORITE_LIMIT_REACHED',
      ]) {
        final error = BridgeRemoteException(code);
        expect(isProfileFavoriteShowcasesFull(error), isTrue, reason: code);
        expect(profileSaveFailureKey(error), 'profile.ships.showcaseFull');
        expect(
          profilePageSaveFailureKey(error),
          'profile.ships.showcaseFull',
          reason: 'refused before writing, not "unconfirmed"',
        );
      }
      final other = BridgeRemoteException('personal_profile.write_conflict');
      expect(isProfileFavoriteShowcasesFull(other), isFalse);
      expect(
        profilePageSaveFailureKey(other),
        isNot('profile.ships.showcaseFull'),
      );
    },
  );

  test('a pending showcase backfill asks to try again later', () {
    expect(
      pointsRedeemFailureKey('backfill_pending'),
      'points.redeem.backfillPending',
    );
    expect(pointsRedeemFailureKey('insufficient'), isNull);
    expect(pointsRedeemFailureKey(null), isNull);
  });

  test('the new wording exists in all three languages', () {
    for (final locale in locales) {
      final strings = AppStrings.resolve(locale);
      for (final key in [
        'profile.ships.showcaseFull',
        'profile.ships.showcaseUnlock',
        'points.redeem.backfillPending',
        'profile.ships.moduleLimit',
        'profile.ships.moduleLimitOwned',
        'profile.ships.moduleLimitUnlock',
        'profile.ships.overLimit',
        'profile.ships.removeEmptyExtras',
      ]) {
        expect(strings.text(key), isNot(key), reason: '$key $locale');
      }
      expect(strings.text('profile.ships.moduleLimit'), contains('5'));
      expect(strings.text('profile.ships.moduleLimitOwned'), contains('{n}'));
      expect(strings.text('profile.ships.overLimit'), contains('{k}'));
    }
  });
}
