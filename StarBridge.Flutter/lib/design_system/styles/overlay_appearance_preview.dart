import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Content-free catalog photographs rendered by the shipping native overlay.
/// Regenerate with tools/StarBridge.AppearanceCapture when its chrome changes.
class OverlayAppearancePreview extends StatelessWidget {
  const OverlayAppearancePreview({
    required this.appearanceId,
    this.previewableIds = const {'Default'},
    this.nativePoster,
    super.key,
  });

  final String appearanceId;
  final Set<String> previewableIds;
  final Uint8List? nativePoster;

  static const _assets = <String, String>{
    'Default': 'assets/overlay-appearances/Default.png',
    // 0.7.3 visor: one still drawn by the shipping visor renderer
    // (OverlayVisorTests.Catalog); it has no motion clips.
    'Visor': 'assets/overlay-appearances/Visor.png',
  };
  @override
  Widget build(BuildContext context) {
    final canPreview = previewableIds.contains(appearanceId);
    final asset = canPreview ? _assets[appearanceId] : null;
    final poster = canPreview ? nativePoster : null;
    final previewKey = Key('overlay-native-preview-$appearanceId');
    return SizedBox(
      height: 210,
      child: ColoredBox(
        color: const Color(0xFF080F14),
        child: asset == null && poster == null
            ? const SizedBox.shrink()
            : SizedBox.expand(
                child: poster != null
                    ? Image.memory(
                        poster,
                        key: previewKey,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.none,
                        excludeFromSemantics: true,
                        errorBuilder: (context, error, stack) =>
                            const SizedBox.shrink(),
                      )
                    : Image.asset(
                        asset!,
                        key: previewKey,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        excludeFromSemantics: true,
                        errorBuilder: (context, error, stack) =>
                            const SizedBox.shrink(),
                      ),
              ),
      ),
    );
  }
}
