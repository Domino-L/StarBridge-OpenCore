import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_page.dart';
import 'package:starbridge_flutter/features/settings/game_id_visibility_setting.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_port.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_scope_sections.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_group.dart';
import 'package:starbridge_flutter/features/settings/organization_privacy_widgets.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import 'community_sharing_test.dart' show SharingFixture;
import 'event_sharing_controller_test.dart' show Harness;
import 'game_id_visibility_test.dart' show Fixture;
import 'local_privacy_page_test.dart'
    show MemoryPrivacy, app, scopeCheckbox, viewport;

Future<void> _showPage(
  WidgetTester tester,
  LocalPrivacyPort port, {
  BridgeClientSession? session,
}) async {
  viewport(tester, const Size(1280, 1200));
  final local = LocalPrivacyController(port);
  final sync = createSyncPrivacyModule(InMemorySyncPrivacyAdapter.forReview());
  addTearDown(local.dispose);
  addTearDown(sync.dispose);
  await tester.pumpWidget(
    app(
      PrivacySettingsPage(
        localPrivacy: local,
        syncPrivacy: sync,
        eventSession: session,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _row(String id) => find.byKey(settingsRowKey('privacy-$id'));

void main() {
  for (final (id, section, title) in const [
    ('events', 'events', '游戏动态'),
    ('game-id', 'gameId', '游戏 ID 展示'),
    ('room-disclosure', 'room', '同房间的人能看到什么'),
  ]) {
    testWidgets('$id opens its own editor and returns to expanded More', (
      tester,
    ) async {
      final events = section == 'events' ? Harness() : null;
      final game = section == 'gameId' ? Fixture() : null;
      final port = MemoryPrivacy();
      await _showPage(tester, port, session: events?.session ?? game?.session);
      final main = find.byKey(const Key('privacy-settings-page'));
      final page = find.byKey(Key('privacy-section-$section'));
      expect(_row(id), findsNothing);
      await _tap(tester, _row('more'));
      expect(
        find.descendant(of: _row(id), matching: find.text(title)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _row(id), matching: find.byType(SettingsChevron)),
        findsOneWidget,
      );
      expect(page, findsNothing);
      await _tap(tester, _row(id));
      expect(main, findsNothing);
      expect(page, findsOneWidget);
      expect(
        find.descendant(of: page, matching: find.text(title)),
        findsOneWidget,
      );
      switch (section) {
        case 'events':
          final editor = find.byType(EventSharingPage);
          expect(tester.widget<EventSharingPage>(editor).embedded, isTrue);
          expect(
            find.descendant(
              of: editor,
              matching: find.byType(SingleChildScrollView),
            ),
            findsNothing,
          );
          expect(find.text('发送游戏动态'), findsOneWidget);
        case 'gameId':
          expect(
            find.descendant(
              of: find.byType(GameIdVisibilitySetting),
              matching: find.byType(StarBridgeSwitch),
            ),
            findsNWidgets(4),
          );
        case 'room':
          expect(find.byType(LocalPrivacyRoomSection), findsOneWidget);
          expect(scopeCheckbox('room', 'ship'), findsOneWidget);
      }
      await _tap(
        tester,
        find.descendant(
          of: find.byType(OrganizationPrivacyBack),
          matching: find.byType(StarBridgeActionButton),
        ),
      );
      expect(page, findsNothing);
      expect(main, findsOneWidget);
      expect(_row(id), findsOneWidget);
      expect(port.writes, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      if (events != null) await tester.runAsync(events.close);
      if (game != null) await tester.runAsync(game.close);
    });
  }

  for (final (fields, summary) in const [(0, '不共享'), (5, '2 项'), (63, '4 项')]) {
    testWidgets('room chevron counts only realtime fields in $fields', (
      tester,
    ) async {
      final port = MemoryPrivacy()
        ..snapshot = LocalPrivacySnapshot(
          revision: 1,
          settings: LocalPrivacySettings.editorDefaults.copyWith(
            roomFields: fields,
          ),
        );
      await _showPage(tester, port);
      await _tap(tester, _row('more'));
      final chevron = find.descendant(
        of: _row('room-disclosure'),
        matching: find.byType(SettingsChevron),
      );
      expect(
        find.descendant(of: chevron, matching: find.text(summary)),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
    'unsupported organization title and hint align with the master row',
    (tester) async {
      await _showPage(tester, MemoryPrivacy());
      final status = _organizationStatus(tester, 'unsupported');
      final title = find.descendant(
        of: status,
        matching: find.text('逐组织设置暂不可用'),
      );
      final hint = find.descendant(
        of: status,
        matching: find.text('暂时不能给每个组织单独设置，连接升级后可用。'),
      );
      final master = find.descendant(
        of: _row('live-sharing'),
        matching: find.text('共享我的游戏状态'),
      );
      final left = tester.getTopLeft(master).dx;
      expect(tester.getTopLeft(title).dx, closeTo(left, 1));
      expect(tester.getTopLeft(hint).dx, closeTo(left, 1));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final state in ['failed', 'empty', 'migration']) {
    testWidgets('organization $state uses one row without a second heading', (
      tester,
    ) async {
      final port = SharingFixture()..failTargets = state == 'failed';
      if (state == 'empty') {
        port.settings = port.settings.copyWith(communities: []);
        port.targets = CommunitySharingTargets(communities: []);
      }
      await _showPage(tester, port);
      final status = _organizationStatus(tester, state);
      if (state == 'failed') {
        final action = tester.widget<SettingsRow>(status).trailing;
        expect(action, isA<StarBridgeActionButton>());
        expect(
          (action as StarBridgeActionButton).controlKey,
          const Key('privacy-organizations-retry'),
        );
        port.failTargets = false;
        await _tap(
          tester,
          find.descendant(
            of: status,
            matching: find.byType(StarBridgeActionButton),
          ),
        );
        _organizationStatus(tester, 'migration');
      }
      expect(port.writes, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }
}

Finder _organizationStatus(WidgetTester tester, String state) {
  final group = find.byType(OrganizationPrivacyGroup);
  expect(find.descendant(of: group, matching: find.text('社区组织')), findsNothing);
  final section = find.descendant(
    of: group,
    matching: find.byType(LocalPrivacyOrganizationsSection),
  );
  expect(
    tester.widget<LocalPrivacyOrganizationsSection>(section).inGroup,
    isTrue,
  );
  final panel = find.descendant(
    of: section,
    matching: find.byKey(Key('privacy-organizations-$state')),
  );
  final row = find.descendant(of: panel, matching: find.byType(SettingsRow));
  expect(row, findsOneWidget);
  return row;
}
