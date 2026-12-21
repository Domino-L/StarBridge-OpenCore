import 'dart:io' show Platform;
import 'dart:math';

/// One backdrop owns its video, still fallback and caption together.
class HomeScene {
  const HomeScene({
    required this.id,
    required this.videoAsset,
    required this.posterAsset,
    required this.locationKey,
  });

  final String id;
  final String videoAsset;
  final String posterAsset;
  final String locationKey;
}

abstract final class HomeScenes {
  static const orisonNight = HomeScene(
    id: 'orison-night',
    videoAsset: 'assets/home-scenes/orison-night-loop-v1.mp4',
    posterAsset: 'assets/home-scenes/orison-night-poster-v1.jpg',
    locationKey: 'home.scene.location',
  );
  static const area18Dusk = HomeScene(
    id: 'area18-dusk',
    videoAsset: 'assets/home-scenes/area18-dusk-loop-v1.mp4',
    posterAsset: 'assets/home-scenes/area18-dusk-poster-v1.jpg',
    locationKey: 'home.scene.area18',
  );
  static const lorvilleSkyline = HomeScene(
    id: 'lorville-skyline',
    videoAsset: 'assets/home-scenes/lorville-skyline-loop-v1.mp4',
    posterAsset: 'assets/home-scenes/lorville-skyline-poster-v1.jpg',
    locationKey: 'home.scene.lorville',
  );
  static const lorvillePort = HomeScene(
    id: 'lorville-port',
    videoAsset: 'assets/home-scenes/lorville-port-loop-v1.mp4',
    posterAsset: 'assets/home-scenes/lorville-port-poster-v1.jpg',
    locationKey: 'home.scene.lorville',
  );
  static const newBabbagePeaks = HomeScene(
    id: 'new-babbage-peaks',
    videoAsset: 'assets/home-scenes/new-babbage-peaks-loop-v1.mp4',
    posterAsset: 'assets/home-scenes/new-babbage-peaks-poster-v1.jpg',
    locationKey: 'home.scene.newBabbage',
  );
  static const values = [
    orisonNight,
    area18Dusk,
    lorvilleSkyline,
    lorvillePort,
    newBabbagePeaks,
  ];

  /// Lazily choose once per application isolate, never on a page rebuild,
  /// account refresh or return to Home. Only the selected video is initialized.
  /// The native loading window picks the scene first and hands its id over in
  /// this process's environment, so Home opens on the poster it just showed.
  static final forLaunch = resolveLaunch([
    if (Platform.environment['STARBRIDGE_HOME_SCENE'] case final id?)
      '--home-scene=$id',
  ]);

  static HomeScene resolveLaunch(Iterable<String> arguments, [Random? random]) {
    const prefix = '--home-scene=';
    for (final argument in arguments.toList().reversed) {
      if (!argument.startsWith(prefix)) continue;
      final id = argument.substring(prefix.length);
      for (final scene in values) {
        if (scene.id == id) return scene;
      }
      break;
    }
    return choose(random);
  }

  static HomeScene choose([Random? random]) =>
      values[(random ?? Random()).nextInt(values.length)];
}
