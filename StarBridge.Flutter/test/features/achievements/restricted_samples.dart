import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../_support/restricted_files.dart';

File restrictedAchievementSample(String name) =>
    File('../contracts/achievements/$name');

String? restrictedSampleSkipReason(String testName, File sample) =>
    restrictedFileSkip(testName, 'sample', sample.path);

/// The leaderboard page shows the award picture, which the public source
/// leaves out.
void leaderboardTestWidgets(String name, WidgetTesterCallback callback) =>
    restrictedTestWidgets(
      name,
      callback,
      kind: 'media',
      path: 'assets/achievements/contract-tsg-swift-earned-192.webp',
    );
