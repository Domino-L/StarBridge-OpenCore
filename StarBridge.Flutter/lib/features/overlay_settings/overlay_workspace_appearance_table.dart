final class OverlayVisorAppearanceEntry {
  const OverlayVisorAppearanceEntry(
    this.id,
    this.itemId,
    this.entitlement,
    this.savedSkin,
    this.renderKind,
    this.cardImage,
    this.hoverAnimation,
    this.noticeKey,
    this.hasAppearanceSettings,
    this.locksTheme, {
    this.mediaOptional = false,
  });

  final String id;
  final String itemId;
  final String? entitlement;
  final String savedSkin;
  final String renderKind;
  final String? cardImage;
  final String? hoverAnimation;
  final String? noticeKey;
  final bool hasAppearanceSettings;
  final bool locksTheme;
  final bool mediaOptional;
}

const overlayAppearanceTable = [
  OverlayVisorAppearanceEntry(
    'Visor',
    'visor.default',
    null,
    'Visor',
    'Default',
    'Visor.png',
    null,
    null,
    false,
    false,
  ),
  OverlayVisorAppearanceEntry(
    'NightShadow',
    'visor.nightshade-v2',
    'overlay.skin.night-shadow',
    'NightShadow',
    'Alternate',
    null,
    null,
    'overlay.workspace.nightShadowNotice',
    true,
    true,
  ),
  OverlayVisorAppearanceEntry(
    'Verdict',
    'visor.verdict-v2',
    'overlay.skin.verdict',
    'Verdict',
    'Alternate2',
    'Verdict.png',
    'Verdict-transition.gif',
    'overlay.workspace.verdictNotice.body',
    false,
    true,
    mediaOptional: true,
  ),
  OverlayVisorAppearanceEntry(
    'NightfallSignal',
    'visor.nightfall-signal',
    'overlay.skin.nightfall-signal',
    'NightfallSignal',
    'Alternate3',
    'NightfallSignal.png',
    null,
    null,
    false,
    true,
    mediaOptional: true,
  ),
];

final overlayAppearancesById = Map.unmodifiable({
  for (final entry in overlayAppearanceTable) entry.id: entry,
});

final overlaySelectableAppearanceIds = List<String>.unmodifiable(
  overlayAppearanceTable.map((entry) => entry.id),
);
