import 'dart:io';

/// Flutter-owned data only. Host bootstrap consumers deliberately stay outside
/// this resolver. File/Directory factories also allow isolated filesystem tests.
final class StarBridgeDataRoot {
  StarBridgeDataRoot({
    Map<String, String>? environment,
    File Function(String)? file,
    Directory Function(String)? directory,
  }) : _environment = environment ?? Platform.environment,
       _file = file ?? File.new,
       _directory = directory ?? Directory.new;

  static final device = StarBridgeDataRoot();
  final Map<String, String> _environment;
  final File Function(String) _file;
  final Directory Function(String) _directory;
  DateTime? _modified;
  int? _length;
  String? _cached;
  final _carried = <String>{};

  String? get bootstrap {
    final local = _environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty || !_absolute(local)) return null;
    return '$local${Platform.pathSeparator}StarBridge';
  }

  bool _absolute(String path) {
    if (RegExp(r'[\x00-\x1f]').hasMatch(path)) return false;
    if (Platform.isWindows) {
      // Reject drive-relative and current-drive-rooted paths, device namespaces,
      // malformed UNC paths, control characters and Windows-invalid characters.
      if (RegExp(r'[\x00-\x1f<>"|?*]').hasMatch(path)) return false;
      if (RegExp(r'^\\\\[.?][\\/]').hasMatch(path)) return false;
      final drive = RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path);
      final unc = RegExp(r'^\\\\[^\\/]+[\\/][^\\/]+').hasMatch(path);
      if (!drive && !unc) return false;
      if (path.substring(drive ? 2 : 0).contains(':')) return false;
    }
    return _directory(path).isAbsolute;
  }

  /// Re-stat on each use: the Host can update the locator after Flutter starts.
  /// The small UTF-8 locator is re-read only when its mtime or length changes.
  String? get path {
    final base = bootstrap;
    if (base == null) return null;
    try {
      final locator = _file('$base/data-root.path');
      final stat = locator.statSync();
      if (stat.type != FileSystemEntityType.file || stat.size > 32768) {
        _cached = null;
        return base;
      }
      if (_cached != null &&
          _modified == stat.modified &&
          _length == stat.size) {
        return _cached;
      }
      var text = locator.readAsStringSync();
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      final value = text.trim();
      _cached =
          value.isNotEmpty &&
              !value.contains('\n') &&
              !value.contains('\r') &&
              _absolute(value)
          ? value
          : base;
      _modified = stat.modified;
      _length = stat.size;
      return _cached;
    } on FileSystemException {
      _cached = null;
      return base;
    } on FormatException {
      _cached = null;
      return base;
    }
  }

  static const _folders = {
    'Diagnostics',
    'ui-home-shelves',
    'ui-catalog-recent',
    'ui-conversation-drafts-v1',
  };
  static const _files = {
    'ui-tray-left-click',
    'ui-chat-flash',
    'ui-sidebar',
    'ui-community-join-pending-v1.json',
    'ui-org-recent',
  };

  String? _relative(String source) {
    final base = bootstrap;
    if (base == null) return null;
    final prefix = '${_directory(base).absolute.path.replaceAll('\\', '/')}/';
    final normalized = source.replaceAll('\\', '/');
    if (!_key(normalized).startsWith(_key(prefix))) return null;
    final relative = normalized.substring(prefix.length);
    final parts = relative.split('/');
    if (parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
      return null;
    }
    if (!_folders.contains(parts.first) &&
        !(parts.length == 1 &&
            (_files.contains(relative) ||
                RegExp(r'^ui-org-recent-[a-f0-9]{16}$').hasMatch(relative)))) {
      return null;
    }
    return relative;
  }

  File resolveFile(File source) {
    final relative = _relative(source.path);
    if (relative == null) return source;
    final root = path;
    if (root == null || _samePath(root, bootstrap!)) return source;
    final folder = relative.split('/').first;
    if (_folders.contains(folder) && relative.contains('/')) {
      _carry(
        '$bootstrap/$folder',
        '$root/$folder',
        '$root/.flutter-bootstrap-carry-over-v1/$folder',
        folder: true,
      );
    }
    final target = _file('$root/$relative');
    _carry(
      source.path,
      target.path,
      '$root/.flutter-bootstrap-carry-over-v1/$relative',
      folder: false,
    );
    return target;
  }

  Directory resolveDirectory(Directory source) {
    final relative = _relative(source.path);
    if (relative == null) return source;
    final root = path;
    if (root == null || _samePath(root, bootstrap!)) return source;
    final target = _directory('$root/$relative');
    _carry(
      source.path,
      target.path,
      '$root/.flutter-bootstrap-carry-over-v1/$relative',
      folder: true,
    );
    return target;
  }

  void _carry(
    String source,
    String target,
    String receipt, {
    required bool folder,
  }) {
    // Receipts contain no data, only "1". They prevent a deleted journal/marker
    // from resurrecting its bootstrap copy, including after a client restart.
    final key = _key(target);
    if (!_carried.add(key)) return;
    try {
      if (_file('$receipt.carried').existsSync()) return;
      if (folder) {
        final destination = _directory(target);
        final original = _directory(source);
        if (original.existsSync()) {
          _copyDirectory(
            original,
            destination,
            receipt,
            destination.absolute.path,
          );
        }
        if (destination.existsSync()) _receipt(receipt);
      } else {
        final destination = _file(target);
        final original = _file(source);
        if (!destination.existsSync() && original.existsSync()) {
          destination.parent.createSync(recursive: true);
          _copyFile(original, destination);
        }
        if (destination.existsSync()) _receipt(receipt);
      }
    } on FileSystemException {
      // Never write back to bootstrap after a failed carry-over.
      _carried.remove(key);
    }
  }

  String _key(String path) =>
      Platform.isWindows ? path.replaceAll('\\', '/').toLowerCase() : path;

  bool _samePath(String left, String right) {
    String normalized(String path) =>
        _key(_directory(path).absolute.uri.normalizePath().toFilePath())
            .replaceFirst(RegExp(r'/+$'), '');
    return normalized(left) == normalized(right);
  }

  void _receipt(String path) {
    final receipt = _file('$path.carried');
    receipt.parent.createSync(recursive: true);
    receipt.writeAsStringSync('1', flush: true);
  }

  void _copyFile(File source, File destination) {
    final temporary = _file('${destination.path}.carry-tmp');
    if (temporary.existsSync()) temporary.deleteSync();
    if (destination.existsSync()) return;
    source.copySync(temporary.path);
    if (temporary.lengthSync() != source.lengthSync()) {
      throw FileSystemException('Incomplete carry-over', temporary.path);
    }
    final output = temporary.openSync(mode: FileMode.append);
    try {
      output.flushSync();
    } finally {
      output.closeSync();
    }
    temporary.renameSync(destination.path);
  }

  void _copyDirectory(
    Directory source,
    Directory target,
    String receipt,
    String destinationRoot,
  ) {
    target.createSync(recursive: true);
    for (final entry in source.listSync(followLinks: false)) {
      final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (entry is File) {
        if (_file('$receipt/$name.carried').existsSync()) continue;
        final destination = _file('${target.path}/$name');
        _copyFile(entry, destination);
        _receipt('$receipt/$name');
        _carried.add(_key(destination.path));
      } else if (entry is Directory) {
        final entryPath = _key(entry.absolute.path);
        final destination = _key(destinationRoot);
        // A chosen root can be inside the old folder. Avoid copying the newly
        // created destination back into itself through one of its ancestors.
        if (destination == entryPath || destination.startsWith('$entryPath/')) {
          continue;
        }
        _copyDirectory(
          entry,
          _directory('${target.path}/$name'),
          '$receipt/$name',
          destinationRoot,
        );
      }
    }
  }
}
