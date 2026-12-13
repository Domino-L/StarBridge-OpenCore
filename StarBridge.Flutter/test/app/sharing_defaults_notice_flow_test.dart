import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/runtime/sharing_defaults_notice_flow.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../features/settings/local_privacy_page_test.dart' show app;

void main() {
  const hant = Locale('zh', 'TW');
  // R1 P2-2: the notice names only the scopes actually written; no scope
  // (both, or an older Host) keeps the combined sentence.
  final hangarCopy = <(Locale, String?), String>{
    (const Locale('zh'), null): '组织和主舰队成员现在可以看到你的舰船清单（只用图鉴图，不含你上传的图片），可以在“我的共享设置”里关闭。',
    (hant, null):
        '組織和主艦隊成員現在可以看到你的艦船清單（只用圖鑑圖，不含你上傳的圖片），可以在「我的共享設定」裡關閉。',
    (const Locale('en'), null): 'Organization and main fleet members can now see your ship list (catalog images only, not your uploads). You can turn this off in My sharing settings.',
    (const Locale('zh'), 'both'): '组织和主舰队成员现在可以看到你的舰船清单（只用图鉴图，不含你上传的图片），可以在“我的共享设置”里关闭。',
    (const Locale('zh'), 'community'): '组织成员现在可以看到你的舰船清单（只用图鉴图，不含你上传的图片），可以在“我的共享设置”里关闭。',
    (const Locale('zh'), 'official'): '主舰队成员现在可以看到你的舰船清单（只用图鉴图，不含你上传的图片），可以在“我的共享设置”里关闭。',
    (hant, 'community'): '組織成員現在可以看到你的艦船清單（只用圖鑑圖，不含你上傳的圖片），可以在「我的共享設定」裡關閉。',
    (hant, 'official'): '主艦隊成員現在可以看到你的艦船清單（只用圖鑑圖，不含你上傳的圖片），可以在「我的共享設定」裡關閉。',
    (const Locale('en'), 'community'): 'Organization members can now see your ship list (catalog images only, not your uploads). You can turn this off in My sharing settings.',
    (const Locale('en'), 'official'): 'Main fleet members can now see your ship list (catalog images only, not your uploads). You can turn this off in My sharing settings.',
  };
  for (final entry in hangarCopy.entries) {
    final (locale, scope) = entry.key;
    for (final combined in scope == null ? [true, false] : [true]) {
      testWidgets('hangar notice in $locale, scope=$scope, combined=$combined', (
        tester,
      ) async {
        final pair = InMemoryBridgeConnection.createPair();
        final session = BridgeClientSession(
          connection: pair.client,
          sessionGeneration: 1,
        );
        final queue = StartupPromptQueue(
          quietPeriod: const Duration(milliseconds: 1),
        );
        const owner = BridgeAccountContext(
          environment: 'test',
          authority: 'relay.invalid',
          subject: 'fixture',
        );
        var basePending = true;
        var hangarPending = combined;
        final marks = <(bool, bool)>[];
        final listener = pair.host.incoming.listen((request) {
          if (request.messageType != 'request') return;
          if (request.name == 'privacy.markSharingDefaultsNoticeSeen') {
            final base = request.payload['baseSeen'] != false;
            final hangar = request.payload['hangarSeen'] == true;
            marks.add((base, hangar));
            if (base) basePending = false;
            if (hangar) hangarPending = false;
          }
          unawaited(
            pair.host.send(
              BridgeEnvelope(
                protocolVersion: 1,
                messageType: 'response',
                name: request.name,
                correlationId: request.correlationId,
                sessionGeneration: 1,
                accountContext: owner,
                status: 'ok',
                payload: {
                  'schemaVersion': 1,
                  if (request.name == 'account.getCurrent')
                    'state': 'signedIn'
                  else ...{
                    'friend': basePending,
                    'events': basePending,
                    'hangar': hangarPending,
                    if (hangarPending && scope != null) 'hangarScope': scope,
                  },
                },
              ),
            ),
          );
        });
        final flow = SharingDefaultsNoticeFlow(
          session: session,
          queue: queue,
          ready: () => true,
          onAdjust: () {},
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppStrings.supportedLocales,
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            navigatorObservers: [queue],
            home: const Scaffold(),
          ),
        );
        Future<void> settle() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          await tester.pumpAndSettle();
        }

        Future<void> changed(int sequence) => pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'event',
            name: 'privacy.sharingDefaultsChanged',
            sessionGeneration: 1,
            sequence: sequence,
            payload: const {'schemaVersion': 1},
          ),
        );
        final close = find.byKey(const Key('sharing-defaults-notice-close'));
        final message = find.text(entry.value);
        flow.wake(1);
        await settle();
        expect(close, findsOneWidget);
        expect(message, combined ? findsOneWidget : findsNothing);
        expect(marks, [(true, combined)]);
        await tester.tap(close);
        await settle();
        if (!combined) {
          hangarPending = true;
          await changed(1);
          await settle();
          expect(message, findsOneWidget);
          expect(marks, [(true, false), (false, true)]);
          await tester.tap(close);
          await settle();
        }
        await changed(2);
        await settle();
        expect(close, findsNothing);
        expect(message, findsNothing);
        flow.dispose();
        queue.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await listener.cancel();
          await session.close();
          await pair.host.close();
        });
      });
    }
  }

  testWidgets('upgrade notice opens settings and stays seen after recreation', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final queue = StartupPromptQueue(
      quietPeriod: const Duration(milliseconds: 1),
    );
    const owner = BridgeAccountContext(
      environment: 'test',
      authority: 'relay.invalid',
      subject: 'fixture',
    );
    var marks = 0, adjustments = 0, reads = 0;
    final wrongAccounts = <String?>[];
    final listener = pair.host.incoming.listen((request) {
      if (request.messageType != 'request') return;
      if (request.name == 'privacy.markSharingDefaultsNoticeSeen') marks++;
      if (request.name == 'privacy.readSharingDefaultsNotice') reads++;
      // Recorded, not expected here: this listener runs inside pump().
      if (request.name.startsWith('privacy.') &&
          request.accountContext?.subject != owner.subject) {
        wrongAccounts.add(request.accountContext?.subject);
      }
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            accountContext: owner,
            status: 'ok',
            payload: {
              'schemaVersion': 1,
              if (request.name == 'account.getCurrent') 'state': 'signedIn',
              if (request.name != 'account.getCurrent') ...{
                'friend': marks == 0,
                'events': false,
              },
            },
          ),
        ),
      );
    });
    SharingDefaultsNoticeFlow createFlow() => SharingDefaultsNoticeFlow(
      session: session,
      queue: queue,
      ready: () => true,
      onAdjust: () => adjustments++,
    );
    await tester.pumpWidget(
      app(
        Navigator(
          observers: [queue],
          onGenerateRoute: (_) =>
              MaterialPageRoute<void>(builder: (_) => const Scaffold()),
        ),
      ),
    );
    final flow = createFlow()..wake(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    expect(find.text('已开启好友共享的全部 6 项。'), findsOneWidget);
    expect(find.textContaining('已为房间'), findsNothing);
    expect(marks, 1);
    await tester.tap(find.text('前往设置 › 同步与隐私'));
    await tester.pumpAndSettle();
    expect(adjustments, 1);
    flow.dispose();
    final restarted = createFlow()..wake(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(marks, 1);
    expect(find.text('共享设置已更新'), findsNothing);
    expect(wrongAccounts, isEmpty);
    restarted.dispose();
    queue.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await listener.cancel();
      await session.close();
      await pair.host.close();
    });
  });
}
