import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../features/settings/automatic_update_port.dart';
import '../shell/widgets/silent_update_notice.dart';

class SilentUpdateNoticeSurface extends StatefulWidget {
  const SilentUpdateNoticeSurface({this.session, this.port, super.key});
  final BridgeClientSession? session;
  final AutomaticUpdatePort? port;
  @override
  State<SilentUpdateNoticeSurface> createState() =>
      _SilentUpdateNoticeSurfaceState();
}

class _SilentUpdateNoticeSurfaceState extends State<SilentUpdateNoticeSurface> {
  SilentUpdateNotice? _notice;
  late AutomaticUpdatePort _port;
  StreamSubscription<void>? _capabilities;
  void Function()? _unobserve;
  int _revision = 0;
  bool _reading = false;
  final _seen = <String>{};

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(SilentUpdateNoticeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session || oldWidget.port != widget.port) {
      _bind();
    }
  }

  void _bind() {
    _revision++;
    _reading = false;
    _notice = null;
    _unobserve?.call();
    unawaited(_capabilities?.cancel());
    _port = widget.port ?? BridgeAutomaticUpdates(widget.session);
    _capabilities = null;
    _unobserve = null;
    final session = widget.session;
    if (session != null && !session.isClosed) {
      _capabilities = session.capabilitiesChanged.listen((_) => _read());
      _unobserve = session.observeGenerationChanges((_, _) {
        _revision++;
        _reading = false;
        _read();
      });
    }
    _read();
  }

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    final revision = _revision;
    try {
      final notice = await _port.readNotice();
      if (!mounted ||
          revision != _revision ||
          notice == null ||
          // A successful update is announced by UpdatedSummaryFlow's popup.
          notice.kind != 'rollback' ||
          _seen.contains(notice.id)) {
        return;
      }
      setState(() => _notice = notice);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || revision != _revision || _notice != notice) return;
        _seen.add(notice.id);
        unawaited(_acknowledge(notice));
      });
    } catch (_) {
      /* An unavailable/older Host must not interrupt the shell. */
    } finally {
      if (revision == _revision) _reading = false;
    }
  }

  Future<void> _acknowledge(SilentUpdateNotice notice) async {
    try {
      await _port.markSeen(notice.id);
    } catch (_) {
      _seen.remove(notice.id);
    } // Closing retries a failed write.
  }

  void _close() {
    final notice = _notice;
    setState(() => _notice = null);
    if (notice != null) {
      _seen.add(notice.id);
      unawaited(_acknowledge(notice));
    }
  }

  @override
  void dispose() {
    _revision++;
    _unobserve?.call();
    unawaited(_capabilities?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _notice == null
      ? const SizedBox.shrink()
      : SilentUpdateNoticeCard(
          fromVersion: _notice!.fromVersion,
          toVersion: _notice!.toVersion,
          onClose: _close,
        );
}
