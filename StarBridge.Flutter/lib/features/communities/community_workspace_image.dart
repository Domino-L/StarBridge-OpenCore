import '../../design_system/icons/standard_icon.dart';

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

import 'community_workspace_copy.dart';
import 'community_image_decoder.dart';
import 'community_image_regressions.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

String _imageText(BuildContext context, String key) {
  final locale = Localizations.maybeLocaleOf(context) ?? const Locale('en');
  final copy = communityWorkspaceCopy[key]!;
  if (locale.languageCode != 'zh') return copy.$3;
  return locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? copy.$2
      : copy.$1;
}

/// Decode a bounded first frame without Flutter's global ImageCache. The widget
/// owns its image handle; an optional conversation decoder can retain the frame.
class CommunityWorkspaceImage extends StatefulWidget {
  const CommunityWorkspaceImage({
    required this.bytes,
    required this.icon,
    this.maxWidth = 256,
    this.fit = BoxFit.cover,
    this.failureMessage,
    this.loading = false,
    this.loadFailed = false,
    this.waiting,
    this.placeholder,
    this.decoder = decodeCommunityImage,
    this.peek,
    this.crop,
    this.fadeOnChange = false,
    super.key,
  });

  /// Fades a different picture in over the shown one. A first picture, equal
  /// bytes and a removal never animate.
  final bool fadeOnChange;

  /// An already decoded frame for these bytes, used before decoding so a
  /// recycled list row or a refreshed row shows a seen image in the same frame.
  final CommunityImagePeek? peek;
  final Uint8List? bytes;
  final StandardIconSemantic icon;
  final int maxWidth;
  final BoxFit fit;
  final String? failureMessage;
  final bool loading, loadFailed;

  /// Optional presentation in the existing loading slot. Does not own decoding,
  /// requests or image handles; consumers without it keep their original view.
  final Widget? waiting;

  /// Custom empty and failed-state art for a full-bleed hero.
  final Widget? placeholder;
  final CommunityImageDecoder decoder;
  final ({double focusX, double focusY, double zoom})? crop;
  @override
  State<CommunityWorkspaceImage> createState() =>
      _CommunityWorkspaceImageState();
}

