import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/taskbar_attention_binding.dart';

void main() {
  for (final outcome in ['active', 'inactive', 'failure', 'timeout']) {
    testWidgets('first quiet read gates startup prompts and flash: $outcome', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      )..acceptHostCapabilities(['notificationDnd.read']);
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen(requests.add);
      final quiet = GlobalQuietSource(session);
      final queue = StartupPromptQueue(quiet: quiet, quietPeriod: Duration.zero);
      final arrivals = ValueNotifier(0);
      final publications = <Map<String, Object?>>[];
      final attention = TaskbarAttentionBinding(
        scope: TaskbarAttentionScope(),
        changes: [quiet],
        pending: () => true,
        reduceMotion: () => false,
        chatFlash: TaskbarChatFlash(
          flashPending: () => true,
          messagesPending: () => true,
          mode: () => 'always',
          arrivals: arrivals,
          quiet: () => quiet.value.active,
          startupQuietPending: () => quiet.value.awaitingInitialEvaluation,
        ),
        publish: (value) async => publications.add(value),
      );
      addTearDown(() async {
        attention.dispose();
        arrivals.dispose();
        queue.dispose();
        quiet.dispose();
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });

      await tester.pumpWidget(
        MaterialApp(navigatorObservers: [queue], home: const Scaffold()),
      );
      var shown = 0;
      queue.enqueue(
        'startup',
        priority: 10,
        eligible: () => true,
        show: () async { shown++; },
      );
      await tester.pump(const Duration(seconds: 2));
      expect(quiet.value.awaitingInitialEvaluation, isTrue);
      expect(shown, 0, reason: 'pending first read blocks the prompt');
      expect(publications, isNotEmpty);
      expect(publications.every((value) => value['flashPending'] == false), isTrue);
      expect(publications.every((value) => value['messagesPending'] == false), isTrue);

      Future<void> reply(String result) async {
        final request = requests.single;
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: {
              'schemaVersion': 1,
              'revision': 0,
              'current': result == 'failure' ? null : {
                'active': result == 'active',
                'reason': result == 'active' ? 'manual' : 'none',
              },
              'rallyException': false,
              'defaultDuration': {'kind': 'hours1'},
              'schedules': [],
            },
          ),
        );
      }
      if (outcome == 'timeout') {
        await tester.pump(const Duration(seconds: 1));
      } else {
        await reply(outcome);
      }
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      final allowed = outcome != 'active';
      expect(quiet.value.awaitingInitialEvaluation, isFalse);
      expect(shown, allowed ? 1 : 0);
      expect(publications.last['flashPending'], allowed);
      expect(publications.last['messagesPending'], allowed);
      if (outcome == 'timeout') {
        // Resolve the longer RPC only after observing the startup fallback.
        await reply('inactive');
        await tester.pump();
      }
    });
  }

  testWidgets('global quiet defers eligible prompts in priority order', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final quiet = ValueNotifier(const GlobalQuietState(active: true));
    final queue = StartupPromptQueue(quiet: quiet, quietPeriod: Duration.zero);
    await tester.pumpWidget(
      MaterialApp(navigatorObservers: [queue], home: const Scaffold()),
    );
    final shown = <String>[];
    for (final (name, priority) in [('update', 20), ('notice', 10)]) {
      queue.enqueue(
        name,
        priority: priority,
        eligible: () => true,
        show: () async => shown.add(name),
      );
    }
    await tester.pump(const Duration(seconds: 1));
    expect(shown, isEmpty);
    quiet.value = const GlobalQuietState();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(shown, ['notice', 'update']);
    queue.dispose();
    quiet.dispose();
  });

  testWidgets('manual dialogs win; queued prompts are ordered and separated', (
    tester,
  ) async {
    final queue = StartupPromptQueue();
    addTearDown(queue.dispose);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        navigatorObservers: [queue],
        home: const Scaffold(),
      ),
    );
    Future<void> show(String name) => showDialog<void>(
      context: key.currentContext!,
      builder: (_) => AlertDialog(title: Text(name)),
    );
    final manual = show('login');
    final order = <String>[];
    void enqueue(String name, int priority) => queue.enqueue(
      name,
      priority: priority,
      eligible: () => true,
      show: () async {
        order.add(name);
        await show(name);
      },
    );
    enqueue('startup', 200);
    enqueue('privacy', 100);
    enqueue('privacy', 100); // Duplicate requests are coalesced.
    await tester.pump(const Duration(seconds: 2));
    expect(order, isEmpty);
    key.currentState!.pop();
    await manual;
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(order, ['privacy']);
    expect(find.text('startup'), findsNothing);
    key.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(order, ['privacy']);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(order, ['privacy', 'startup']);
    key.currentState!.pop();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'background, cancelled and no-longer-eligible prompts do not open',
    (tester) async {
      final queue = StartupPromptQueue();
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        MaterialApp(navigatorObservers: [queue], home: const Scaffold()),
      );
      var shown = 0;
      var eligible = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      queue.enqueue(
        'later',
        priority: 10,
        eligible: () => eligible,
        show: () async {
          shown++;
        },
      );
      await tester.pump(const Duration(seconds: 2));
      expect(shown, 0);
      eligible = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 2));
      expect(shown, 0);
      eligible = true;
      queue.cancel('later');
      queue.wake();
      await tester.pump(const Duration(seconds: 2));
      expect(shown, 0);
    },
  );
}
