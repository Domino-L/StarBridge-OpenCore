import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/bridge_account_events.dart';
import 'package:starbridge_flutter/features/game_log/bridge_contract_records.dart';
import 'package:starbridge_flutter/features/game_log/contract_records.dart';
import 'package:starbridge_flutter/features/game_log/contract_records_panel.dart';
import 'package:starbridge_flutter/features/notifications/notification_time.dart';
import 'package:starbridge_flutter/features/settings/application_support_module.dart';
import 'package:starbridge_flutter/features/settings/diagnostics_settings_page.dart';
import 'package:starbridge_flutter/features/settings/host_unavailable_application_support.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

final _at = DateTime.utc(2026, 12, 7, 12);
final _row = ContractLogRecord(
  kind: 'ContractCompleted',
  createdAt: _at,
  count: 1,
  displayName: '一名队友',
  contractTitle: '护航',
  elapsedSeconds: 760,
  joined: true,
  previousSeconds: 902,
);

class _Port implements ContractRecordsPort {
  _Port(this.view);
  final FutureOr<ContractRecordsView> view;
  @override
  Future<ContractRecordsView> read() async => view;
}

class _QueuePort implements ContractRecordsPort {
  _QueuePort(this.views);
  final List<FutureOr<ContractRecordsView>> views;
  int reads = 0;
  @override
  Future<ContractRecordsView> read() async {
    reads++;
    return views.removeAt(0);
  }
}

Widget _app(Widget child, Locale locale) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
      .tokens;
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: child),
  );
}