class _CommunityWorkspaceImageState extends State<CommunityWorkspaceImage>
    with SingleTickerProviderStateMixin {
  ui.Image? image;

  /// The replaced picture below [image], owned here until the fade ends.
  ui.Image? _outgoing;
  AnimationController? _fade;
  Uint8List? _shownBytes;
  bool failed = false;
  int epoch = 0;
  @override
  void initState() {
    super.initState();
    if (!_adoptPeeked()) unawaited(_decode());
  }

  /// Owns [next] from here on and releases or fades out the picture before it.
  void _show(ui.Image next, Uint8List bytes) {
    final previous = image, before = _shownBytes;
    _endFade();
    image = next;
    _shownBytes = bytes;
    if (previous == null) return;
    if (!widget.fadeOnChange ||
        widget.crop != null ||
        before == null ||
        listEquals(before, bytes)) {
      previous.dispose();
      return;
    }
    final duration = context.tokens.motion.pointerPageSwap;
    if (duration <= Duration.zero ||
        resolveStarBridgeInteraction(context).reduceMotion) {
      previous.dispose();
      return;
    }
    _outgoing = previous;
    final fade = _fade ??= AnimationController(vsync: this)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && _outgoing != null) {
          setState(_endFade);
        }
      });
    fade
      ..duration = duration
      ..forward(from: 0);
  }

  void _endFade() {
    _fade?.stop();
    _outgoing?.dispose();
    _outgoing = null;
  }

  /// Takes an already decoded frame for the current bytes, if any.
  bool _adoptPeeked() {
    final bytes = widget.bytes;
    if (bytes == null) return false;
    final peeked = widget.peek?.call(bytes, widget.maxWidth);
    if (peeked == null) return false;
    epoch++;
    _show(peeked, bytes);
    failed = false;
    markCommunityImageShown(bytes);
    return true;
  }

  @override
  void didUpdateWidget(covariant CommunityWorkspaceImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameContent =
        identical(oldWidget.bytes, widget.bytes) ||
        oldWidget.bytes != null &&
            widget.bytes != null &&
            listEquals(oldWidget.bytes, widget.bytes);
    if (!sameContent ||
        oldWidget.maxWidth != widget.maxWidth ||
        oldWidget.decoder != widget.decoder) {
      if (widget.bytes == null) {
        // Confirmed absence: clear now.
        if (image != null) {
          recordCommunityImageRegression(LoadingImageRegression.cleared);
        }
        _endFade();
        image?.dispose();
        image = null;
      }
      // Otherwise keep showing the current image until the new one decodes,
      // so a refresh never flashes the loading state (2026-10-20 report).
      failed = false;
      if (!_adoptPeeked()) unawaited(_decode());
    }
  }

  Future<void> _decode() async {
    final current = ++epoch, bytes = widget.bytes;
    if (bytes == null) return;
    var replaced = false;
    try {
      final decoded = await widget.decoder(bytes, widget.maxWidth);
      if (!mounted || current != epoch) {
        decoded.dispose();
        return;
      }
      setState(() => _show(decoded, bytes));
      replaced = true;
      markCommunityImageShown(bytes);
    } catch (_) {
      // Invalid/unsupported media uses a semantic fallback, never the app logo.
    } finally {
      if (mounted && current == epoch && !replaced) {
        final previous = image;
        setState(() {
          _endFade();
          image = null;
          failed = true;
        });
        previous?.dispose();
      }
    }
  }

  @override
  void dispose() {
    epoch++;
    _endFade();
    _fade?.dispose();
    image?.dispose();
    super.dispose();
  }

  bool _regressionRecorded = false;

  Widget _measured(Widget child) {
    final metrics = LoadingMetrics.current;
    if (metrics == null || metrics.stopped) return child;
    // Seen bytes waiting on a local decode again (recycled row, refresh):
    // the "shown, then loading" case, distinct from a first network load.
    final bytes = widget.bytes;
    if (image == null &&
        bytes != null &&
        !failed &&
        !_regressionRecorded &&
        communityImageWasShown(bytes)) {
      _regressionRecorded = true;
      recordCommunityImageRegression(LoadingImageRegression.redecode);
    }
    if (image != null) _regressionRecorded = false;
    return LoadingContentProbe(
      route: '/communities',
      visualPart: LoadingVisualPart.communityImage,
      status: image != null
          ? LoadingContentStatus.data
          : widget.loading || (widget.bytes != null && !failed)
          ? LoadingContentStatus.waiting
          : failed || widget.loadFailed
          ? LoadingContentStatus.failed
          : LoadingContentStatus.unavailable,
      items: image != null ? 1 : 0,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) => _measured(
    ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: image == null
          ? widget.placeholder ?? ColoredBox(
              color: context.tokens.surfaces.raised.fill,
              child: Center(
                child: widget.loading || (widget.bytes != null && !failed)
                    ? widget.waiting ?? const CommunityImageLoading()
                    : (failed || widget.loadFailed) &&
                          widget.failureMessage != null
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          widget.failureMessage!,
                          textAlign: TextAlign.center,
                        ),
                      )
                    : StarBridgeTooltip(
                        message: failed || widget.loadFailed
                            ? _imageText(context, 'imageFailed')
                            : '',
                        child: StandardIcon(
                          failed || widget.loadFailed
                              ? StandardIconSemantic.brokenImage
                              : widget.icon,
                          color: context.tokens.colors.textSecondary,
                        ),
                      ),
              ),
            )
          : widget.crop == null
          ? _outgoing == null
                ? RawImage(image: image, fit: widget.fit)
                // The new picture alone gives the size, as without a fade.
                : Stack(
                    fit: StackFit.passthrough,
                    children: [
                      Positioned.fill(
                        child: RawImage(image: _outgoing, fit: widget.fit),
                      ),
                      RawImage(image: image, fit: widget.fit, opacity: _fade),
                    ],
                  )
          : LayoutBuilder(
              builder: (context, box) {
                final frame = widget.crop!;
                final source = image!;
                // Same cover/focus geometry as the existing WPF ShipImageCropView.
                final scale =
                    (box.maxWidth / source.width > box.maxHeight / source.height
                        ? box.maxWidth / source.width
                        : box.maxHeight / source.height) *
                    frame.zoom;
                final width = source.width * scale,
                    height = source.height * scale;
                return ClipRect(
                  child: Stack(
                    children: [
                      Positioned(
                        left:
                            -(width - box.maxWidth).clamp(0, double.infinity) *
                            frame.focusX,
                        top:
                            -(height - box.maxHeight).clamp(
                              0,
                              double.infinity,
                            ) *
                            frame.focusY,
                        width: width,
                        height: height,
                        child: RawImage(image: source, fit: BoxFit.fill),
                      ),
                    ],
                  ),
                );
              },
            ),
    ),
  );
}

/// Functional progress only: no layout animation and no motion when disabled.
class CommunityImageLoading extends StatelessWidget {
  const CommunityImageLoading({super.key});
  @override
  Widget build(BuildContext context) {
    final label = _imageText(context, 'imageLoading');
    return Semantics(
      label: label,
      child: StarBridgeTooltip(
        message: label,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final available = constraints.biggest.shortestSide;
            final size = available.isFinite
                ? (available * .45).clamp(10.0, 24.0)
                : 24.0;
            return Center(
              child: SizedBox.square(
                dimension: size,
                child: resolveStarBridgeInteraction(context).reduceMotion
                    ? StandardIcon(
                        StandardIconSemantic.hourglassTop,
                        size: size,
                        color: context.tokens.colors.textSecondary,
                      )
                    : const RepaintBoundary(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
              ),
            );
          },
        ),
      ),
    );
  }
}
