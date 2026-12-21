import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_app.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chrome_hint.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/features/common/social_identity_text.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_caption_action.dart';
import 'package:starbridge_flutter/design_system/icons/window_control_icon.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../../features/friends/social_layout_test.dart'
    show size, capture, loadFonts;

Map<String, Object?> snapshot({
  int opening = 1,
  int revision = 1,
  String name = '远航者',
  Map<String, String> gameIds = const {},
}) => {
  'opening': opening,
  'revision': revision,
  'view': jsonEncode({
    'state': 'ready',
    'scope': 'friends$opening',
    'interactive': true,
    'section': 'friends',
    'query': '',
    'feedback': '',
    'busy': false,
    'requiresRefresh': false,
    'incoming': 0,
    'identity': {'name': name, 'handle': 'Pathfinder'},
    'self': {
      'key': 'self1',
      'status': 'presence.online',
      'change': true,
      'busy': false,
      'failed': false,
    },
    'chatKeys': ['f1', 'f2', 'f3', 'f4'],
    'rows': [
      {
        'name': '北辰',
        'presence': 'inGame',
        'key': 'f1',
        if (gameIds.containsKey('f1')) 'gameId': gameIds['f1'],
      },
      {'name': '白鸦', 'presence': 'online', 'key': 'f2'},
      {'name': '回声', 'presence': 'away', 'key': 'f3'},
      {'name': '长夜', 'presence': 'offline', 'key': 'f4'},
      {'name': '新朋友', 'presence': 'unknown', 'key': 'f5'},
    ],
    'actions': {
      'f1': ['remove', 'block'],
    },
  }),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  const channel = MethodChannel('starbridge/friends-surface');
  for (final locale in {'zh-CN': '管理', 'en': 'Manage'}.entries) {
    for (final scale in [1.0, 1.2]) {
      testWidgets(
        'manage label fits the outline and header ${locale.key} $scale',
        (tester) async {
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            channel,
            (call) async => call.method == 'ready'
                ? {
                    ...snapshot(),
                    'presentation': {'locale': locale.key},
                  }
                : true,
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          size(tester, const Size(392, 640));
          final dispatcher = tester.platformDispatcher;
          dispatcher.textScaleFactorTestValue = scale;
          addTearDown(dispatcher.clearTextScaleFactorTestValue);
          await tester.pumpWidget(const FriendsWindowApp());
          await tester.pumpAndSettle();

          final manage = find.byKey(const Key('friends-manage'));
          final label = find.descendant(
            of: manage,
            matching: find.text(locale.value),
          );
          final outline = find.descendant(
            of: manage,
            matching: find.byWidgetPredicate((w) {
              if (w is! DecoratedBox || w.decoration is! BoxDecoration) {
                return false;
              }
              // Ignore the action's transparent top/bottom focus borders.
              final border = (w.decoration as BoxDecoration).border;
              return border is Border &&
                  border.isUniform &&
                  border.top.color.a > 0;
            }),
          );
          final header = find.ancestor(
            of: manage,
            matching: find.byWidgetPredicate(
              (w) => w is SizedBox && w.height == 30 && w.child is Row,
            ),
          );
          final text = tester.getRect(label);
          final paragraph = tester.renderObject<RenderParagraph>(label);
          expect(paragraph.textScaler.scale(12), closeTo(12 * scale, 0.01));
          expect(paragraph.didExceedMaxLines, isFalse);
          // A clipped paragraph can still have a rect inside both parents.
          expect(
            text.height,
            greaterThanOrEqualTo(paragraph.getMinIntrinsicHeight(text.width)),
          );
          expect(tester.getSize(header).height, 30);
          for (final parent in [outline, header]) {
            final bounds = tester.getRect(parent);
            expect(
              bounds.intersect(text),
              text,
              reason: '$parent bounds $bounds',
            );
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets('filter survives crossing the pinned layout height threshold', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'ready' ? snapshot() : true,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    size(tester, const Size(392, 640));
    await tester.pumpWidget(const FriendsWindowApp());
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(MenuFriendsPanel)).height,
      greaterThanOrEqualTo(440),
    );
    final rows = find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> && key.value.startsWith('friend-row-');
    });
    final field = find.byKey(const ValueKey('friends-filter'));
    final toggle = find.byKey(const ValueKey('friends-filter-toggle'));
    final scroll = find.byKey(const ValueKey('menu-scroll-friends'));
    expect(rows, findsNWidgets(5));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.enterText(field, '北');
    await tester.pumpAndSettle();
    expect(rows, findsOneWidget);
    expect(find.byKey(const ValueKey('friend-row-f1')), findsOneWidget);
    expect(find.text('北辰'), findsOneWidget);
    expect(find.descendant(of: scroll, matching: field), findsNothing);

    tester.view.physicalSize = const Size(392, 420);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(MenuFriendsPanel)).height, lessThan(440));
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, '北');
    expect(find.descendant(of: scroll, matching: field), findsOneWidget);
    expect(rows, findsOneWidget);
    expect(find.byKey(const ValueKey('friend-row-f1')), findsOneWidget);
    expect(find.text('北辰'), findsOneWidget);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(field, findsNothing);
    expect(rows, findsNWidgets(5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('friend name hints include game ID only when present', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async =>
          call.method == 'ready' ? snapshot(gameIds: {'f1': 'Polaris'}) : true,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    size(tester, const Size(392, 640));
    await tester.pumpWidget(const FriendsWindowApp());
    await tester.pumpAndSettle();
    for (final entry in {'f1': '北辰 · Polaris', 'f2': '白鸦'}.entries) {
      final hint = find.descendant(
        of: find.byKey(ValueKey('friend-row-${entry.key}')),
        matching: find.byWidgetPredicate(
          (w) => w is MenuChromeHint && w.child is SocialIdentityText,
        ),
      );
      expect(hint, findsOneWidget);
      expect(tester.widget<MenuChromeHint>(hint).message, entry.value);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('hidden reopening schedules a frame and paints once', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final painted = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') return snapshot();
      if (call.method == 'painted') {
        painted.add((call.arguments as Map)['opening'] as int);
      }
      return null;
    });
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      messenger.setMockMethodCallHandler(channel, null);
    });
    size(tester, const Size(392, 640));
    await tester.pumpWidget(const FriendsWindowApp());
    await tester.pumpAndSettle();
    expect(painted, [1]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(tester.binding.framesEnabled, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('snapshot', snapshot(revision: 2)),
      ),
      (_) {},
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('snapshot', snapshot(opening: 2)),
      ),
      (_) {},
    );
    expect(tester.binding.hasScheduledFrame, isTrue);
    expect(painted, [1]);
    await tester.pump();
    expect(painted, [1, 2]);
    await tester.pump();
    expect(painted, [1, 2]);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('compact window omits own profile and expands account search', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'ready' ? snapshot() : true,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    size(tester, const Size(392, 640));
    await tester.pumpWidget(const FriendsWindowApp());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('friends-count')), findsOneWidget);
    expect(find.byKey(const ValueKey('friends-add-toggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('friends-manage')), findsOneWidget);
    expect(find.byKey(const ValueKey('friends-add-main')), findsNothing);
    expect(find.text('远航者'), findsNothing);
    expect(
      find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('friends-presence-');
      }),
      findsNothing,
    );
    for (final key in [
      'friends-account-search',
      'friends-search',
      'friends-refresh-',
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('friends-add-toggle')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('friends-account-search')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('friends-search')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('friends-add-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('friends-account-search')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'local filter and account search are exclusive and management routes sections',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'ready' ? snapshot() : true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      size(tester, const Size(392, 640));
      await tester.pumpWidget(const FriendsWindowApp());
      await tester.pumpAndSettle();
      final rows = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> && key.value.startsWith('friend-row-');
      });
      final field = find.byKey(const ValueKey('friends-filter'));
      final toggle = find.byKey(const ValueKey('friends-filter-toggle'));
      final beforeFilter = calls.length;
      expect(rows, findsNWidgets(5));
      expect(field, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.enterText(field, '北');
      await tester.pumpAndSettle();
      expect(rows, findsOneWidget);
      expect(find.byKey(const ValueKey('friend-row-f1')), findsOneWidget);
      expect(find.text('北辰'), findsOneWidget);
      expect(calls.where((c) => c.method == 'action'), isEmpty);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(rows, findsNWidgets(5));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(rows, findsNWidgets(5));
      expect(calls.where((c) => c.method == 'action'), isEmpty);
      expect(calls, hasLength(beforeFilter));
      final add = find.byKey(const ValueKey('friends-add-toggle'));
      final account = find.byKey(const ValueKey('friends-account-search'));
      await tester.enterText(field, '北');
      await tester.pumpAndSettle();
      expect(rows, findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(rows, findsNWidgets(5));
      expect(account, findsOneWidget);
      await tester.enterText(account, '  Pathfinder  ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      Map action() =>
          calls.lastWhere((c) => c.method == 'action').arguments as Map;
      expect(action(), containsPair('action', 'search'));
      expect(action(), containsPair('key', ''));
      expect(action(), containsPair('value', 'Pathfinder'));
      await tester.enterText(account, '  Polaris  ');
      await tester.tap(find.byKey(const ValueKey('friends-search')));
      await tester.pumpAndSettle();
      expect(action(), containsPair('action', 'search'));
      expect(action(), containsPair('value', 'Polaris'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(account, findsNothing);
      expect(field, findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      for (final section in ['incoming', 'outgoing', 'blocked']) {
        await tester.tap(find.byKey(const ValueKey('friends-manage')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('friends-section-$section')));
        await tester.pumpAndSettle();
        expect(action(), containsPair('action', 'section'));
        expect(action(), containsPair('key', ''));
        expect(action(), containsPair('value', section));
      }
      expect(calls.where((c) => c.method == 'action'), hasLength(5));
      expect(action()['opening'], 1);
      expect(action()['revision'], 1);
      expect(action()['scope'], 'friends1');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'reuses roster at narrow size and routes chat without credentials',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'ready' ? snapshot() : true;
      });
      size(tester, const Size(392, 640));
      final shot = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(key: shot, child: const FriendsWindowApp()),
      );
      await tester.pumpAndSettle();
      expect(find.text('远航者'), findsNothing);
      expect(find.text('游戏中'), findsOneWidget);
      expect(
        find.text('应用在线'),
        findsOneWidget,
      ); // D573: only the online friend, without own presence controls.
      expect(find.text('离线'), findsNWidgets(2));
      expect(find.text('状态未共享'), findsNothing);
      expect(tester.takeException(), isNull);
      final clientTokens = FutureRestraintStyle.resolve(AppearanceMode.dark);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        clientTokens.surfaces.raised.fill,
      );
      final frame = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('friends-window-frame')),
      );
      expect(frame.position, DecorationPosition.foreground);
      final border = (frame.decoration as BoxDecoration).border! as Border;
      expect(border.top.color, clientTokens.surfaces.windowFrame);
      expect(
        border,
        Border.all(
          color: clientTokens.surfaces.windowFrame,
          width: clientTokens.stroke.hairline,
        ),
      );
      await capture(tester, shot, 'friends-detached-392');
      expect(find.text('好友'), findsOneWidget);
      // Only minimize and close remain, each with its original 44 x 34 hit area.
      Finder caption(String label) => find.byWidgetPredicate(
        (w) => w is StarBridgeCaptionAction && w.label == label,
      );
      expect(caption('最小化'), findsOneWidget);
      expect(caption('最大化'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is WindowControlIcon && w.glyph == WindowGlyph.maximize,
        ),
        findsNothing,
      );
      expect(caption('在主窗口打开'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is WindowControlIcon && w.glyph == WindowGlyph.openMain,
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('friends-window-caption')),
          matching: find.byType(StarBridgeCaptionAction),
        ),
        findsNWidgets(2),
      );
      for (final label in ['最小化', '关闭好友窗口']) {
        expect(tester.getSize(caption(label)), const Size(44, 34));
      }
      expect(tester.getTopLeft(caption('最小化')).dx, 392 - 88);
      await tester.tap(caption('最小化'));
      await tester.pumpAndSettle();
      expect(
        calls.lastWhere((c) => c.method == 'windowControl').arguments,
        'minimize',
      );
      await tester.tap(caption('关闭好友窗口'));
      await tester.pumpAndSettle();
      expect(
        calls.lastWhere((c) => c.method == 'windowControl').arguments,
        'close',
      );
      await tester.tap(find.byKey(const ValueKey('friend-open-f1')));
      await tester.pumpAndSettle();
      expect(
        calls.where(
          (call) =>
              call.method == 'action' &&
              (call.arguments as Map)['action'] == 'chat',
        ),
        isEmpty,
      );
      expect(find.byKey(const ValueKey('friend-chat-f1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('friend-chat-f1')));
      await tester.pumpAndSettle();
      final action =
          calls.lastWhere((call) => call.method == 'action').arguments as Map;
      expect(action['action'], 'chat');
      expect(action['key'], 'f1');
      expect(action['opening'], 1);
      expect(action['scope'], 'friends1');
      expect(action.containsKey('reference'), false);
      await tester.tap(find.text('打开最近聊天'));
      await tester.pumpAndSettle();
      expect(
        (calls.lastWhere((c) => c.method == 'action').arguments
            as Map)['action'],
        'messages',
      );
      // Small / enlarged text uses the component's scrolling fallback, not overflow.
      tester.view.physicalSize = const Size(344, 380);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpWidget(const SizedBox());
      messenger.setMockMethodCallHandler(channel, null);
    },
  );
}
