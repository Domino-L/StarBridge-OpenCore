import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../platform/storage/starbridge_data_root.dart';

/// Appends JSON lines with a hard size bound: the current file plus one older
/// file, each at most [maxBytes]. Writes are queued so lines never interleave.
final class FramePaceLog {
  FramePaceLog(
    Directory directory, {
    StarBridgeDataRoot? dataRoot,
    this.maxBytes = 1024 * 1024,
    this.name = fileName,
    this.olderName = olderFileName,
  }) : _source = directory,
       _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  static const fileName = 'frame-pace.jsonl';
  static const olderFileName = 'frame-pace.1.jsonl';

  final Directory _source;
  final StarBridgeDataRoot _dataRoot;
  Directory get directory => _dataRoot.resolveDirectory(_source);
  final int maxBytes;
  final String name;
  final String olderName;
  Future<void> _queue = Future.value();

  File get current => _dataRoot.resolveFile(
    File('${_source.path}${Platform.pathSeparator}$name'),
  );
  File get older => _dataRoot.resolveFile(
    File('${_source.path}${Platform.pathSeparator}$olderName'),
  );

  /// Never throws: a diagnostic line that cannot be written is dropped. Each
  /// line is bounded and rotated on its own, so one oversized line never takes
  /// the others with it.
  Future<void> append(List<Map<String, Object?>> lines) {
    if (lines.isEmpty) return _queue;
    final encoded = <List<int>>[];
    for (final line in lines) {
      try {
        encoded.add(utf8.encode('${jsonEncode(line)}\n'));
      } catch (_) {}
    }
    return _queue = _queue
        .then((_) async {
          for (final bytes in encoded) {
            try {
              await _write(bytes);
            } catch (_) {}
          }
        })
        .catchError((Object _) {});
  }

  Future<void> _write(List<int> bytes) async {
    if (bytes.length > maxBytes) return;
    final file = current;
    final previous = older;
    await file.parent.create(recursive: true);
    final size = await file.exists() ? await file.length() : 0;
    if (size + bytes.length > maxBytes) {
      if (await previous.exists()) await previous.delete();
      if (await file.exists()) await file.rename(previous.path);
    }
    await file.writeAsBytes(bytes, mode: FileMode.append, flush: true);
  }

  /// Lets a caller (and tests) wait for queued lines.
  Future<void> get idle => _queue;
}
