import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/account_read_preparation.dart';
import 'package:starbridge_flutter/features/account/bridge_account_failure.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/settings/scm_route_port.dart';
import 'package:starbridge_flutter/features/settings/application_support_module.dart';
import 'package:starbridge_flutter/features/settings/application_support_port.dart';
import 'package:starbridge_flutter/features/settings/application_support_models.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

// User request 2026-10-22: right after sign-in the account page still showed
// the offline cache, "compatibility not read" and "RSI identity cannot be
// confirmed". Sign-in runs in three stages instead: authorize, load the
// details the account page shows, then done.

final class _StagedLoginPort
    implements AccountPort, AccountReadPreparationPort {
  final source = InMemoryAccountAdapter(
    initial: const AccountHostSnapshot.signedOut(generation: 0),
  );
  final gate = Completer<void>();
  int pending = 0;

  @override
  bool get supportsStagedReads => true;
  @override
  bool get hasPendingReadPreparation => pending > 0;
  @override
  bool get shouldRetryReadPreparation => false;
  @override
  Future<AccountPortResult?> prepareNextRead({bool retry = false}) async {
    if (pending == 0) return null;
    await gate.future;
    pending--;
    return source.read();
  }

  @override
  void cancelReadPreparation() {}
  @override
  Stream<AccountInvalidation> get invalidations => source.invalidations;
  @override
  Future<AccountPortResult> read() => source.read();
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) async {
    final result = await source.execute(command);
    // A completed sign-in leaves the account page's details to read.
    if (command is BeginAccountLogin) pending = 3;
    return result;
  }

  @override
  Future<void> close() => source.close();
}

final class _FailedRoutePort
    implements
        AccountPort,
        ScmRouteRedetectionProvider,
        ScmRouteRedetectionPort {
  _FailedRoutePort({required this.supportsRedetection});

  @override
  final bool supportsRedetection;
  int detections = 0;

  @override
  ScmRouteRedetectionPort? get routeRedetection =>
      supportsRedetection ? this : null;

  @override
  Future<ScmRouteRedetection> redetect() async {
    detections++;
    return const ScmRouteRedetection(
      ScmRouteStatus(
        mode: ScmRouteMode.auto,
        active: ScmRouteActive.overseas,
        reason: null,
        restartRequired: true,
      ),
      true,
    );
  }

  @override
  Stream<AccountInvalidation> get invalidations => const Stream.empty();
  @override
  Future<AccountPortResult> read() async => const AccountPortResult.completed(
    AccountHostSnapshot.signedOut(generation: 0),
  );
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) async =>
      command is BeginAccountLogin
      ? AccountPortResult.failed(
          mapAccountBridgeFailure(
            const BridgeClientException(
              'account.login_overseas_route_unreachable',
              retryable: true,
            ),
          ),
        )
      : read();
  @override
  Future<void> close() async {}
}

void main() {
  for (final fails in [false, true]) {
    testWidgets('failed login copies diagnostics; read fails = $fails', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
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
      final reportPort = _ReportPort(fails);
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: _FailedRoutePort(supportsRedetection: false),
        applicationSupportOverride: createApplicationSupportModule(reportPort),
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-command')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('account-menu-account-and-identity')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-login')));
      await tester.pumpAndSettle();
      final button = find.byKey(const Key('account-login-copy-diagnostics'));
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(reportPort.reads, 1);
      expect(copied, fails ? isNull : _ReportPort.report);
      final feedback = fails ? '没能读取诊断信息' : '已复制，可以直接粘贴给我们';
      expect(find.text(feedback), findsOneWidget);
      // The login failure stays in the dialog (the account page behind it
      // shows the same failure too, so scope to the dialog).
      expect(
        find.descendant(
          of: find.byKey(const Key('account-login-dialog')),
          matching: find.textContaining('当前使用海外线路，连接 SCM 失败。'),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text(feedback), findsNothing);
      await tester.tap(find.byKey(const Key('account-cancel-login')));
      await tester.pumpAndSettle();
    });
  }
  for (final supportsRedetection in [true, false]) {
    testWidgets(
      'overseas login error, redetection capability = $supportsRedetection',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final port = _FailedRoutePort(supportsRedetection: supportsRedetection);
        final composition = AppComposition.forTest(
          windowChrome: InMemoryWindowChrome(),
          accountPort: port,
        );
        await tester.pumpWidget(StarBridgeApp(composition: composition));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('account-command')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('account-menu-account-and-identity')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('account-login')));
        await tester.pumpAndSettle();
        final dialog = find.byKey(const Key('account-login-dialog'));
        expect(
          find.descendant(
            of: dialog,
            matching: find.textContaining('当前使用海外线路，连接 SCM 失败。'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('account-login-retry')), findsOneWidget);
        expect(find.byKey(const Key('account-cancel-login')), findsOneWidget);
        final redetect = find.byKey(const Key('account-login-redetect-route'));
        expect(redetect, supportsRedetection ? findsOneWidget : findsNothing);
        if (supportsRedetection) {
          await tester.tap(redetect);
          await tester.pumpAndSettle();
          expect(port.detections, 1);
          expect(find.text('检测结果：国内线路。'), findsOneWidget);
          expect(find.text('改动会在重启应用后生效。'), findsOneWidget);
        }
        // 12-03 sweep #17: the error and route result fit 1280x720 unscrolled.
        final body = tester.state<ScrollableState>(
          find.descendant(of: dialog, matching: find.byType(Scrollable)).first,
        );
        expect(body.position.maxScrollExtent, 0);
        await tester.tap(find.byKey(const Key('account-cancel-login')));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('sign-in finishes only after the account details are read', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final port = _StagedLoginPort();
    final composition = AppComposition.forTest(
      windowChrome: InMemoryWindowChrome(),
      accountPort: port,
    );
    await tester.pumpWidget(StarBridgeApp(composition: composition));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-command')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('account-menu-account-and-identity')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('account-login')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(port.pending, greaterThan(0));
    expect(
      find.text('授权成功，正在载入账号资料…'),
      findsOneWidget,
      reason: 'The dialog announced success before the details were read.',
    );
    expect(find.text('SCM 账号已连接。'), findsNothing);
    expect(find.byKey(const Key('account-login-stages')), findsOneWidget);

    port.gate.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(port.pending, 0);
    expect(find.text('SCM 账号已连接。'), findsOneWidget);
    expect(find.textContaining('完成登录'), findsOneWidget);
    await tester.tap(find.byKey(const Key('account-cancel-login')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account-login-dialog')), findsNothing);
  });
}

final class _ReportPort
    implements ApplicationSupportPort, LoginDiagnosticsPort {
  _ReportPort(this.fails);
  final bool fails;
  int reads = 0;
  static const report =
      'fixture 最近一次登录\nstep=sign-in outcome=failed status=503\n';
  @override
  Future<String> readLoginReport() async {
    reads++;
    if (fails) throw StateError('fixture read failure');
    return report;
  }

  @override
  Future<ApplicationSupportSnapshot> inspect() => throw UnimplementedError();
  @override
  Future<void> openDataDirectory() async {}
  @override
  Future<void> close() async {}
}
