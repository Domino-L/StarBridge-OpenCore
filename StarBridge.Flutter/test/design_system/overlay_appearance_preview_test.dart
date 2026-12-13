import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/overlay_appearance_preview.dart';
import 'package:starbridge_flutter/design_system/styles/native_appearance_player.dart';

import 'package:starbridge_flutter/features/overlay_settings/overlay_appearance_asset_preview.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_appearance_table.dart';

const _privateArtworkOnly = bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE')
    ? 'Rendered appearance captures are not distributed with public source.'
    : false;

class _EmptyAppearanceBundle extends CachingAssetBundle {
  final loads = <String>[];

  @override
  Future<ByteData> load(String key) async {
    loads.add(key);
    if (key != 'AssetManifest.bin') throw StateError('Unexpected asset: $key');
    return const StandardMessageCodec().encodeMessage(<String, Object>{})!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('missing optional Verdict art uses the placeholder', (tester) async {
    final bundle = _EmptyAppearanceBundle();
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultAssetBundle(
          bundle: bundle,
          child: OverlayAppearanceAssetPreview(
            entry: overlayAppearancesById['Verdict'],
            hovering: true,
            fallback: const Text('Appearance placeholder'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Appearance placeholder'), findsOneWidget);
    expect(bundle.loads, ['AssetManifest.bin']);
    expect(tester.takeException(), isNull);
  });


  test('native catalog contains released, content-free joined-module captures', () async {
    final root = Directory('assets/overlay-appearances');
    final manifest = jsonDecode(
      File('${root.path}/manifest.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(manifest['renderer'], 'OverlayCompositionHudWindow');
    expect(manifest['content'], 'none');
    expect(manifest['modules'], [
      'left-top:Squads',
      'left-bottom:Members',
      'top-center:Notice',
      'right:Events',
    ]);
    final assets = manifest['assets'] as List<dynamic>;
    expect(assets.map((dynamic asset) => asset['id']), ['Default']);
    // The captures that ship are the ones the manifest lists: the module
    // assets and the visor poster. Other PNGs here (selector artwork, staged
    // private media such as Verdict*.png) are not counted. No git lookup: an
    // official source snapshot outside the repository counts the same as a
    // checkout (build113-02 counted only Default.png there).
    final posters = manifest['posters'] as List<dynamic>;
    final shipped = <String>{
      for (final dynamic entry in [...assets, ...posters])
        entry['file'] as String,
    };
    final motions = manifest['motions'] as List<dynamic>;
    for (final dynamic entry in [...posters, ...motions]) {
      final file = File('${root.path}/${entry['file']}');
      expect(sha256.convert(file.readAsBytesSync()).toString(), entry['sha256']);
    }
    expect(posters.map((dynamic entry) => entry['id']), ['Visor']);
    expect(motions, isEmpty);
    expect(shipped, {'Default.png', 'Visor.png'});
    String name(File file) => file.uri.pathSegments.last;
    expect(
      root
          .listSync()
          .whereType<File>()
          .map(name)
          .where((file) => file.endsWith('.png') && shipped.contains(file))
          .toSet(),
      shipped,
      reason: 'every capture the manifest ships is present',
    );
    for (final dynamic asset in assets) {
      final codec = await ui.instantiateImageCodec(
        File('${root.path}/${asset['file']}').readAsBytesSync(),
      );
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 2000);
      expect(frame.image.height, 760);
      final bytes = (await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      // Neutral background is opaque; each of the four module
      // interiors contains rendered material rather than an empty placeholder.
      for (final point in const [
        Offset(100, 180),
        Offset(100, 300),
        Offset(500, 60),
        Offset(800, 220),
      ]) {
        final offset =
            ((point.dy.toInt() * 2) * 2000 + point.dx.toInt() * 2) * 4;
        expect(bytes.getUint8(offset + 3), 255);
        expect([
          bytes.getUint8(offset),
          bytes.getUint8(offset + 1),
          bytes.getUint8(offset + 2),
        ], isNot([8, 15, 20]));
      }
      frame.image.dispose();
      codec.dispose();
    }
  }, skip: _privateArtworkOnly);

  testWidgets('missing optional static artwork keeps a neutral preview', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultAssetBundle(
          bundle: _MissingPreviewAssets(),
          child: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: OverlayAppearancePreview(
              appearanceId: 'Visor',
              previewableIds: {'Visor'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const Key('overlay-native-preview-Visor')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('overlay-native-preview-Default')),
      findsNothing,
    );
  });

  // build 72 acceptance: the visor card was black. Its still is drawn by the
  // shipping visor renderer (OverlayVisorTests.Catalog) and has no motion.
  test('the visor card still is the recorded native capture', () async {
    final root = Directory('assets/overlay-appearances');
    final manifest = jsonDecode(
      File('${root.path}/manifest.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final poster =
        (manifest['posters'] as List<dynamic>).singleWhere((dynamic entry) => entry['id'] == 'Visor') as Map<String, dynamic>;
    expect(poster['id'], 'Visor');
    expect(poster['renderer'], 'OverlayVisorRenderer');
    final bytes = File('${root.path}/${poster['file']}').readAsBytesSync();
    expect(sha256.convert(bytes).toString(), poster['sha256']);
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    expect(frame.image.width, 2000);
    expect(frame.image.height, 760);
    final pixels = (await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!;
    // Opaque card backdrop, and lit text in the rally, events and members.
    expect(pixels.getUint8(3), 255);
    for (final area in const [
      Rect.fromLTRB(850, 50, 1150, 100),
      Rect.fromLTRB(1270, 110, 1605, 240),
      Rect.fromLTRB(1270, 320, 1605, 580),
    ]) {
      var lit = 0;
      for (var y = area.top.toInt(); y < area.bottom; y++) {
        for (var x = area.left.toInt(); x < area.right; x++) {
          final at = (y * 2000 + x) * 4;
          if (pixels.getUint8(at) +
                  pixels.getUint8(at + 1) +
                  pixels.getUint8(at + 2) >
              300) {
            lit++;
          }
        }
      }
      expect(lit, greaterThan(100), reason: '$area');
    }
    frame.image.dispose();
    codec.dispose();
  }, skip: _privateArtworkOnly);

  testWidgets('the visor card shows its still without motion controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: OverlayAppearancePreview(
          appearanceId: 'Visor',
          previewableIds: {'Visor'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final image = tester.widget<Image>(
      find.byKey(const Key('overlay-native-preview-Visor')),
    );
    expect(
      (image.image as AssetImage).assetName,
      'assets/overlay-appearances/Visor.png',
    );
    expect(find.byType(NativeAppearancePlayer), findsNothing);
    expect(
      find.byKey(const Key('overlay-preview-motion-toggle')),
      findsNothing,
    );
    expect(find.byKey(const Key('overlay-preview-browse-Visor')), findsNothing);
  });
}

final class _MissingPreviewAssets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) =>
      Future.error(FlutterError('Optional artwork is absent in this fixture'));
}
