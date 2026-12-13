import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_save_settlement.dart';

import 'event_sharing_controller_test.dart' as fixture;

void main() {
  Map<String, Object?> payload() => {
    'state': 'inactive',
    'snapshot': {
      'schemaVersion': 1,
      'revision': 0,
      'operationId': null,
      'appliedAt': null,
      'publicationEnabled': false,
      'settings': null,
    },
  };
  test('widening accepts exactly three values and requires the third key', () {
    for (final value in ['available', 'serverUpgradeRequired', 'unknown']) {
      expect(
        EventSharingController.validate({...payload(), 'widening': value}),
        isA<Map>(),
      );
    }
    expect(
      () => EventSharingController.validate(payload()),
      throwsFormatException,
    );
    for (final value in [null, '', 'unsupported', 1]) {
      expect(
        () =>
            EventSharingController.validate({...payload(), 'widening': value}),
        throwsFormatException,
      );
    }
  });
  for (final value in EventWidening.values) {
    test('read and save update widening to ${value.name}', () async {
      final h = fixture.Harness()..widening = value.name;
      addTearDown(h.close);
      await h.ready();
      await h.controller.refresh();
      expect(h.controller.widening, value);
      h.widening = EventWidening.values[(value.index + 1) % 3].name;
      expect(
        await h.controller.saveChoices({
          null: const EventSharingChoice(enabled: true, selectedTypes: 1),
        }),
        isTrue,
      );
      expect(h.controller.widening.name, h.widening);
    });
  }
  for (final wrapped in [false, true]) {
    test(
      'upgrade refusal returns its outcome without conflict settlement wrapped=$wrapped',
      () async {
        final h = fixture.Harness();
        addTearDown(h.close);
        await h.ready();
        if (wrapped) {
          eventExplicitSave[h.session] = (_, _, save) =>
              save((_) {}, () => true);
        }
        h.failSave = true;
        h.failCode = 'events.server_upgrade_required';
        final result = await h.controller.saveChoicesOutcome({
          null: const EventSharingChoice(enabled: true, selectedTypes: 1),
        });
        expect(result, EventSaveOutcome.serverUpgradeRequired);
        expect(h.controller.widening, EventWidening.serverUpgradeRequired);
        expect(eventSettlementNotices[h.session], isNot(true));
        expect(h.writes, hasLength(1));
        expect(h.controller.canEdit, isTrue);
      },
    );
  }
}
