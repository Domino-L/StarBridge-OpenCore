import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'conversation_drafts.dart';
import 'draft_flush.dart';
import 'draft_submission.dart';

/// Binds a composer to its account-bound window client, without persisting
/// lifecycle clears or allowing an old read to overwrite a new keystroke.
final class ComposerDraftBinding {
  ComposerDraftBinding(
    this.text, {
    required this.extras,
    required this.restore,
    required this.changed,
  }) {
    _observedText = text.text;
    text.addListener(_textChanged);
  }
  final TextEditingController text;
  final ConversationDraft Function() extras;
  final void Function(ConversationDraft) restore;
  final VoidCallback changed;
  ConversationDrafts? _drafts;
  String? _key;
  int _revision = 0;
  bool _restoring = false, _disposed = false;
  bool _loaded = false;
  String? _lastValue;
  String _stamp = newDraftRevision();
  ConversationDraft get snapshot => {
    ...extras(),
    if (text.text.isNotEmpty) 'text': text.text,
    'revision': _stamp,
  };
  bool matches(DraftSubmission token) =>
      token.key == _key && jsonEncode(snapshot) == jsonEncode(token.value);
  DraftSubmission submission(String id) {
    save();
    return DraftSubmission(id, _key ?? '', snapshot);
  }

  Future<void> begin(DraftSubmission token) async => _drafts?.begin(token);
  Future<void> confirm(DraftSubmission token) async {
    await _drafts?.confirm(token);
    clearSubmitted(token);
  }

  /// A queued send owns its snapshot. The store moves the matching edit to
  /// pending atomically, so clearing the UI must not issue a second write.
  void clearSubmitted(DraftSubmission token) {
    if (_disposed || !matches(token)) return;
    _restoring = true;
    restore({});
    text.clear();
    _restoring = false;
    _stamp = newDraftRevision();
    _lastValue = jsonEncode({...extras()});
    changed();
  }

  bool get loaded => _loaded;
  late String _observedText;
  void _textChanged() {
    if (_observedText == text.text) return;
    _observedText = text.text;
    save();
  }

  bool get enabled => _drafts != null;
  void bind(
    ConversationDrafts? drafts,
    String? key, {
    ConversationDraft seed = const {},
  }) {
    if (identical(drafts, _drafts) && key == _key) return;
    _drafts = drafts;
    _key = key;
    _loaded = false;
    _lastValue = null;
    final revision = ++_revision;
    if (drafts == null || key == null) return;
    _restoring = true;
    text.clear();
    restore(seed);
    _restoring = false;
    unawaited(
      drafts
          .read(key)
          .then((value) {
            if (_disposed || revision != _revision) return;
            _restoring = true;
            final resolved = {...value, ...seed};
            _stamp = value['revision'] as String? ?? newDraftRevision();
            text.text = resolved['text'] as String? ?? '';
            restore(resolved);
            _restoring = false;
            _loaded = true;
            _lastValue = jsonEncode({
              ...extras(),
              if (text.text.isNotEmpty) 'text': text.text,
            });
            changed();
            if (seed.entries.any(
                  (entry) =>
                      jsonEncode(value[entry.key]) != jsonEncode(entry.value),
                ) ||
                value.isNotEmpty && value['revision'] == null) {
              _lastValue = null;
              save();
            }
          })
          .catchError((Object _) {
            /* Unknown is never written back as empty. */
          }),
    );
  }

  void save() {
    if (_restoring || _disposed || _key == null) return;
    _loaded = true;
    final value = <String, Object?>{
      ...extras(),
      if (text.text.isNotEmpty) 'text': text.text,
    };
    final encoded = jsonEncode(value);
    if (_lastValue == encoded) return;
    DraftFlushRegistry.edited();
    _lastValue = encoded;
    _revision++;
    _stamp = newDraftRevision();
    _drafts?.write(_key!, value.isEmpty ? {} : {...value, 'revision': _stamp});
  }

  Future<void> flush() async {
    if (enabled && !_loaded) throw StateError('draft.read_pending');
    capture();
    await _drafts?.flush();
  }

  void capture() {
    if (_loaded) save();
  }

  /// Capture the slot before sending. Confirmation may arrive after this
  /// widget has switched conversations or been disposed, but never clears a
  /// newer edit (including an identical message typed again).
  Future<void> Function() sending() {
    final drafts = _drafts;
    if (drafts == null || _key == null) return () async {};
    final token = submission(newDraftRevision());
    final pending = drafts.begin(token);
    return () async {
      await pending;
      await drafts.confirm(token);
    };
  }

  void dispose() {
    _disposed = true;
    _revision++;
    text.removeListener(_textChanged);
  }
}
