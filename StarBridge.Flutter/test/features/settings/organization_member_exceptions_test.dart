import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_default.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_detail_page.dart';

import 'community_member_visibility_test.dart' show MemberFixture;
import 'community_sharing_test.dart' show target;
import 'local_privacy_page_test.dart' show app, viewport;

class _Fixture extends MemberFixture implements OrganizationPrivacyDefaultPort {
  int? stored = 15;
  @override
  Future<int?> readOrganizationDefault() async => stored;
  @override
  Future<void> writeOrganizationDefault(int fields) async => stored = fields;

  /// Like the bridge: every read parses a new settings object.
  @override
  Future<LocalPrivacySnapshot> read() async => LocalPrivacySnapshot(
    revision: revision,
    settings: LocalPrivacySettings.fromJson(settings.toJson()),
  );
}

/// 用户 12-13：组织详情页点「成员例外」，正常成员也看到两遍「账号或组织成员
/// 关系已改变」、成员列表为空。
void main() {
  testWidgets('member exceptions open with the member list, not "changed"', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 1200));
    final port = _Fixture()
      ..targets = CommunitySharingTargets(communities: [target('A')])
      ..settings = LocalPrivacySettings.editorDefaults.copyWith(
        communities: [target('A').choice(fields: 15)],
      );
    final c = LocalPrivacyController(port);
    addTearDown(c.dispose);
    await c.refresh();
    c.organizationPrivacy.initialize();
    await TestWidgetsFlutterBinding.instance.idle();
    await tester.pumpWidget(
      app(
        OrganizationPrivacyDetailPage(
          controller: c,
          target: port.targets.communities.single,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The privacy page keeps the editor open: a silent same-revision read
    // every 15 s must not look like a membership change.
    c.open();
    addTearDown(c.closeEditor);
    await tester.tap(find.text('成员例外'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Member 0'), findsWidgets);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('成员关系已改变'), findsNothing);
    expect(find.textContaining('Member 0'), findsWidgets);
    c.closeEditor();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a real membership change says so once', (tester) async {
    viewport(tester, const Size(1280, 1200));
    final port = _Fixture()
      ..targets = CommunitySharingTargets(communities: [target('A')])
      ..settings = LocalPrivacySettings.editorDefaults.copyWith(
        communities: [target('A').choice(fields: 15)],
      );
    final c = LocalPrivacyController(port);
    addTearDown(c.dispose);
    await c.refresh();
    c.organizationPrivacy.initialize();
    await TestWidgetsFlutterBinding.instance.idle();
    await tester.pumpWidget(
      app(
        OrganizationPrivacyDetailPage(
          controller: c,
          target: port.targets.communities.single,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('成员例外'));
    await tester.pumpAndSettle();
    port.targets = CommunitySharingTargets(communities: []);
    await c.refreshCommunityTargets();
    await tester.pumpAndSettle();
    expect(find.textContaining('成员关系已改变'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
