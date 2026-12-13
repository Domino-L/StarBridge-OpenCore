import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/profile_settings_strings.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_read_failure.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

void main() {
  test('lossy save messages distinguish the time zone in three languages', () {
    const zone = BridgeRemoteException(
      'personalProfile.field_lossy',
      personalProfileField: 'availabilityTimeZoneId',
    );
    const other = BridgeRemoteException(
      'personalProfile.field_lossy',
      personalProfileField: 'unknown',
    );
    expect(profilePageSaveFailureKey(zone), 'profile.error.timeZoneLossy');
    expect(profilePageSaveFailureKey(other), 'profile.error.fieldLossy');
    for (final table in [
      simplifiedProfileSettingsStrings,
      traditionalProfileSettingsStrings,
      englishProfileSettingsStrings,
    ]) {
      final zoneText = table[profilePageSaveFailureKey(zone)];
      final otherText = table[profilePageSaveFailureKey(other)];
      expect(zoneText, isNotEmpty);
      expect(otherText, isNotEmpty);
      expect(zoneText, isNot(otherText));
    }
  });

  test('profile saves distinguish missing scope, forbidden and expired login', () {
    const failures = {
      'personal_profile.write_scope_missing': 'profile.error.writeScopeMissing',
      'personal_profile.write_forbidden': 'profile.error.writeForbidden',
      'account.reauthorization_required': 'profile.error.reauthorizationRequired',
    };
    for (final MapEntry(:key, :value) in failures.entries) {
      final error = BridgeClientException(key);
      expect(profileSaveFailureKey(error), value);
      expect(profilePageSaveFailureKey(error), value);
    }
    for (final strings in [
      simplifiedProfileSettingsStrings,
      traditionalProfileSettingsStrings,
      englishProfileSettingsStrings,
    ]) {
      final messages = failures.values.map((key) => strings[key]).toSet();
      expect(messages, hasLength(3));
      expect(messages, isNot(contains(null)));
    }
    expect(
      profilePageSaveFailureKey(
        const BridgeClientException('personalProfile.write_unconfirmed'),
      ),
      'profile.error.writeUnconfirmed',
    );
  });
}
