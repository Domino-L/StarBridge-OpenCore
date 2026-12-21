import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../platform/storage/starbridge_data_root.dart';

import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';

/// Primary-engine only. Same device-local root and hashed owner convention as
/// CommunityJoinPendingStore. Sign-out never deletes drafts or pending sends.
final class WindowDraftStore {
  WindowDraftStore(Directory? directory, {StarBridgeDataRoot? dataRoot})
    : _source = directory,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device;
  final Directory? _source;
  final StarBridgeDataRoot _dataRoot;
  Directory? get directory =>
      _source == null ? null : _dataRoot.resolveDirectory(_source);
  final _accounts = <String, Map<String, ConversationDraft>>{};
  final _dirty = <String>{};

  Timer? _timer;
  static WindowDraftStore forDevice() {
    final root = StarBridgeDataRoot.device.bootstrap;
    return WindowDraftStore(
      Platform.isWindows &&
              root != null &&
              !Platform.environment.containsKey('FLUTTER_TEST')
          ? Directory('$root/ui-conversation-drafts-v1')
          : null,
    );
  }

  String _hash(String owner) => sha256.convert(utf8.encode(owner)).toString();
  File _file(String owner) =>
      _dataRoot.resolveFile(File('${_source!.path}/${_hash(owner)}.json'));
  Map<String, ConversationDraft> _load(String owner) {
    return _accounts.putIfAbsent(owner, () {
      if (directory == null || !_file(owner).existsSync()) return {};
      try {
        final data = jsonDecode(_file(owner).readAsStringSync());
        if (data is! Map || data['version'] != 1 || data['drafts'] is! Map) {
          throw const FormatException('draft format');
        }
        return (data['drafts'] as Map).map(
          (key, value) =>
              MapEntry(key as String, Map<String, Object?>.from(value as Map)),
        );
      } on FormatException {
        _quarantine(owner);
        return {};
      } on TypeError {
        _quarantine(owner);
        return {};
      }
    });
  }

  void _quarantine(String owner) => _file(owner).renameSync(
    '${_file(owner).path}.corrupt-${DateTime.now().microsecondsSinceEpoch}',
  );
  ConversationDraft read(String owner, String key) {
    final value = Map<String, Object?>.of(_load(owner)[key] ?? {});
    final id = value['sendId'];
    if (key.startsWith('dm:') && id is String && id.isNotEmpty) {
      // Upgrade both slots in the primary store before a read can expose the
      // editing value without its retry identity. One atomic file replacement.
      value.remove('sendId');
      value['revision'] ??= newDraftRevision();
      final token = DraftSubmission(
        id,
        key,
        value,
        binding: {
          if (value['replyToMessageId'] != null)
            'replyToMessageId': value['replyToMessageId'],
        },
      );
      final pendingKey = 'pending:$key';
      final replacement = {
        pendingKey: {...?_load(owner)[pendingKey], id: token.json},
        key: value,
      };
      _load(owner).addAll(
        (jsonDecode(jsonEncode(replacement)) as Map).map(
          (key, value) =>
              MapEntry(key as String, Map<String, Object?>.from(value as Map)),
        ),
      );
      _dirty.add(owner);
      flush();
    }
    return value;
  }

  void begin(String owner, DraftSubmission token) {
    final key = 'pending:${token.key}';
    write(owner, key, {...read(owner, key), token.id: token.json});
    if (token.binding['takeEdit'] == true &&
        token.takesEdit(read(owner, token.key))) {
      write(owner, token.key, {});
    }
  }

  bool confirm(String owner, DraftSubmission token) {
    final key = 'pending:${token.key}';
    final pending = read(owner, key);
    if (jsonEncode(pending[token.id]) != jsonEncode(token.json)) return false;
    pending.remove(token.id);
    write(owner, key, pending);
    final matches =
        jsonEncode(read(owner, token.key)) == jsonEncode(token.value);
    if (matches) write(owner, token.key, {});
    return matches;
  }

  void discard(String owner, DraftSubmission token) {
    final key = 'pending:${token.key}';
    write(owner, key, read(owner, key)..remove(token.id));
  }

  void write(String owner, String key, ConversationDraft value) {
    final drafts = _load(owner);
    if (value.isEmpty) {
      drafts.remove(key);
    } else {
      // Round trip prevents callers mutating a pending persisted value.
      drafts[key] = Map<String, Object?>.from(
        jsonDecode(jsonEncode(value)) as Map,
      );
    }
    _dirty.add(owner);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 300), () {
      try {
        flush();
      } on Object {
        /* Dirty values remain; explicit flush retries. */
      }
    });
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    Object? failure;
    for (final owner in _dirty.toList()) {
      try {
        if (directory != null) {
          directory!.createSync(recursive: true);
          final file = _file(owner);
          final pending = File('${file.path}.$pid.tmp');
          pending.writeAsStringSync(
            jsonEncode({'version': 1, 'drafts': _load(owner)}),
            flush: true,
          );
          // Replace atomically; retain the last readable version on failure.
          pending.renameSync(file.path);
        }
        _dirty.remove(owner);
      } catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) throw failure;
  }
}
