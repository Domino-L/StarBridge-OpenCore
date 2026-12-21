import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';

import 'dart:async';

import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_page.dart';

import '../features/communities/community_visitor_profile_test.dart'
    show VisitorPort;
import '../features/friends/social_layout_test.dart' show capture, loadFonts;

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show SuitePressable, SuiteSideNav, SuiteSideNavState;
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_caption_action.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/features/tools/tools_page.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_page.dart';

Finder shellHint(String message) => find.byWidgetPredicate(
  (widget) =>
      widget is Tooltip && widget.message == message ||
      widget is StarBridgeTooltip && widget.message == message,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('头像菜单个人机库排在个人页面之后，打开机库侧栏无选中项', (tester) async {
    await _pumpShell(tester);
    final paneFinder = find.byType(StarBridgeNavigationPane);
    expect(
      find.descendant(of: paneFinder, matching: find.text('个人机库')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('account-command')));
    await tester.pumpAndSettle();
    final profile = find.text('个人页面');
    final hangar = find.text('个人机库');
    expect(profile, findsOneWidget);
    expect(hangar, findsOneWidget);
    expect(
      tester.getCenter(hangar).dy,
      greaterThan(tester.getCenter(profile).dy),
    );
    await tester.tap(hangar);
    await tester.pumpAndSettle();
    expect(
      tester.widget<StarBridgeNavigationPane>(paneFinder).selected.route,
      '/hangar',
    );
    final rows = tester.widgetList<ShellNavigationItem>(
      find.descendant(
        of: paneFinder,
        matching: find.byType(ShellNavigationItem),
      ),
    );
    expect(rows.every((row) => !row.selected), isTrue);
    final nav = tester.state<SuiteSideNavState>(
      find.descendant(of: paneFinder, matching: find.byType(SuiteSideNav)),
    );
    expect(nav.indicatorRect, isNull);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'source label uses spare title-bar space and truncates only when needed',
    (tester) async {
      const source = '由预设绑定：星海舰桥远航协作组织';
      final chrome = InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection.copyWith(
          overlay: const OverlaySceneProjection(
            options: [
              OverlaySceneOption(id: 'preset', labelKey: '', label: source),
            ],
            preferredSceneId: 'preset',
            actualSceneId: 'preset',
            canChange: true,
          ),
        ),
      );
      await _pumpShell(tester, shellChrome: chrome);
      tester.view.physicalSize = const Size(2560, 1440);
      await tester.pumpAndSettle();
      final label = find.descendant(
        of: find.byKey(const Key('overlay-scene-selector')),
        matching: find.text(source),
      );
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        false,
      );
      expect(
        tester.getSize(find.byKey(const Key('overlay-scene-selector'))).width,
        greaterThan(160),
      );
      tester.view.physicalSize = const Size(1280, 720);
      await tester.pumpAndSettle();
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        false,
      );
      tester.view.physicalSize = const Size(800, 720);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Windows social buttons open independent singleton windows without leaving the workspace',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      const channel = MethodChannel('starbridge/friends-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final socialCalls = <String>[];
      for (final kind in ['messages', 'notifications']) {
        messenger.setMockMethodCallHandler(
          MethodChannel('starbridge/$kind-primary'),
          (call) async {
            if (call.method == 'show') socialCalls.add(kind);
            return call.method == 'show' ? true : null;
          },
        );
      }
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? true : null;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
        for (final kind in ['messages', 'notifications']) {
          messenger.setMockMethodCallHandler(
            MethodChannel('starbridge/$kind-primary'),
            null,
          );
        }
      });
      await _pumpShell(
        tester,
        accountPort: InMemoryAccountAdapter.forReview(
          AccountReviewState.signedIn,
        ),
      );
      await tester.tap(shellHint('好友'));
      await tester.pumpAndSettle();

      expect(calls.where((c) => c.method == 'show').length, 1);
      await tester.tap(shellHint('好友'));
      await tester.pumpAndSettle();
      final shows = calls.where((c) => c.method == 'show').toList();
      expect(shows.length, 2);
      expect(
        (shows[0].arguments as Map)['opening'],
        (shows[1].arguments as Map)['opening'],
      );
      await tester.tap(shellHint('消息'));
      await tester.pumpAndSettle();

      expect(socialCalls, ['messages']);
      await tester.tap(shellHint('通知'));
      await tester.pumpAndSettle();
      expect(socialCalls, ['messages', 'notifications']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'visitor wallpaper fills the shell workspace behind navigation at QHD',
    (tester) async {
      await loadFonts();
      final boundary = GlobalKey();
      tester.view.physicalSize = const Size(2560, 1392);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final port = VisitorPort();
      addTearDown(port.changes.close);
      final composition = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: StarBridgeApp(composition: composition),
        ),
      );
      await tester.pumpAndSettle();
      final source = tester.element(find.byType(StarBridgeShell));
      final nav = UserInteractionScope.maybeOf(source)!.navigation;
      unawaited(
        nav.open!(
          source,
          (_) => UserProfilePage(
            port: port,
            target: const UserTarget.community('organization', 'member'),
          ),
          'navigation.profile',
        ),
      );
      await tester.pumpAndSettle();
      final page = tester.getRect(find.byType(UserProfilePage));
      final background = tester.getRect(
        find.byKey(const Key('profile-page-wallpaper-stack')),
      );
      expect(background, page);
      final toolbar = tester.getRect(
        find.byKey(const Key('visitor-profile-toolbar')),
      );
      expect(background.contains(toolbar.topLeft), isTrue);
      expect(background.contains(toolbar.bottomRight), isTrue);
      expect(find.byKey(const Key('visitor-profile-back')), findsOneWidget);
      // The wallpaper starts directly under shell chrome, not after two extra rows.
      expect(page, tester.getRect(find.byType(Navigator).last));
      expect((page.width / page.height - 16 / 9).abs(), lessThan(0.06));
      await capture(tester, boundary, 'visitor-profile-full-background-qhd');
      final before = port.reads;
      await tester.tap(find.byKey(const Key('visitor-profile-refresh')));
      await tester.pumpAndSettle();
      expect(port.reads, greaterThan(before));
      await tester.tap(find.byKey(const Key('visitor-profile-back')));
      await tester.pumpAndSettle();
      expect(find.byType(PersonalProfilePage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'avatar page stays inside shell and returns to the same source state',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      final composition = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      await tester.pumpWidget(
        StarBridgeApp(composition: composition, navigationRequests: requests),
      );
      await tester.pumpAndSettle();
      requests.value = const OpenDestinationIntent('/marketplace');
      await tester.pumpAndSettle();
      final original = tester.state(find.byType(MarketplacePage));
      final source = tester.element(find.byType(MarketplacePage));
      final nav = UserInteractionScope.maybeOf(source)!.navigation;
      unawaited(
        nav.open!(
          source,
          (_) => const Text('Visitor full page'),
          'navigation.profile',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Visitor full page'), findsOneWidget);
      expect(find.byType(StarBridgeShell), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(MarketplacePage), findsNothing);
      final visitorContext = tester.element(find.text('Visitor full page'));
      final leave = UserPageLeaveScope.maybeOf(visitorContext)!;
      var allowLeave = false;
      leave.confirm = () async => allowLeave;
      await tester.tap(find.byKey(const Key('user-page-back')));
      await tester.pumpAndSettle();
      expect(find.text('Visitor full page'), findsOneWidget);
      requests.value = const OpenDestinationIntent('/settings/privacy');
      await tester.pumpAndSettle();
      expect(find.text('Visitor full page'), findsOneWidget);
      requests.value = null;
      allowLeave = true;
      await tester.tap(find.byKey(const Key('user-page-back')));
      await tester.pumpAndSettle();
      expect(
        identical(tester.state(find.byType(MarketplacePage)), original),
        isTrue,
      );
      unawaited(
        nav.open!(
          source,
          (_) => const Text('Visitor full page'),
          'navigation.profile',
        ),
      );
      await tester.pumpAndSettle();
      requests.value = const OpenDestinationIntent('/settings/privacy');
      await tester.pumpAndSettle();
      expect(find.text('Visitor full page'), findsNothing);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      requests.dispose();
    },
  );
  testWidgets(
    'privacy shortcut opens the existing settings workspace without a modal',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      final composition = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      await tester.pumpWidget(
        StarBridgeApp(composition: composition, navigationRequests: requests),
      );
      await tester.pumpAndSettle();
      requests.value = const OpenDestinationIntent('/settings/privacy');
      await tester.pumpAndSettle();
      expect(
        tester.widget<SettingsPage>(find.byType(SettingsPage)).initialSection,
        SettingsSection.syncPrivacy,
      );
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      requests.dispose();
    },
  );

  testWidgets(
    'personalization shortcut opens the existing settings workspace without a modal',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      final composition = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      await tester.pumpWidget(
        StarBridgeApp(composition: composition, navigationRequests: requests),
      );
      await tester.pumpAndSettle();
      requests.value = const OpenDestinationIntent('/settings/personalization');
      await tester.pumpAndSettle();
      expect(
        tester.widget<SettingsPage>(find.byType(SettingsPage)).initialSection,
        SettingsSection.personalization,
      );
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      requests.dispose();
    },
  );

  testWidgets(
    'data shortcut opens the existing settings workspace without a modal',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      final composition = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      await tester.pumpWidget(
        StarBridgeApp(composition: composition, navigationRequests: requests),
      );
      await tester.pumpAndSettle();
      requests.value = const OpenDestinationIntent('/settings/data');
      await tester.pumpAndSettle();
      expect(
        tester.widget<SettingsPage>(find.byType(SettingsPage)).initialSection,
        SettingsSection.dataRecords,
      );
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      requests.dispose();
    },
  );

  testWidgets('native window intents stay behind the window port', (
    tester,
  ) async {
    final windowChrome = InMemoryWindowChrome();
    await _pumpShell(tester, windowChrome: windowChrome);

    expect(shellHint('关闭'), findsOneWidget);
    expect(shellHint('保存进度并关闭'), findsNothing);
    for (final label in ['最小化', '最大化', '关闭']) {
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is StarBridgeCaptionAction && w.label == label,
        ),
      );
    }
    await tester.pump();

    expect(windowChrome.commands, ['minimize', 'toggleMaximize', 'close']);
  });

  testWidgets('maximize control changes to restore while maximized', (
    tester,
  ) async {
    final windowChrome = InMemoryWindowChrome();
    await _pumpShell(tester, windowChrome: windowChrome);

    await tester.tap(find.byKey(const Key('window-maximize-control')));
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (w) => w is StarBridgeCaptionAction && w.label == '还原',
      ),
      findsOneWidget,
    );

    windowChrome.setMaximizedForTest(false);
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (w) => w is StarBridgeCaptionAction && w.label == '最大化',
      ),
      findsOneWidget,
    );
  });

  testWidgets('registry navigation opens the upcoming operations destination', (
    tester,
  ) async {
    await _pumpShell(tester);

    expect(find.text('首页'), findsOneWidget);
    await tester.tap(find.text('行动'));
    await tester.pumpAndSettle();

    expect(find.text('行动'), findsWidgets);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('shell-title-switcher')),
        matching: find.text('行动'),
      ),
      findsOneWidget,
    );
    expect(find.text('组织与舰队的目标性协作（即将推出）'), findsNothing);
    final semantics = tester.getSemantics(
      find.byKey(const Key('operations-coming-soon-semantics')),
    );
    expect(semantics.label, contains('即将推出'));
  });

  testWidgets('disconnected review state never presents a false online path', (
    tester,
  ) async {
    await _pumpShell(tester);

    expect(find.text('客户端连接中断'), findsOneWidget);
    expect(find.text('本机服务暂时不可用，正在自动重新连接。'), findsOneWidget);
    expect(find.text('游戏 未运行'), findsNothing);
    expect(find.text('身份 待确认'), findsNothing);
    expect(find.text('网络 等待主机'), findsNothing);
    expect(find.text('未登录'), findsOneWidget);
    expect(find.byKey(const Key('connection-status-notice')), findsOneWidget);
    expect(shellHint('本机服务未连接，暂时无法更改'), findsOneWidget);
  });

  testWidgets('healthy and expected idle state omits the status notice', (
    tester,
  ) async {
    final chrome = InMemoryShellChrome(
      initial: InMemoryShellChrome.connectedProjection,
    );
    await _pumpShell(tester, shellChrome: chrome);

    expect(find.byKey(const Key('connection-status-notice')), findsNothing);
    expect(find.text('主机 已连接'), findsNothing);
    expect(find.text('游戏 未运行'), findsNothing);
  });

  testWidgets(
    'account issue remains actionable in the status strip and top-right',
    (tester) async {
      await _pumpShell(
        tester,
        shellChrome: InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection,
        ),
        accountPort: InMemoryAccountAdapter.forReview(
          AccountReviewState.reauthorizationRequired,
        ),
      );

      expect(find.byKey(const Key('connection-status-notice')), findsOneWidget);
      expect(find.byKey(const Key('connection-status-retry')), findsOneWidget);
      expect(find.byKey(const Key('account-status-issue')), findsOneWidget);
      expect(find.text('SCM 登录需要更新'), findsWidgets);

      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      expect(find.text('请重新登录以继续同步账号与舰队资料。'), findsWidgets);

      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connection-status-retry')));
      await tester.pumpAndSettle();

      expect(find.text('Aster Lin'), findsWidgets);
      expect(find.byKey(const Key('account-status-issue')), findsNothing);
      expect(find.byKey(const Key('connection-status-notice')), findsNothing);
    },
  );

  testWidgets(
    'account initialization is presented as loading, not signed out',
    (tester) async {
      await _pumpShell(
        tester,
        accountPort: _PendingAccountPort(),
        settle: false,
      );

      expect(find.byKey(const Key('account-avatar-loading')), findsOneWidget);
      expect(find.text('正在读取账号状态…'), findsOneWidget);
      expect(find.text('未登录'), findsNothing);
    },
  );

  testWidgets(
    'account status retry stays visibly busy until refresh finishes',
    (tester) async {
      final accountPort = _DelayedRetryAccountPort();
      await _pumpShell(
        tester,
        shellChrome: InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection,
        ),
        accountPort: accountPort,
      );

      expect(find.text('无法连接服务器'), findsWidgets);
      expect(find.text('无法连接 StarBridge 服务器'), findsNothing);

      await tester.tap(find.byKey(const Key('connection-status-retry')));
      await tester.pump();

      expect(
        find.byKey(const Key('connection-status-retry-loading')),
        findsOneWidget,
      );
      expect(find.text('正在重试…'), findsOneWidget);
      expect(
        _pressHandler(tester, find.byKey(const Key('connection-status-retry'))),
        isNull,
      );

      accountPort.completeRetry();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('connection-status-retry-loading')),
        findsNothing,
      );
      expect(find.text('立即重试'), findsOneWidget);
    },
  );

  testWidgets('host status retry stays visibly busy until reconnect finishes', (
    tester,
  ) async {
    final retry = Completer<void>();
    await _pumpShell(tester, onRetryConnection: () => retry.future);

    await tester.tap(find.byKey(const Key('connection-status-retry')));
    await tester.pump();

    expect(
      find.byKey(const Key('connection-status-retry-loading')),
      findsOneWidget,
    );
    expect(find.text('正在重试…'), findsOneWidget);

    retry.complete();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('connection-status-retry-loading')),
      findsNothing,
    );
    expect(find.text('立即重试'), findsOneWidget);
  });

  for (final testCase in const [
    (state: ConnectionVisualState.pending, label: 'pending'),
    (state: ConnectionVisualState.limited, label: 'limited'),
    (state: ConnectionVisualState.stale, label: 'stale'),
  ]) {
    testWidgets('${testCase.label} status uses its semantic surface color', (
      tester,
    ) async {
      final chrome = InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection.copyWith(
          connectionIssue: ConnectionIssueProjection(
            domain: ConnectionStatusDomain.network,
            titleKey: 'connection.account.unavailable.title',
            detailKey: 'connection.account.unavailable.detail',
            state: testCase.state,
          ),
        ),
      );
      await _pumpShell(tester, shellChrome: chrome);

      final notice = tester.widget<Container>(
        find.byKey(const Key('connection-status-notice')),
      );
      final decoration = notice.decoration! as BoxDecoration;
      final tokens = tester.element(find.byType(StarBridgeShell)).tokens;
      final expected = switch (testCase.state) {
        ConnectionVisualState.pending => tokens.colors.infoSoft,
        ConnectionVisualState.limited ||
        ConnectionVisualState.stale => tokens.colors.warningSoft,
        _ => throw StateError('Unexpected test state.'),
      };
      expect(decoration.color, expected);
    });
  }

  testWidgets('overlay preference remains distinct from the actual host scene', (
    tester,
  ) async {
    final chrome = InMemoryShellChrome(
      initial: InMemoryShellChrome.connectedProjection,
    );
    await _pumpShell(tester, shellChrome: chrome);

    // Shell and settings share the same source menu. The trigger tooltip now
    // explains source scope, so locate the stable interactive control instead.
    await tester.tap(find.byKey(const Key('overlay-scene-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('行动信息'));
    await tester.pumpAndSettle();

    expect(chrome.projection.value.overlay.preferredSceneId, 'operation');
    expect(chrome.projection.value.overlay.actualSceneId, 'default');
  });

  testWidgets(
    'unavailable top actions remain visible without selecting pages',
    (tester) async {
      await _pumpShell(tester);
      for (final kind in ['friends', 'notifications', 'messages']) {
        final button = find.byKey(ValueKey('top-action-$kind'));
        expect(button, findsOneWidget);
        expect(tester.widget<IconButton>(button).onPressed, isNull);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      expect(find.byKey(const Key('friends-roster-count')), findsNothing);
      expect(
        find.text('仅 Windows 版提供独立窗口'),
        findsNothing,
        reason: 'reason is shown on hover or keyboard focus',
      );
    },
  );
  testWidgets('available marketplace and tools have truthful destinations', (
    tester,
  ) async {
    await _pumpShell(tester);

    await tester.tap(find.text('交易大厅'));
    await tester.pumpAndSettle();
    expect(find.byType(MarketplacePage), findsOneWidget);
    expect(
      find.byKey(const Key('marketplace-deferred-destination')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('/tools')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tools-deferred-destination')), findsNothing);
    expect(find.byType(ToolsPage), findsOneWidget);
    expect(find.byKey(const Key('tool-exec-hangar')), findsOneWidget);
    expect(find.text('行政机库'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tool-exec-hangar')));
    await tester.pumpAndSettle();
    expect(find.byType(ExecHangarPage), findsOneWidget);
    expect(find.byType(ToolsPage), findsNothing);
    expect(find.byKey(const Key('exec-refresh')), findsOneWidget);
    expect(find.text('返回工具'), findsOneWidget);
    await tester.tap(find.text('返回工具'));
    await tester.pumpAndSettle();
    expect(find.byType(ToolsPage), findsOneWidget);
    expect(find.byKey(const Key('tool-exec-hangar')), findsOneWidget);
  });
}

Future<void> _pumpShell(
  WidgetTester tester, {
  InMemoryWindowChrome? windowChrome,
  InMemoryShellChrome? shellChrome,
  AccountPort? accountPort,
  Future<void> Function()? onRetryConnection,
  bool settle = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 720);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final composition = AppComposition.forTest(
    windowChrome: windowChrome ?? InMemoryWindowChrome(),
    shellChrome: shellChrome,
    accountPort: accountPort,
  );
  await tester.pumpWidget(
    StarBridgeApp(
      composition: composition,
      onRetryConnection: onRetryConnection,
      // 这里看的是平时的外壳；固定一个不在节日里的日期，哪天跑结果都一样。
      now: () => DateTime(2026, 7, 1),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

final class _PendingAccountPort implements AccountPort {
  final Completer<AccountPortResult> _readCompleter =
      Completer<AccountPortResult>();

  @override
  Stream<AccountInvalidation> get invalidations => const Stream.empty();

  @override
  Future<AccountPortResult> read() => _readCompleter.future;

  @override
  Future<AccountPortResult> execute(AccountPortCommand command) =>
      throw UnsupportedError('No account command is expected while loading.');

  @override
  Future<void> close() async {}
}

final class _DelayedRetryAccountPort implements AccountPort {
  final Completer<AccountPortResult> _retry = Completer<AccountPortResult>();
  var _readCount = 0;

  @override
  Stream<AccountInvalidation> get invalidations => const Stream.empty();

  @override
  Future<AccountPortResult> read() {
    _readCount++;
    if (_readCount == 1) {
      return Future.value(AccountPortResult.completed(_snapshot(1)));
    }
    return _retry.future;
  }

  void completeRetry() {
    _retry.complete(AccountPortResult.completed(_snapshot(2)));
  }

  AccountHostSnapshot _snapshot(int generation) => AccountHostSnapshot(
    generation: generation,
    sessionState: AccountSessionState.credentialTemporarilyUnavailable,
    profileFreshness: AccountProfileFreshness.unavailable,
    identity: const AccountIdentityProjection.unavailable(),
    compatibility: const AccountCompatibilityProjection.retired(),
    localeOptions: const [],
    timeZoneOptions: const [],
  );

  @override
  Future<AccountPortResult> execute(AccountPortCommand command) =>
      throw UnsupportedError('No account command is expected during refresh.');

  @override
  Future<void> close() async {}
}

// Button enabled state whatever the interaction suite (default is scan since 0.7.3).
Object? _pressHandler(WidgetTester tester, Finder finder) =>
    switch (tester.widget(finder)) {
      final ButtonStyleButton button => button.onPressed,
      final SuitePressable pressable => pressable.onActivate,
      final other => throw StateError('Unexpected button ${other.runtimeType}'),
    };
