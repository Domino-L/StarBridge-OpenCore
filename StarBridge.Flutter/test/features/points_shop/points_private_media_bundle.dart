import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../_support/restricted_files.dart';

// The showcase slot draws this wallpaper even on pages testing other items.
void testWithShowcaseArt(String name, WidgetTesterCallback callback) =>
    restrictedTestWidgets(
      name,
      callback,
      kind: 'media',
      path: 'assets/profile-wallpapers/sc-4k-exterior-3.jpg',
    );

void testWithPromoArt(String name, WidgetTesterCallback callback) =>
    restrictedTestWidgets(
      name,
      callback,
      kind: 'media',
      path: PrivateMediaBundle.standIn,
    );

void testWithVisorArt(String name, WidgetTesterCallback callback) =>
    restrictedTestWidgets(
      name,
      callback,
      kind: 'media',
      path: 'assets/overlay-appearances/Visor.png',
    );

/// Private appearance renders are installed on some machines and missing from
/// source builds. Tests choose one state explicitly instead of reading
/// whatever happens to be on disk.
class PrivateMediaBundle extends CachingAssetBundle {
  PrivateMediaBundle({required this.present});

  static const _prefixes = [
    'assets/overlay-appearances/NightShadow',
    'assets/overlay-appearances/NightfallSignal',
    'assets/overlay-appearances/Verdict',
  ];

  /// Public stand-in served under the private names when [present] is true.
  static const standIn = 'assets/points-shop/visor-hero-opening.png';

  final bool present;

  @override
  Future<ByteData> load(String key) {
    if (!_prefixes.any(key.startsWith)) return rootBundle.load(key);
    return present
        ? rootBundle.load(standIn)
        : Future.error(FlutterError('Missing private media $key'));
  }
}
