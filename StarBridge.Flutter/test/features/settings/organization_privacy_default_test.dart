import 'dart:io';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_default.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_default_store.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';

import 'community_sharing_test.dart';

class DefaultFixture extends SharingFixture
    implements OrganizationPrivacyDefaultPort {
  int? stored;
  @override
  Future<int?> readOrganizationDefault() async => stored;
  @override
  Future<void> writeOrganizationDefault(int fields) async {
    stored = fields;
  }
}

class DeferredDefaultFixture extends DefaultFixture {
  Completer<int?>? pending;
  @override
  Future<int?> readOrganizationDefault() =>
      pending?.future ?? super.readOrganizationDefault();
}

void main() {
  test(
    'first initialization stores majority without changing any existing org',
    () async {
      final port = DefaultFixture()
        ..settings = LocalPrivacySettings.editorDefaults.copyWith(
          communities: [
            target('A').choice(fields: 9),
            target('B').choice(fields: 9),
          ],
        );
      final c = LocalPrivacyController(port);
      addTearDown(c.dispose);
      await c.refresh();
      c.organizationPrivacy.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(c.organizationPrivacy.fields, 9);
      expect(port.stored, 9);
      expect(port.writes, 0);
    },
  );
  test('failed org save does not advance stored default', () async {
    final port = DefaultFixture()
      ..stored = 1
      ..settings = LocalPrivacySettings.editorDefaults.copyWith(
        communities: [
          target('A').choice(fields: 1),
          target('B').choice(fields: 1),
        ],
      );
    final c = LocalPrivacyController(port);
    addTearDown(c.dispose);
    await c.refresh();
    c.organizationPrivacy.initialize();
    await Future<void>.delayed(Duration.zero);
    port.failSave = true;
    expect(await c.organizationPrivacy.setDefault(9), isFalse);
    expect(c.organizationPrivacy.fields, 1);
    expect(port.stored, 1);
    expect(port.writes, 0);
  });
  test('late default read cannot enter a new account epoch', () async {
    final oldRead = Completer<int?>();
    final port = DeferredDefaultFixture()
      ..pending = oldRead
      ..settings = LocalPrivacySettings.editorDefaults.copyWith(
        communities: [target('A').choice(), target('B').choice()],
      );
    final c = LocalPrivacyController(port);
    addTearDown(c.dispose);
    await c.refresh();
    c.organizationPrivacy.initialize();
    port.pending = null;
    port.stored = 8;
    port.settings = port.settings.copyWith(
      communities: [
        target('A').choice(fields: 8),
        target('B').choice(fields: 8),
      ],
    );
    port.events.add(null);
    await Future<void>.delayed(Duration.zero);
    await c.refresh();
    await Future<void>.delayed(Duration.zero);
    oldRead.complete(9);
    await Future<void>.delayed(Duration.zero);
    expect(c.organizationPrivacy.fields, 8);
    expect(port.stored, 8);
    expect(port.writes, 0);
  });
  test('follows compares four bits, not audience or exceptions', () {
    expect(
      follows(
        target('A')
            .choice(fields: 9)
            .copyWith(administratorsCanView: true, allMembersCanView: false),
        9,
      ),
      isTrue,
    );
    expect(follows(target('A').choice(fields: 1), 9), isFalse);
  });
  test('applyDefault only changes old followers and preserves audience', () {
    final scopes = [
      target('A')
          .choice(fields: 1)
          .copyWith(administratorsCanView: true, allMembersCanView: false),
      target('B').choice(fields: 2),
    ];
    final changed = applyDefault(1, 9, scopes);
    expect(changed.map((s) => s.fields), [9, 2]);
    expect(changed.first.administratorsCanView, isTrue);
    expect(changed.last, same(scopes.last));
    expect(scopes.first.fields, 1);
  });
  test('majority uses complete values, ties and empty use all off', () {
    expect(majorityDefault([]), 0);
    expect(
      majorityDefault([
        target('A').choice(fields: 1),
        target('B').choice(fields: 9),
      ]),
      0,
    );
    expect(
      majorityDefault([
        target('A').choice(fields: 9),
        target('B').choice(fields: 9),
        target('C').choice(fields: 1),
      ]),
      9,
    );
  });
  test(
    'new membership fill preserves current scopes and replaces stale joins',
    () {
      final a = target('A').choice(fields: 2);
      final result = fillNewOrganizations(
        [target('A'), target('B'), target('C', time: '2026-12-11T00:00:00Z')],
        [a, target('C').choice(fields: 15)],
        9,
      );
      expect(result.map((s) => s.fields), [2, 9, 9]);
      expect(result.first, same(a));
      expect(result.last.allMembersCanView, isTrue);
    },
  );
  test(
    'default is persisted; only following scopes save through current owner',
    () async {
      final port = DefaultFixture()
        ..stored = 1
        ..settings = LocalPrivacySettings.editorDefaults.copyWith(
          communities: [
            target('A').choice(fields: 1),
            target('B').choice(fields: 2),
          ],
        );
      final c = LocalPrivacyController(port);
      addTearDown(c.dispose);
      await c.refresh();
      final editor = c.organizationPrivacy..initialize();
      await Future<void>.delayed(Duration.zero);
      expect(await editor.setDefault(9), isTrue);
      expect(port.settings.communities!.map((s) => s.fields), [2, 9]);
      expect(port.writes, 1);
      expect(port.stored, 9);
    },
  );
  test('missing scope gets default with one scoped save', () async {
    final port = DefaultFixture()
      ..stored = 9
      ..settings = LocalPrivacySettings.editorDefaults.copyWith(
        communities: [target('A').choice(fields: 9)],
      );
    final c = LocalPrivacyController(port);
    addTearDown(c.dispose);
    await c.refresh();
    c.organizationPrivacy.initialize();
    await Future<void>.delayed(Duration.zero);
    await c.organizationPrivacy.settled;
    expect(
      port.settings.communities!.where((s) => s.code == 'B').single.fields,
      9,
    );
    expect(port.writes, 1);
  });
  test('device store is durable and rejects malformed preference', () async {
    final dir = await Directory.systemTemp.createTemp('org-default-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/preference');
    final store = OrganizationPrivacyDefaultStore(file);
    expect(await store.read(), isNull);
    await store.write(9);
    expect(await OrganizationPrivacyDefaultStore(file).read(), 9);
    await file.writeAsString('16');
    await expectLater(store.read(), throwsFormatException);
  });
}
