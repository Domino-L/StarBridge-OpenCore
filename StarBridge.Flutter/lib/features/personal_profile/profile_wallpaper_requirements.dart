import '../../app/localization/app_strings.dart';
import 'profile_wallpaper_packs.dart';

String wallpaperPackName(AppStrings strings, ProfileWallpaperPack pack) {
  final label = strings.text(pack.nameKey);
  return label != pack.nameKey
      ? label
      : wallpaperPackNameForId(strings, pack.id, fallback: label);
}

String wallpaperPackNameForId(
  AppStrings strings,
  String id, {
  String? fallback,
}) {
  return switch (id) {
    'p01' => strings.text('profile.wallpaper.freePack'),
    'v5-stanton' => strings.text('achievements.stanton.name'),
    _ when _achievementNames.containsKey(id) => _localized(
      strings,
      _achievementNames[id]!,
    ),
    _ => _shipNames[id] ?? fallback ?? id,
  };
}

String _localized(AppStrings strings, (String, String, String) name) {
  final locale = strings.locale;
  if (locale.languageCode == 'en') return name.$3;
  return locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? name.$2
      : name.$1;
}

// Display copy from the 0.7.4 decoration catalog. The self-only unlock
// response remains the source for whether any wallpaper can be selected.
String wallpaperRequirement(AppStrings strings, String packId) {
  if (packId == 'v5-stanton') {
    return strings.text('profile.wallpaper.journeyStanton');
  }
  if (packId == 'p09') return strings.text('profile.wallpaper.ownCarrack');
  // Board D423: Grim HEX follows its journey achievement.
  if (packId == 'v3-grimhex') {
    return strings
        .text('profile.wallpaper.completeAchievement')
        .replaceAll('{name}', strings.text('achievements.grimhex.name'));
  }
  // User 12-04: no longer the journey full-set reward, and no way to get it is
  // announced until the 0.8.0 shop. Owners keep it (the unlock response).
  if (packId == 'v3-qv-logistics') {
    return strings.text('profile.wallpaper.notOffered');
  }
  if (_achievementNames[packId] case final name?) {
    return strings
        .text('profile.wallpaper.completeAchievement')
        .replaceAll('{name}', _localized(strings, name));
  }
  if (_shipNames[packId] case final names?) {
    return strings
        .text('profile.wallpaper.ownShip')
        .replaceAll('{name}', names);
  }
  return strings.text('profile.wallpaper.unlockUnknown');
}

const _achievementNames = {
  'p02': ('初次踏入宇宙', '初次踏入宇宙', 'First Entry'),
  'p03': ('巡礼新巴贝奇', '巡禮新巴貝奇', 'New Babbage Pilgrimage'),
  'p04': ('巡礼奥里森', '巡禮奧里森', 'Orison Pilgrimage'),
  'p05': ('巡礼 18 区', '巡禮 18 區', 'Area18 Pilgrimage'),
  'p06': ('巡礼罗威尔', '巡禮羅威爾', 'Lorville Pilgrimage'),
  'p07': ('巡礼莱夫斯基', '巡禮萊夫斯基', 'Levski Pilgrimage'),
  'v3-grimhex': ('六角湾', '六角灣', 'Grim HEX'),
  'v3-qv-logistics': ('QV 物流站', 'QV 物流站', 'QV Logistics'),
  'v3-qv-mining': ('QV 碎岩站', 'QV 碎岩站', 'QV Mining'),
  'v3-siege': ('奥里森之围', '奧里森之圍', 'Siege of Orison'),
};

const _shipNames = {
  'p10': 'A2 / C2 / M2 Starlifter',
  'p11': 'Mercury Star Runner',
  'p12': '400i / 890 Jump',
  'p13': 'Railen / Syulen',
  'p14': 'Cutter / Cutter Rambler / Cutter Scout',
  'p15': 'A1 / C1 / E1 Spirit',
  'p16': 'Idris / Javelin / Polaris',
  'p17': 'Perseus',
  'p18': 'Fortune / Reclaimer / Salvation / Vulture',
  'p19': 'Arrastra / MOLE / Prospector',
  'p20': 'Prowler / Prowler Utility',
  'p21': 'Hull A / B / C / D / E',
  'p22': 'Endeavor / Odyssey',
  'p23': 'Intrepid',
  'p24': 'Merchantman',
  'p25': 'Valkyrie',
  'v3-liberator': 'Liberator',
  'v3-hornet': 'Hornet',
  'v3-hammerhead': 'Hammerhead',
  'v3-scorpius': 'Scorpius / Scorpius Antares',
  'v3-corsair': 'Corsair',
  'v3-santokyai': 'San’tok.yāi',
  'v3-tumbril': 'Storm / Nova / Cyclone / Ranger TR',
  'v3-cutlass': 'Cutlass Black / Blue / Red / Steel',
  'v3-eclipse': 'Eclipse',
  'v3-razor': 'Razor / Fury / Nox',
  'v3-ares': 'Ares Inferno / Ares Ion',
  'v4-gladiator': 'Gladiator',
  'v4-hurricane': 'Hurricane',
  'v4-f8c': 'F8C Lightning / F8C Lightning Executive',
  'v4-arrow': 'Arrow',
};
