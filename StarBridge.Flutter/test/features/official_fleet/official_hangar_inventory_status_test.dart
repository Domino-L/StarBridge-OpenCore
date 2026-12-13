import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_hangar_sharing.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';

import 'official_fleet_hangar_sharing_test.dart' show draft, host;

void main() {
  final copy = {
    const Locale('zh'): '机库未同步，请保存一次以更新共享的舰船。',
    const Locale('zh', 'TW'):
        '機庫未同步，請儲存一次以更新共享的艦船。',
    const Locale('en'):
        'Your hangar is out of sync. Save once to update your shared ships.',
  };
  for (final entry in copy.entries) {
    testWidgets('only notSynced displays normal text in ${entry.key}', (
      tester,
    ) async {
      final port = _Editor()..status = 'notSynced';
      addTearDown(port.close);
      await tester.pumpWidget(
        host(
          CommunityHangarSharingDialog.editor(editor: port),
          locale: entry.key,
        ),
      );
      await tester.pumpAndSettle();
      final message = find.text(entry.value);
      expect(message, findsOneWidget);
      expect(tester.widget<Text>(message).style, isNull);
      expect(port.reads, 1);

      // The local update changes only the optional status, leaving the draft
      // and its opaque refs intact.
      for (final state in ['synced', 'notApplicable', 'unknown']) {
        port.status = state;
        port.local.add(null);
        await tester.pumpAndSettle();
        expect(message, findsNothing);
        expect(port.reads, 1);
      }
      expect(port.rechecks, 3);
      port.status = 'notSynced';
      await tester.tap(find.byKey(const Key('hangar-sharing-refresh')));
      await tester.pumpAndSettle();
      // R1 P1: refresh re-reads only the hangar snapshot. The sharing read
      // (which can change relay records) is not repeated and the draft stays.
      expect(port.refreshes, 0);
      expect(port.reads, 1);
      expect(port.forcedRechecks, 1);
      expect(message, findsOneWidget);
    });
  }

  test('an old Host or unknown status is accepted without an error', () {
    for (final state in [null, 'unknown', 'futureStatus', 7]) {
      final payload = draft(total: 1);
      if (state != null) payload['serverInventory'] = state;
      expect(
        OrganizationSharingDraft.parseOfficial(payload).serverInventory,
        'unknown',
      );
    }
  });
}

class _Editor
    implements
        OrganizationHangarSharingPort,
        OfficialHangarInventoryStatusPort {
  final local = StreamController<void>.broadcast();
  String status = 'unknown';
  int reads = 0, refreshes = 0, rechecks = 0, forcedRechecks = 0;

  @override
  bool get available => true;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Stream<void> get localInventoryChanges => local.stream;
  @override
  Future<OrganizationSharingDraft> read(
    String? sourceRef, {
    String? scopeRef,
  }) async {
    reads++;
    return OrganizationSharingDraft.parseOfficial({
      ...draft(total: 1),
      'serverInventory': status,
    });
  }

  @override
  Future<OrganizationSharingDraft> refreshInventory(
    String? sourceRef, {
    String? scopeRef,
  }) {
    refreshes++;
    return read(sourceRef, scopeRef: scopeRef);
  }

  @override
  Future<String> recheckInventory(
    String editRef, {
    bool refresh = false,
  }) async {
    if (refresh) {
      forcedRechecks++;
    } else {
      rechecks++;
    }
    return status;
  }

  @override
  Future<OrganizationSharingPage> page(
    String editRef,
    String sourceRef,
    int offset,
  ) => throw StateError('The fixture has one page.');
  @override
  Future<CommunityHangarSharingOutcome> save(
    String editRef,
    String? sourceRef,
    String? strategy,
    List<String> selectedRefs, {
    bool includeImages = false,
  }) async => const CommunityHangarSharingOutcome('accepted');
  @override
  Future<void> close() => local.close();
}
