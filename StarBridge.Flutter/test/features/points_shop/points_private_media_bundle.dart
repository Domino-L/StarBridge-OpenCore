import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../_support/restricted_files.dart';
import '../../_support/solid_png.dart';

class WallpaperCardBundle extends PrivateMediaBundle {
  WallpaperCardBundle({required this.hasThumbs}) : super(present: false);

  final bool hasThumbs;
  final requestedThumbs = <String>{};

  @override
  Future<ByteData> load(String key) {
    if (key.startsWith('assets/profile-wallpapers/thumbs/')) {
      requestedThumbs.add(key);
      if (!hasThumbs) return Future.error(FlutterError('Asset not found: $key'));
    }
    if (key.startsWith('assets/profile-wallpapers/') && key.endsWith('.jpg')) {
      return SynchronousFuture(ByteData.sublistView(solidPng()));
    }
    return super.load(key);
  }
}

// The showcase slot draws this wallpaper even on pages testing other items.
void testWithShowcaseArt(String name, WidgetTesterCallback callback) =>
    restrictedTestWidgets(
      name,
      callback,
      kind: 'media',
      path: 'assets/profile-wallpapers/sc-4k-exterior-3.jpg',
    );

/// Private appearance renders are installed on some machines and missing from
/// source builds. Tests choose one state explicitly instead of reading
/// whatever happens to be on disk.
class PrivateMediaBundle extends CachingAssetBundle {
  PrivateMediaBundle({required this.present, this.promoAsset});

  static const _prefixes = [
    'assets/overlay-appearances/NightShadow',
    'assets/overlay-appearances/NightfallSignal',
    'assets/overlay-appearances/Verdict',
  ];

  final bool present;

  // Only private tests supply a real promo asset.
  final String? promoAsset;

  @override
  Future<ByteData> load(String key) {
    if (key == 'assets/overlay-appearances/Visor.png') {
      return SynchronousFuture(ByteData.sublistView(solidPng()));
    }
    if (!_prefixes.any(key.startsWith)) return rootBundle.load(key);
    if (!present) {
      return Future.error(FlutterError('Missing private media $key'));
    }
    final asset = promoAsset;
    if (asset != null) return rootBundle.load(asset);
    return SynchronousFuture(ByteData.sublistView(solidPng()));
  }
}
