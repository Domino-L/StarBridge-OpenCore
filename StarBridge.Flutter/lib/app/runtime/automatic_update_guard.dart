import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/draft_flush.dart';

/// Pages register live predicates and release their registration on disposal.
/// Reading a guard has no side effects and never asks the user a question.
final class AutomaticUpdateGuard {
  static final instance = AutomaticUpdateGuard();
  final _checks = <Object, bool Function()>{};
  int _writes = 0;
  bool exitPending = false;
  void Function()? _revoke;

  void invalidate() {
    final revoke = _revoke;
    _revoke = null;
    DraftFlushRegistry.edits.removeListener(invalidate);
    revoke?.call();
  }

  void finishExit() {
    exitPending = false;
  }

  Future<T> write<T>(T declined, Future<T> Function() action) async {
    if (exitPending) return declined;
    invalidate();
    _writes++;
    try {
      return await action();
    } finally {
      _writes--;
    }
  }

  void Function() register(
    bool Function() cannotInstall, {
    Listenable? changes,
  }) {
    final key = Object();
    _checks[key] = cannotInstall;
    void changed() {
      if (exitPending && blocked) invalidate();
    }

    changes?.addListener(changed);
    changed();
    return () {
      changes?.removeListener(changed);
      _checks.remove(key);
    };
  }

  bool get blocked {
    if (_writes != 0) return true;
    try {
      return _checks.values.toList().any((check) => check());
    } on Object {
      return true;
    }
  }

  Future<void> onExit(
    Future<void> Function() handoff, {
    void Function()? revoke,
  }) async {
    if (blocked) return;
    invalidate();
    exitPending = true;
    _revoke = revoke;
    DraftFlushRegistry.edits.removeListener(invalidate);
    DraftFlushRegistry.edits.addListener(invalidate);
    try {
      await handoff().timeout(const Duration(seconds: 16));
    } on Object {
      invalidate();
      // The host records diagnostics; exit must continue without a prompt.
    }
  }
}

Future<void> silentUpdateOnExit(BridgeClientSession? session) =>
    AutomaticUpdateGuard.instance.onExit(
      () async {
        if (session == null ||
            !session.hostCapabilities.contains(
              'applicationUpdates.silentHandoff',
            )) {
          return;
        }
        await session.request(
          'applicationUpdates.silentHandoff',
          payload: const {'schemaVersion': 1},
          timeout: const Duration(seconds: 16),
        );
      },
      revoke: () {
        // Use the native channel before exitApplication on the same FIFO queue.
        // Revocation must survive a Host that has already stopped.
        unawaited(
          const MethodChannel('starbridge/application-lifecycle')
              .invokeMethod<void>('revokeSilentUpdate')
              .catchError((Object _) {}),
        );
        if (session?.hostCapabilities.contains(
              'applicationUpdates.revokeSilentHandoff',
            ) !=
            true) {
          return;
        }
        unawaited(
          session!
              .request(
                'applicationUpdates.revokeSilentHandoff',
                payload: const {'schemaVersion': 1},
                timeout: const Duration(seconds: 2),
              )
              .then<void>((_) {}, onError: (Object _) {}),
        );
      },
    );
