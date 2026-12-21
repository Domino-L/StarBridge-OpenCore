import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/application_support_module.dart';
import 'package:starbridge_flutter/features/settings/diagnostics_settings_page.dart';
import 'package:starbridge_flutter/features/settings/host_unavailable_application_support.dart';
import 'package:starbridge_flutter/features/settings/local_event_clear.dart';
import 'package:starbridge_flutter/features/settings/local_event_export.dart';

import '../../_support/visual_output_dir.dart';
import '../friends/social_layout_test.dart' show loadFonts;
import 'event_log_0742_fixtures.dart';

const _root = Key('event-log-preview');

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_root),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final file = File('${visualOutputDir('event-log-0742')}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(loadFonts);
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets('diagnostics event log preview $mode', (tester) async {
      tester.view.physicalSize = const Size(1440, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final support = createApplicationSupportModule(
        HostUnavailableApplicationSupport(),
      );
      addTearDown(support.dispose);
      debugDisableShadows = false;
      try {
        await tester.pumpWidget(
          RepaintBoundary(
            key: _root,
            child: eventLogApp(
              DiagnosticsSettingsPage(
                support: support,
                historyPort: EventSamplePort(total: 263),
                contractRecordsPort: ContractSamplePort(),
                exportPort: _PreviewExport(),
                clearPort: _PreviewClear(),
              ),
              mode: mode,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('game-log-contract-records')),
          findsNothing,
        );
        expect(find.text('1–50 / 263'), findsOneWidget);
        expect(find.text('第 1 / 6 页'), findsOneWidget);
        // Last page: 251–263 is exactly the 13 sample rows.
        for (var i = 0; i < 5; i++) {
          await tester.ensureVisible(
            find.byKey(const Key('history-next-page')),
          );
          await tester.tap(find.byKey(const Key('history-next-page')));
          await tester.pumpAndSettle();
        }
        expect(find.text('251–263 / 263'), findsOneWidget);
        expect(find.text('第 6 / 6 页'), findsOneWidget);
        expect(find.textContaining('×2'), findsOneWidget);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
        await tester.pumpAndSettle();
        await _capture(tester, '${mode.name}-top.png');
        // The rows take their natural height and the page scrolls; the
        // second capture shows the rest of the page.
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
        await tester.pumpAndSettle();
        await _capture(tester, '${mode.name}-remaining.png');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}

final class _PreviewExport implements LocalEventExportPort {
  @override
  Future<LocalEventExportResult> export(String locale) =>
      Completer<LocalEventExportResult>().future;
  @override
  void cancel() {}
}

final class _PreviewClear implements LocalEventClearPort {
  @override
  Future<String> clear() async => 'cancelled';
  @override
  void cancel() {}
}
