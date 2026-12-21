import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_member_controls.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_chip.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';
import 'package:starbridge_flutter/features/settings/organization_event_sharing_row.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_all_page.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_detail_page.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_navigation.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_widgets.dart';
import 'package:starbridge_flutter/features/settings/privacy_bridge_editors.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';

import 'organization_privacy_pages_test.dart' show fixture;
import 'event_sharing_controller_test.dart' show Harness;
import 'local_privacy_page_test.dart' show app, viewport;

void main() {
  testWidgets('in-page stack preserves main scroll and all-org controls', (
    t,
  ) async {
    viewport(t, const Size(1280, 900));
    final (_, c) = await fixture(30);
    final sync = createSyncPrivacyModule(
      InMemorySyncPrivacyAdapter.forReview(),
    );
    addTearDown(sync.dispose);
    Widget page() => app(
      Row(
        children: [
          const SizedBox(width: 180, child: Text('settings navigation')),
          Expanded(
            child: PrivacySettingsPage(localPrivacy: c, syncPrivacy: sync),
          ),
        ],
      ),
    );
    await t.pumpWidget(page());
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('全部 30 个组织'));
    await t.pumpAndSettle();
    final main = t.widget<SettingsPageLayout>(
      find.byKey(const Key('privacy-settings-page')),
    );
    final scroll = t
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byWidget(main),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final offset = scroll.pixels;
    await t.tap(find.text('全部 30 个组织'));
    await t.pumpAndSettle();
    expect(find.text('settings navigation'), findsOneWidget);
    expect(find.byType(Scaffold), findsNWidgets(1)); // Only the app test frame.
    final toolbar = t.widget<OrganizationMemberToolbar>(
      find.byType(OrganizationMemberToolbar),
    );
    toolbar.searchController.text = 'ORG2';
    toolbar.onSearch('ORG2');
    await t.pumpAndSettle();
    final before = t.widget<OrganizationPrivacyAllPage>(
      find.byType(OrganizationPrivacyAllPage),
    );
    final target = before.targets[2];
    before.onOpen(target);
    await t.pumpAndSettle();
    expect(find.byType(OrganizationPrivacyDetailPage), findsOneWidget);
    await t.tap(find.byType(OrganizationPrivacyBack));
    await t.pumpAndSettle();
    expect(find.byType(OrganizationPrivacyRow), findsNWidgets(11));
    expect(
      t
          .widget<OrganizationMemberToolbar>(
            find.byType(OrganizationMemberToolbar),
          )
          .searchController
          .text,
      'ORG2',
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(OrganizationPrivacyAllPage), findsNothing);
    expect(scroll.pixels, offset);
    // Leaving and re-entering the section creates a fresh navigation owner.
    await t.pumpWidget(app(const SizedBox()));
    await t.pumpAndSettle();
    await t.pumpWidget(page());
    await t.pumpAndSettle();
    expect(find.byType(OrganizationPrivacyAllPage), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('local mouse back returns detail to main without a route', (
    t,
  ) async {
    viewport(t, const Size(1280, 1100));
    final (_, c) = await fixture(1);
    final nav = OrganizationPrivacyNavigationController();
    final owner = PrivacyBridgeEditors(null, null);
    addTearDown(nav.dispose);
    nav.openDetail(c.communityTargets!.communities.single);
    await t.pumpWidget(
      app(
        OrganizationPrivacyNavigation(
          controller: nav,
          privacy: c,
          editors: owner,
          main: const Text('privacy main'),
        ),
      ),
    );
    await t.pumpAndSettle();
    final center = t.getCenter(find.byType(OrganizationPrivacyDetailPage));
    final mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await mouse.down(center);
    await mouse.up();
    await t.pumpAndSettle();
    expect(find.text('privacy main'), findsOneWidget);
    expect(nav.canBack, isFalse);
    await t.pumpWidget(const SizedBox());
    owner.drafts.dispose();
  });

  testWidgets(
    'detail summarizes events and saves only the opened organization',
    (t) async {
      viewport(t, const Size(1280, 1600));
      final h = Harness();
      h.codes
        ..clear()
        ..addAll(['org0', 'org1']);
      final (port, c) = await fixture(2);
      // Match the exact membership timestamps, not just organization codes.
      h.joinedAt = port.targets.communities.first.joinedAt;
      final owner = PrivacyBridgeEditors(h.session, null)..acquire();
      await owner.events.refresh();
      await owner.events.saveChoices({
        'org0': const EventSharingChoice(enabled: true, selectedTypes: 3),
        'org1': const EventSharingChoice(enabled: true, selectedTypes: 32),
      });
      h.writes.clear();
      await t.pumpWidget(
        app(
          OrganizationPrivacyDetailPage(
            controller: c,
            target: port.targets.communities.first,
            events: owner,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(OrganizationPrivacyBack), findsNothing);
      expect(find.text('2 类'), findsOneWidget);
      await t.ensureVisible(find.text('事件'));
      await t.tap(find.text('事件'));
      await t.pumpAndSettle();
      final editor = t.widget<EventScopeEditor>(find.byType(EventScopeEditor));
      expect(editor.scopeKey, 'event-org0');
      editor.onChanged((choice) => choice.copyWith(selectedTypes: 1));
      await t.pumpAndSettle();
      expect(h.writes, hasLength(1));
      final rows =
          ((h.writes.single.payload['settings'] as Map)['communities'] as List)
              .cast<Map>();
      expect(rows.singleWhere((r) => r['code'] == 'org0')['choice'], {
        'enabled': true,
        'selectedTypes': 1,
      });
      expect(rows.singleWhere((r) => r['code'] == 'org1')['choice'], {
        'enabled': true,
        'selectedTypes': 32,
      });
      expect(port.writes, 0);
      expect(find.text('1 类'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      owner.release(owner.drafts.settled, () {});
      await t.pumpAndSettle();
      await t.runAsync(h.close);
    },
  );

  testWidgets('editor lists room only and exposes organization navigation', (
    t,
  ) async {
    viewport(t, const Size(1280, 1000));
    final h = Harness();
    await h.controller.refresh();
    var opened = false;
    await t.pumpWidget(
      app(
        EventSharingPage(
          session: h.session,
          controllerFactory: () => h.controller,
          onOpenOrganizations: () => opened = true,
        ),
      ),
    );
    await t.pumpAndSettle();
    final editors = t.widgetList<EventScopeEditor>(
      find.byType(EventScopeEditor),
    );
    expect(editors.single.scopeKey, 'event-room');
    expect(find.text('发给各个组织的游戏动态，在每个组织的隐私设置里单独选。'), findsOneWidget);
    await t.ensureVisible(find.text('打开组织'));
    await t.tap(find.text('打开组织'));
    expect(opened, isTrue);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(h.close);
  });

  testWidgets('all-org page restores filter, page and selection after detail', (
    t,
  ) async {
    viewport(t, const Size(1280, 1000));
    final (_, c) = await fixture(60, custom: {for (var i = 0; i < 60; i++) i});
    final nav = OrganizationPrivacyNavigationController()..openAll();
    final owner = PrivacyBridgeEditors(null, null);
    await t.pumpWidget(
      app(
        OrganizationPrivacyNavigation(
          controller: nav,
          privacy: c,
          editors: owner,
          main: const Text('main'),
        ),
      ),
    );
    await t.pumpAndSettle();
    final toolbar = t.widget<OrganizationMemberToolbar>(
      find.byType(OrganizationMemberToolbar),
    );
    toolbar.searchController.text = 'org';
    toolbar.onSearch('org');
    final customFilter = find.byWidgetPredicate(
      (w) =>
          w is StarBridgeChoiceChip &&
          w.controlKey == const Key('privacy-orgs-filter-2'),
    );
    await t.tap(customFilter);
    await t.pumpAndSettle();
    t
        .widget<OrganizationMemberPaginationBar>(
          find.byType(OrganizationMemberPaginationBar),
        )
        .pagination
        .onNext!();
    await t.pumpAndSettle();
    final org20 = find.byWidgetPredicate(
      (w) =>
          w is StarBridgeCheckboxTile &&
          w.controlKey == const Key('privacy-orgs-select-org20'),
    );
    await t.tap(org20);
    await t.pumpAndSettle();
    nav.openDetail(c.communityTargets!.communities[20]);
    await t.pumpAndSettle();
    nav.back();
    await t.pumpAndSettle();
    expect(t.widget<StarBridgeChoiceChip>(customFilter).selected, isTrue);
    expect(
      t
          .widget<OrganizationMemberPaginationBar>(
            find.byType(OrganizationMemberPaginationBar),
          )
          .pagination
          .page,
      2,
    );
    expect(t.widget<StarBridgeCheckboxTile>(org20).value, isTrue);
    expect(
      t
          .widget<OrganizationMemberToolbar>(
            find.byType(OrganizationMemberToolbar),
          )
          .searchController
          .text,
      'org',
    );
    await t.pumpWidget(const SizedBox());
    nav.dispose();
    owner.drafts.dispose();
  });

  testWidgets(
    'loading and pause block edits; in-flight event edits serialize',
    (t) async {
      viewport(t, const Size(1280, 1500));
      final h = Harness();
      await h.controller.refresh();
      h.codes
        ..clear()
        ..add('org0');
      final (port, _) = await fixture(1);
      h.joinedAt = port.targets.communities.single.joinedAt;
      final read = Completer<void>();
      h.beforeTargetsReply = () => read.future;
      final owner = PrivacyBridgeEditors(h.session, null)..acquire();
      Widget row(bool enabled) => app(
        OrganizationEventSharingRow(
          target: port.targets.communities.single,
          editors: owner,
          enabled: enabled,
          disabledReason: 'privacy.sharingBlocked.paused',
        ),
      );
      await t.pumpWidget(row(true));
      await t.pumpAndSettle();
      final eventRow = find.byWidgetPredicate(
        (w) => w is SettingsRow && w.id == 'org-privacy-events',
      );
      expect(t.widget<SettingsRow>(eventRow).enabled, isFalse);
      expect(find.byType(EventScopeEditor), findsNothing);
      read.complete();
      await t.pumpAndSettle();
      await t.tap(find.text('事件'));
      await t.pumpAndSettle();
      await t.pumpWidget(row(false));
      await t.pumpAndSettle();
      expect(
        t.widget<EventScopeEditor>(find.byType(EventScopeEditor)).canEdit,
        isFalse,
      );
      await t.pumpWidget(row(true));
      await t.pumpAndSettle();
      final save = Completer<void>();
      h.beforeSave = () => save.future;
      final editor = t.widget<EventScopeEditor>(find.byType(EventScopeEditor));
      editor.onChanged(
        (choice) => choice.copyWith(enabled: true, selectedTypes: 1),
      );
      await t.pumpAndSettle();
      expect(owner.events.changes.busy, isTrue);
      expect(t.widget<SettingsRow>(eventRow).enabled, isTrue);
      editor.onChanged((choice) => choice.copyWith(selectedTypes: 3));
      expect(h.writes, hasLength(1));
      save.complete();
      await t.pumpAndSettle();
      expect(h.writes, hasLength(2));
      expect(owner.events.choice('org0').selectedTypes, 3);
      await t.pumpWidget(const SizedBox());
      owner.release(owner.drafts.settled, () {});
      await t.pumpAndSettle();
      await t.runAsync(h.close);
    },
  );

  testWidgets('unavailable event row gives a reason without a bridge owner', (
    t,
  ) async {
    viewport(t, const Size(1280, 1000));
    final (port, _) = await fixture(1);
    await t.pumpWidget(
      app(
        OrganizationEventSharingRow(
          target: port.targets.communities.first,
          editors: null,
          enabled: true,
        ),
      ),
    );
    await t.pumpAndSettle();
    final row = t.widget<SettingsRow>(find.byType(SettingsRow));
    expect(row.enabled, isFalse);
    expect(row.hint, isNotEmpty);
    expect(row.onActivate, isNull);
    await t.pumpWidget(const SizedBox());
  });
}
