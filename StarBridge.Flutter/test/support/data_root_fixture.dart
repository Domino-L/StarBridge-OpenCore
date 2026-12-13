import 'dart:io';

import 'package:starbridge_flutter/platform/storage/starbridge_data_root.dart';

/// Synthetic data stays inside this worktree, including standalone Dart checks.
final class DataRootFixture {
  DataRootFixture() {
    temp = Directory('test').createTempSync('.data-root-').absolute;
    resolver = StarBridgeDataRoot(
      environment: {'LOCALAPPDATA': '${temp.path}/local'},
    );
    bootstrap = Directory(resolver.bootstrap!)..createSync(recursive: true);
    chosen = Directory('${temp.path}/chosen');
  }

  late final Directory temp, bootstrap, chosen;
  late final StarBridgeDataRoot resolver;
  File get locator => File('${bootstrap.path}/data-root.path');
  File oldFile(String name) => File('${bootstrap.path}/$name');
  Directory oldDirectory(String name) => Directory('${bootstrap.path}/$name');
  File newFile(String name) => File('${chosen.path}/$name');

  void select([String? root]) => locator.writeAsStringSync(root ?? chosen.path);
  void dispose() => temp.deleteSync(recursive: true);
}
