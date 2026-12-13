import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_identity_notice.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;

final class _RefusingPort
    implements
        DirectMessagesPort,
        DirectMessageDirectoryUpdatesPort,
        DirectMessageTradePort {
  _RefusingPort({this.coreEnabled = false});

  @override
  final bool coreEnabled;
  @override
  bool get supportsTradeContext => false;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) => throw StateError('read only');

  int directories = 0;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async {
    directories++;
    throw const DirectReadFailure('identity_unavailable');
  }

  @override
  Future<List<Conversation>> receiveDirectory() => directory();
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) =>
      throw const DirectReadFailure('identity_unavailable');
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

final _capture = Platform.environment['STARBRIDGE_CAPTURE_DMIDENTITY'] == '1';

/// 0.7.4 TODO 29 step 2a (user preview 11-21): quiet first, grey after three
/// seconds with a retry after a minute, orange only when the account
/// projection says reauthorize.
void main() {
  setUpAll(() async {
    if (_capture) await loadFonts();
  });

  test('the notice follows the account projection, never the DM layer', () {
    DirectIdentityNotice notice(
      AccountSessionState? state, {
      bool notOpened = false,
      String? error = 'identity_unavailable',
    }) => directIdentityNotice(state, notOpened: notOpened, error: error);
    expect(
      notice(AccountSessionState.signedIn, error: null),
      DirectIdentityNotice.none,
    );
    expect(
      notice(AccountSessionState.signedIn, error: 'unavailable'),
      DirectIdentityNotice.none,
    );
    expect(notice(null), DirectIdentityNotice.confirming);
    expect(
      notice(AccountSessionState.loading),
      DirectIdentityNotice.confirming,
    );
    expect(
      notice(AccountSessionState.signedIn),
      DirectIdentityNotice.recovering,
    );
    expect(
      notice(AccountSessionState.credentialTemporarilyUnavailable),
      DirectIdentityNotice.recovering,
    );
    expect(
      notice(AccountSessionState.reauthorizationRequired),
      DirectIdentityNotice.expired,
    );
    expect(
      notice(AccountSessionState.signedIn, notOpened: true),
      DirectIdentityNotice.notOpened,
    );
    expect(
      notice(AccountSessionState.signedOut),
      DirectIdentityNotice.signedOut,
    );
  });

  Future<(DirectMessagesModule, _RefusingPort)> pump(
    WidgetTester tester, {
    AccountSessionState state = AccountSessionState.signedIn,
    bool notOpened = false,
    bool coreEnabled = false,
    VoidCallback? resolveIssue,
    GlobalKey? shot,
    ValueNotifier<AccountProjection>? projection,
  }) async {
    size(tester, const Size(760, 420));
    if (_capture) {
      tester.view.physicalSize = const Size(1520, 840);
      tester.view.devicePixelRatio = 2;
    }
    final port = _RefusingPort(coreEnabled: coreEnabled);
    final module = DirectMessagesModule(port);
    await module.refresh();
    expect(module.error, 'identity_unavailable');
    final account =
        projection ??
        ValueNotifier(
          const AccountProjection.loading().copyWith(sessionState: state),
        );
    if (projection == null) addTearDown(account.dispose);
    final page = DirectMessagesPage(
      createPort: () => port,
      sharedModule: module,
      onBack: () {},
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: AccountPresenceScope(
          account: account,
          connection: null,
          resolveIssue: resolveIssue,
          child: app(
            Scaffold(
              body: NativeViewportScope(
                active: true,
                child: notOpened
                    ? DirectIdentityScope(
                        state: state,
                        notOpened: true,
                        child: page,
                      )
                    : page,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return (module, port);
  }

  Future<void> shoot(WidgetTester tester, GlobalKey shot, String name) async {
    if (!_capture) return;
    await tester.runAsync(() async {
      final image =
          await (shot.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory('build/reviews').create(recursive: true);
      await File('build/reviews/dm-identity-$name-zh-CN.png')
          .writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> close(WidgetTester tester, DirectMessagesModule module) async {
    await tester.pumpWidget(const SizedBox());
    module.dispose();
    await tester.pump();
  }

  testWidgets('recovering: quiet, grey after 3 s, retry after a minute', (
    tester,
  ) async {
    final shot = GlobalKey();
    final (module, port) = await pump(tester, shot: shot);
    expect(find.byKey(const ValueKey('direct-identity-quiet')), findsOneWidget);
    expect(find.text('正在恢复账号连接…'), findsNothing);
    expect(find.text('当前账号暂无法读取私信，请检查登录与账号状态。'), findsNothing);

    await tester.pump(DirectIdentityTiming.grey);
    expect(find.text('正在恢复账号连接…'), findsOneWidget);
    expect(find.byKey(const ValueKey('direct-identity-retry')), findsNothing);
    expect(find.byKey(const ValueKey('direct-identity-expired')), findsNothing);
    await shoot(tester, shot, 'recovering');

    await tester.pump(DirectIdentityTiming.retry);
    final retry = find.byKey(const ValueKey('direct-identity-retry'));
    expect(retry, findsOneWidget);
    await shoot(tester, shot, 'recovering-retry');
    final before = port.directories;
    await tester.tap(retry);
    await tester.pump();
    expect(port.directories, greaterThan(before));
    await close(tester, module);
  });

  // R1 P1: the scope only notifies when its notifier is replaced, so the
  // notice must follow the projection itself, with the DM error unchanged.
  testWidgets('the notice follows the projection without another DM read', (
    tester,
  ) async {
    final projection = ValueNotifier(
      const AccountProjection.loading().copyWith(
        sessionState: AccountSessionState.signedIn,
      ),
    );
    addTearDown(projection.dispose);
    final (module, port) = await pump(
      tester,
      projection: projection,
      resolveIssue: () {},
    );
    await tester.pump(DirectIdentityTiming.grey);
    expect(find.text('正在恢复账号连接…'), findsOneWidget);
    final reads = port.directories;

    projection.value = projection.value.copyWith(
      sessionState: AccountSessionState.reauthorizationRequired,
    );
    await tester.pump();
    expect(module.error, 'identity_unavailable');
    expect(port.directories, reads);
    expect(find.text('正在恢复账号连接…'), findsNothing);
    expect(
      find.byKey(const ValueKey('direct-identity-reauthorize')),
      findsOneWidget,
    );

    // The grey timers were cancelled: a minute later grey does not return.
    await tester.pump(DirectIdentityTiming.retry);
    expect(find.byKey(const ValueKey('direct-identity-grey')), findsNothing);
    expect(find.byKey(const ValueKey('direct-identity-retry')), findsNothing);

    projection.value = projection.value.copyWith(
      sessionState: AccountSessionState.signedOut,
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('direct-identity-signed-out')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('direct-identity-expired')), findsNothing);
    await close(tester, module);
  });

  testWidgets('confirming the account says so in grey', (tester) async {
    final (module, _) = await pump(tester, state: AccountSessionState.loading);
    await tester.pump(DirectIdentityTiming.grey);
    expect(find.text('正在确认账号，消息会稍后同步'), findsOneWidget);
    await close(tester, module);
  });

  testWidgets('expired: orange at once with the shell reauthorize action', (
    tester,
  ) async {
    final shot = GlobalKey();
    var reauthorized = 0;
    final (module, _) = await pump(
      tester,
      state: AccountSessionState.reauthorizationRequired,
      resolveIssue: () => reauthorized++,
      shot: shot,
    );
    expect(find.text('账号授权已过期，需要重新授权才能收发私信'), findsOneWidget);
    await shoot(tester, shot, 'expired');
    await tester.tap(find.byKey(const ValueKey('direct-identity-reauthorize')));
    await tester.pump();
    expect(reauthorized, 1);
    await close(tester, module);
  });

  testWidgets('expired without a shell action shows no dead button', (
    tester,
  ) async {
    final (module, _) = await pump(
      tester,
      state: AccountSessionState.reauthorizationRequired,
    );
    expect(
      find.byKey(const ValueKey('direct-identity-expired')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('direct-identity-reauthorize')),
      findsNothing,
    );
    await close(tester, module);
  });

  testWidgets('Core identity recovery ignores Relay activation state', (
    tester,
  ) async {
    final (module, _) = await pump(tester, notOpened: true, coreEnabled: true);
    expect(find.text('这个账号还没开通私信'), findsNothing);
    await tester.pump(DirectIdentityTiming.grey);
    expect(find.text('正在恢复账号连接…'), findsOneWidget);
    await close(tester, module);
  });

  testWidgets('not opened: orange with a short why, no web page', (
    tester,
  ) async {
    final shot = GlobalKey();
    final (module, _) = await pump(tester, notOpened: true, shot: shot);
    expect(find.text('这个账号还没开通私信'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('direct-identity-why-body')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('direct-identity-why')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('direct-identity-why-body')),
      findsOneWidget,
    );
    await shoot(tester, shot, 'not-opened');
    await close(tester, module);
  });

  testWidgets('signed out explains why the view is empty', (tester) async {
    final shot = GlobalKey();
    final (module, _) = await pump(
      tester,
      state: AccountSessionState.signedOut,
      shot: shot,
    );
    expect(find.text('已退出登录'), findsOneWidget);
    expect(find.textContaining('为了保护上一个账号的私信'), findsOneWidget);
    await shoot(tester, shot, 'signed-out');
    await close(tester, module);
  });
}