void main() {
  for (final locale in AppStrings.supportedLocales) {
    testWidgets(
      'diagnostics log recognition shows readonly records in $locale',
      (tester) async {
        final support = createApplicationSupportModule(
          HostUnavailableApplicationSupport(),
        );
        addTearDown(support.dispose);
        final strings = AppStrings.resolve(locale);
        await tester.pumpWidget(
          _app(
            DiagnosticsSettingsPage(
              support: support,
              contractRecordsPort: _Port(ContractRecordsView('ready', [_row])),
            ),
            locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('diagnostics-log-recognition')),
          findsOneWidget,
        );
        expect(
          find.text(strings.text('contractCollaboration.recordsTitle')),
          findsOneWidget,
        );
        expect(find.textContaining('护航'), findsOneWidget);
        expect(
          find.text(noticeTimeText(locale, _at, DateTime.now())),
          findsOneWidget,
        );
        final list = find.descendant(
          of: find.byType(ContractRecordsPanel),
          matching: find.byType(ListTile),
        );
        expect(list, findsOneWidget);
        expect(tester.widget<ListTile>(list).onTap, isNull);
        expect(tester.widget<ListTile>(list).onLongPress, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('log recognition has the 30 day empty state in $locale', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          ContractRecordsPanel(port: _Port(const ContractRecordsView('ready'))),
          locale,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          AppStrings.resolve(locale).text('contractCollaboration.recordsEmpty'),
        ),
        findsOneWidget,
      );
      expect(find.byType(ListTile), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'failed and signed out reads are distinct from successful empty history',
    (tester) async {
      const locale = Locale('zh', 'CN');
      for (final state in ['unavailable', 'signedOut', 'incompleteAccount']) {
        await tester.pumpWidget(
          _app(
            ContractRecordsPanel(port: _Port(ContractRecordsView(state))),
            locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('最近 30 天没有识别到合约事件'), findsNothing);
        expect(
          find.text(state == 'signedOut' ? '登录后查看当前账号的合约记录' : '暂时无法读取合约记录'),
          findsOneWidget,
        );
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('replacing account reader retires late records', (tester) async {
    final held = Completer<ContractRecordsView>();
    const locale = Locale('zh', 'CN');
    await tester.pumpWidget(
      _app(ContractRecordsPanel(port: _Port(held.future)), locale),
    );
    await tester.pump();
    await tester.pumpWidget(
      _app(
        ContractRecordsPanel(port: _Port(const ContractRecordsView('ready'))),
        locale,
      ),
    );
    await tester.pumpAndSettle();
    held.complete(ContractRecordsView('ready', [_row]));
    await tester.pumpAndSettle();
    expect(find.textContaining('护航'), findsNothing);
    expect(find.text('最近 30 天没有识别到合约事件'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('account changes clear rows immediately and fence older reads', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final held = Completer<ContractRecordsView>();
    final port = _QueuePort([
      ContractRecordsView('ready', [_row]),
      held.future,
      const ContractRecordsView('ready'),
      const ContractRecordsView('ready'),
    ]);
    addTearDown(() async {
      await session.close();
      await pair.host.close();
    });
    await tester.pumpWidget(
      _app(
        ContractRecordsPanel(session: session, port: port),
        const Locale('zh', 'CN'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('护航'), findsOneWidget);
    expect(port.reads, 1);
    void change(int generation) => pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'account.changed',
        sessionGeneration: generation,
        sequence: generation,
        payload: const {'schemaVersion': 1},
      ),
    );
    change(2);
    await tester.pumpAndSettle();
    expect(find.textContaining('护航'), findsNothing);
    expect(find.text('正在读取合约记录…'), findsOneWidget);
    expect(port.reads, 2);
    await pair.host.send(
      const BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'bootstrap.invalidated',
        sessionGeneration: 2,
        sequence: 3,
        payload: {'schemaVersion': 1},
      ),
    );
    await tester.pumpAndSettle();
    // An invalidation that arrives mid-read may describe newer state, so it
    // retires the held read and reads again instead of being merged.
    expect(port.reads, 3);
    expect(find.text('最近 30 天没有识别到合约事件'), findsOneWidget);
    change(3);
    await tester.pumpAndSettle();
    held.complete(ContractRecordsView('ready', [_row]));
    await tester.pumpAndSettle();
    expect(find.textContaining('护航'), findsNothing);
    expect(find.text('最近 30 天没有识别到合约事件'), findsOneWidget);
    expect(port.reads, 4);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'control generation replies clear mounted records and fence late reads without events',
    (tester) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      final held = Completer<ContractRecordsView>();
      final signedOut = Completer<ContractRecordsView>();
      final port = _QueuePort([
        ContractRecordsView('ready', [_row]),
        held.future,
        signedOut.future,
      ]);
      addTearDown(() async {
        await session.close();
        await pair.host.close();
      });
      await tester.pumpWidget(
        _app(
          ContractRecordsPanel(session: session, port: port),
          const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('护航'), findsOneWidget);
      expect(port.reads, 1);

      // Match the menu logout reply path; no account events are sent.
      void logoutReply(int generation) => adoptAccountControlGeneration(
        session,
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: 'account.logout',
          sessionGeneration: session.activeGeneration,
          status: 'ok',
          payload: {'schemaVersion': 1, 'controlGeneration': generation},
        ),
      );
      logoutReply(2);
      expect(session.activeGeneration, 2);
      expect(port.reads, 2);
      await tester.pump();
      expect(find.textContaining('护航'), findsNothing);
      expect(find.text('正在读取合约记录…'), findsOneWidget);

      logoutReply(3);
      expect(port.reads, 3);
      held.complete(ContractRecordsView('ready', [_row]));
      await tester.pump();
      expect(find.textContaining('护航'), findsNothing);
      expect(find.text('正在读取合约记录…'), findsOneWidget);

      signedOut.complete(const ContractRecordsView('signedOut'));
      await tester.pumpAndSettle();
      expect(find.textContaining('护航'), findsNothing);
      expect(find.text('登录后查看当前账号的合约记录'), findsOneWidget);
      expect(port.reads, 3);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('generation subscriptions follow replacement and disposal', (
    tester,
  ) async {
    final first = InMemoryBridgeConnection.createPair();
    final second = InMemoryBridgeConnection.createPair();
    final oldSession = BridgeClientSession(
      connection: first.client,
      sessionGeneration: 1,
    );
    final newSession = BridgeClientSession(
      connection: second.client,
      sessionGeneration: 1,
    );
    final port = _QueuePort([
      ContractRecordsView('ready', [_row]),
      ContractRecordsView('ready', [_row]),
      const ContractRecordsView('signedOut'),
      const ContractRecordsView('ready'),
      const ContractRecordsView('ready'),
    ]);
    addTearDown(() async {
      await oldSession.close();
      await newSession.close();
      await first.host.close();
      await second.host.close();
    });
    Future<void> mount(BridgeClientSession? session) async {
      await tester.pumpWidget(
        _app(
          ContractRecordsPanel(session: session, port: port),
          const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();
    }

    await mount(oldSession);
    await mount(newSession);
    expect(port.reads, 2);
    oldSession.advanceGeneration(2);
    await tester.pump();
    expect(port.reads, 2);
    expect(find.textContaining('护航'), findsOneWidget);

    newSession.advanceGeneration(2);
    await tester.pumpAndSettle();
    expect(port.reads, 3);
    expect(find.text('登录后查看当前账号的合约记录'), findsOneWidget);

    await mount(null);
    newSession.advanceGeneration(3);
    await tester.pump();
    expect(port.reads, 4);
    expect(find.text('最近 30 天没有识别到合约事件'), findsOneWidget);

    await mount(newSession);
    expect(port.reads, 5);
    await tester.pumpWidget(const SizedBox());
    newSession.advanceGeneration(4);
    oldSession.advanceGeneration(3);
    await tester.pump();
    expect(port.reads, 5);
    expect(tester.takeException(), isNull);
  });

  for (final wrongOwner in [false, true]) {
    test('bridge validates account ownership: wrong=$wrongOwner', () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      session.acceptHostCapabilities([BridgeContractRecords.capability]);
      const owner = BridgeAccountContext(
        environment: 'test',
        authority: 'legacy',
        subject: 'synthetic-owner',
      );
      const other = BridgeAccountContext(
        environment: 'test',
        authority: 'legacy',
        subject: 'synthetic-other',
      );
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen((r) {
        requests.add(r);
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: r.name,
            correlationId: r.correlationId,
            sessionGeneration: 1,
            status: 'ok',
            accountContext: r.name == 'account.getCurrent' || !wrongOwner
                ? owner
                : other,
            payload: r.name == 'account.getCurrent'
                ? {'schemaVersion': 1, 'state': 'legacySignedIn'}
                : {
                    'schemaVersion': 1,
                    'state': 'ready',
                    'items': [
                      {
                        'kind': 'ContractShareAccepted',
                        'createdAt': _at.toIso8601String(),
                        'count': 2,
                        'contractTitle': '护航',
                        'displayName': 'Pilot',
                        'elapsedSeconds': null,
                        'joined': false,
                        'previousSeconds': null,
                      },
                    ],
                  },
          ),
        );
      });
      addTearDown(() async {
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
      final view = await BridgeContractRecords(session).read();
      expect(view.state, wrongOwner ? 'accountChanged' : 'ready');
      expect(view.items, hasLength(wrongOwner ? 0 : 1));
      expect(requests.map((r) => r.name), [
        'account.getCurrent',
        BridgeContractRecords.capability,
      ]);
      expect(requests.last.accountContext?.subject, owner.subject);
      if (!wrongOwner) {
        expect(view.items.single.count, 2);
        expect(view.items.single.contractTitle, '护航');
      }
    });
  }
}
