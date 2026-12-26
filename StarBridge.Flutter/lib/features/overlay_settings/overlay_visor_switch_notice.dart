import 'dart:async';

import 'package:flutter/foundation.dart';

import 'overlay_workspace_models.dart';
import 'overlay_workspace_module.dart';

/// Tells the Host a one-time line has been shown.
abstract interface class OverlayVisorNoticePort {
  /// 0.7.4: the "夜影已更新为新样式" line (or the appearance center was opened).
  Future<void> dismissNightShadowNotice();
}

abstract interface class OverlayVerdictNoticePort {
  Future<void> dismissVerdictNotice();
}

/// The one-time lines of 0.7.4: 夜影 and 裁决. Shown once
/// the Host reports them. Reading changes nothing on disk: only closing (or
/// opening the appearance center) tells the Host, which then
/// writes its marker in the overlay v2 folder, and the page reads the workspace
/// again. With unsaved edits open (or a save running) the confirmation waits:
/// once the page is idle again, after that save or after the edits are
/// discarded, the Host is told and the page reads again, so the confirmation
/// never races a save and is never lost.
final class OverlayVisorNoticeState {
  OverlayVisorNoticeState(this._port, this._module) {
    _module.projection.addListener(_confirmWhenIdle);
  }
  final OverlayVisorNoticePort? _port;
  final OverlayWorkspaceModule _module;
  final _nightShadowVisible = ValueNotifier(false);
  final _verdictVisible = ValueNotifier(false);
  bool _verdictSeen = false;
  bool _verdictPending = false;
  ValueListenable<bool> get verdictVisible => _verdictVisible;
  bool _nightShadowSeen = false, _disposed = false;
  bool _nightShadowPending = false;
  ValueListenable<bool> get nightShadowVisible => _nightShadowVisible;

  void note(OverlayWorkspaceSnapshot snapshot) {
    if (_disposed || _port == null) return;
    if (snapshot.verdictNotice &&
        !_verdictSeen &&
        _port is OverlayVerdictNoticePort) {
      _verdictSeen = true;
      _verdictVisible.value = true;
    }
    if (snapshot.nightShadowNotice && !_nightShadowSeen) {
      _nightShadowSeen = true;
      _nightShadowVisible.value = true;
    }
  }

  /// The 夜影 line is closed, or the appearance center was opened.
  void closeNightShadow() {
    if (_disposed || !_nightShadowSeen) return;
    _nightShadowVisible.value = false;
    if (_port == null) return;
    _nightShadowPending = true;
    _confirmWhenIdle();
  }

  void closeVerdict() {
    if (_disposed || !_verdictSeen) return;
    _verdictVisible.value = false;
    _verdictPending = true;
    _confirmWhenIdle();
  }

  void _confirmWhenIdle() {
    final port = _port, projection = _module.projection.value;
    if (_disposed || port == null) return;
    if (!_nightShadowPending && !_verdictPending) return;
    if (projection.dirty || projection.busy) return;
    final nightShadow = _nightShadowPending, verdict = _verdictPending;
    _nightShadowPending = _verdictPending = false;
    Future<void> tell() async {
      if (nightShadow) await port.dismissNightShadowNotice();
      if (verdict && port is OverlayVerdictNoticePort) {
        await (port as OverlayVerdictNoticePort).dismissVerdictNotice();
      }
    }

    unawaited(
      tell().then(
        (_) => _disposed ? null : _module.refresh(),
        // R1 P2: not confirmed: kept pending and told again when the page is
        // next idle, so the line cannot come back on the next start.
        onError: (Object _) {
          _nightShadowPending |= nightShadow;
          _verdictPending |= verdict;
        },
      ),
    );
  }

  void dispose() {
    _disposed = true;
    _module.projection.removeListener(_confirmWhenIdle);
    _nightShadowVisible.dispose();
    _verdictVisible.dispose();
  }
}
