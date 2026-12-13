import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_view.dart';
import 'package:starbridge_flutter/features/communities/community_settings_workspace.dart';
import 'package:starbridge_flutter/features/communities/community_shortcuts.dart';
import 'package:starbridge_flutter/features/communities/example_communities.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_sources.dart';
import 'package:starbridge_flutter/features/settings/notification_organization_options.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/features/settings/organization_notification_pane.dart';
import 'package:starbridge_flutter/features/settings/organization_personal_settings.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'community_holo_test_support.dart';
import 'community_shortcuts_test.dart' show QueuedPort;

const _source = 'community-notification-source';

class _Notifications implements OrganizationNotificationSourcesPort {
  _Notifications(this.code, this.name);
  final String code, name;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<NotificationSourcesValue> read() async => NotificationSourcesValue(1, [
    NotificationSourceRule(
      sourceRef: _source,
      kind: NotificationSourceKind.community,
      displayName: name,
      contextLabel: '社区组织',
      organizationCode: code,
      mode: NotificationSourceMode.normal,
      organizationOptions: const NotificationOrganizationOptions(
        quietEnabled: true,
      ),
    ),
  ], supportsOrganizationOptions: true);
  @override
  Future<NotificationSourcesValue> save(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
  ) async => throw StateError('Test must not save');
  @override
  Future<NotificationSourcesValue> saveOrganizationOptions(
    NotificationSourcesValue original,
    Map<String, NotificationSourceMode> modes,
    Map<String, NotificationOrganizationOptions> options,
  ) async => throw StateError('Test must not save');
  @override
  void dispose() {}
}

