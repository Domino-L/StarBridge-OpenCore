import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_module.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_workspace.dart';
import 'package:starbridge_flutter/features/official_fleet/unavailable_official_fleet_overview_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/unavailable_official_fleet_ships_adapter.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import 'official_fleet_runtime_members_test.dart' show query, runtimePage;
import 'official_fleet_runtime_members_test.dart' show connectedPage;

/// In-memory Host only: count real adapter requests and answer directory reads.
class _Host {
  _Host({bool waitsSupported = false}) {
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 1)
      ..acceptHostCapabilities([
        'officialFleet.runtimeMembers',
        if (waitsSupported) 'officialFleet.runtimeActivity',
      ]);
    adapter = BridgeOfficialFleetMembersAdapter(session);
    listener = pair.host.incoming.listen((r) {
      switch (r.name) {
        case 'account.getCurrent':
          accounts++;
          unawaited(reply(r, {'schemaVersion': 1, 'state': 'signedIn'}));
        case 'officialFleet.getConnectedMembers':
          unawaited(reply(r, connectedPage()));
        case 'officialFleet.waitConnectedActivity':
          waits.add(r);
        case 'officialFleet.getRuntimeMembers':
          reads++;
          unawaited(reply(r, runtimePage()));
        case 'officialFleet.waitRuntimeActivity':
          waits.add(r);
      }
    });
  }

  final pair = InMemoryBridgeConnection.createPair();
  late final BridgeClientSession session;
  late final BridgeOfficialFleetMembersAdapter adapter;
  late final StreamSubscription<BridgeEnvelope> listener;
  final waits = <BridgeEnvelope>[];
  int reads = 0, accounts = 0;
  Future<void> reply(BridgeEnvelope r, Map<String, Object?> payload) =>
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: r.name,
          correlationId: r.correlationId,
          sessionGeneration: r.sessionGeneration,
          accountContext: const BridgeAccountContext(
            environment: 'fixture',
            authority: 'scm',
            subject: 'synthetic',
          ),
          status: 'ok',
          payload: payload,
        ),
      );

  Future<void> close() async {
    await listener.cancel();
    await session.close();
    await pair.host.close();
  }
}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  for (final supported in [false, true]) {
    testWidgets(
      'adapter suspends waits and readback, resumes once ($supported)',
      (tester) async {
        final h = _Host(waitsSupported: supported);
        addTearDown(h.close);
        final module = createOfficialFleetMembersModule(h.adapter);
        final opening = module.open(query.sourceRef);
        await _flush(tester);
        await opening;
        await tester.pump(const Duration(milliseconds: 1));
        expect(h.waits.length, supported ? 1 : 0);
        h.adapter.setRuntimeActivityVisible(false);
        final reads = h.reads, accounts = h.accounts, waits = h.waits.length;
        if (supported) {
          await h.reply(h.waits.single, {
            'schemaVersion': 2,
            'sourceRef': query.sourceRef,
            'changed': true,
          });
        }
        await tester.pump(const Duration(seconds: 31));
        await _flush(tester);
        expect(h.reads, reads);
        expect(h.accounts, accounts);
        expect(h.waits, hasLength(waits));
        h.adapter.setRuntimeActivityVisible(true);
        await _flush(tester);
        expect(h.reads, reads + 1);
        await tester.pump(const Duration(milliseconds: 1));
        expect(h.waits, hasLength(waits + (supported ? 1 : 0)));
        final resumedAccounts = h.accounts;
        h.adapter.setRuntimeActivityVisible(true);
        await _flush(tester);
        expect(h.reads, reads + 1);
        expect(h.accounts, resumedAccounts);
        module.dispose();
        await _flush(tester);
      },
    );
  }

  for (final gate in [
    'paused',
    'hidden',
    'inactive',
    'route',
    'section',
    'viewport',
    'menu',
    'ticker',
  ]) {
    testWidgets('workspace suspends runtime readback behind $gate', (
      tester,
    ) async {
      final h = _Host(); // Old Host: exercise the actual 15-second fallback.
      addTearDown(h.close);
      final module = createOfficialFleetModule(
        InMemoryOfficialFleetAdapter.forReview(signedIn: true),
        UnavailableOfficialFleetOverviewAdapter(),
        h.adapter,
        UnavailableOfficialFleetShipsAdapter(),
      );
      await module.initialize();
      final opening = module.members.open(query.sourceRef);
      await _flush(tester);
      await opening;
      final section = ValueNotifier(OfficialFleetWorkspaceSection.members);
      final active = ValueNotifier(true), ticking = ValueNotifier(true);
      final navigator = GlobalKey<NavigatorState>();
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          locale: const Locale('en'),
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('en'),
          ),
          home: AnimatedBuilder(
            animation: Listenable.merge([section, active, ticking]),
            builder: (context, _) => NativeViewportScope(
              active: active.value,
              child: TickerMode(
                enabled: ticking.value,
                child: Scaffold(
                  body: OfficialFleetWorkspace(
                    module: module,
                    projection: module.projection.value,
                    section: section.value,
                    onSectionChanged: (_) async => true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _flush(tester);
      await tester.pump(const Duration(seconds: 15));
      await _flush(tester);
      expect(h.reads, greaterThan(1));
      switch (gate) {
        case 'paused':
          _lifecycle(tester, [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]);
        case 'hidden':
          _lifecycle(tester, [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
          ]);
        case 'inactive':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
        case 'route':
          unawaited(
            navigator.currentState!.push<void>(
              MaterialPageRoute(
                builder: (_) => const Scaffold(body: Text('Cover')),
              ),
            ),
          );
        case 'section':
          section.value = OfficialFleetWorkspaceSection.overview;
        case 'viewport':
          active.value = false;
        case 'menu':
          nativeViewportMenus.value = 1;
        case 'ticker':
          ticking.value = false;
      }
      await _flush(tester);
      await tester.pump(const Duration(milliseconds: 400));
      final reads = h.reads, accounts = h.accounts;
      await tester.pump(const Duration(seconds: 16));
      await _flush(tester);
      expect(h.reads, reads);
      expect(h.accounts, accounts);
      if (gate == 'route') navigator.currentState!.pop();
      section.value = OfficialFleetWorkspaceSection.members;
      active.value = ticking.value = true;
      nativeViewportMenus.value = 0;
      _lifecycle(tester, [
        if (gate == 'paused') AppLifecycleState.hidden,
        if (gate == 'paused' || gate == 'hidden') AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await _flush(tester);
      expect(h.reads, reads + 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 400));
      final disposedReads = h.reads;
      await tester.pump(const Duration(seconds: 16));
      await _flush(tester);
      expect(h.reads, disposedReads);
      module.dispose();
      await _flush(tester);
      section.dispose();
      active.dispose();
      ticking.dispose();
      expect(tester.takeException(), isNull);
    });
  }
}
