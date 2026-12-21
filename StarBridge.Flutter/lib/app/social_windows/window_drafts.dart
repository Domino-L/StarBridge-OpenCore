import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';
import 'window_generation.dart';

import 'package:flutter/foundation.dart';

import '../../shared/draft_save_notice.dart';

/// A scope-bound channel client. An accepted write is only considered saved
/// after the primary confirms persistence; failed edits stay locally retryable.
final class WindowDrafts
    implements ConversationDrafts, DraftPersistenceStatus, SubmissionDrafts {
  WindowDrafts(this.request, this.generation);
  final Future<Object?> Function(String, Map<String, Object?>) request;
  final WindowGeneration generation;
  final _versions = <String, int>{};
  final _values = <String, ConversationDraft>{};
  final _pending = <Future<void>>{};
  final _failed = <String>{};
  @override
  final ValueNotifier<Set<String>> failedDrafts = ValueNotifier<Set<String>>(
    {},
  );
  void _reportFailure() => failedDrafts.value = Set.of(_failed);
  int _revision = 0;
  Object? _failure;
  @override
  Future<void> discardSubmission(DraftSubmission token) async {
    final ack = await generation.guarded(
      () => request('draftWrite', {
        'key': token.key,
        'submission': token.json,
        'discard': true,
      }),
    );
    if (ack is! Map || ack['persisted'] != true) {
      throw StateError('draft.discard_unavailable');
    }
  }

  @override
  Future<void> beginSubmission(DraftSubmission token) async {
    try {
      await generation.guarded(() => Future.wait(_pending.toList()));
      final ack = await generation.guarded(
        () =>
            request('draftWrite', {'key': token.key, 'submission': token.json}),
      );
      if (ack is! Map || ack['persisted'] != true) {
        throw StateError('draft.pending_unavailable');
      }
      if (token.takesEdit(_values[token.key] ?? {})) {
        _versions[token.key] = (_versions[token.key] ?? 0) + 1;
        _values[token.key] = {};
      }
      if (token.binding['takeEdit'] != true ||
          _values[token.key]?.isNotEmpty != true) {
        _failed.remove(token.key);
      }
      _reportFailure();
    } catch (_) {
      _failed.add(token.key);
      _values.putIfAbsent(token.key, () => token.value);
      _reportFailure();
      rethrow;
    }
  }

  @override
  Future<bool> confirmSubmission(DraftSubmission token) async {
    await generation.guarded(() => Future.wait(_pending.toList()));
    // Delivery is already proven. Retire only this editing revision's retry
    // cache before the RPC: even a discarded acknowledgement must not let a
    // later flush resurrect text that the primary has just confirmed.
    if (token.value['revision'] != null &&
        _values[token.key]?['revision'] == token.value['revision']) {
      _versions[token.key] = (_versions[token.key] ?? 0) + 1;
      _revision++;
      _values[token.key] = {};
      _failed.remove(token.key);
      _reportFailure();
    }
    final ack = await generation.guarded(
      () => request('draftWrite', {
        'key': token.key,
        'submission': token.json,
        'confirm': true,
      }),
    );
    if (ack is! Map || ack['persisted'] != true) {
      throw StateError('draft.confirm_unavailable');
    }
    return ack['cleared'] == true;
  }

  @override
  Future<ConversationDraft> read(String key) async {
    final version = _versions[key] ?? 0;
    final result = await generation.guarded(
      () => request('draftRead', {'key': key}),
    );
    if ((_versions[key] ?? 0) != version || _failed.contains(key)) {
      return Map.of(_values[key] ?? {});
    }
    if (result is! Map) throw StateError('draft.read_unavailable');
    return Map<String, Object?>.from(result);
  }

  @override
  void write(String key, ConversationDraft value) {
    _write(key, value, edit: true);
  }

  void _write(String key, ConversationDraft value, {bool edit = false}) {
    _revision++;
    final version = _versions[key] = (_versions[key] ?? 0) + 1;
    _values[key] = Map.of(value);
    late final Future<void> pending;
    pending = generation
        .guarded(
          () => request(value.isEmpty ? 'draftClear' : 'draftWrite', {
            'key': key,
            'value': value,
            'edit': edit,
          }),
        )
        .then<void>(
          (ack) {
            if (_versions[key] != version) return;
            if (ack == true ||
                ack is Map &&
                    ack['persisted'] == true &&
                    ack['accepted'] == true) {
              _failed.remove(key);
            } else {
              _failed.add(key);
              _failure = StateError('draft.write_unavailable');
            }
            _reportFailure();
          },
          onError: (Object e) {
            if (_versions[key] == version) {
              _failed.add(key);
              _failure = e;
              _reportFailure();
            }
          },
        )
        .whenComplete(() => _pending.remove(pending));
    _pending.add(pending);
  }

  @override
  Future<void> flush() async {
    await generation.guarded(() => Future.wait(_pending.toList()));
    for (final key in _failed.toList()) {
      _write(key, _values[key]!);
    }
    await generation.guarded(() => Future.wait(_pending.toList()));
    if (_failed.isNotEmpty) throw _failure!;
    final revision = _revision;
    try {
      final ack = await generation.guarded(() => request('draftFlush', {}));
      if (ack != true) throw StateError('draft.flush_unavailable');
      if (_revision != revision) throw StateError('draft.changed_during_flush');
      _failed.clear();
      _reportFailure();
    } catch (error) {
      _failed.addAll(_values.keys);
      _failure = error;
      _reportFailure();
      rethrow;
    }
  }
}
