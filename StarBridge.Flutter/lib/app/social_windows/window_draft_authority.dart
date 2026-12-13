import 'dart:convert';

import 'package:flutter/services.dart';

import '../../features/account/account_models.dart';
import 'window_draft_store.dart';
import '../../shared/draft_submission.dart';
import '../../shared/draft_flush.dart';

/// Primary-only routing. Account identity comes from its accepted projection,
/// never from secondary-engine arguments or a window instance identifier.
final class WindowDraftAuthority {
  WindowDraftAuthority({WindowDraftStore? store})
    : store = store ?? WindowDraftStore.forDevice();
  final WindowDraftStore store;
  String? _previous;
  String? owner(AccountProjection? account) {
    final route = account?.route;
    if (route == null ||
        !route.isComplete ||
        !const {
          AccountSessionState.signedIn,
          AccountSessionState.legacySignedIn,
          AccountSessionState.reauthorizationRequired,
          AccountSessionState.credentialTemporarilyUnavailable,
        }.contains(account?.sessionState)) {
      return null;
    }
    return jsonEncode([route.environment, route.authority, route.subject]);
  }

  bool follow(AccountProjection? account) {
    final next = owner(account);
    if (next == _previous) return false;
    try {
      store.flush();
    } catch (_) {
      /* Dirty owner remains for retry. */
    }
    _previous = next;
    return true;
  }

  bool accepts(Object? op) => const {
    'draftRead',
    'draftWrite',
    'draftClear',
    'draftFlush',
  }.contains(op);
  bool acceptsFromWindow(Object? op, bool visible) =>
      accepts(op) &&
      (visible ||
          const {'draftWrite', 'draftClear', 'draftFlush'}.contains(op));
  void flush() => store.flush();
  Object? handle(Object? op, Map args, AccountProjection? account) {
    final current = owner(account);
    if (current == null) throw PlatformException(code: 'window.stale');
    if (args['edit'] == true &&
        const {'draftWrite', 'draftClear'}.contains(op)) {
      DraftFlushRegistry.edited();
    }
    if (op == 'draftFlush') {
      flush();
      return true;
    }
    final key = args['key'];
    if (key is! String || key.isEmpty || key.length > 1024) {
      throw PlatformException(code: 'draft.invalid');
    }
    if (op == 'draftRead') return store.read(current, key);
    if (op == 'draftWrite' && args['submission'] is Map) {
      final token = DraftSubmission.fromJson(args['submission'] as Map);
      if (token.key != key) throw PlatformException(code: 'draft.invalid');
      bool? cleared;
      if (args['discard'] == true) {
        store.discard(current, token);
      } else if (args['confirm'] == true) {
        cleared = store.confirm(current, token);
      } else {
        store.begin(current, token);
      }
      store.flush();
      return {'accepted': true, 'persisted': true, 'cleared': cleared};
    }
    final value = args['value'];
    if (op != 'draftClear' && value is! Map) {
      throw PlatformException(code: 'draft.invalid');
    }
    store.write(
      current,
      key,
      op == 'draftClear' ? {} : Map<String, Object?>.from(value as Map),
    );
    try {
      store.flush();
      return {'accepted': true, 'persisted': true};
    } catch (_) {
      // Dirty changes remain in the primary engine for retry.
      return {'accepted': true, 'persisted': false};
    }
  }
}
