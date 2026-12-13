import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_hangar_sharing.dart';

// The Host test OfficialHangarBridgeWireTests produces this file byte for byte
// through the real bridge serialization: a selected ship no longer in the
// local hangar keeps "name": null.
void main() {
  test('official hangar page with a missing selected ship parses', () {
    final raw = File(
      'test/features/common/fixtures/official_hangar/bridge-page-missing-ship.json',
    ).readAsStringSync();
    final page = OrganizationSharingPage.parse(
      (jsonDecode(raw) as Map).cast<String, Object?>(),
    );
    expect(page.options, hasLength(2));
    expect(page.options[0].name, 'Arrow');
    expect(page.options[1].name, isNull);
    expect(page.options[1].missing, isTrue);
    expect(page.options[1].grantable, isFalse);
    expect(page.next, isNull);
  });
}
