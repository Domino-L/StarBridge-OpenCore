import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/tools/blueprint_records_controller.dart';
import 'package:starbridge_flutter/features/tools/catalog_blueprint_owned.dart';
import 'package:starbridge_flutter/features/tools/catalog_page.dart';
import 'package:starbridge_flutter/features/tools/catalog_port.dart';

import 'blueprint_records_samples.dart';
import 'catalog_browse_test.dart' show app, size, settle, tap, disposePage;
import 'catalog_samples.dart';

void main() {
  test(
    'names match either language after whitespace and case normalization',
    () {
      expect(blueprintOwnedKey('  a  b\tc '), 'A B C');
      expect(blueprintOwned(blueprintSample, {'SAMPLE HELMET'}), isTrue);
      expect(blueprintOwned(blueprintSample, {'示意头盔'}), isTrue);
      expect(blueprintOwned(blueprintSample, {'HELMET'}), isFalse);
      expect(blueprintOwned({'blueprintName': ' '}, {''}), isFalse);
    },
  );
  testWidgets(
    'scan progresses, requests cancellation and waits for the terminal phase',
    (tester) async {
      final port = SampleBlueprintRecords(['Sample  helmet']);
      final c = BlueprintRecordsController(port);
      await c.load();
      expect(c.keys, {'SAMPLE HELMET'});
      await c.startImport();
      expect(c.progress?['phase'], 'discovering');
      port.phase = 'scanning';
      await tester.pump(const Duration(milliseconds: 410));
      expect(c.progress?['phase'], 'scanning');
      await c.cancelImport();
      expect(port.calls.last, 'importCancel');
      expect(c.cancelling, isTrue);
      port.phase = 'cancelled';
      await tester.pump(const Duration(milliseconds: 410));
      expect(c.error, 'cancelled');
      expect(c.busy, isFalse);
      port.phase = 'failed';
      await c.startImport();
      expect(c.error, 'importError');
      port.phase = 'done';
      await c.startImport();
      expect(c.result?['added'], 2);
      expect(c.imported, isTrue);
      expect(port.calls.last, 'read');
      c.dispose();
      port.dispose();
    },
  );
  test('busy, missing scan, changed permissions and read failure', () async {
    final port = SampleBlueprintRecords([]);
    final c = BlueprintRecordsController(port);
    await c.load();
    port.failures['importStart'] = 'busy';
    await c.startImport();
    expect(c.error, 'busyError');
    port.failures.clear();
    port.failures['importRead'] = 'scanNotFound';
    await c.startImport();
    expect(c.busy, isFalse);
    expect(c.error, 'importError');
    port.failures['importStart'] = 'unavailable';
    port.reason = 'consentMissing';
    await c.startImport();
    expect(c.reason, 'consentMissing');
    expect(c.canImport, isFalse);
    port.failures['read'] = 'storageUnavailable';
    await c.load();
    expect(c.error, 'readError');
    c.dispose();
    port.dispose();
  });
  Future<SampleCatalogPort> show(
    WidgetTester tester,
    SampleBlueprintRecords port,
  ) async {
    size(tester, 1600);
    final catalog = SampleCatalogPort()
      ..blueprintRows = [
        blueprintSample,
        {
          ...blueprintSample,
          'id': 74,
          'blueprintName': 'Visor',
          'blueprintNameCn': '面罩',
        },
      ];
    await tester.pumpWidget(
      app(
        CatalogPage(
          kind: CatalogKind.blueprints,
          port: catalog,
          blueprintPort: port,
        ),
      ),
    );
    await settle(tester);
    return catalog;
  }

  testWidgets(
    'owned list shows a scrollbar and half row only above four rows',
    (tester) async {
      for (final count in [6, 3]) {
        await show(
          tester,
          SampleBlueprintRecords(List.generate(count, (i) => '蓝图 $i')),
        );
        await tap(tester, const Key('blueprint-owned-toggle'));
        final panel = find.byType(BlueprintOwnedPanel);
        final list = find.descendant(
          of: panel,
          matching: find.byType(ListView),
        );
        final bar = find.descendant(
          of: panel,
          matching: find.byType(Scrollbar),
        );
        expect(bar, count == 6 ? findsOneWidget : findsNothing);
        expect(tester.getSize(list).height, count == 6 ? 28 * 4.5 : 28 * 3);
        if (count == 6) {
          final scrollbar = tester.widget<Scrollbar>(bar);
          expect(scrollbar.thumbVisibility, isTrue);
          expect(
            scrollbar.controller,
            same(tester.widget<ListView>(list).controller),
          );
        }
        await disposePage(tester);
      }
    },
  );

  testWidgets('read failure replaces the loading title', (tester) async {
    final port = SampleBlueprintRecords([])..failures['read'] = 'readFailed';
    await show(tester, port);
    expect(find.text('本机已获得的蓝图'), findsOneWidget);
    expect(find.text('…'), findsNothing);
    await disposePage(tester);
  });

  testWidgets('one badge, collapsed list, expand and search by shown name', (
    tester,
  ) async {
    final port = SampleBlueprintRecords(['Sample helmet', 'Other']);
    final catalog = await show(tester, port);
    expect(find.byKey(const Key('catalog-owned-badge')), findsOneWidget);
    expect(find.text('本机已获得 2 张'), findsOneWidget);
    expect(find.textContaining('示意头盔 ·'), findsNothing);
    await tap(tester, const Key('blueprint-owned-toggle'));
    final row = find.textContaining('示意头盔 · 1 次');
    expect(row, findsOneWidget);
    // An unmatched record keeps the name the game logged.
    expect(find.textContaining('Other · 2 次'), findsOneWidget);
    await tester.tap(row);
    await settle(tester);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('catalog-search')))
          .controller!
          .text,
      '示意头盔',
    );
    expect(
      catalog.calls
          .lastWhere((r) => r.operation == 'blueprints.page')
          .parameters['keyword'],
      '示意头盔',
    );
    await tap(tester, const Key('blueprint-owned-toggle'));
    expect(row, findsNothing);
    await disposePage(tester);
    port.dispose();
  });
  for (final (reason, label) in [
    ('signedOut', '登录后可补录'),
    ('future', '暂时无法补录'),
  ]) {
    testWidgets('empty, partial and disabled import for $reason', (
      tester,
    ) async {
      final port = SampleBlueprintRecords([])..reason = reason;
      await show(tester, port);
      expect(find.byKey(const Key('catalog-owned-badge')), findsNothing);
      for (final text in ['本机还没有已获得蓝图的记录', '根据本机日志，可能不全', '可从本机旧日志补录', label]) {
        expect(find.text(text), findsOneWidget);
      }
      final button = tester.widget<StarBridgeActionButton>(
        find.widgetWithText(StarBridgeActionButton, '从本机旧日志补录'),
      );
      expect(button.kind, StarBridgeActionKind.secondary);
      expect(button.onActivate, isNull);
      await disposePage(tester);
      port.dispose();
    });
  }
  testWidgets('unsupported host hides panel and makes no records requests', (
    tester,
  ) async {
    final port = SampleBlueprintRecords([])..supported = false;
    await show(tester, port);
    expect(find.byKey(const Key('blueprint-owned-panel')), findsNothing);
    expect(port.calls, isEmpty);
    await disposePage(tester);
    port.dispose();
  });

  test(
    'reads every page by cursor and restarts once on a stale cursor',
    () async {
      final port = SampleBlueprintRecords([
        for (var i = 0; i < 7; i++) 'Part $i',
      ])..pageSize = 3;
      final controller = BlueprintRecordsController(port);
      await controller.load();
      expect(port.cursors, [null, '3', '6']);
      expect(controller.records.map((r) => r.name), [
        for (var i = 0; i < 7; i++) 'Part $i',
      ]);
      expect(controller.keys, contains('PART 6'));

      port.cursors.clear();
      port.invalidateNextCursor = true;
      await controller.load();
      expect(port.cursors, [null, '3', null, '3', '6']);
      expect(controller.records, hasLength(7));
      expect(controller.error, isNull);
      controller.dispose();
      port.dispose();
    },
  );

  testWidgets('a 120-character name stays on one line in the panel', (
    tester,
  ) async {
    final long = ('Long blueprint name ' * 6).trim();
    final port = SampleBlueprintRecords([long]);
    await show(tester, port);
    await tap(tester, const Key('blueprint-owned-toggle'));
    final row = tester.widget<Text>(find.textContaining('Long blueprint name'));
    expect(row.maxLines, 1);
    expect(row.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    await disposePage(tester);
    port.dispose();
  });

  test('nameEn matches the English catalog name and wins for display', () {
    final record = BlueprintRecord({
      'key': 'SAMPLE HELMET',
      'name': '示意头盔改',
      'nameEn': ' Sample  Helmet ',
      'count': 1,
      'lastReceivedAt': '2026-12-17T00:00:00Z',
    });
    expect(blueprintOwned(blueprintSample, record.matchKeys.toSet()), isTrue);
    expect(record.displayName('zh', null), '示意头盔改');
    expect(record.displayName('en', null), ' Sample  Helmet ');
    expect(record.displayName('zh', blueprintSample), '示意头盔');
    expect(record.displayName('en', blueprintSample), 'Sample helmet');
    final c = BlueprintRecordsController(null)..learn([blueprintSample]);
    expect(c.catalogRow(record), same(blueprintSample));
    c.dispose();
    final plain = BlueprintRecord({
      'key': 'X',
      'name': 'Recon visor',
      'nameEn': '',
      'count': 1,
      'lastReceivedAt': '2026-12-17T00:00:00Z',
    });
    expect(plain.nameEn, isNull);
    expect(plain.displayName('en', null), 'Recon visor');
  });
}
