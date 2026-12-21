import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/account_shell_chrome.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_menu.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/account_read_preparation.dart';
import 'package:starbridge_flutter/features/account/account_session_views.dart';

import 'tray_quick_panel_test.dart' show app;

const _signedOut = AccountHostSnapshot.signedOut(generation: 1);

/// Feedback 3 (12-03): the top-bar account menu must say "not signed in"
/// plainly and never sit on "reading account status" forever.
void main() {
  Future<void> showMenu(
    WidgetTester tester,
    ShellChromeProjection projection, {
    VoidCallback? onLogin,
  }) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Localizations.override(
            context: context,
            delegates: const [AppStringsDelegate()],
            child: Align(
              alignment: Alignment.topRight,
              child: AccountMenu(
                destinations: const [],
                projection: projection,
                expanded: true,
                onSelect: (_) {},
                onLogin: onLogin ?? () {},
                onLogout: () {},
                onIssueAction: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('account-command')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('signed out says so and offers sign-in', (tester) async {
    final port = _HeldPort();
    final module = createAccountModule(port);
    final chrome = AccountShellChrome(
      base: InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection,
      ),
      account: module,
    );
    unawaited(module.initialize());
    port.read$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    var logins = 0;
    await showMenu(tester, chrome.projection.value, onLogin: () => logins++);
    expect(find.text('未登录'), findsOneWidget);
    await openMenu(tester);
    // D589: the shared header carries the signed-out note (tools work signed out).
    expect(find.text('登录后显示你的资料、好友和通知。其他工具不登录也能用。'), findsOneWidget);
    // batch136 feedback 3: the status line says what needs sign-in.
    expect(
      tester.widget<Text>(find.byKey(const Key('profile-card-status'))).data,
      '未登录 · 好友、聊天等登录后可用',
    );
    await tester.tap(find.byKey(const Key('account-menu-login')));
    await tester.pump();
    expect(logins, 1);
    await tester.pumpWidget(const SizedBox());
    chrome.dispose();
    module.dispose();
  });

  testWidgets('a slow signed-out read turns into a timeout with retry', (
    tester,
  ) async {
    final port = _HeldPort();
    final module = createAccountModule(port);
    final chrome = AccountShellChrome(
      base: InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection,
      ),
      account: module,
    );
    unawaited(module.initialize());
    await tester.pump();
    expect(chrome.projection.value.accountBusy, isTrue);
    expect(chrome.projection.value.accountActivityKey, 'account.loading');
    await showMenu(tester, chrome.projection.value);
    expect(find.text('正在读取账号状态…'), findsOneWidget);

    await tester.pump(const Duration(seconds: 16));
    final slow = chrome.projection.value;
    expect(slow.accountIssue?.titleKey, 'connection.account.readSlow.title');
    expect(slow.accountBusy, isFalse, reason: 'sign-in and retry stay usable');
    expect(slow.accountActivityKey, isNull);
    await showMenu(tester, slow);
    expect(find.text('正在读取账号状态…'), findsNothing);
    await openMenu(tester);
    // D589: the account button and the shared header both name the timeout.
    expect(find.text('读取账号状态超时'), findsWidgets);
    expect(
      tester.widget<Text>(find.byKey(const Key('profile-card-status'))).data,
      '读取账号状态超时',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('account-app-presence')),
        matching: find.text('账号服务暂时没有回应。可以先登录，或稍后重试。'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('account-issue-action')), findsOneWidget);
    expect(find.byKey(const Key('account-menu-login')), findsOneWidget);

    // The read still lands when it finishes and clears the timeout.
    port.read$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    expect(chrome.projection.value.accountIssue, isNull);
    expect(chrome.projection.value.accountBusy, isFalse);
    await tester.pumpWidget(const SizedBox());
    chrome.dispose();
    module.dispose();
  });

  // Merge-line follow-up (12-03): with the read still pending, sign-in and
  // retry must actually run, not only be shown.
  testWidgets('a pending read never blocks sign-in or retry', (tester) async {
    final port = _HeldPort();
    final module = createAccountModule(port);
    unawaited(module.initialize());
    await tester.pump();
    expect(module.projection.value.operation, AccountOperation.refreshing);
    expect(module.projection.value.canLogin, isTrue);

    // A retry right away joins the pending read; once it has hung past the
    // slow-read window, retry starts a fresh read.
    unawaited(module.refresh());
    await tester.pump();
    expect(port.reads, 1);
    expect(port.abandoned, 0);
    await tester.pump(const Duration(seconds: 16));
    unawaited(module.refresh());
    await tester.pump();
    expect(port.reads, 2);
    // The stalled read is dropped so the Host cancels it, not queued behind.
    expect(port.abandoned, 1);

    // Sign-in supersedes the pending read and reaches the Host.
    unawaited(module.beginLogin());
    await tester.pump();
    expect(port.commands.single, isA<BeginAccountLogin>());
    expect(port.abandoned, 2, reason: 'sign-in drops the pending read too');
    expect(module.projection.value.operation, AccountOperation.signingIn);
    // The superseded read landing late does not undo the sign-in state.
    port.read$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    expect(module.projection.value.operation, AccountOperation.signingIn);
    port.login$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    module.dispose();
  });

  testWidgets('the account page offers sign-in and retry once a read is slow', (
    tester,
  ) async {
    final port = _HeldPort();
    final module = createAccountModule(port);
    unawaited(module.initialize());
    await tester.pump();
    await tester.pumpWidget(
      _page(
        AccountLoadingView(projection: module.projection.value, module: module),
      ),
    );
    await tester.pump(); // The route mounts on the next frame.
    expect(find.byType(AccountLoadingView), findsOneWidget);
    expect(find.byKey(const Key('account-loading-retry')), findsNothing);
    await tester.pump(const Duration(seconds: 16));
    expect(find.text('账号服务暂时没有回应。可以先登录，或稍后重试。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('account-loading-retry')));
    await tester.pump();
    expect(port.reads, 2);
    // The retry gets its own window before the actions show again.
    expect(find.byKey(const Key('account-loading-retry')), findsNothing);
    await tester.pump(const Duration(seconds: 16));
    final login = tester.widget<ButtonStyleButton>(
      find.byKey(const Key('account-loading-login')),
    );
    expect(login.onPressed, isNotNull, reason: 'sign-in stays enabled');
    await tester.pumpWidget(const SizedBox());
    port.read$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    module.dispose();
  });

  testWidgets('signing in shows the browser login, not a status read', (
    tester,
  ) async {
    final port = _HeldPort();
    final module = createAccountModule(port);
    final chrome = AccountShellChrome(
      base: InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection,
      ),
      account: module,
    );
    unawaited(module.initialize());
    port.read$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    unawaited(module.beginLogin());
    await tester.pump();
    expect(
      chrome.projection.value.accountActivityKey,
      'account.menu.signingIn',
    );
    await showMenu(tester, chrome.projection.value);
    expect(find.text('正在浏览器中登录…'), findsOneWidget);
    // A browser login is not a slow read: no timeout after the read window.
    await tester.pump(const Duration(seconds: 16));
    expect(chrome.projection.value.accountIssue, isNull);
    port.login$.complete(AccountPortResult.completed(_signedOut));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    chrome.dispose();
    module.dispose();
  });
}

Widget _page(Widget child) => app(
  Builder(
    builder: (context) => Localizations.override(
      context: context,
      delegates: const [AppStringsDelegate()],
      child: Material(child: child),
    ),
  ),
);

final class _HeldPort implements AccountPort, AccountStalledReadPort {
  final read$ = Completer<AccountPortResult>();
  final login$ = Completer<AccountPortResult>();
  int reads = 0, abandoned = 0;
  final commands = <AccountPortCommand>[];
  @override
  void abandonStalledRead() => abandoned++;
  @override
  Stream<AccountInvalidation> get invalidations => const Stream.empty();
  @override
  Future<AccountPortResult> read() {
    reads++;
    return read$.isCompleted
        ? Future.value(AccountPortResult.completed(_signedOut))
        : read$.future;
  }

  @override
  Future<AccountPortResult> execute(AccountPortCommand command) {
    commands.add(command);
    return login$.future;
  }

  @override
  Future<void> close() async {}
}
