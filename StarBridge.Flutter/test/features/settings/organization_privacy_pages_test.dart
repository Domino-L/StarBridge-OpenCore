import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/common/organization_member_controls.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_detail_page.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_all_page.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_widgets.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_visibility_matrix.dart';

import 'community_sharing_test.dart';
import 'organization_privacy_default_test.dart' show DefaultFixture;
import 'local_privacy_page_test.dart' show app, viewport;

Future<(DefaultFixture, LocalPrivacyController)> fixture(
  int count, {
  Set<int> custom = const {},
}) async {
  final targets = [for (var i = 0; i < count; i++) target('org$i')];
  final port = DefaultFixture()
    ..stored = 1
    ..targets = CommunitySharingTargets(communities: targets)
    ..settings = LocalPrivacySettings.editorDefaults.copyWith(
      communities: [
        for (var i = 0; i < count; i++)
          targets[i].choice(fields: custom.contains(i) ? 9 : 1),
      ],
    );
  final c = LocalPrivacyController(port);
  addTearDown(c.dispose);
  await c.refresh();
  c.organizationPrivacy.initialize();
  // Drain the in-memory default read before the first frame. A zero-delay
  // timer alone cannot advance the widget test's fake clock.
  await TestWidgetsFlutterBinding.instance.idle();
  expect(c.organizationPrivacy.ready, isTrue);
  return (port, c);
}

