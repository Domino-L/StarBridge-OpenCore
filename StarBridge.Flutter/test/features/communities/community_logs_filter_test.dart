import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_holo_choice.dart';
import 'package:starbridge_flutter/features/communities/community_logs_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_logs_port.dart';
import 'package:starbridge_flutter/shared/visible_surface.dart';

import 'community_logs_dialog_test.dart' show openLogs;
import 'community_logs_test.dart' show LogsFake, logsPayload;
import '../friends/social_layout_test.dart' show loadFonts;
import '../official_fleet/official_fleet_governance_test_support.dart'
    show pump;

void main() {
  setUpAll(loadFonts);
  testWidgets(
    'four server filters retain search, disable while loading and refresh on delete',
    (t) async {
      final port = LogsFake();
      addTearDown(port.changes.close);
      await openLogs(t, port);
      final model = t
          .state<CommunityLogsDialogState>(find.byType(CommunityLogsDialog))
          .model;
      final choices = find.byType(OrganizationHoloChoice);
      expect(choices, findsNWidgets(4));
      await t.enterText(find.byType(TextField), '成员');
      for (final type in ['公告', '舰队', '成员', 'All']) {
        final before = port.reads;
        final pending = port.pending = Completer<CommunityLogPage>();
        await t.tap(find.byKey(ValueKey('log-filter-$type')));
        await t.pump();
        expect(port.reads, before + 1);
        expect(model.type, type);
        expect(model.query, '成员');
        expect(
          t
              .widgetList<OrganizationHoloChoice>(choices)
              .every((c) => c.onSelected == null),
          true,
        );
        final value = logsPayload()
          ..['type'] = type
          ..['query'] = '成员';
        ((value['items'] as List).first as Map)['type'] = type == 'All'
            ? '成员'
            : type;
        pending.complete(CommunityLogPage.parse(value));
        port.pending = null;
        await t.pumpAndSettle();
        expect(
          t
              .widgetList<OrganizationHoloChoice>(choices)
              .singleWhere((c) => c.selected)
              .controlKey,
          ValueKey('log-filter-$type'),
        );
        expect(
          find.descendant(of: choices, matching: find.byIcon(Icons.check)),
          findsNothing,
        );
      }
      final n = port.reads;
      await t.tap(find.text('删除日志'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('log-confirm-delete')));
      await t.pumpAndSettle();
      expect(port.writes, 1);
      expect(port.reads, n + 1);
      expect(model.snapshot?.query, '成员');
      expect(find.text('日志已删除'), findsOneWidget);
    },
  );

  testWidgets('invalidation after filtering clears the list and criteria', (
    t,
  ) async {
    final port = LogsFake();
    addTearDown(port.changes.close);
    await openLogs(t, port);
    await t.tap(find.byKey(const ValueKey('log-filter-成员')));
    await t.pumpAndSettle();
    port.changes.add(null);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Visible detail'), findsNothing);
    expect(find.byType(OrganizationHoloChoice), findsNothing);
  });

  testWidgets('hidden logs defer initial read and stop polling', (t) async {
    final port = LogsFake();
    final visible = ValueNotifier(false);
    addTearDown(port.changes.close);
    addTearDown(visible.dispose);
    await pump(
      t,
      VisibleSurfaceScope(
        visible: visible,
        child: SizedBox(
          height: 520,
          width: 700,
          child: CommunityLogsDialog(
            port: port,
            targetRef: 'a' * 32,
            embedded: true,
          ),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 32));
    expect(port.reads, 0);
    visible.value = true;
    await t.pumpAndSettle();
    expect(port.reads, 1);
    port.writePending = Completer<CommunityLogOutcome>();
    await t.tap(find.text('删除日志'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('log-confirm-delete')));
    await t.pump();
    expect(port.writes, 1);
    visible.value = false;
    port.writePending!.complete(const CommunityLogOutcome('accepted'));
    await t.pump(const Duration(seconds: 32));
    expect(port.reads, 1);
    visible.value = true;
    await t.pumpAndSettle();
    expect(port.reads, 2);
  });
}
