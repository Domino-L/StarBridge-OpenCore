import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/tools/catalog_page.dart';
import 'package:starbridge_flutter/features/tools/catalog_port.dart';
import 'package:starbridge_flutter/features/tools/mission_records_page.dart';
import 'package:starbridge_flutter/features/tools/tools_card_data.dart';
import 'package:starbridge_flutter/features/tools/tools_page.dart';
import 'package:starbridge_flutter/features/tools/tools_style.dart';

import 'catalog_browse_test.dart' show app, disposePage, settle, size, tap;
import 'catalog_samples.dart' show missionGuid;
import 'mission_records_samples.dart';

void main() {
  // bf4ff5ffe: _retire reloads even when another route covers ToolsPage.
  testWidgets(
    'tools refreshes the mission card once and defers covered commits',
    (tester) async {
      size(tester, 1440);
      final port = RecordsPort();
      await tester.pumpWidget(app(ToolsPage(recordsPort: port)));
      await settle(tester);
      final card = find.byWidgetPredicate(
        (w) => w is ToolsCardData && w.id == 'missions',
      );
      void expectCard(int count) {
        final labels = tester.widgetList<Text>(
          find.descendant(of: card, matching: find.byType(Text)),
        );
        expect(labels.map((label) => label.data), ['完成过', '$count', '次']);
      }

      expectCard(3);
      expect(port.calls, ['summary']);
      port.completeLive(4);
      expect(port.recordsVersion, 1);
      await settle(tester);
      expectCard(4);
      expect(port.calls, ['summary', 'summary']);

      final navigator = Navigator.of(tester.element(find.byType(ToolsPage)));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('cover')),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('cover'), findsOneWidget);
      for (final count in [5, 6]) {
        port.completeLive(count);
        await settle(tester);
        expect(port.calls, ['summary', 'summary']);
      }
      navigator.pop();
      await settle(tester);
      expectCard(6);
      expect(port.calls, ['summary', 'summary', 'summary']);
      await disposePage(tester);
      port.dispose();
    },
  );

  // bf4ff5ffe: _retire clears loaded and groups, removing the completed
  // total while the replacement summary is pending.
  testWidgets(
    'mission catalog keeps its total and refreshes on the records route',
    (tester) async {
      size(tester, 1440);
      final port = RecordsPort();
      await tester.pumpWidget(
        app(
          CatalogPage(
            kind: CatalogKind.missions,
            port: RecordCatalog(),
            recordsPort: port,
          ),
        ),
      );
      await settle(tester);
      void expectTotal(int count) {
        final stat = find.widgetWithText(ToolsStat, '我完成过');
        expect(
          find.descendant(of: stat, matching: find.text('$count')),
          findsOneWidget,
        );
      }

      expectTotal(3);
      expect(port.calls, ['summary']);
      final pending = port.heldSummary = Completer<CatalogRow>();
      port.completeLive(4);
      await tester.pump();
      expect(port.calls, ['summary', 'summary']);
      expectTotal(3);
      port.heldSummary = null;
      pending.complete(port.summary);
      await settle(tester);
      expectTotal(4);

      await tap(tester, const Key('mission-record-entry'));
      final page = tester.element(find.byType(MissionRecordsPage));
      expect(ModalRoute.of(page)?.settings.name, '/tools/missions/records');
      void expectRow(int count) {
        final badge = find.descendant(
          of: find.byKey(Key('mission-record-row-$missionGuid')),
          matching: find.byKey(const Key('mission-record-badge')),
        );
        expect(
          tester.widget<Text>(badge).data!.split('\n').first,
          '完成 $count 次',
        );
      }

      expectRow(4);
      expect(port.calls, ['summary', 'summary']);
      port.completeLive(5);
      await settle(tester);
      expectRow(5);
      expect(port.calls, ['summary', 'summary', 'summary']);
      Navigator.of(page).pop();
      await settle(tester);
      expectTotal(5);
      expect(port.calls, ['summary', 'summary', 'summary']);
      await disposePage(tester);
      port.dispose();
    },
  );
}