void main() {
  for (final count in [1, 6, 7]) {
    testWidgets('$count organizations use the six-row threshold', (
      tester,
    ) async {
      viewport(tester, const Size(1280, 1200));
      final (_, c) = await fixture(count);
      await tester.pumpWidget(
        app(
          PrivacySettingsPage(
            localPrivacy: c,
            syncPrivacy: createSyncPrivacyModule(
              InMemorySyncPrivacyAdapter.forReview(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(OrganizationPrivacyRow),
        findsNWidgets(count <= 6 ? count : 0),
      );
      expect(
        find.text('全部 $count 个组织'),
        count > 6 ? findsOneWidget : findsNothing,
      );
      if (count == 1) {
        await tester.tap(find.text('Organization org0'));
        await tester.pumpAndSettle();
        expect(find.byType(OrganizationPrivacyDetailPage), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('12 organizations show only two exceptions and ten following', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 1200));
    final (_, c) = await fixture(12, custom: {1, 4});
    await tester.pumpWidget(
      app(
        PrivacySettingsPage(
          localPrivacy: c,
          syncPrivacy: createSyncPrivacyModule(
            InMemorySyncPrivacyAdapter.forReview(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(OrganizationPrivacyRow), findsNWidgets(2));
    expect(find.text('全部 12 个组织'), findsOneWidget);
    expect(find.text('10 个跟随默认'), findsOneWidget);
    expect(find.text('这里只列出和默认不一样的组织。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('detail follow off keeps bits, on saves defaults immediately', (
    tester,
  ) async {
    viewport(tester, const Size(1280, 1200));
    final (port, c) = await fixture(1);
    await tester.pumpWidget(
      app(
        OrganizationPrivacyDetailPage(
          controller: c,
          target: port.targets.communities.single,
        ),
      ),
    );
    await tester.pumpAndSettle();
    StarBridgeSwitch follow() => tester.widget<StarBridgeSwitch>(
      find.byWidgetPredicate(
        (w) =>
            w is StarBridgeSwitch &&
            w.controlKey == const Key('org-privacy-follow'),
      ),
    );
    expect(follow().value, isTrue);
    follow().onChanged!(false);
    await tester.pumpAndSettle();
    expect(follow().value, isFalse);
    expect(port.settings.communities!.single.fields, 1);
    final server = tester
        .widgetList<StarBridgeCheckboxTile>(find.byType(StarBridgeCheckboxTile))
        .singleWhere(
          (w) => w.controlKey == const Key('org-privacy-field-server'),
        );
    server.onChanged!(true);
    await tester.pumpAndSettle();
    expect(port.settings.communities!.single.fields, 9);
    follow().onChanged!(true);
    await tester.pumpAndSettle();
    expect(port.settings.communities!.single.fields, 1);
    expect(port.writes, 2);
    expect(follow().value, isTrue);
    expect(
      tester
          .widgetList<StarBridgeCheckboxTile>(
            find.byType(StarBridgeCheckboxTile),
          )
          .every((w) => w.onChanged == null),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'matrix default saves followers once and leaves custom untouched',
    (tester) async {
      viewport(tester, const Size(1280, 1200));
      final (port, c) = await fixture(3, custom: {2});
      final sync = createSyncPrivacyModule(
        InMemorySyncPrivacyAdapter.forReview(),
      );
      addTearDown(sync.dispose);
      await tester.pumpWidget(
        app(PrivacySettingsPage(localPrivacy: c, syncPrivacy: sync)),
      );
      await tester.pumpAndSettle();
      final matrix = tester.widget<SettingsVisibilityMatrix>(
        find.byType(SettingsVisibilityMatrix),
      );
      matrix.onChanged!('ship', 3, true);
      await tester.pumpAndSettle();
      expect(
        {for (final s in port.settings.communities!) s.code: s.fields},
        {'org0': 3, 'org1': 3, 'org2': 9},
      );
      expect(port.writes, 2);
      expect(port.stored, 3);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    '128 list searches filters paginates and retains three selections',
    (tester) async {
      viewport(tester, const Size(1280, 2400));
      // UI list harness deliberately does not relax the 64-scope wire contract.
      final targets = [for (var i = 0; i < 128; i++) target('org$i')];
      final scopes = {for (final t in targets) t.code: t.choice(fields: 9)};
      final writes = <String>[];
      late StateSetter rebuild;
      await tester.pumpWidget(
        app(
          StatefulBuilder(
            builder: (context, update) {
              rebuild = update;
              return OrganizationPrivacyAllPage(
                targets: targets,
                defaults: 1,
                scopeFor: (t) => scopes[t.code]!,
                onOpen: (_) {},
                onSetFields: (rows, fields) => rebuild(() {
                  for (final t in rows) {
                    scopes[t.code] = scopes[t.code]!.copyWith(fields: fields);
                    writes.add(t.code);
                  }
                }),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      void select(String code) => tester
          .widgetList<StarBridgeCheckboxTile>(
            find.byType(StarBridgeCheckboxTile),
          )
          .singleWhere((w) => w.controlKey == Key('privacy-orgs-select-$code'))
          .onChanged!(true);
      select('org0');
      select('org1');
      await tester.pumpAndSettle();
      tester
          .widget<OrganizationMemberPaginationBar>(
            find.byType(OrganizationMemberPaginationBar),
          )
          .pagination
          .onNext!();
      await tester.pumpAndSettle();
      expect(find.text('Organization org20'), findsOneWidget);
      expect(find.text('Organization org0'), findsNothing);
      select('org20');
      await tester.pumpAndSettle();
      expect(find.text('已选 3 个'), findsOneWidget);
      final toolbar = tester.widget<OrganizationMemberToolbar>(
        find.byType(OrganizationMemberToolbar),
      );
      toolbar.onSearch('ORG12');
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationPrivacyRow), findsNWidgets(9));
      expect(
        tester
            .widget<OrganizationMemberPaginationBar>(
              find.byType(OrganizationMemberPaginationBar),
            )
            .pagination
            .page,
        1,
      );
      await tester.tap(find.byKey(const Key('privacy-orgs-batch-follow')));
      await tester.pumpAndSettle();
      expect(writes, ['org0', 'org1', 'org20']);
      toolbar.onSearch('');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('privacy-orgs-filter-1')));
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationPrivacyRow), findsNWidgets(3));
      await tester.tap(find.byKey(const Key('privacy-orgs-filter-0')));
      await tester.pumpAndSettle();
      tester
          .widget<OrganizationMemberPaginationBar>(
            find.byType(OrganizationMemberPaginationBar),
          )
          .pagination
          .onPageSize!(50);
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationPrivacyRow), findsNWidgets(50));
      expect(find.text('已选 3 个'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
