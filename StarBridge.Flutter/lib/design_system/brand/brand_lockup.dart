import 'package:flutter/material.dart';

import '../appearance/appearance_scope.dart';
import 'brand_lockup_spec.dart';

class BrandLockup extends StatelessWidget {
  const BrandLockup({
    required this.scale,
    this.showWordmark = true,
    this.scm = ScmLockupPlacement.none,
    super.key,
  });

  final BrandLockupScale scale;
  final bool showWordmark;

  /// Only the sidebar shows SCM (0.7.4 TODO 47); every other lockup keeps none.
  final ScmLockupPlacement scm;

  @override
  Widget build(BuildContext context) {
    final spec = BrandLockupResolver.resolve(
      locale: Localizations.localeOf(context),
      surfaceBrightness: Theme.of(context).brightness,
      scale: scale,
    );
    // 节日期间星标换成节日版；字标不动。
    final markAsset =
        AppearanceScope.of(context).mark?.resolve(
          surfaceBrightness: Theme.of(context).brightness,
          physicalSize:
              spec.markSize * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1),
        ) ??
        spec.markAsset;
    return Padding(
      padding: spec.safePadding,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 原图比显示大很多倍。high 只适合放大，菜单浮层用的 Skia 缩小时会起锯齿、细线断开；
          // 主窗口的 Impeller 下 medium 和 high 画出来一样。
          Image.asset(
            markAsset,
            width: spec.markSize,
            height: spec.markSize,
            filterQuality: FilterQuality.medium,
          ),
          if (showWordmark && spec.wordmarkAsset != null) ...[
            SizedBox(width: spec.gap),
            Flexible(child: _wordmarkGroup(context, spec)),
          ],
        ],
      ),
    );
  }

  Widget _wordmarkGroup(BuildContext context, BrandLockupSpec spec) {
    final height = spec.wordmarkHeight;
    final wordmark = Image.asset(
      spec.wordmarkAsset!,
      height: height,
      fit: BoxFit.contain,
      alignment: Alignment.centerLeft,
      filterQuality: FilterQuality.medium,
    );
    if (scm == ScmLockupPlacement.none) return wordmark;
    final tint = Theme.of(context).brightness == Brightness.dark
        ? ScmLockupGeometry.darkSurfaceTint
        : ScmLockupGeometry.lightSurfaceTint;
    // Everything is measured on the visible ink (Wordmark074/lockup): the
    // wordmark PNG keeps its transparent margins and its 22 px box.
    final ink = ScmLockupGeometry.inkFor(spec.wordmarkAsset!);
    final pixel = height / ink.canvasHeight;
    final inkLeft = ink.left * pixel;
    final inkTop = ink.top * pixel;
    final body = ink.capHeight * pixel;
    // SCM box for a given visible height, and where its ink starts in it.
    double scmBox(double visible) =>
        visible * ScmLockupGeometry.canvasHeight / ScmLockupGeometry.inkHeight;
    double scmInkTop(double box) =>
        box * ScmLockupGeometry.inkTop / ScmLockupGeometry.canvasHeight;
    Widget scmMark(double boxHeight) => Image.asset(
      ScmLockupGeometry.assetPath,
      key: const ValueKey('brand-lockup-scm'),
      height: boxHeight,
      width: boxHeight * ScmLockupGeometry.aspect,
      fit: BoxFit.contain,
      color: tint,
      colorBlendMode: BlendMode.srcIn,
      filterQuality: FilterQuality.medium,
      semanticLabel: 'SCM',
    );
    final Widget group = switch (scm) {
      // Same visible height as the body, top aligned to it, 0.45 bodies
      // between the SCM ink and the wordmark ink.
      ScmLockupPlacement.left => () {
        final box = scmBox(body);
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: inkTop - scmInkTop(box)),
              child: scmMark(box),
            ),
            SizedBox(width: body * ScmLockupGeometry.leftGap - inkLeft),
            wordmark,
          ],
        );
      }(),
      // 0.25 bodies tall, 0.15 bodies under the body, left aligned to the
      // glyphs. English capitals end above the "g", so SCM may sit inside
      // the wordmark box; the padding only reserves what reaches below it.
      ScmLockupPlacement.below => () {
        final box = scmBox(body * ScmLockupGeometry.belowHeight);
        final top =
            inkTop + body * (1 + ScmLockupGeometry.belowGap) - scmInkTop(box);
        final below = top + box - height;
        return Padding(
          padding: EdgeInsets.only(bottom: below > 0 ? below : 0),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              wordmark,
              Positioned(left: inkLeft, top: top, child: scmMark(box)),
            ],
          ),
        );
      }(),
      ScmLockupPlacement.none => wordmark,
    };
    // The whole group scales down together when the sidebar is too narrow
    // (never reshaped).
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: group,
    );
  }
}
