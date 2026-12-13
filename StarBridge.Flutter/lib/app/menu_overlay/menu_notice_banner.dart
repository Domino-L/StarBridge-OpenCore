import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_expandable_text.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_native_icon_action.dart';

import '../../platform/window/menu_notice.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';

/// Local expiry also clears the presentation if the primary engine disconnects.
class MenuNoticeBanner extends StatefulWidget {
  const MenuNoticeBanner({super.key, required this.notice, this.onHold});
  final MenuNotice notice;
  final ValueChanged<int>? onHold;
  @override
  State<MenuNoticeBanner> createState() => _MenuNoticeBannerState();
}

class _MenuNoticeBannerState extends State<MenuNoticeBanner> {
  Timer? _expiry;
  bool _visible = true;
  @override
  void initState() {
    super.initState();
    _arm();
  }

  void _arm() {
    _expiry?.cancel();
    _visible = true;
    _expiry = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  void didUpdateWidget(MenuNoticeBanner old) {
    super.didUpdateWidget(old);
    if (!identical(old.notice, widget.notice)) _arm();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_visible
      ? const SizedBox.shrink()
      : Semantics(
          liveRegion: true,
          // The whole notice, title and close included, stays within 40% of
          // the screen; an expanded body scrolls inside what is left.
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .4,
            ),
            child: StarBridgeSurface(
              role: SurfaceRole.panel,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.notice.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TooltipVisibility(
                        visible:
                            TooltipVisibility.of(context) &&
                            NativeViewportScope.isActive(context),
                        child: NativeViewportMenu(
                          builder: (open, close) => StarBridgeNativeIconAction(
                            controlKey: const Key('menu-notice-close'),
                            label: MaterialLocalizations.of(context)
                                .closeButtonTooltip,
                            onHintVisibilityChanged: (visible) =>
                                visible ? open() : close(),
                            onActivate: (_) {
                              _expiry?.cancel();
                              setState(() => _visible = false);
                            },
                            icon: const StandardIcon(
                              StandardIconSemantic.close,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Flexible(
                    child: StarBridgeExpandableText(
                      widget.notice.message,
                      key: ValueKey(widget.notice.sequence),
                      // Up to four lines, fewer when the capped notice has
                      // less room left under the title.
                      fitHeight: true,
                      maxFitLines: 4,
                      onExpandedChanged: (expanded) {
                        if (expanded) {
                          _expiry?.cancel();
                          widget.onHold?.call(widget.notice.sequence);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
}
