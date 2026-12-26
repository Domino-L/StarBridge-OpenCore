import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app/legal/cig_fankit_notice.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/styles/wallpaper_credit_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'personal_profile_wallpaper_catalog.dart';

/// D604: pictures from official CIG releases carry a small corner credit,
/// watermarked ones included. Fan Kit pictures keep their notice only.
bool showsWallpaperCredit(String id, {bool fallbackDrawn = false}) =>
    PersonalProfileWallpaperCatalog.noticeFor(
      id,
      fallbackDrawn: fallbackDrawn,
    ) ==
    PersonalProfileWallpaperAttribution.cigOfficialMedia;

/// The credit itself: small translucent white on a light black pad, the same
/// in both themes because it always sits on a photograph.
class ProfileWallpaperCredit extends StatelessWidget {
  const ProfileWallpaperCredit({this.small = false, super.key});

  /// The picker thumbnail size.
  final bool small;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      padding: EdgeInsets.symmetric(horizontal: small ? 4 : 6, vertical: 1),
      decoration: BoxDecoration(
        color: WallpaperCreditPalette.pad,
        borderRadius: context.tokens.shape.small,
      ),
      child: Text(
        AppStrings.of(context).text('profile.wallpaper.credit'),
        maxLines: 1,
        style: TextStyle(
          fontSize: small ? 9 : 11,
          color: WallpaperCreditPalette.text,
        ),
      ),
    ),
  );
}

/// Keeps a bottom strip free of page content when the side gutter is too
/// narrow to hold the page credit, so the credit never covers text.
///
/// A render object rather than a LayoutBuilder: a LayoutBuilder around the page
/// relays out and repaints all of it on every animation frame inside it.
class ProfileWallpaperCreditClearance extends SingleChildRenderObjectWidget {
  const ProfileWallpaperCreditClearance({
    required this.shown,
    required this.contentMaxWidth,
    required Widget super.child,
    super.key,
  });

  static const gutterNeeded = 152.0, stripHeight = 28.0;

  final bool shown;
  final double contentMaxWidth;

  static double _scale(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
    return scale < 1 ? 1.0 : scale;
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCreditClearance(shown, contentMaxWidth, _scale(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderCreditClearance).update(
      shown,
      contentMaxWidth,
      _scale(context),
    );
  }
}

class _RenderCreditClearance extends RenderShiftedBox {
  _RenderCreditClearance(this._shown, this._contentMaxWidth, this._scale)
    : super(null);

  bool _shown;
  double _contentMaxWidth, _scale;

  void update(bool shown, double contentMaxWidth, double scale) {
    if (shown == _shown &&
        contentMaxWidth == _contentMaxWidth &&
        scale == _scale) {
      return;
    }
    _shown = shown;
    _contentMaxWidth = contentMaxWidth;
    _scale = scale;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final narrow =
        (constraints.maxWidth - _contentMaxWidth) / 2 <
        ProfileWallpaperCreditClearance.gutterNeeded * _scale;
    final bottom = _shown && narrow
        ? ProfileWallpaperCreditClearance.stripHeight * _scale
        : 0.0;
    final inset = EdgeInsets.only(bottom: bottom);
    child!.layout(constraints.deflate(inset), parentUsesSize: true);
    (child!.parentData! as BoxParentData).offset = Offset.zero;
    size = constraints.constrain(inset.inflateSize(child!.size));
  }
}

/// Ownership line and notice button; stacked when one row would squeeze the
/// text (narrow window or large text).
class ProfileWallpaperOwnershipLine extends StatelessWidget {
  const ProfileWallpaperOwnershipLine({super.key});

  static const rowWidthNeeded = 520.0;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final line = Text(
      AppStrings.of(context).text('profile.wallpaper.disclaimer'),
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: context.tokens.colors.textSecondary),
    );
    // A short window with large text scrolls the footer instead of
    // squeezing the list away.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.22,
      ),
      child: SingleChildScrollView(
        child: LayoutBuilder(
          key: const Key('profile-wallpaper-disclaimer'),
          builder: (context, constraints) =>
              constraints.maxWidth >= rowWidthNeeded * scale
              ? Row(
                  children: [
                    Expanded(child: line),
                    const CigFankitNoticeButton(),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    line,
                    SizedBox(height: context.tokens.space.xs),
                    const CigFankitNoticeButton(),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A picker thumbnail shows its credit only while selected or hovered.
class ProfileWallpaperCreditThumbnail extends StatefulWidget {
  const ProfileWallpaperCreditThumbnail({
    required this.id,
    required this.selected,
    required this.child,
    super.key,
  });

  final String id;
  final bool selected;
  final Widget child;

  @override
  State<ProfileWallpaperCreditThumbnail> createState() =>
      _ProfileWallpaperCreditThumbnailState();
}

class _ProfileWallpaperCreditThumbnailState
    extends State<ProfileWallpaperCreditThumbnail> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if ((widget.selected || _hovered) && showsWallpaperCredit(widget.id))
          Positioned(
            right: context.tokens.space.xxs,
            top: context.tokens.space.xxs,
            child: const ProfileWallpaperCredit(small: true),
          ),
      ],
    ),
  );
}
