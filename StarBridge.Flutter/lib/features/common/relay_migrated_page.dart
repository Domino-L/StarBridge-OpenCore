import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/interaction/starbridge_dialog_scope.dart';
import '../../shared/relay_services.dart';
import '../settings/application_update_strings.dart';

typedef _Copy = (String, String, String);

const _organizationsMoved = (
  '社区组织已迁到新版本，请更新星海舰桥',
  '社區組織已移至新版本，請更新星海艦橋',
  'Communities have moved to the new version. Please update StarBridge',
);
const _mainFleetMoved = (
  '主舰队已迁到新版本，请更新星海舰桥',
  '主艦隊已移至新版本，請更新星海艦橋',
  'The main fleet has moved to the new version. Please update StarBridge',
);
const _action = ('去更新', '去更新', 'Update');
const _noUpdate = (
  '暂时还没有可用的更新，请稍后再试。',
  '目前還沒有可用的更新，請稍後再試。',
  'No update is available yet. Please try again later.',
);
const _opened = (
  '发现新版本，请在星海舰桥主窗口中更新。',
  '發現新版本，請在星海艦橋主視窗中更新。',
  'A new version is available. Update it in the StarBridge main window.',
);

int _language(BuildContext context) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode == 'en') return 2;
  return locale.countryCode == 'TW' || locale.scriptCode == 'Hant' ? 1 : 0;
}

String _text(BuildContext context, _Copy copy) =>
    [copy.$1, copy.$2, copy.$3][_language(context)];

/// The one sentence for a moved service, or null while it still works here.
/// Dialogs outside the service's own page show it instead of their failure.
String? relayMigratedText(BuildContext context, RelayService service) =>
    !service.migrated
    ? null
    : _text(
        context,
        service == RelayService.officialFleet
            ? _mainFleetMoved
            : _organizationsMoved,
      );

String _noteText(BuildContext context) => switch (relayServices.updateNote) {
  null => '',
  RelayServices.noteOpened => _text(context, _opened),
  'up-to-date' || 'channel-unconfigured' => _text(context, _noUpdate),
  final state =>
    (applicationUpdateStrings[state] ??
        applicationUpdateStrings['check-failed']!)[_language(context)],
};

/// Replaces the page of a service the server has moved to the new version.
/// While it shows, the dialogs opened from the page are closed with it.
class RelayMigratedGate extends StatefulWidget {
  const RelayMigratedGate({
    required this.service,
    required this.read,
    required this.child,
    super.key,
  });
  final RelayService service;

  /// The page's own read: once past the gate after a manual retry, and once
  /// more when the service answers again.
  final VoidCallback read;
  final Widget child;

  @override
  State<RelayMigratedGate> createState() => _RelayMigratedGateState();
}

class _RelayMigratedGateState extends State<RelayMigratedGate> {
  final _dialogs = StarBridgeDialogRoutes();
  // Read when the page opens, not with the first change: that one may be the move itself.
  bool _moved = false;
  String? _note = relayServices.updateNote;
  bool _cannotCheck = false;

  @override
  void initState() {
    super.initState();
    _moved = widget.service.migrated;
    relayServices.addListener(_changed);
  }

  static bool _pending(String? note) =>
      note == RelayServices.noteChecking || note == RelayServices.noteOpened;

  void _changed() {
    if (!mounted) return;
    final moved = widget.service.migrated, note = relayServices.updateNote;
    final retry = moved && _moved && _pending(_note) && !_pending(note);
    final reopened = _moved && !moved;
    if (moved && !_moved) _dialogs.retire();
    if (moved == _moved && note == _note) return;
    setState(() {
      _moved = moved;
      _note = note;
      _cannotCheck = false;
    });
    if (!retry && !reopened) return;
    scheduleMicrotask(() {
      if (!mounted) return;
      if (retry) {
        relayServices.probe(widget.service, widget.read);
      } else {
        widget.read();
      }
    });
  }

  @override
  void dispose() {
    relayServices.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = relayMigratedText(context, widget.service);
    if (title == null) {
      return StarBridgeDialogScope(routes: _dialogs, child: widget.child);
    }
    return Semantics(
      liveRegion: true,
      child: StarBridgePageState.failed(
        key: ValueKey('relay-migrated-${widget.service.name}'),
        // English is two sentences: one line each, not split mid-sentence.
        title: title.replaceFirst('. ', '.\n'),
        body: _cannotCheck ? _text(context, _noUpdate) : _noteText(context),
        actionLabel: _text(context, _action),
        leadingAction: true,
        onAction: (_) {
          final check = relayServices.checkUpdate;
          if (check == null) {
            setState(() => _cannotCheck = true);
          } else {
            check();
          }
        },
      ),
    );
  }
}
