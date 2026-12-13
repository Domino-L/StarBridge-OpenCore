import 'package:flutter/material.dart';

/// Rally amber stays independent of the current holiday accent.
final class OrgSidebarPalette {
  const OrgSidebarPalette(this.amber, this.fill, this.sweep, this.mutedBadge);

  factory OrgSidebarPalette.of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.light
      ? const OrgSidebarPalette(
          Color(0xFF8A5700),
          Color(0x1AAB6700),
          Color(0x3DAB6700),
          Color(0xFF5B6871),
        )
      : const OrgSidebarPalette(
          Color(0xFFF5B544),
          Color(0x1AF5B544),
          Color(0x40F5B544),
          Color(0xFF54636D),
        );

  final Color amber, fill, sweep, mutedBadge;
}
