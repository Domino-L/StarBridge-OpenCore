import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Names match the manifest's `attribution` values (D58: `cigOfficialMedia`
/// for the 182 newer pack pictures, which all use W numbers).
enum PersonalProfileWallpaperAttribution { none, cigFankit, cigOfficialMedia }

@immutable
final class PersonalProfileWallpaperPreset {
  const PersonalProfileWallpaperPreset({
    required this.id,
    required this.labelKey,
    this.assetPath,
    this.attribution = PersonalProfileWallpaperAttribution.none,
    this.focalAlignment = Alignment.center,
  });

  final String id;
  final String labelKey;
  final String? assetPath;
  final PersonalProfileWallpaperAttribution attribution;
  final AlignmentGeometry focalAlignment;

  bool get hasImage => assetPath != null;
  bool get isPicture => id != PersonalProfileWallpaperCatalog.noneId;
  // Presentation only: saved IDs and assets do not change when labels change.
  String get displayNumber =>
      (PersonalProfileWallpaperCatalog.presets
                  .where((preset) => preset.isPicture)
                  .toList()
                  .indexWhere((preset) => preset.id == id) +
              1)
          .toString()
          .padLeft(2, '0');
  bool get requiresCigFankitNotice =>
      attribution == PersonalProfileWallpaperAttribution.cigFankit;
}

abstract final class PersonalProfileWallpaperCatalog {
  static const noneId = 'none';
  static const defaultId = noneId;

  /// Built-in full-size Fan Kit image for the default and unavailable packs.
  /// D60 (user 11-23): the native 4K sc-4k-exterior-3, one of the old 43, so
  /// it carries the Fan Kit notice; w54 is an ordinary newer pack picture.
  static const pageDefaultId = 'sc-4k-exterior-3';

  /// Compact profile headers always have a picture, including unset IDs.
  static String cardWallpaperId(String? id) =>
      id != null && id != noneId && (contains(id) || isPackWallpaper(id))
      ? id
      : pageDefaultId;
  static final _packId = RegExp(r'^w[0-9]+$');

  static bool isPackWallpaper(String id) => _packId.hasMatch(id);

  static const presets = <PersonalProfileWallpaperPreset>[
    PersonalProfileWallpaperPreset(
      id: noneId,
      labelKey: 'profile.background.none',
    ),
    PersonalProfileWallpaperPreset(
      id: 'formation-flight',
      labelKey: 'profile.background.formationFlight',
      assetPath: 'assets/profile-wallpapers/formation-flight.jpg',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    ..._numberedPresets,
    PersonalProfileWallpaperPreset(
      id: 'sc-qhd-interior-corridor',
      labelKey: 'profile.background.interiorCorridor',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-qhd-interior-grd-brt',
      labelKey: 'profile.background.interiorGrdBrt',
      assetPath: 'assets/profile-wallpapers/sc-qhd-interior-grd-brt.jpg',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-qhd-interior-habs',
      labelKey: 'profile.background.interiorHabs',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-qhd-interior-memorial',
      labelKey: 'profile.background.interiorMemorial',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-qhd-interior-refiner',
      labelKey: 'profile.background.interiorRefinery',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-qhd-interior-shops',
      labelKey: 'profile.background.interiorShops',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-4k-exterior-1',
      labelKey: 'profile.background.exterior01',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-4k-exterior-2',
      labelKey: 'profile.background.exterior02',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-4k-exterior-3',
      labelKey: 'profile.background.exterior03',
      assetPath: 'assets/profile-wallpapers/sc-4k-exterior-3.jpg',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'star-citizen-4-0-04',
      labelKey: 'profile.background.starCitizen40',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
  ];

  static const _numberedPresets = <PersonalProfileWallpaperPreset>[
    PersonalProfileWallpaperPreset(
      id: 'sc-02',
      labelKey: 'profile.background.sc02',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-03',
      labelKey: 'profile.background.sc03',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-04',
      labelKey: 'profile.background.sc04',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-05',
      labelKey: 'profile.background.sc05',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-06',
      labelKey: 'profile.background.sc06',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-07',
      labelKey: 'profile.background.sc07',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-08',
      labelKey: 'profile.background.sc08',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-09',
      labelKey: 'profile.background.sc09',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-11',
      labelKey: 'profile.background.sc11',
      assetPath: 'assets/profile-wallpapers/sc-11.jpg',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-13',
      labelKey: 'profile.background.sc13',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-14',
      labelKey: 'profile.background.sc14',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-15',
      labelKey: 'profile.background.sc15',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-16',
      labelKey: 'profile.background.sc16',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-18',
      labelKey: 'profile.background.sc18',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-19',
      labelKey: 'profile.background.sc19',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-20',
      labelKey: 'profile.background.sc20',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-21',
      labelKey: 'profile.background.sc21',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-22',
      labelKey: 'profile.background.sc22',
      assetPath: 'assets/profile-wallpapers/sc-22.jpg',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-23',
      labelKey: 'profile.background.sc23',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-25',
      labelKey: 'profile.background.sc25',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-26',
      labelKey: 'profile.background.sc26',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-27',
      labelKey: 'profile.background.sc27',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-28',
      labelKey: 'profile.background.sc28',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-29',
      labelKey: 'profile.background.sc29',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-30',
      labelKey: 'profile.background.sc30',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-31',
      labelKey: 'profile.background.sc31',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-33',
      labelKey: 'profile.background.sc33',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-34',
      labelKey: 'profile.background.sc34',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-35',
      labelKey: 'profile.background.sc35',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-36',
      labelKey: 'profile.background.sc36',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-37',
      labelKey: 'profile.background.sc37',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
    PersonalProfileWallpaperPreset(
      id: 'sc-38',
      labelKey: 'profile.background.sc38',
      attribution: PersonalProfileWallpaperAttribution.cigFankit,
    ),
  ];

  static PersonalProfileWallpaperPreset resolve(String id) {
    return presets.firstWhere(
      (preset) => preset.id == id,
      orElse: () => presets.first,
    );
  }

  static bool contains(String id) => presets.any((preset) => preset.id == id);

  /// The notice for the picture actually drawn: an old Fan Kit preset (the
  /// page default and stand-in among them, D60) keeps the Fan Kit notice;
  /// every W-numbered pack picture is an official CIG release (D58).
  static PersonalProfileWallpaperAttribution noticeFor(
    String shownId, {
    bool fallbackDrawn = false,
  }) {
    final drawn = fallbackDrawn ? pageDefaultId : shownId;
    if (resolve(drawn).requiresCigFankitNotice) {
      return PersonalProfileWallpaperAttribution.cigFankit;
    }
    return isPackWallpaper(drawn)
        ? PersonalProfileWallpaperAttribution.cigOfficialMedia
        : PersonalProfileWallpaperAttribution.none;
  }
}
