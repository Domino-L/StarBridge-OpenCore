import 'package:flutter/material.dart';

import '../../../design_system/brand/brand_lockup.dart';
import '../../../design_system/brand/brand_lockup_spec.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../../design_system/interaction/starbridge_navigation_target.dart';
import '../../localization/app_strings.dart';
import '../shell_layout_mode.dart';

class BrandHomeButton extends StatelessWidget {
  const BrandHomeButton({
    required this.mode,
    required this.selected,
    required this.onPressed,
    required this.onKeyboardPressed,
    required this.onPrevious,
    required this.onNext,
    this.focusNode,
    super.key,
  });

  final ShellLayoutMode mode;
  final bool selected;
  final VoidCallback onPressed;
  final VoidCallback onKeyboardPressed;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = AppStrings.of(context).text('navigation.home');
    return StarBridgeNavigationTarget(
      brand: true,
      focusNode: focusNode,
      selected: selected,
      label: label,
      onPressed: onPressed,
      onKeyboardPressed: onKeyboardPressed,
      onPrevious: onPrevious,
      onNext: onNext,
      child: SizedBox(
        height: tokens.density.topBarHeight,
        child: Align(
          alignment: mode == ShellLayoutMode.iconOnly
              ? Alignment.center
              : Alignment.centerLeft,
          child: BrandLockup(
            scale: mode == ShellLayoutMode.iconOnly
                ? BrandLockupScale.navigationCompact
                : BrandLockupScale.navigationExpanded,
            showWordmark: mode != ShellLayoutMode.iconOnly,
            // 0.7.4 TODO 47 (user 11-21): wide sidebar shows SCM on the left at
            // the same height, the second width shows it small below.
            scm: switch (mode) {
              ShellLayoutMode.wide => ScmLockupPlacement.left,
              ShellLayoutMode.compact => ScmLockupPlacement.below,
              ShellLayoutMode.iconOnly => ScmLockupPlacement.none,
            },
          ),
        ),
      ),
    );
  }
}

/// The brand at the left of the top bar (12-05 用户定，顶栏方案 B): one width
/// for the window width, whatever the sidebar below is doing. A click still
/// goes home; pressing and dragging moves the window, as the rest of the bar
/// does. It does not maximize on double-click: waiting for a second click
/// would hold every home click back by the double-click time.
class TopBarBrand extends StatelessWidget {
  const TopBarBrand({
    required this.mode,
    required this.selected,
    required this.onPressed,
    required this.onKeyboardPressed,
    required this.onDrag,
    this.onPointerInside,
    super.key,
  });

  /// The sidebar's open look at this window width, never its collapsed one.
  final ShellLayoutMode mode;
  final bool selected;
  final VoidCallback onPressed;
  final VoidCallback onKeyboardPressed;
  final VoidCallback onDrag;

  /// The pointer is over the brand: the sidebar below treats this as still
  /// being on the sidebar, so moving up to the bar does not fold it.
  final ValueChanged<bool>? onPointerInside;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    void none() {}
    return MouseRegion(
      onEnter: onPointerInside == null ? null : (_) => onPointerInside!(true),
      onExit: onPointerInside == null ? null : (_) => onPointerInside!(false),
      child: GestureDetector(
        key: const Key('top-bar-brand'),
        onPanStart: (_) => onDrag(),
        child: SizedBox(
          width: mode.navigationWidth(tokens.density),
          child: BrandHomeButton(
            mode: mode,
            selected: selected,
            onPressed: onPressed,
            onKeyboardPressed: onKeyboardPressed,
            onPrevious: none,
            onNext: none,
          ),
        ),
      ),
    );
  }
}
