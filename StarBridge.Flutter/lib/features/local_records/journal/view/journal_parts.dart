import 'package:flutter/material.dart';

import '../../../../design_system/icons/standard_icon.dart';
import '../../../../design_system/styles/journal_palette.dart';
import '../../../../design_system/interaction/starbridge_action_button.dart';
import '../../../../design_system/tokens/color_tokens.dart';
import '../../../../design_system/tokens/starbridge_tokens.dart';
import '../journal_models.dart';
import 'journal_copy.dart';

/// Colours and type steps shared by the journal sections.
final class JournalStyle {
  JournalStyle(BuildContext context)
    : tokens = context.tokens,
      text = Theme.of(context).textTheme;

  final StarBridgeTokens tokens;
  final TextTheme text;

  Color get ink => text.bodyMedium!.color!;
  Color get soft => ink.withValues(alpha: .62);
  Color get line => ink.withValues(alpha: .10);
  Color get fill => ink.withValues(alpha: .045);
  Color get accent => tokens.colors.accent;

  /// Readable gold on both light and dark surfaces.
  Color get star =>
      ink.computeLuminance() < .5 ? JournalPalette.goldOnLight : starOnPicture;
  static const starOnPicture = JournalPalette.goldOnDark;

  BorderRadius get radius => tokens.shape.medium;

  TextStyle size(double size, [FontWeight? weight, Color? color]) =>
      text.bodyMedium!.copyWith(
        fontSize: size,
        height: 1.3,
        fontWeight: weight ?? FontWeight.w400,
        color: color ?? ink,
      );

  TextStyle get note => size(12, null, soft);
  TextStyle get body => size(14);
  TextStyle get strong => size(15, FontWeight.w600);
  TextStyle get head => size(16, FontWeight.w700);
}

class JournalCard extends StatelessWidget {
  const JournalCard({
    required this.child,
    this.height,
    this.padding = const EdgeInsets.all(16),
    super.key,
  });

  final Widget child;
  final double? height;
  final EdgeInsets padding;

  /// The panel's own fill with only a hairline: soft, not boxed in.
  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final surface = style.tokens.surfaces.resolve(SurfaceRole.panel);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: surface.fill,
          border: Border.all(color: style.line.withValues(alpha: .06)),
          borderRadius: style.radius,
          boxShadow: surface.shadows,
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// A milestone on a gold-tinted pill.
class JournalMark extends StatelessWidget {
  const JournalMark(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: style.star.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style.size(12, FontWeight.w600, style.star),
      ),
    );
  }
}

class JournalButton extends StatelessWidget {
  const JournalButton(this.label, {required this.onPressed, super.key});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => StarBridgeActionButton(
    minHeight: 30,
    onActivate: onPressed == null ? null : (_) => onPressed!(),
    child: Text(label),
  );
}

/// A bundled picture, or a quiet plate with an icon when there is none.
class JournalPicture extends StatelessWidget {
  const JournalPicture(
    this.asset, {
    required this.fallback,
    this.alignment = Alignment.center,
    super.key,
  });

  final String? asset;
  final StandardIconSemantic fallback;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final plate = ColoredBox(
      color: style.fill,
      child: Center(child: StandardIcon(fallback, color: style.soft, size: 22)),
    );
    final asset = this.asset;
    if (asset == null) return plate;
    return LayoutBuilder(
      builder: (context, box) => Image.asset(
        asset,
        width: double.infinity,
        height: double.infinity,
        // Square art is never cut; photos fill their frame.
        fit: asset.startsWith('assets/achievements/')
            ? BoxFit.contain
            : BoxFit.cover,
        alignment: alignment,
        filterQuality: FilterQuality.medium,
        cacheWidth: box.maxWidth.isFinite
            ? (box.maxWidth * MediaQuery.devicePixelRatioOf(context)).round()
            : null,
        errorBuilder: (_, _, _) => plate,
      ),
    );
  }
}

const journalShipIcon = StandardIconSemantic.rocketLaunch;
const journalPlaceIcon = StandardIconSemantic.public;
const journalMomentIcon = StandardIconSemantic.bookmark;

String? journalPlaceArt(JournalPlaceDisplay? place) => place?.art == null
    ? null
    : 'assets/achievements/journey-${place!.art}-earned-512.webp';

/// Name and note over a picture, or on a plate when there is no picture.
class JournalCaptioned extends StatelessWidget {
  const JournalCaptioned({
    required this.asset,
    required this.name,
    required this.note,
    required this.fallback,
    super.key,
  });

