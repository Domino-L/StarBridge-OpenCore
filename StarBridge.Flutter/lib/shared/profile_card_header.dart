import 'package:flutter/material.dart';

import '../design_system/tokens/color_tokens.dart';
import '../design_system/tokens/starbridge_tokens.dart';
import 'embedded_avatar.dart';

/// Size of the shared profile header (D583).
enum ProfileCardHeaderSize {
  /// Right-click mini card and the top-bar menu: 300–340 wide.
  card,

  /// Visitor profile page header.
  page,
}

/// The one profile header shared by the right-click mini card and the
/// top-bar menu (D583/D589): a banner (the person's profile wallpaper, passed
/// in by the caller; the brand banner when none), framed avatar with
/// presence, name, @ID and one status line. Commands and notes go in
/// [below]; the header owns no reads. Lives in shared/ so the shell may use
/// it; callers inside features pass the wallpaper widget as [banner].
class ProfileCardHeader extends StatelessWidget {
  const ProfileCardHeader({
    required this.name,
    this.handle = '',
    this.avatarImageData,
    this.presenceKey,
    this.status,
    this.statusTone,
    this.banner,
    this.size = ProfileCardHeaderSize.card,
    this.signedOut = false,
    this.below,
    super.key,
  });

  final String name, handle;
  final String? avatarImageData;

  /// `presence.inGame` / `presence.online` / `presence.away` / offline keys;
  /// an invisible person arrives here as offline. Null hides the dot.
  final String? presenceKey;

  /// One line under the name ("游戏中 · EU-12", "读取失败", …).
  final String? status;
  final Color? statusTone;

  /// The banner picture, e.g. the person's profile wallpaper. Null shows
  /// the brand banner. Signed-out callers may supply a default wallpaper.
  final Widget? banner;
  final ProfileCardHeaderSize size;

  /// Viewer not signed in: no presence.
  final bool signedOut;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final page = size == ProfileCardHeaderSize.page;
    final bannerHeight = page ? 176.0 : 96.0;
    final avatar = page ? 96.0 : 60.0;
    final overlap = avatar * 0.55;
    final dot = presenceKey == null || signedOut
        ? null
        : _presenceColor(t.colors, presenceKey!);
    final scrim = t.surfaces.floating.fill;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: bannerHeight + overlap,
          child: Stack(
            children: [
              SizedBox(
                height: bannerHeight,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (banner == null)
                      Image.asset(
                        t.isDark
                            ? 'assets/brand/default_banner_dark.png'
                            : 'assets/brand/default_banner_light.png',
                        fit: BoxFit.cover,
                      )
                    else
                      banner!,
                    // Light mode needs a deeper fade so text below stays
                    // readable where the banner meets the surface.
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            scrim.withValues(alpha: 0),
                            scrim.withValues(alpha: t.isDark ? 0.55 : 0.7),
                            scrim,
                          ],
                          stops: const [0.3, 0.8, 1],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: page ? 24 : 14,
                right: page ? 24 : 14,
                bottom: 0,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _FramedAvatar(
                      name: name,
                      source: signedOut ? null : avatarImageData,
                      size: avatar,
                      dot: dot,
                      faded:
                          presenceKey == null ||
                          presenceKey == 'presence.offline',
                    ),
                    SizedBox(width: page ? 16 : 12),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: page ? 6 : 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Name and @ID on one baseline. The name is its own
                            // Text so finders and readers see it whole.
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Flexible(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: page ? 24 : 16,
                                      fontWeight: FontWeight.w700,
                                      color: t.colors.textPrimary,
                                    ),
                                  ),
                                ),
                                // The @ID is capped; the name takes the rest.
                                if (handle.isNotEmpty)
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: page ? 180 : 96,
                                    ),
                                    child: Text(
                                      '  @$handle',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: page ? 14 : 12,
                                        color: t.colors.textSecondary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (status != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                status!,
                                key: const Key('profile-card-status'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: page ? 13 : 12,
                                  color:
                                      statusTone ??
                                      dot ??
                                      t.colors.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ?below,
      ],
    );
  }
}

class _FramedAvatar extends StatelessWidget {
  const _FramedAvatar({
    required this.name,
    required this.source,
    required this.size,
    required this.dot,
    required this.faded,
  });
  final String name;
  final String? source;
  final double size;
  final Color? dot;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // The profile page's standard frame: never a rank or entitlement mark.
    return SizedBox(
      width: size + 4,
      height: size + 4,
      child: Stack(
        children: [
          Container(
            width: size,
            height: size,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: t.surfaces.ground.fill,
              border: Border.all(
                color: t.colors.textPrimary.withValues(alpha: 0.28),
              ),
            ),
            child: EmbeddedAvatar(
              source: source,
              fallback: Container(
                alignment: Alignment.center,
                color: t.colors.accentSoft,
                child: Text(
                  name.isEmpty ? '?' : name.characters.first,
                  style: TextStyle(
                    fontSize: size * 0.4,
                    fontWeight: FontWeight.w700,
                    color: faded
                        ? t.colors.textSecondary
                        : t.colors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          if (dot != null)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: size * 0.26,
                height: size * 0.26,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: t.surfaces.floating.fill,
                    width: 2.5,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Same palette as the shell's presence colour (app/shell/chrome), kept here
/// so shared/ does not import the shell.
Color _presenceColor(ColorTokens colors, String key) => switch (key) {
  'presence.online' => colors.info,
  'presence.inGame' => colors.success,
  'presence.away' => colors.warning,
  'presence.manualOffline' => colors.danger,
  // An invisible self reads as offline to others (invisible = offline).
  'presence.offline' ||
  'presence.notInGame' ||
  'presence.invisible' => colors.offline,
  _ => colors.warning,
};
