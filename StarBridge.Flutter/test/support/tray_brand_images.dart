import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/brand/brand_lockup_spec.dart';

Future<void> precacheTrayBrandImages(
  WidgetTester tester,
  BuildContext context,
  Locale locale,
) async {
  final assets = {ScmLockupGeometry.assetPath};
  for (final brightness in Brightness.values) {
    final spec = BrandLockupResolver.resolve(
      locale: locale,
      surfaceBrightness: brightness,
      scale: BrandLockupScale.navigationExpanded,
    );
    assets.addAll([spec.markAsset, spec.wordmarkAsset!]);
  }
  // Start the real image loads before mounting the panel so no image can first
  // decode between the two frames used to compare interaction feedback.
  final errors = <String>[];
  await tester.runAsync(() async {
    await Future.wait([
      for (final asset in assets)
        precacheImage(
          AssetImage(asset),
          context,
          onError: (error, _) => errors.add('$asset: $error'),
        ),
    ]);
  });
  expect(errors, isEmpty, reason: 'The tray header images must all load.');
}
