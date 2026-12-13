import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'overlay_workspace_appearance_table.dart';

class OverlayAppearanceAssetPreview extends StatefulWidget {
  const OverlayAppearanceAssetPreview({
    required this.entry,
    required this.hovering,
    required this.fallback,
    this.promo,
    super.key,
  });

  final OverlayVisorAppearanceEntry? entry;
  final bool hovering;
  final Widget fallback;

  /// The points shop's hero art for this appearance (user 11-27: "这里的外观
  /// 也放兑换商店的图"). Shown first; when it cannot load (private media
  /// missing) the card shows what it showed before.
  final ImageProvider? promo;

  @override
  State<OverlayAppearanceAssetPreview> createState() =>
      _OverlayAppearanceAssetPreviewState();
}

class _OverlayAppearanceAssetPreviewState
    extends State<OverlayAppearanceAssetPreview> {
  AssetBundle? _bundle;
  Future<AssetManifest>? _manifest;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    if (_bundle != bundle) {
      _bundle = bundle;
      _manifest = null;
    }
  }

  @override
  void didUpdateWidget(OverlayAppearanceAssetPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final motion = oldWidget.entry?.hoverAnimation;
    if (oldWidget.hovering && !widget.hovering && motion != null) {
      AssetImage(_assetPath(motion), bundle: _bundle).evict();
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    if (entry == null) return _promoted(widget.fallback);
    if (!entry.mediaOptional) return _preview(entry);
    return FutureBuilder<AssetManifest>(
      future: _manifest ??= AssetManifest.loadFromAssetBundle(_bundle!),
      builder: (context, snapshot) {
        final manifest = snapshot.data;
        return manifest == null
            ? _promoted(widget.fallback)
            : _preview(entry, manifest);
      },
    );
  }

  Widget _promoted(Widget below) {
    final promo = widget.promo;
    if (promo == null) return below;
    return SizedBox(
      height: 210,
      width: double.infinity,
      child: ColoredBox(
        color: context.tokens.surfaces.ground.fill,
        child: Image(
          image: promo,
          key: const ValueKey('overlay-appearance-promo'),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          excludeFromSemantics: true,
          // Until the first frame decodes, the card keeps what it showed
          // before instead of an empty ground (review P1).
          frameBuilder: (_, child, frame, sync) =>
              frame == null && !sync ? below : child,
          errorBuilder: (_, _, _) => below,
        ),
      ),
    );
  }

  Widget _preview(OverlayVisorAppearanceEntry entry, [AssetManifest? manifest]) {
    final card = entry.cardImage;
    final still = _promoted(
      card != null && _contains(card, manifest)
          ? _image(card, widget.fallback)
          : widget.fallback,
    );
    final motion = entry.hoverAnimation;
    if (widget.hovering && motion != null && _contains(motion, manifest)) {
      return _image(motion, still);
    }
    return still;
  }

  bool _contains(String file, AssetManifest? manifest) =>
      manifest == null || manifest.getAssetVariants(_assetPath(file)) != null;

  String _assetPath(String file) => 'assets/overlay-appearances/$file';

  Widget _image(String file, Widget fallback) => SizedBox(
    height: 210,
    width: double.infinity,
    child: ColoredBox(
      color: context.tokens.surfaces.ground.fill,
      child: Image.asset(
        _assetPath(file),
        bundle: _bundle,
        key: ValueKey(file),
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    ),
  );
}
