import 'dart:async';

import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/runtime/silent_update_notice_surface.dart';
import 'package:starbridge_flutter/app/shell/widgets/silent_update_notice.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/automatic_update_port.dart';
import 'package:starbridge_flutter/features/settings/automatic_update_setting.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

final _notice = SilentUpdateNotice('a' * 64, 'updated', '0.7.4.2', '0.7.4.3');
final _rollback = SilentUpdateNotice(
  'a' * 64,
  'rollback',
  '0.7.4.3',
  '0.7.4.2',
);

Widget app(Widget child, [Locale locale = const Locale('zh', 'CN')]) =>
    MaterialApp(
      locale: locale,
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('default on; save off and reopen uses Host value', (
    tester,
  ) async {
    final port = FakeUpdates();
    await tester.pumpWidget(app(AutomaticUpdateSetting(port: port)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<StarBridgeSwitch>(find.byType(StarBridgeSwitch)).value,
      isTrue,
    );
    expect(find.text('关掉后不再自动下载和安装，仍可手动检查更新。'), findsOneWidget);
    await tester.tap(find.byType(StarBridgeSwitch));
    await tester.pumpAndSettle();
    expect(port.enabled, isFalse);
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpWidget(app(AutomaticUpdateSetting(port: port)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<StarBridgeSwitch>(find.byType(StarBridgeSwitch)).value,
      isFalse,
    );
  });

  testWidgets('save failure keeps confirmed value and offers retry', (
    tester,
  ) async {
    final port = FakeUpdates()..failSave = true;
    await tester.pumpWidget(app(AutomaticUpdateSetting(port: port)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(StarBridgeSwitch));
    await tester.pumpAndSettle();
    expect(
      tester.widget<StarBridgeSwitch>(find.byType(StarBridgeSwitch)).value,
      isTrue,
    );
    expect(find.text('无法读取或保存自动更新设置，请重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing Host disables control with retry', (tester) async {
    await tester.pumpWidget(app(const AutomaticUpdateSetting(port: null)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<StarBridgeSwitch>(find.byType(StarBridgeSwitch)).onChanged,
      isNull,
    );
    expect(find.text('重试'), findsOneWidget);
  });

  for (final locale in AppStrings.supportedLocales) {
    testWidgets('nonblocking rollback text and close $locale', (tester) async {
      final port = FakeUpdates()..notice = _rollback;
      await tester.pumpWidget(
        app(SilentUpdateNoticeSurface(port: port), locale),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SilentUpdateNoticeCard), findsOneWidget);
      expect(find.textContaining('0.7.4.2'), findsOneWidget);
      expect(find.textContaining('0.7.4.3'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(port.seen, [_notice.id]);
      await tester.tap(find.byKey(const Key('silent-update-close')));
      await tester.pumpAndSettle();
      expect(find.byType(SilentUpdateNoticeCard), findsNothing);
      await tester.pumpWidget(app(const SizedBox(), locale));
      await tester.pumpWidget(
        app(SilentUpdateNoticeSurface(port: port), locale),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SilentUpdateNoticeCard), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('successful update leaves the banner to the popup', (
    tester,
  ) async {
    final port = FakeUpdates();
    await tester.pumpWidget(app(SilentUpdateNoticeSurface(port: port)));
    await tester.pumpAndSettle();
    expect(find.byType(SilentUpdateNoticeCard), findsNothing);
    expect(port.seen, isEmpty);
  });

  testWidgets('failed receipt write retries on close', (tester) async {
    final port = FakeUpdates()
      ..notice = _rollback
      ..failSeen = true;
    await tester.pumpWidget(app(SilentUpdateNoticeSurface(port: port)));
    await tester.pumpAndSettle();
    expect(port.notice, isNotNull);
    port.failSeen = false;
    await tester.tap(find.byKey(const Key('silent-update-close')));
    await tester.pumpAndSettle();
    expect(port.notice, isNull);
  });

  testWidgets('late read after disposal never consumes receipt', (
    tester,
  ) async {
    final port = FakeUpdates()..pending = Completer<SilentUpdateNotice?>();
    await tester.pumpWidget(app(SilentUpdateNoticeSurface(port: port)));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(const SizedBox()));
    port.pending!.complete(_rollback);
    await tester.pumpAndSettle();
    expect(port.seen, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid notice data leaves shell usable', (tester) async {
    final port = FakeUpdates()..invalid = true;
    await tester.pumpWidget(
      app(
        Column(
          children: [
            const Text('shell'),
            SilentUpdateNoticeSurface(port: port),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('shell'), findsOneWidget);
    expect(find.byType(SilentUpdateNoticeCard), findsNothing);
    expect(port.seen, isEmpty);
  });

  test('signed-out bridge requests have no account context; only enabled is written', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 0,
    );
    session.acceptHostCapabilities([
      'applicationUpdates.autoState',
      'applicationUpdates.setAutoPreferences',
      'applicationUpdates.silentNotice.read',
      'applicationUpdates.silentNotice.seen',
    ]);
    final names = <String>[];
    final subscription = pair.host.incoming.listen((request) {
      names.add(request.name);
      expect(request.accountContext, isNull);
      expect(request.sessionGeneration, 0);
      if (request.name == 'applicationUpdates.setAutoPreferences') {
        expect(request.payload, {'schemaVersion': 1, 'enabled': false});
      }
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: BridgeProtocol.currentVersion,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: {
              'schemaVersion': 1,
              'enabled':
                  request.name != 'applicationUpdates.setAutoPreferences',
              'notice': null,
            },
          ),
        ),
      );
    });
    final port = BridgeAutomaticUpdates(session);
    try {
      expect(await port.readEnabled(), isTrue);
      expect(await port.setEnabled(false), isFalse);
      expect(await port.readNotice(), isNull);
      await port.markSeen(_notice.id);
      expect(names.length, 4);
    } finally {
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    }
  });

  test('bad notice fields are rejected', () {
    for (final value in [
      <String, dynamic>{},
      {
        'id': _notice.id,
        'kind': 'updated',
        'fromVersion': null,
        'toVersion': '0.7.4.3',
      },
    ]) {
      expect(() => SilentUpdateNotice.parse(value), throwsFormatException);
    }
  });
}

class FakeUpdates implements AutomaticUpdatePort {
  bool enabled = true, failSave = false, failSeen = false, invalid = false;
  SilentUpdateNotice? notice = _notice;
  Completer<SilentUpdateNotice?>? pending;
  final seen = <String>[];
  @override
  Future<bool> readEnabled() async => enabled;
  @override
  Future<bool> setEnabled(bool value) async {
    if (failSave) throw StateError('save failed');
    return enabled = value;
  }

  @override
  Future<SilentUpdateNotice?> readNotice() async {
    if (invalid) return SilentUpdateNotice.parse({'id': 'invalid'});
    return pending == null ? notice : await pending!.future;
  }

  @override
  Future<void> markSeen(String id) async {
    if (failSeen) throw StateError('seen failed');
    seen.add(id);
    if (notice?.id == id) notice = null;
  }
}
