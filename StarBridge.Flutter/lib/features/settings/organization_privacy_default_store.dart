import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../platform/storage/starbridge_data_root.dart';

/// Like the tray preference, independent of Host preference revisions. Only a
/// hash of the account's public scope identifies this file; never credentials.
class OrganizationPrivacyDefaultStore {
  OrganizationPrivacyDefaultStore(this.file);
  final File file;
  static OrganizationPrivacyDefaultStore? forOwner(List<String> scope) {
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    final key = sha256.convert(utf8.encode(jsonEncode(scope)));
    return OrganizationPrivacyDefaultStore(
      StarBridgeDataRoot.device.resolveFile(
        File('$root/ui-organization-default/$key'),
      ),
    );
  }

  Future<int?> read() async {
    if (!await file.exists()) return null;
    if (await file.length() > 8) throw const FormatException();
    final value = int.tryParse(await file.readAsString());
    if (value == null || value < 0 || value > 15) throw const FormatException();
    return value;
  }

  Future<void> write(int fields) async {
    if (fields < 0 || fields > 15) throw const FormatException();
    await file.parent.create(recursive: true);
    final pending = File('${file.path}.$pid-${identityHashCode(this)}.tmp');
    try {
      await pending.writeAsString('$fields', flush: true);
      await pending.rename(file.path);
    } on FileSystemException {
      if (await pending.exists()) await pending.delete();
      rethrow;
    }
  }
}
