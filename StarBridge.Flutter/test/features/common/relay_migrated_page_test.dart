import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/service_version_notice_surface.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog_scope.dart';
import 'package:starbridge_flutter/features/common/relay_migrated_page.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_page.dart';
import 'package:starbridge_flutter/features/settings/application_update_dialog.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/shared/relay_service_banner.dart';

import '../official_fleet/official_fleet_page_test_support.dart'
    show pumpFleetShell;
import '../settings/service_version_notice_test.dart' show app;

const _moved = ValueKey('relay-migrated-organizations');
const _action = Key('page-state-failed-action');
const _title = '社区组织已迁到新版本，请更新星海舰桥';
final _normal = {for (final s in RelayService.values) s.name: 'normal'};

void _apply(List<String> moved, {VoidCallback? check, String? note}) =>
    relayServices.apply(
      _normal,
      null,
      moved: moved.isEmpty ? null : moved,
      checkUpdate: check,
      note: note,
    );

final class _Port implements CommunitiesPort {
  String? failure;
  int reads = 0;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<CommunityDirectory> read({
    required String view,
    required String query,
    String? after,
    String? filters,
  }) async {
    reads++;
    if (failure case final failure?) throw CommunityFailure(failure);
    return CommunityDirectory(view, query, const [
      CommunityCard(
        targetRef: 'group0',
        name: '北辰探索队',
        memberCount: 16,
        joinMode: 'direct',
        actions: ['join'],
      ),
    ]);
  }

  @override
  Future<String> execute(String action, String targetRef) async => 'unknown';
  @override
  Future<void> close() async {}
}

/// The Host side of the update entry and the service state.
final class _Host {
  _Host(this.check) {
    session.acceptHostCapabilities([
      'applicationUpdates.autoState',
      'applicationUpdates.autoChanged',
      'applicationUpdates.check',
      'applicationUpdates.prepare',
      'applicationUpdates.handoff',
    ]);
    _requests = pair.host.incoming.listen((request) {
      names.add(request.name);
      final payload = request.name == 'applicationUpdates.check'
          ? check()
          : state;
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: 1,
            status: 'ok',
            payload: payload,
          ),
        ),
      );
    });
  }

  final Map<String, Object?> Function() check;
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  late final StreamSubscription<BridgeEnvelope> _requests;
  final names = <String>[];
  List<String> moved = const [];
  int _sequence = 0;

  Map<String, Object?> get state => {
    'schemaVersion': 1,
    'state': 'idle',
    'currentVersionBlocked': false,
    'serviceModes': _normal,
    if (moved.isNotEmpty) 'migratedServices': moved,
  };

  Future<void> report(List<String> services) {
    moved = services;
    return pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'applicationUpdates.autoChanged',
        sessionGeneration: 1,
        sequence: ++_sequence,
        payload: state,
      ),
    );
  }

  Future<void> close() async {
    await _requests.cancel();
    await session.close();
    await pair.host.close();
  }
}

Map<String, Object?> _checked(String state, [String? version]) => {
  'schemaVersion': 1,
  'state': state,
  'currentVersion': '0.7.5.1',
  'availableVersion': version,
  'notes': null,
};

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<(_Host, _Port, CommunitiesModule)> _open(
  WidgetTester tester, {
  Map<String, Object?> Function()? check,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 900);
  addTearDown(tester.view.reset);
  final host = _Host(check ?? () => _checked('up-to-date')), port = _Port();
  final module = CommunitiesModule(port);
  addTearDown(host.close);
  addTearDown(module.dispose);
  await tester.pumpWidget(
    app(
      Column(
        children: [
          ServiceVersionNoticeSurface(session: host.session),
          Expanded(
            child: CommunitiesPage(module: module, createPort: () => port),
          ),
        ],
      ),
    ),
  );
  await _settle(tester);
  return (host, port, module);
}

Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester);
}

