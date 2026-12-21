import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../personal_profile/personal_profile_models.dart';
import '../personal_profile/personal_profile_ship_names.dart';
import '../personal_profile/personal_profile_showcase_copy.dart';
import '../personal_profile/personal_profile_showcases.dart';
import '../personal_profile/profile_next_bands.dart';

/// Non-modal D583 preview. It never captures pointer events or moves focus.
class ProfileNameHover extends StatefulWidget {
  const ProfileNameHover({
    required this.child,
    required this.header,
    required this.onShow,
    required this.onHide,
    required this.menu,
    super.key,
  });
  final Widget child, header;
  final VoidCallback onShow, onHide;
  final MenuController menu;
  @override
  State<ProfileNameHover> createState() => _ProfileNameHoverState();
}

class _ProfileNameHoverState extends State<ProfileNameHover> {
  Timer? _delay;
  final _portal = OverlayPortalController();
  void _hide() {
    _delay?.cancel();
    if (_portal.isShowing) {
      _portal.hide();
      widget.onHide();
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final active = NativeViewportScope.isActive(context);
    return MouseRegion(
      onEnter: (_) {
        _delay?.cancel();
        _delay = Timer(const Duration(milliseconds: 500), () {
          if (!mounted ||
              widget.menu.isOpen ||
              !NativeViewportScope.isActive(context) ||
              ModalRoute.of(context)?.isCurrent == false) {
            return;
          }
          _portal.show();
          widget.onShow();
        });
      },
      onExit: (_) => _hide(),
      child: Listener(
        onPointerDown: (_) => _hide(),
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (overlay) {
            if (!active ||
                widget.menu.isOpen ||
                ModalRoute.of(context)?.isCurrent == false) {
              return const SizedBox.shrink();
            }
            final anchor = context.findRenderObject() as RenderBox?;
            if (anchor == null || !anchor.hasSize) {
              return const SizedBox.shrink();
            }
            final origin = anchor.localToGlobal(
              Offset.zero,
              ancestor: Overlay.of(context).context.findRenderObject(),
            );
            return IgnorePointer(
              child: CustomSingleChildLayout(
                delegate: _CardPosition(origin & anchor.size, t.space.sm),
                child: Material(
                  key: const Key('profile-name-hover-card'),
                  color: t.surfaces.floating.fill,
                  shape: RoundedRectangleBorder(
                    borderRadius: t.shape.medium,
                    side: BorderSide(
                      color: t.surfaces.floating.border,
                      width: t.stroke.hairline,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: EdgeInsets.all(t.space.sm),
                      child: widget.header,
                    ),
                  ),
                ),
              ),
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

class _CardPosition extends SingleChildLayoutDelegate {
  const _CardPosition(this.anchor, this.gap);
  final Rect anchor;
  final double gap;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();
  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final below = anchor.bottom + gap;
    final y = below + childSize.height <= size.height
        ? below
        : anchor.top - gap - childSize.height;
    return Offset(
      (anchor.right + gap + childSize.width <= size.width
              ? anchor.right + gap
              : anchor.left - gap - childSize.width)
          .clamp(0.0, size.width - childSize.width),
      (anchor.right + gap + childSize.width <= size.width ||
                  anchor.left >= gap + childSize.width
              ? anchor.center.dy - childSize.height / 2
              : y)
          .clamp(0.0, size.height - childSize.height),
    );
  }

  @override
  bool shouldRelayout(_CardPosition old) =>
      old.anchor != anchor || old.gap != gap;
}

class ProfileMiniFacts extends StatelessWidget {
  const ProfileMiniFacts({required this.profile, super.key});
  final PersonalProfileSnapshot profile;
  @override
  Widget build(BuildContext context) {
    if (profile.restricted ||
        profile.allowEditing ||
        profile.local != null ||
        profile.availability != PersonalProfileAvailability.available) {
      return const SizedBox.shrink();
    }
    final data = profile.showcaseData;
    final visible =
        profile.moduleLayout
            .where(
              (e) =>
                  e.isVisible &&
                  PersonalProfileModuleIds.isFavorite(e.moduleId),
            )
            .toList()
          ..sort((a, b) => a.position.compareTo(b.position));
    final first = visible.firstOrNull;
    final id = first == null
        ? null
        : PersonalProfileFavoriteExtra.picked(first).firstOrNull;
    final ship = first == null
        ? null
        : first.favoriteShipIds == null
        ? profile.favoriteShips.firstOrNull
        : profile.favoriteShips
              .where(
                (s) => s.identity.runtimeId.toLowerCase() == id?.toLowerCase(),
              )
              .firstOrNull;
    final rows = <String, String>{
      if (ship != null)
        'flagship': PersonalProfileShipNames.primary(context, ship.identity),
      if (data.achievementProgressVisible &&
          data.achievementProgress.isNotEmpty)
        'progress': profileProgressTotal(data.achievementProgress),
      if (data.saluteVisible && data.salute != null)
        'saluteCount':
            'o7 × ${MaterialLocalizations.of(context).formatDecimal(data.salute!.count)}',
    };
    final tokens = context.tokens;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows.entries)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.space.xs),
            child: Row(
              key: ValueKey('profile-mini-${row.key}'),
              children: [
                Text(
                  profileShowcaseCopy(context, row.key),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.colors.textSecondary),
                ),
                SizedBox(width: tokens.space.sm),
                Expanded(
                  child: Text(
                    row.value,
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
