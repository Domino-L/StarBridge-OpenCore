import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/tools/catalog_page.dart';
import 'package:starbridge_flutter/features/tools/catalog_port.dart';

import '../features/friends/social_layout_test.dart' show app, loadFonts, size;
import '../features/tools/blueprint_records_samples.dart';
import '../features/tools/catalog_samples.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  final capture =
      Platform.environment['STARBRIDGE_CAPTURE_SOCIAL'] == '1' &&
      root != null &&
      root.trim().isNotEmpty;
  if (capture) setUpAll(loadFonts);
  for (final (name, mode, expanded, height) in const [
    ('before-dark', AppearanceMode.dark, false, 1000.0),
    ('before-light', AppearanceMode.light, false, 1000.0),
    ('collapsed-dark', AppearanceMode.dark, false, 1000.0),
    ('expanded-dark', AppearanceMode.dark, true, 1000.0),
    ('expanded-light', AppearanceMode.light, true, 1000.0),
    ('empty-dark', AppearanceMode.dark, false, 1000.0),
    ('collapsed-dark-short', AppearanceMode.dark, false, 800.0),
    ('expanded-dark-short', AppearanceMode.dark, true, 800.0),
  ]) {
    testWidgets('capture blueprint owned $name', (tester) async {
      final previous = debugDisableShadows;
      final empty = name == 'empty-dark';
      final before = name.startsWith('before');
      final port = SampleBlueprintRecords(
        empty
            ? []
            : [
                'Sample helmet',
                'Recon visor',
                '防护手套',
                'Cargo module',
                'Field pack',
              ],
      );
      final catalog = SampleCatalogPort()
        ..blueprintRows = [
          blueprintSample,
          for (final (i, (en, cn)) in const [
            ('Recon visor', '侦察面罩'),
            ('Guard gloves', '防护手套'),
            ('Scout boots', '侦察靴'),
            ('Field suit', '野外作业服'),
            ('Light armor', '轻型护甲'),
          ].indexed)
            {
              ...blueprintSample,
              'id': 74 + i,
              'blueprintName': en,
              'blueprintNameCn': cn,
            },
        ];
      try {
        debugDisableShadows = false;
        size(tester, Size(1600, height));
        final boundary = GlobalKey();
        await tester.pumpWidget(
          app(
            RepaintBoundary(
              key: boundary,
              child: Scaffold(
                body: CatalogPage(
                  kind: CatalogKind.blueprints,
                  port: catalog,
                  blueprintPort: before ? null : port,
                ),
              ),
            ),
            mode,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        if (expanded) {
          await tester.tap(find.byKey(const Key('blueprint-owned-toggle')));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('catalog-owned-badge')),
          findsNWidgets(empty || before ? 0 : 3),
        );
        final target = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary),
        );
        await tester.runAsync(() async {
          final image = await target.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File('$root/blueprint-owned-$name.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      } finally {
        debugDisableShadows = previous;
        await tester.pumpWidget(const SizedBox());
        port.dispose();
      }
    }, skip: !capture);
  }
}