Future<void> _rightClick(WidgetTester t, Finder target) async {
  final gesture = await t.startGesture(
    t.getCenter(target),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

Finder _row(String key) => find.byKey(ValueKey('community-shortcut-$key'));

/// Sidebar organization right-click (context menus, batch 2): open / copy
/// organization name / notification settings…, existing actions only.
void main() {
  late QueuedPort port;
  late CommunitiesModule model;
  late List<String> clipboard;

  Future<void> pump(
    WidgetTester tester, {
    bool notificationSettings = true,
  }) async {
    size(tester, const Size(800, 900));
    port = QueuedPort();
    port.rows = port.rows.take(3).toList();
    model = CommunitiesModule(port);
    clipboard = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          const Locale('zh', 'CN'),
        ),
        home: Scaffold(
          body: Column(
            children: [
              TextButton(onPressed: () {}, child: const Text('before')),
              SizedBox(
                width: 260,
                child: CommunityShortcuts(
                  module: model,
                  iconOnly: false,
                  selected: false,
                  activate: () async => true,
                  notificationSettings: notificationSettings,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    model.dispose();
  }

  testWidgets('a sidebar organization offers open, copy name and '
      'notification settings', (tester) async {
    await pump(tester);
    await _rightClick(tester, _row('0'));
    for (final label in ['打开', '复制组织名称', '通知设置…']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(port.writes, isEmpty, reason: 'opening the menu runs nothing');
    await tester.tap(find.text('复制组织名称'));
    await tester.pumpAndSettle();
    expect(clipboard, ['组织 0']);
    expect(model.selected, isNull);

    await _rightClick(tester, _row('0'));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(model.selected?.key, '0');
    expect(model.settingsDestination, isNull);

    await _rightClick(tester, _row('1'));
    await tester.tap(find.text('通知设置…'));
    await tester.pumpAndSettle();
    expect(model.selected?.key, '1');
    expect(model.settingsDestination, ('1', 'notifications'));
    expect(nativeViewportMenus.value, 0, reason: 'lease returned on close');
    expect(tester.takeException(), isNull);
    await done(tester);
  });

  testWidgets('the row is its only Tab stop; the menu key opens the menu on '
      'it, focus comes back, and Enter still opens the organization', (
    tester,
  ) async {
    await pump(tester);
    final region = tester.widget<StarBridgeContextRegion>(
      find.ancestor(
        of: _row('0'),
        matching: find.byType(StarBridgeContextRegion),
      ),
    );
    expect(region.childOwnsFocus, isTrue);
    final node = region.focusNode;
    node.requestFocus();
    await tester.pump();
    expect(
      find.descendant(
        of: _row('0'),
        matching: find.byElementPredicate((e) => e == node.context),
        matchRoot: true,
      ),
      findsOneWidget,
      reason: 'the menu node is the row control itself',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    final before = FocusManager.instance.primaryFocus;
    expect(before, isNot(node));
    expect(
      find
          .ancestor(of: _row('0'), matching: find.byType(Focus))
          .evaluate()
          .map((e) => (e.widget as Focus).focusNode),
      isNot(contains(before)),
      reason: 'no invisible stop wraps the row',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('复制组织名称'), findsOneWidget);
    expect(nativeViewportMenus.value, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('复制组织名称'), findsNothing);
    expect(nativeViewportMenus.value, 0);
    expect(node.hasPrimaryFocus, isTrue);
    expect(model.selected, isNull, reason: 'the keyboard menu opened nothing');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(model.selected?.key, '0');
    await done(tester);
  });

  testWidgets('without notification settings (the game menu) the item is '
      'not offered', (tester) async {
    await pump(tester, notificationSettings: false);
    await _rightClick(tester, _row('0'));
    expect(find.text('打开'), findsOneWidget);
    expect(find.text('复制组织名称'), findsOneWidget);
    expect(find.text('通知设置…'), findsNothing);
    await done(tester);
  });

  testWidgets('a display-only (cached) row has no menu and no extra stop', (
    tester,
  ) async {
    size(tester, const Size(800, 900));
    port = QueuedPort()
      ..rows = [
        const CommunityCard(
          targetRef: 'cached',
          organizationRef: 'cached',
          name: '缓存组织',
          relationship: 'member',
          displayOnly: true,
        ),
      ];
    model = CommunitiesModule(port);
    await tester.pumpWidget(
      app(
        SizedBox(
          width: 260,
          child: CommunityShortcuts(
            module: model,
            iconOnly: false,
            selected: false,
            activate: () async => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(StarBridgeContextRegion), findsNothing);
    await done(tester);
  });

  test(
    'a settings request belongs to its organization and is taken once',
    () async {
      final port = QueuedPort()..rows = QueuedPort().rows.take(3).toList();
      final model = CommunitiesModule(port);
      await model.refreshJoined();
      final first = model.joined[0], second = model.joined[1];
      await model.openJoinedSettings(first, 'notifications');
      expect(model.settingsDestination, ('0', 'notifications'));
      expect(model.takeSettingsDestination('1'), isNull);
      expect(model.takeSettingsDestination('0'), 'notifications');
      expect(model.takeSettingsDestination('0'), isNull);

      await model.openJoinedSettings(second, 'notifications');
      // A plain opening afterwards never inherits the request.
      await model.openJoined(first);
      expect(model.settingsDestination, isNull);

      await model.openJoinedSettings(second, 'notifications');
      port.changes.add(null);
      expect(model.settingsDestination, isNull, reason: 'account change');
      model.dispose();
    },
  );

  group('settings workspace request', () {
    late ExampleCommunities example;
    const target = '00000000000000000000000000000002';

    Future<Widget> settings(CommunitySettingsRequest? request, Key key) async {
      final workspace = await example.readWorkspace(target, '', 0);
      return app(
        OrganizationPersonalSettings(
          privacy: null,
          notificationSources: () =>
              _Notifications(workspace.code, workspace.name),
          child: CommunitySettingsWorkspace(
            key: key,
            port: example,
            workspace: workspace,
            targetRef: target,
            requestedTab: request,
            onMembers: () {},
            hasDangerActions: false,
            dangerActions: const SizedBox.shrink(),
          ),
        ),
      );
    }

    testWidgets('opens the asked page on first show, once', (tester) async {
      size(tester, const Size(1440, 900));
      example = ExampleCommunities();
      addTearDown(example.close);
      final request = CommunitySettingsRequest('notifications');
      await tester.pumpWidget(await settings(request, const Key('a')));
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationNotificationPane), findsOneWidget);
      expect(request.taken, isTrue);
      // A rebuilt settings page (left and came back) does not jump again.
      await tester.pumpWidget(await settings(request, const Key('b')));
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationNotificationPane), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an open settings page switches to the asked page', (
      tester,
    ) async {
      size(tester, const Size(1440, 900));
      example = ExampleCommunities();
      addTearDown(example.close);
      await tester.pumpWidget(await settings(null, const Key('a')));
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationNotificationPane), findsNothing);
      final request = CommunitySettingsRequest('notifications');
      await tester.pumpWidget(await settings(request, const Key('a')));
      await tester.pumpAndSettle();
      expect(find.byType(OrganizationNotificationPane), findsOneWidget);
      expect(request.taken, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('page hand-over (R1 P2-1, P2-2, P2-4)', () {
    late ExampleCommunities example;
    late CommunitiesModule module;

    Future<void> mountPage(WidgetTester tester) async {
      size(tester, const Size(1700, 1000));
      example = ExampleCommunities();
      module = CommunitiesModule(example);
      final workspace = await example.readWorkspace(
        '00000000000000000000000000000002',
        '',
        0,
      );
      await tester.pumpWidget(
        app(
          Row(
            children: [
              SizedBox(
                width: 260,
                child: CommunityShortcuts(
                  module: module,
                  iconOnly: false,
                  selected: true,
                  activate: () async => true,
                  notificationSettings: true,
                ),
              ),
              Expanded(
                child: OrganizationPersonalSettings(
                  privacy: null,
                  notificationSources: () =>
                      _Notifications(workspace.code, workspace.name),
                  child: CommunitiesPage(
                    createPort: () => example,
                    module: module,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      module.dispose();
    }

    List<CommunityCard> members() => [
      for (final row in module.joined)
        if (const {'owner', 'member'}.contains(row.relationship)) row,
    ];

    testWidgets('notification settings from the menu lands on that '
        'organization\'s notifications page', (tester) async {
      await mountPage(tester);
      final target = members().first;
      await _rightClick(tester, _row(target.key));
      await tester.tap(find.text('通知设置…'));
      await tester.pumpAndSettle();
      expect(module.selected?.key, target.key);
      expect(module.settingsDestination, isNull, reason: 'handed over');
      expect(find.byType(OrganizationNotificationPane), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('a request left untaken never follows the workspace to '
        'another organization', (tester) async {
      await mountPage(tester);
      final rows = members();
      expect(rows.length, greaterThan(1));
      await module.openJoined(rows[0]);
      await tester.pumpAndSettle();
      final view = tester.state<CommunityWorkspaceViewState>(
        find.byType(CommunityWorkspaceView),
      );
      final stale = view.settingsRequest = CommunitySettingsRequest(
        'notifications',
      );
      await module.openJoined(rows[1]);
      await tester.pumpAndSettle();
      expect(stale.taken, isTrue);
      await unmount(tester);
    });

    test('a declined activation asks for nothing', () async {
      final example = ExampleCommunities();
      final module = CommunitiesModule(example);
      await module.refreshJoined();
      final row = module.joined.firstWhere(
        (r) => const {'owner', 'member'}.contains(r.relationship),
      );
      await module.openJoined(row);
      expect(module.selected?.key, row.key);
      await module.openJoinedSettings(
        row,
        'notifications',
        activate: () async => false,
      );
      expect(module.settingsDestination, isNull);
      module.dispose();
      await example.close();
    });

    testWidgets('declining to leave a chat draft stays in chat and a later '
        'visit to settings does not jump', (tester) async {
      await mountPage(tester);
      final target = members().first;
      await module.openJoined(target);
      await tester.pumpAndSettle();
      await enterCommunitySection(tester, 'chat');
      await tester.pumpAndSettle();
      final view = tester.state<CommunityWorkspaceViewState>(
        find.byType(CommunityWorkspaceView),
      );
      await view.selectWorkspaceSection('chat');
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('community-chat-input'));
      expect(input, findsOneWidget);
      await tester.enterText(input, '未发送的草稿');
      await tester.pumpAndSettle();

      await _rightClick(tester, _row(target.key));
      await tester.tap(find.text('通知设置…'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'leave asked');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('继续编辑'),
        ),
      );
      await tester.pumpAndSettle();
      expect(view.workspaceSection, 'chat');
      expect(view.settingsRequest?.taken, isTrue);
      expect(find.byType(OrganizationNotificationPane), findsNothing);
      await unmount(tester);
    });
  });
}