  final String? asset;
  final String name;
  final String note;
  final StandardIconSemantic fallback;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final onPicture = asset != null;
    return ClipRRect(
      borderRadius: style.radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          JournalPicture(asset, fallback: fallback),
          if (onPicture)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment(0, -.1),
                  end: Alignment.bottomCenter,
                  colors: [JournalPalette.clear, JournalPalette.captionShade],
                ),
              ),
            ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.size(
                    16,
                    FontWeight.w700,
                    onPicture ? Colors.white : null,
                  ),
                ),
                Text(
                  note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.size(
                    12,
                    null,
                    onPicture ? JournalPalette.captionNote : style.soft,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class JournalThumb extends StatelessWidget {
  const JournalThumb(
    this.asset, {
    required this.width,
    required this.height,
    required this.fallback,
    super.key,
  });

  final String? asset;
  final double width;
  final double height;
  final StandardIconSemantic fallback;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: JournalStyle(context).radius,
    child: SizedBox(
      width: width,
      height: height,
      child: JournalPicture(asset, fallback: fallback),
    ),
  );
}

/// Equal columns without a lazy grid; every list here is bounded.
class JournalGrid extends StatelessWidget {
  const JournalGrid({
    required this.columns,
    required this.children,
    this.gap = 8,
    this.rowGap = 8,
    super.key,
  });

  final int columns;
  final List<Widget> children;
  final double gap;
  final double rowGap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: rowGap,
    children: [
      for (var i = 0; i < children.length; i += columns)
        Row(
          spacing: gap,
          children: [
            for (var j = i; j < i + columns; j++)
              Expanded(
                child: j < children.length ? children[j] : const SizedBox(),
              ),
          ],
        ),
    ],
  );
}

class JournalHeading extends StatelessWidget {
  const JournalHeading(this.title, this.note, {super.key});

  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    return Padding(
      padding: const EdgeInsets.only(top: 32, bottom: 12),
      child: Row(
        spacing: 12,
        children: [
          Text(title, style: style.size(18, FontWeight.w700)),
          Text(note, style: style.note),
          Expanded(child: Container(height: 1, color: style.line)),
        ],
      ),
    );
  }
}

/// The banner follows the page width: a low strip, 17% of the width (D1194).
double journalBannerHeight(double width) => width * .17;

/// The default picture is 3840 × 2160. The sun sits about row 1260 and the
/// figure on the slope about rows 1170–1250. The strip is centred a little
/// lower, so both land in its upper half, clear of the title shade below.
const journalBannerPictureRows = 2160;
const journalBannerFocusRow = 1330;
const journalBannerSunRow = 1260;
const journalBannerFigureRows = (first: 1170, last: 1250);

/// First and last picture row shown by a banner [width] wide (width-fit crop).
({double first, double last}) journalBannerRows(double width) {
  final scale = width / 3840;
  final shown = journalBannerHeight(width) / scale;
  final first = (journalBannerFocusRow - shown / 2).clamp(
    0.0,
    journalBannerPictureRows - shown,
  );
  return (first: first, last: first + shown);
}

/// Vertical alignment that places [journalBannerRows] in the strip.
Alignment journalBannerAlignment(double width) {
  final rows = journalBannerRows(width);
  final spare = journalBannerPictureRows - (rows.last - rows.first);
  return Alignment(0, spare <= 0 ? 0 : 2 * rows.first / spare - 1);
}

/// Edge-to-edge picture across the top; the title lines up with the content.
class JournalBanner extends StatelessWidget {
  const JournalBanner(
    this.copy, {
    required this.inset,
    this.playtime,
    super.key,
  });

  final JournalCopy copy;
  final double inset;
  final JournalPlaytime? playtime;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    return LayoutBuilder(
      builder: (context, box) => ClipRect(
        child: SizedBox(
          height: journalBannerHeight(box.maxWidth),
          child: Stack(
            fit: StackFit.expand,
            children: [
              JournalPicture(
                'assets/profile-wallpapers/sc-11.jpg',
                alignment: journalBannerAlignment(box.maxWidth),
                fallback: journalShipIcon,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      JournalPalette.faintShade,
                      JournalPalette.bannerShade,
                    ],
                  ),
                ),
              ),
              Positioned(
                left: inset,
                right: inset,
                bottom: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      copy.t('title'),
                      style: style.size(30, FontWeight.w700, Colors.white),
                    ),
                    if (playtime case final source?)
                      ValueListenableBuilder(
                        valueListenable: source,
                        builder: (_, value, _) {
                          if (value == null) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              copy.playtime(
                                hours: value.hours,
                                account: value.account,
                              ),
                              key: const Key('journal-playtime'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style.size(
                                14,
                                null,
                                JournalPalette.bannerNote,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Nothing recorded yet: a picture with what will appear here.
class JournalEmpty extends StatelessWidget {
  const JournalEmpty(this.copy, {super.key});

  final JournalCopy copy;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    return ClipRRect(
      borderRadius: style.radius,
      child: SizedBox(
        height: 260,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const JournalPicture(
              'assets/profile-wallpapers/sc-22.jpg',
              fallback: journalShipIcon,
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment(0, -.4),
                  end: Alignment.bottomCenter,
                  colors: [JournalPalette.clear, JournalPalette.captionShade],
                ),
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: 20,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Text(
                    copy.t('empty.title'),
                    style: style.size(22, FontWeight.w700, Colors.white),
                  ),
                  Text(
                    copy.t('empty.body'),
                    style: style.size(14, null, JournalPalette.bannerNote),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
