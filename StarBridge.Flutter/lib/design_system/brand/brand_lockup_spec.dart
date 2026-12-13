import 'package:flutter/material.dart';

import '../styles/scm_brand_style.dart';

enum BrandLockupScale { navigationCompact, navigationExpanded, display }

/// Where the official SCM wordmark sits next to the StarBridge wordmark
/// (0.7.4 TODO 47, user 11-21: wide sidebar "left", second width "below").
enum ScmLockupPlacement { none, left, below }

/// Visible ink of a wordmark PNG, in source pixels. The PNGs carry
/// transparent margins, so the lockup is measured on the ink, not the box
/// (Wordmark074/lockup measures the cropped glyphs).
@immutable
final class WordmarkInk {
  const WordmarkInk({
    required this.canvasHeight,
    required this.left,
    required this.top,
    required this.height,
    required this.capHeight,
  });

  final double canvasHeight;
  final double left;
  final double top;
  final double height;

  /// Body height used for the lockup: whole ink for Chinese, the capital
  /// letters for English (the descender of "g" hangs below).
  final double capHeight;
}

/// Proportions from Wordmark074/lockup (all relative to the visible body
/// height of the wordmark: Chinese glyphs, English capitals).
abstract final class ScmLockupGeometry {
  static const String assetPath = 'assets/brand/scm_wordmark.png';

  /// The SCM PNG is 937 x 226 with one transparent row above and below.
  static const double canvasWidth = 937;
  static const double canvasHeight = 226;
  static const double inkTop = 1;
  static const double inkHeight = 224;
  static const double aspect = canvasWidth / canvasHeight;

  /// Left: same visible height as the body, 0.45 body heights apart.
  static const double leftGap = 0.45;

  /// Below: 0.25 body heights tall, 0.15 below the body, left aligned to
  /// the visible glyphs.
  static const double belowHeight = 0.25;
  static const double belowGap = 0.15;

  /// Measured ink of the shipped text-only wordmarks (both surfaces share it).
  static const WordmarkInk zhHansInk = WordmarkInk(
    canvasHeight: 400,
    left: 40,
    top: 34,
    height: 333,
    capHeight: 333,
  );
  static const WordmarkInk enInk = WordmarkInk(
    canvasHeight: 200,
    left: 40,
    top: 21,
    height: 159,
    capHeight: 129,
  );

  static WordmarkInk inkFor(String wordmarkAsset) =>
      wordmarkAsset.contains('_zh_hans_') ? zhHansInk : enInk;

  /// The official mark is recoloured only, never reshaped.
  static const Color darkSurfaceTint = ScmBrandStyle.wordmarkOnDark;
  static const Color lightSurfaceTint = ScmBrandStyle.wordmarkOnLight;
}

@immutable
final class BrandLockupSpec {
  const BrandLockupSpec({
    required this.markAsset,
    required this.markSize,
    required this.wordmarkHeight,
    required this.gap,
    required this.safePadding,
    this.wordmarkAsset,
  });

  final String markAsset;
  final String? wordmarkAsset;
  final double markSize;
  final double wordmarkHeight;
  final double gap;
  final EdgeInsets safePadding;
}

abstract final class BrandLockupResolver {
  static const _assetRoot = 'assets/brand';

  static BrandLockupSpec resolve({
    required Locale locale,
    required Brightness surfaceBrightness,
    required BrandLockupScale scale,
  }) {
    final darkSurface = surfaceBrightness == Brightness.dark;
    final mark = darkSurface
        ? '$_assetRoot/starbridge_mark_dark_surface.png'
        : '$_assetRoot/starbridge_mark_light_surface.png';
    final wordmark = _wordmarkFor(locale, darkSurface);
    return switch (scale) {
      BrandLockupScale.navigationCompact => BrandLockupSpec(
        markAsset: mark,
        markSize: 34,
        wordmarkHeight: 0,
        gap: 0,
        safePadding: const EdgeInsets.all(4),
      ),
      BrandLockupScale.navigationExpanded => BrandLockupSpec(
        markAsset: mark,
        wordmarkAsset: wordmark,
        markSize: 34,
        wordmarkHeight: 22,
        gap: 10,
        safePadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      ),
      BrandLockupScale.display => BrandLockupSpec(
        markAsset: mark,
        wordmarkAsset: wordmark,
        markSize: 72,
        wordmarkHeight: 42,
        gap: 16,
        safePadding: const EdgeInsets.all(12),
      ),
    };
  }

  static String _wordmarkFor(Locale locale, bool darkSurface) {
    final language = _usesSimplifiedChineseBrand(locale) ? 'zh_hans' : 'en';
    final surface = darkSurface ? 'dark_surface' : 'light_surface';
    return '$_assetRoot/starbridge_wordmark_${language}_text_only_$surface.png';
  }

  static bool _usesSimplifiedChineseBrand(Locale locale) {
    if (locale.languageCode.toLowerCase() != 'zh') {
      return false;
    }
    final script = locale.scriptCode?.toLowerCase();
    final country = locale.countryCode?.toUpperCase();
    if (script == 'hant' ||
        country == 'TW' ||
        country == 'HK' ||
        country == 'MO') {
      return false;
    }
    return true;
  }
}
