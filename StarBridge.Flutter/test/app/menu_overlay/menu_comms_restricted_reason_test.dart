import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_tool_page.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'menu_comms_session_test.dart' show Port, peer;

final _capture = Platform.environment['STARBRIDGE_CAPTURE_DMIDENTITY'] == '1';

final class _IdentityPort extends Port implements DirectMessageIdentityPort {
  final identity = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  @override
  Stream<DirectMessageInvalidation> get readInvalidations => identity.stream;
  @override
  Stream<void> get invalidations => identity.stream.map((_) {});
}

/// 0.7.4 TODO 29 step 2a: the menu says why a conversation is restricted.
void main() {
  setUpAll(() async {
    if (_capture) await loadFonts();
  });

  for (final (reason, text, retry) in const [
    ('recovering', '正在恢复账号连接…', true),
    ('expired', '账号授权已过期，请回主窗口重新授权', false),
    ('notOpened', '这个账号还没开通私信', false),
    ('signedOut', '已退出登录，请在主窗口登录', false),
    ('notFound', '找不到这个会话', false),
  ]) {
    testWidgets('the menu panel shows $reason in its own words', (
      tester,
    ) async {
      tester.view.devicePixelRatio = _capture ? 2 : 1;
      tester.view.physicalSize = _capture
          ? const Size(1920, 1440)
          : const Size(960, 720);
      addTearDown(tester.view.reset);
      final shot = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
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
            home: MenuBridgePreview(
              visible: true,
              onDismiss: () {},
              friends: const MenuFriendsView('idle'),
              comms: MenuCommsView('restricted', reason: reason),
              onCommsAction: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-tool-chat')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(text), findsOneWidget);
      expect(find.text('当前无法访问此会话，请检查登录或访问权限。'), findsNothing);
      expect(
        find.byKey(const ValueKey('menu-comms-retry')),
        retry ? findsOneWidget : findsNothing,
      );
      expect(find.byKey(const ValueKey('menu-comms-back')), findsOneWidget);
      // R1 P2: a final reason offers no directory refresh either.
      expect(find.text('刷新'), retry ? findsOneWidget : findsNothing);
      if (_capture) {
        await tester.runAsync(() async {
          final image =
              await (shot.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory('build/reviews').create(recursive: true);
          await File('build/reviews/dm-identity-menu-$reason-zh-CN.png')
              .writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  // The menu button that hands an expired or signed-out account to the
  // client's messages page (0.7.4 TODO 29, "回主窗口处理").
  for (final (reason, button) in const [
    ('expired', true),
    ('signedOut', true),
    ('notOpened', false),
    ('notFound', false),
    ('recovering', false),
  ]) {
    testWidgets('$reason ${button ? 'offers' : 'has no'} main-window button', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 720);
      addTearDown(tester.view.reset);
      const channel = MethodChannel('starbridge/test-menu-open-client');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Widget panel({MenuToolPageOpener? opener}) => MaterialApp(
        debugShowCheckedModeBanner: false,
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
        home: MenuToolPageScope(
          opener: opener,
          child: MenuBridgePreview(
            visible: true,
            onDismiss: () {},
            friends: const MenuFriendsView('idle'),
            comms: MenuCommsView('restricted', reason: reason),
            onCommsAction: (_, _) {},
          ),
        ),
      );
      await tester.pumpWidget(
        panel(opener: MenuToolPageOpener(channel, () => 9)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-tool-chat')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final open = find.byKey(const ValueKey('menu-comms-open-client'));
      expect(open, button ? findsOneWidget : findsNothing);
      if (button) expect(find.text(reason == 'signedOut' ? '登录后可以聊天' : '聊天'), findsOneWidget);
      if (button) {
        await tester.tap(open);
        await tester.pumpAndSettle();
        if (reason == 'signedOut') {
          expect(calls, isEmpty);
        } else {
          expect(calls, hasLength(1));
          expect(calls.single.method, 'openChatWindow');
          expect(calls.single.arguments, {'opening': 9});
        }
        // Without a client opener (previews, tests) there is no button.
        await tester.pumpWidget(panel());
        await tester.pumpAndSettle();
        expect(open, findsNothing);
      } else {
        expect(calls, isEmpty);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('only known reasons cross to the overlay renderer', () {
    for (final reason in menuRestrictedReasons) {
      expect(
        MenuCommsView.parse(
          jsonEncode({'state': 'restricted', 'reason': reason}),
        ).reason,
        reason,
      );
    }
    expect(
      MenuCommsView.parse(
        jsonEncode({'state': 'restricted', 'reason': 'anything else'}),
      ).reason,
      '',
    );
    expect(MenuCommsView.parse(jsonEncode({'state': 'restricted'})).reason, '');
  });

  for (final (state, reason) in const [
    (AccountSessionState.signedIn, 'recovering'),
    (AccountSessionState.reauthorizationRequired, 'expired'),
    (AccountSessionState.signedOut, 'signedOut'),
  ]) {
    testWidgets('identity loss with $state says $reason', (tester) async {
      final port = _IdentityPort(), views = <Map<String, Object?>>[];
      final account = ValueNotifier(
        const AccountProjection.loading().copyWith(sessionState: state),
      );
      final session = MenuCommsSession(
        port,
        views.add,
        account: () => account.value,
      )..show(true);
      if (state == AccountSessionState.signedIn) {
        port.directories.single.complete([peer('A')]);
      } else {
        // 2b: an expired or signed-out account is not read at all.
        expect(port.directories, isEmpty);
        expect(views.last['reason'], reason);
      }
      await tester.pump();
      port.identity.add(DirectMessageInvalidation.identityLost);
      await tester.pump();
      expect(views.last['state'], 'restricted');
      expect(views.last['reason'], reason);
      session.dispose();
      account.dispose();
      await tester.pump();
    });
  }

  testWidgets('a refused read says why too, other refusals stay generic', (
    tester,
  ) async {
    final port = Port(), views = <Map<String, Object?>>[];
    var state = AccountSessionState.signedIn;
    final session = MenuCommsSession(
      port,
      views.add,
      account: () =>
          const AccountProjection.loading().copyWith(sessionState: state),
    )..show(true);
    port.directories.single.completeError(
      const DirectReadFailure('identity_unavailable'),
    );
    await tester.pump();
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'recovering');
    // 2b: once the projection says expired the menu says so without a read.
    state = AccountSessionState.reauthorizationRequired;
    session.show(false);
    session.show(true);
    expect(port.directories, hasLength(1));
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'expired');
    state = AccountSessionState.signedIn;
    session.show(false);
    session.show(true);
    port.directories.last.completeError(const DirectReadFailure('forbidden'));
    await tester.pump();
    expect(views.last['state'], 'restricted');
    expect(views.last.containsKey('reason'), isFalse);
    session.dispose();
    await tester.pump();
  });

  testWidgets('a missing chat target is not found, not an account problem', (
    tester,
  ) async {
    final port = Port(), views = <Map<String, Object?>>[];
    final session = MenuCommsSession(port, views.add)..show(true);
    port.directories.single.complete([peer('A')]);
    await tester.pump();
    session.openChat(null);
    await tester.pump();
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'notFound');
    // R1 P2: the three-second poll does not take the notice away.
    final reads = port.directories.length;
    await tester.pump(const Duration(seconds: 7));
    expect(port.directories, hasLength(reads));
    expect(views.last['reason'], 'notFound');
    session.dispose();
    await tester.pump();
  });

  // R1 P2: the restriction on screen follows the projection without a read;
  // a non-identity restriction stays generic.
  testWidgets('an identity restriction follows a new account projection', (
    tester,
  ) async {
    final port = _IdentityPort(), views = <Map<String, Object?>>[];
    final account = ValueNotifier(
      const AccountProjection.loading().copyWith(
        sessionState: AccountSessionState.signedIn,
      ),
    );
    final session = MenuCommsSession(
      port,
      views.add,
      identityChanges: account,
      account: () => account.value,
    )..show(true);
    port.directories.single.complete([peer('A')]);
    await tester.pump();
    port.identity.add(DirectMessageInvalidation.identityLost);
    await tester.pump();
    expect(views.last['reason'], 'recovering');
    final reads = port.directories.length;
    account.value = account.value.copyWith(
      sessionState: AccountSessionState.reauthorizationRequired,
    );
    await tester.pump();
    expect(port.directories, hasLength(reads));
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'expired');
    session.dispose();

    // 2b: an expired account is not read, so check generic refusals while
    // signed in and only then change the projection.
    account.value = account.value.copyWith(
      sessionState: AccountSessionState.signedIn,
    );
    final other = Port(), generic = <Map<String, Object?>>[];
    final second = MenuCommsSession(
      other,
      generic.add,
      identityChanges: account,
      account: () => account.value,
    )..show(true);
    other.directories.single.completeError(
      const DirectReadFailure('forbidden'),
    );
    await tester.pump();
    // 2b: signing out clears and explains; a projection that only changes
    // the recovery wording must leave a generic refusal generic.
    account.value = account.value.copyWith(
      sessionState: AccountSessionState.credentialTemporarilyUnavailable,
    );
    await tester.pump();
    expect(generic.last['state'], 'restricted');
    expect(generic.last.containsKey('reason'), isFalse);
    second.dispose();
    account.dispose();
    await tester.pump();
  });
}
