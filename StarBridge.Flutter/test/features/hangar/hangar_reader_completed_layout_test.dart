import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/hangar/hangar_page.dart';
import 'package:starbridge_flutter/features/hangar/hangar_reader_copy.dart';
import 'package:starbridge_flutter/features/hangar/hangar_reader_results.dart';

import 'hangar_reader_test.dart' show BrowserFake, PreviewFake, result;
import 'local_hangar_save_panel_test.dart' show PanelPort;

void main() {
  const locale = Locale('zh', 'CN');
  final visualRoot = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  final export = visualRoot != null && visualRoot.isNotEmpty;
  if (export) {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUpAll(() async {
      for (final (family, asset) in [
        ('Source Sans 3', 'SourceSans3VF-Upright.ttf'),
        ('Saira', 'Saira-VF.ttf'),
        ('Rajdhani', 'Rajdhani-SemiBold.ttf'),
        ('Source Han Sans CN', 'SourceHanSansCN-VF.ttf'),
      ]) {
        await (FontLoader(
          family,
        )..addFont(rootBundle.load('assets/fonts/$asset'))).load();
      }
    });
  }

  const readerInsets = 48.0;
  const statusInsets = readerInsets + 28 + 3;
  for (final (width, mode) in [
    for (final width in [
      759 + statusInsets,
      760 + statusInsets,
      899 + readerInsets,
      900 + readerInsets,
    ])
      (width, AppearanceMode.dark),
    (800.0, AppearanceMode.dark),
    for (final width in [1000.0, 1440.0])
      for (final mode in [AppearanceMode.dark, AppearanceMode.light])
        (width, mode),
  ]) {
    testWidgets('completed reader layout $width $mode', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final account = createAccountModule(
        InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
      );
      await account.initialize();
      addTearDown(account.dispose);
      final browser = BrowserFake();
      final preview = PreviewFake()
        ..results = [
          {
            ...result('complete'),
            'canSave': true,
            'logStatus': 'incomplete',
            'shipCount': 3,
            'ships': [
              {'title': 'Aurora MR', 'liner': 'Roberts Space Industries'},
              {'title': 'Avenger Titan', 'liner': 'Aegis Dynamics'},
              {'title': 'Carrack', 'liner': 'Anvil Aerospace'},
            ],
          },
        ];
      final port = PanelPort();
      const capture = Key('hangar-completed-capture');
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: const [locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(mode),
            locale,
          ),
          home: RepaintBoundary(
            key: capture,
            child: Scaffold(
              body: HangarPage(
                account: account,
                previewFactory: () => preview,
                browserFactory: () => browser,
                localFactory: () => port,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local-hangar-read')));
      await tester.pumpAndSettle();
      final contentWidth = width - readerInsets;
      final pending = contentWidth == 900
          ? Completer<Map<String, Object?>>()
          : null;
      browser.pendingCapture = pending;
      await tester.tap(find.byKey(const Key('hangar-reader-action')));
      if (pending != null) {
        await tester.pump();
        final viewport = tester.getRect(
          find.byKey(const Key('hangar-browser-viewport')),
        );
        final live = tester.getRect(
          find.byKey(const Key('hangar-reader-live-results')),
        );
        expect(browser.events, contains('capture'));
        expect(viewport.left, readerInsets / 2);
        expect(live.right, width - readerInsets / 2);
        expect(live.left - viewport.right, 12);
        expect(live.top, viewport.top);
        expect(live.bottom, viewport.bottom);
        expect(live.width, 288);
        pending.complete({});
      }
      await tester.pumpAndSettle();

      final results = find.byWidgetPredicate(
        (widget) => widget is HangarReaderResults && widget.complete,
      );
      final panel = find.byKey(const Key('local-hangar-save-panel'));
      final resultRect = tester.getRect(results);
      final panelRect = tester.getRect(panel);
      expect(panelRect.left, resultRect.left);
      expect(panelRect.width, resultRect.width);
      expect(resultRect.center.dx, width / 2);
      expect(resultRect.width, contentWidth < 900 ? contentWidth : 760);

      final status = find.byKey(const Key('hangar-reader-status'));
      final c = HangarReaderCopy(tester.element(status));
      final summary = find.descendant(
        of: status,
        matching: find.text(c.status('complete')),
      );
      final progress = find.descendant(
        of: status,
        matching: find.text(c.progress(2, 2, 3)),
      );
      expect(
        tester.getTopLeft(progress).dy - tester.getBottomLeft(summary).dy,
        6,
      );
      expect(tester.getTopLeft(progress).dx, tester.getTopLeft(summary).dx);
      final action = find.byKey(const Key('hangar-reader-action'));
      final statusContent = find
          .descendant(of: status, matching: find.byType(Wrap))
          .first;
      final statusWidth = tester.getSize(statusContent).width;
      expect(statusWidth, width - statusInsets);
      if (statusWidth < 760) {
        expect(
          tester.getTopLeft(action).dy,
          greaterThan(tester.getBottomLeft(progress).dy),
        );
      } else {
        expect(
          tester.getTopLeft(action).dx,
          greaterThan(tester.getTopRight(progress).dx),
        );
        expect(
          tester.getTopLeft(action).dy,
          lessThan(tester.getBottomLeft(progress).dy),
        );
      }
      expect(find.textContaining('机库日志'), findsNothing);
      expect(tester.takeException(), isNull);

      if (visualRoot != null &&
          visualRoot.isNotEmpty &&
          (width == 1000 || width == 1440)) {
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(capture),
          );
          final image = await boundary.toImage();
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          image.dispose();
          final name = 'hangar-reader-${mode.name}-${width.toInt()}.png';
          final root = Directory(visualRoot);
          for (final path in [root.path, '${root.parent.path}/run/previews']) {
            final directory = Directory(path)..createSync(recursive: true);
            File('${directory.path}/$name')
                .writeAsBytesSync(data.buffer.asUint8List());
          }
        });
      }
    });
  }
}