void main() {
  tearDown(relayServices.reset);

  for (final (locale, organizations, fleet, action, none) in const [
    (
      Locale('zh', 'CN'),
      _title,
      '主舰队已迁到新版本，请更新星海舰桥',
      '去更新',
      '暂时还没有可用的更新，请稍后再试。',
    ),
    (
      Locale('zh', 'TW'),
      '社區組織已移至新版本，請更新星海艦橋',
      '主艦隊已移至新版本，請更新星海艦橋',
      '去更新',
      '目前還沒有可用的更新，請稍後再試。',
    ),
    (
      Locale('en'),
      'Communities have moved to the new version.\nPlease update StarBridge',
      'The main fleet has moved to the new version.\nPlease update StarBridge',
      'Update',
      'No update is available yet. Please try again later.',
    ),
  ]) {
    testWidgets('Moved service says so in $locale', (tester) async {
      for (final (service, title) in [
        (RelayService.organizations, organizations),
        (RelayService.officialFleet, fleet),
      ]) {
        _apply([service.name], note: 'up-to-date');
        await tester.pumpWidget(
          app(
            RelayMigratedGate(
              key: ValueKey(service),
              service: service,
              read: () {},
              child: const Text('page'),
            ),
            locale,
          ),
        );
        await tester.pump();
        expect(find.text(title), findsOneWidget);
        expect(find.text(action), findsOneWidget);
        expect(find.text(none), findsOneWidget);
        expect(find.text('page'), findsNothing);
      }
    });
  }

  testWidgets('A moved service replaces its page and closes its dialogs', (
    tester,
  ) async {
    final (host, port, module) = await _open(tester);
    // The sidebar has read the joined list by then; only a first read ever passes the gate.
    await module.refreshJoined();
    expect(module.joinedLoaded, isTrue);
    await _settle(tester);
    expect(find.text('北辰探索队'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('community-card-primary-group0')),
    );
    await _settle(tester);
    expect(find.byKey(const Key('community-command-confirm')), findsOneWidget);
    await host.report(['organizations']);
    // The report arrives without a frame: the state is known, nothing is drawn yet.
    await tester.idle();
    expect(RelayService.organizations.migrated, isTrue);
    expect(find.byKey(const Key('community-command-confirm')), findsOneWidget);
    expect(find.text(_title), findsNothing);
    await tester.pump();
    // One frame: the dialog is gone and the reason is there, never a bare page.
    expect(find.byKey(const Key('community-command-confirm')), findsNothing);
    expect(find.text(_title).hitTestable(), findsOneWidget);
    await _settle(tester);
    expect(find.text(_title), findsOneWidget);
    expect(find.text('北辰探索队'), findsNothing);
    // Centred, not a line at the top of an empty page.
    final title = tester.getCenter(find.text(_title));
    final page = tester.getRect(find.byType(CommunitiesPage));
    expect((title.dx - page.center.dx).abs(), lessThan(2));
    expect(title.dy, greaterThan(page.top + page.height * 0.3));
    expect(title.dy, lessThan(page.top + page.height * 0.6));
    // Timers and re-entry stay away from the server.
    final reads = port.reads;
    await module.refresh(silent: true);
    await module.refreshJoined();
    await tester.pump(const Duration(minutes: 3));
    expect(port.reads, reads);
    expect(module.joinedError, isNull);
    await _leave(tester);
  });

  testWidgets('No update yet is explained in place and the page reads again', (
    tester,
  ) async {
    final (host, port, _) = await _open(tester);
    await host.report(['organizations']);
    await _settle(tester);
    port.failure = 'readTransient';
    final reads = port.reads;
    await tester.tap(find.byKey(_action));
    await _settle(tester);
    expect(
      host.names.where((name) => name == 'applicationUpdates.check'),
      hasLength(1),
    );
    expect(find.text('暂时还没有可用的更新，请稍后再试。'), findsOneWidget);
    expect(find.text('当前已是最新版本。'), findsNothing);
    expect(find.text(_title), findsOneWidget);
    expect(port.reads, greaterThan(reads));

    // The server answers again: the next press brings the page back.
    port.failure = null;
    await tester.tap(find.byKey(_action));
    await _settle(tester);
    await host.report(const []);
    await _settle(tester);
    expect(find.byKey(_moved), findsNothing);
    expect(find.text('北辰探索队'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('A failed check uses the update entry wording', (tester) async {
    var answer = _checked('channel-unavailable');
    final (host, _, _) = await _open(tester, check: () => answer);
    await host.report(['organizations']);
    await _settle(tester);
    await tester.tap(find.byKey(_action));
    await _settle(tester);
    expect(find.text('暂时无法获取更新信息，请稍后重试。'), findsOneWidget);
    answer = {'invalid': true};
    await tester.tap(find.byKey(_action));
    await _settle(tester);
    expect(find.text('暂时无法检查更新。请检查网络后重试，或继续使用当前客户端。'), findsOneWidget);
    await _leave(tester);
  });

  testWidgets('An available update opens the existing dialog', (tester) async {
    final (host, _, _) = await _open(
      tester,
      check: () => _checked('available', '0.8.0'),
    );
    await host.report(['organizations']);
    await _settle(tester);
    await tester.tap(find.byKey(_action));
    await _settle(tester);
    expect(find.byType(ApplicationUpdateDialog), findsOneWidget);
    expect(
      host.names.where((name) => name == 'applicationUpdates.check'),
      hasLength(1),
    );
    await _leave(tester);
  });

  // What the Host reports for each of these; none names a moved service.
  for (final (name, code) in const [
    ('offline', 'readTransient'),
    ('timeout', 'readTransient'),
    ('503', 'readTransient'),
    ('410 without the agreed code', 'unavailable'),
  ]) {
    testWidgets('$name never asks for an update', (tester) async {
      final (_, port, module) = await _open(tester);
      port.failure = code;
      await module.refresh(force: true);
      await _settle(tester);
      expect(module.error, code);
      expect(find.byKey(_moved), findsNothing);
      expect(find.textContaining('请更新星海舰桥'), findsNothing);
      await _leave(tester);
    });
  }

  testWidgets('A dialog of another feature stays open with its input', (
    tester,
  ) async {
    late BuildContext page, outside;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            outside = context;
            return RelayMigratedGate(
              service: RelayService.organizations,
              read: () {},
              child: Builder(
                builder: (context) {
                  page = context;
                  return const Text('page');
                },
              ),
            );
          },
        ),
      ),
    );
    // The localized texts load first; the page is built in the next frame.
    await tester.pump();
    unawaited(
      showOwnedDialog<void>(context: page, builder: (_) => const Text('own')),
    );
    await _settle(tester);
    unawaited(
      showDialog<void>(
        context: outside,
        builder: (_) => const Material(child: TextField()),
      ),
    );
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'unsent');
    _apply(['organizations']);
    await _settle(tester);
    expect(find.text('own'), findsNothing);
    expect(find.text('unsent'), findsOneWidget);
  });

  testWidgets('The update button never stays silent', (tester) async {
    await tester.pumpWidget(
      app(
        RelayMigratedGate(
          service: RelayService.organizations,
          read: () {},
          child: const Text('page'),
        ),
      ),
    );
    _apply(['organizations']);
    await _settle(tester);
    await tester.tap(find.byKey(_action));
    await _settle(tester);
    expect(find.text('暂时还没有可用的更新，请稍后再试。'), findsOneWidget);
  });

  testWidgets('Dialogs opened from dialogs close together with the page', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      app(
        RelayMigratedGate(
          service: RelayService.officialFleet,
          read: () {},
          child: Builder(
            builder: (context) {
              page = context;
              return const Text('page');
            },
          ),
        ),
      ),
    );
    // The localized texts load first; the page is built in the next frame.
    await tester.pump();
    unawaited(
      showStarBridgeDialog<void>(
        page,
        builder: (outer) => TextButton(
          onPressed: () => showStarBridgeDialog<void>(
            outer,
            builder: (inner) => TextButton(
              onPressed: () => showOwnedDialog<void>(
                context: inner,
                builder: (_) => const Text('third'),
              ),
              child: const Text('second'),
            ),
          ),
          child: const Text('first'),
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('first'));
    await _settle(tester);
    await tester.tap(find.text('second'));
    await _settle(tester);
    expect(find.text('third'), findsOneWidget);
    _apply(['officialFleet']);
    await _settle(tester);
    for (final text in ['first', 'second', 'third', 'page']) {
      expect(find.text(text), findsNothing);
    }
    expect(find.text('主舰队已迁到新版本，请更新星海舰桥'), findsOneWidget);
  });

  testWidgets('A moved main fleet leaves communities and the shell alone', (
    tester,
  ) async {
    await pumpFleetShell(tester);
    _apply(['officialFleet']);
    await _settle(tester);
    // Home, sidebar and the rest of the shell stay quiet.
    expect(find.textContaining('请更新星海舰桥'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('/fleet')));
    await _settle(tester);
    expect(find.byType(OfficialFleetPage), findsOneWidget);
    expect(find.text('主舰队已迁到新版本，请更新星海舰桥'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('/communities')));
    await _settle(tester);
    expect(find.byKey(_moved), findsNothing);
    _apply(const []);
    await tester.tap(find.byKey(const ValueKey('/fleet')));
    await _settle(tester);
    expect(find.text('主舰队已迁到新版本，请更新星海舰桥'), findsNothing);
  });

  test('Only the named service is gated, also in the menu window', () {
    var asked = 0;
    _apply(['organizations'], check: () => asked++, note: 'up-to-date');
    expect(RelayService.organizations.blocked, isTrue);
    for (final service in RelayService.values) {
      if (service != RelayService.organizations) {
        expect(service.blocked, isFalse, reason: service.name);
      }
    }
    final menu = RelayServices();
    addTearDown(menu.dispose);
    menu.acceptWindow(relayServices.packet, () => asked++);
    expect(menu.migrated(RelayService.organizations), isTrue);
    expect(menu.migrated(RelayService.officialFleet), isFalse);
    expect(menu.updateNote, 'up-to-date');
    menu.checkUpdate!();
    relayServices.requested!();
    expect(asked, 2);
    var gated = true;
    relayServices.probe(
      RelayService.organizations,
      () => gated = RelayService.organizations.blocked,
    );
    expect(gated, isFalse);
    expect(RelayService.organizations.blocked, isTrue);
    _apply(const []);
    expect(relayServices.packet.keys, {'serviceModes', 'offerUpdate'});
  });
}
