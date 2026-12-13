import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/features/onboarding/local_records_onboarding_choice.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_onboarding_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_controller.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_models.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../local_records/local_records_test_support.dart';
import 'onboarding_test_support.dart';
import 'bridge_onboarding_adapter_test.dart' as bridge_fixture;

void main() {
  test(
    'the first-use bridge sends the explicit choice only with finish',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 3,
      );
      session.acceptHostCapabilities([
        BridgeOnboardingAdapter.capability,
        'localRecords.settings',
      ]);
      final requests = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen((request) async {
        requests.add(request);
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: bridge_fixture.wire(),
          ),
        );
      });
      addTearDown(() async {
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
      final adapter = BridgeOnboardingAdapter(session);
      expect(adapter.supportsLocalRecordsChoice, isTrue);
      await adapter.read();
      await adapter.save(bridge_fixture.checkpoint());
      await adapter.finishWithLocalRecords(bridge_fixture.checkpoint(), false);

      expect(requests.map((request) => request.name), [
        'onboarding.read',
        'onboarding.saveProgress',
        'onboarding.finish',
      ]);
      expect(requests[1].payload, isNot(contains('localRecordsEnabled')));
      expect(requests.last.payload['localRecordsEnabled'], isFalse);
    },
  );

  testWidgets(
    'detailed records starts checked and submits an explicit off choice',
    (tester) async {
      final port = _FirstUseRecordsPort();
      final controller = OnboardingController(port);
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.next();
      await controller.next();
      expect(controller.value.step, OnboardingStep.identity);
      await controller.next();
      await controller.next();
      expect(controller.value.step, OnboardingStep.local);

      await tester.pumpWidget(
        recordsApp(
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => LocalRecordsOnboardingChoice(
              locale: const Locale('zh', 'CN'),
              enabled: controller.localRecordsEnabled,
              onChanged: controller.selectLocalRecords,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final checkbox = find.byType(StarBridgeCheckboxTile);
      expect(tester.widget<StarBridgeCheckboxTile>(checkbox).value, isTrue);
      await tester.tap(find.byKey(const Key('onboarding-local-records')));
      await tester.pumpAndSettle();
      expect(tester.widget<StarBridgeCheckboxTile>(checkbox).value, isFalse);
      expect(port.localRecordsEnabled, isNull);

      await controller.next();
      expect(controller.value.step, OnboardingStep.verify);
      await controller.next();
      expect(controller.value.step, OnboardingStep.summary);
      await controller.next();
      expect(port.localRecordsEnabled, isFalse);
    },
  );
}

final class _FirstUseRecordsPort extends FakeOnboardingPort
    implements OnboardingLocalRecordsPort {
  _FirstUseRecordsPort() : super(facts(confirmed: true));
  bool? localRecordsEnabled;

  @override
  bool get supportsLocalRecordsChoice => true;

  @override
  Future<OnboardingReply> finishWithLocalRecords(
    OnboardingCheckpoint checkpoint,
    bool enabled,
  ) {
    localRecordsEnabled = enabled;
    return finish(checkpoint);
  }
}
