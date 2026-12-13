import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_select_field.dart';
import '../../platform/window/menu_external_browser_preferences.dart';
import '../../platform/window/menu_external_browser_reach.dart';
import 'overlay_settings_help.dart';

/// "Open web pages in": ask the first time / built-in / default browser small
/// window (D346 A). Saved in its own Host device file, not in the menu
/// settings, so 0.7.3 never sees it. Greyed with a reason while unreadable
/// (and read again on its own), or where it cannot be reached at all.
///
/// [builder] lets the in-game menu draw it with its own light controls
/// (D387); the client settings page uses the shared select field.
class MenuExternalBrowserModeField extends StatefulWidget {
  const MenuExternalBrowserModeField({
    required this.port,
    this.enabled = true,
    this.builder,
    super.key,
  });

  final MenuExternalBrowserPreferencesPort port;
  final bool enabled;
  final MenuExternalBrowserModeBuilder? builder;

  @override
  State<MenuExternalBrowserModeField> createState() =>
      _MenuExternalBrowserModeFieldState();
}

/// [onChanged] is null while unusable; [reason] is set while unreadable and
/// says why (12-05 user: "为什么还是读不到"); [retry] is set once the menu's
/// relay stopped retrying (after 5 minutes) and asks it to connect again.
typedef MenuExternalBrowserModeBuilder = Widget Function(
  BuildContext context,
  MenuExternalBrowserMode value,
  ValueChanged<MenuExternalBrowserMode>? onChanged,
  String? reason,
  VoidCallback? retry,
);

class _MenuExternalBrowserModeFieldState
    extends State<MenuExternalBrowserModeField> {
  MenuExternalBrowserPreferences? _saved;
  bool _loading = true, _busy = false, _unreachable = false;
  bool _initializing = false;
  int _loadSerial = 0;
  late MenuExternalBrowserReadRetry _retry;

  MenuExternalBrowserReach? get _reach => switch (widget.port) {
    final MenuExternalBrowserReach reach => reach,
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    _retry = MenuExternalBrowserReadRetry(_reach, _reload);
    _reach?.changes.addListener(_reachChanged);
    _initializing = true;
    unawaited(_load());
    _initializing = false;
  }

  @override
  void didUpdateWidget(MenuExternalBrowserModeField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.port, widget.port)) return;
    if (oldWidget.port case final MenuExternalBrowserReach old) {
      old.changes.removeListener(_reachChanged);
    }
    _retry.dispose();
    _retry = MenuExternalBrowserReadRetry(_reach, _reload);
    _reach?.changes.addListener(_reachChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _reach?.changes.removeListener(_reachChanged);
    _retry.dispose();
    super.dispose();
  }

  /// The menu preview gains no relay later, but a live menu reached after
  /// all reads at once.
  void _reachChanged() {
    final reachable = _reach?.reachable ?? true;
    if (_unreachable && reachable && mounted) unawaited(_load());
  }

  /// A retry keeps the reason on screen until a read succeeds.
  void _reload() {
    if (mounted && !_busy) unawaited(_load(quiet: true));
  }

  /// The first load starts inside [initState], before a rebuild may be asked.
  void _update(VoidCallback change) =>
      _initializing ? change() : setState(change);

  Future<void> _load({bool quiet = false}) async {
    final serial = ++_loadSerial;
    if (_reach case final reach? when !reach.reachable) {
      _retry.succeeded();
      _update(() {
        _unreachable = true;
        _saved = null;
        _loading = false;
      });
      return;
    }
    if (!quiet || _unreachable) {
      _update(() {
        _unreachable = false;
        _loading = true;
      });
    }
    final saved = await widget.port.readSaved();
    // A replaced port's late answer never overwrites the current one.
    if (!mounted || serial != _loadSerial) return;
    if (saved == null) {
      _retry.failed();
    } else {
      _retry.succeeded();
    }
    setState(() {
      _saved = saved;
      _loading = false;
    });
  }

  Future<void> _select(MenuExternalBrowserMode mode) async {
    setState(() => _busy = true);
    try {
      final saved = await widget.port.update(mode: mode);
      if (mounted) setState(() => _saved = saved);
    } on Object {
      if (mounted) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String text(String key) =>
        strings.text('menu.overlay.externalBrowser.$key');
    final saved = _saved;
    final usable = widget.enabled && !_loading && !_busy && saved != null;
    final reach = _reach;
    final problem = reach?.problem;
    // The relay's own reasons (the same words as its waiting pages); after it
    // stopped retrying, the row offers to connect again.
    final relayProblem = const {
      'noAnswer',
      'clientStarting',
      'refused',
    }.contains(problem);
    final stopped = relayProblem && reach!.stopped;
    final reason = _unreachable
        ? text('settingPreviewOnly')
        : _loading || saved != null
        ? null
        : relayProblem
        ? strings.text(
            stopped
                ? 'menu.overlay.relay.stopped.$problem'
                : 'menu.overlay.relay.$problem',
          )
        : text(switch (problem) {
            'readTimeout' => 'settingReadTimeout',
            'readRefused' => 'settingReadRefused',
            'readInvalid' => 'settingReadInvalid',
            'relayOff' => 'settingRelayOff',
            _ => 'settingUnavailable',
          });
    final retry = !stopped
        ? null
        // The relay's change notice starts the one re-read (the read retry
        // listens to it); reading here too would send the request twice.
        : reach.retry;
    if (widget.builder case final build?) {
      return build(
        context,
        saved?.mode ?? MenuExternalBrowserMode.unset,
        usable ? (mode) => unawaited(_select(mode)) : null,
        reason,
        retry,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        StarBridgeSelectField<MenuExternalBrowserMode>(
          key: const ValueKey('menu-browser-open-mode'),
          identity: 'menu-browser-open-mode',
          value: saved?.mode ?? MenuExternalBrowserMode.unset,
          decoration: InputDecoration(labelText: text('settingLabel')),
          options: [
            StarBridgeSelectOption(
              value: MenuExternalBrowserMode.unset,
              label: text('settingAsk'),
            ),
            StarBridgeSelectOption(
              value: MenuExternalBrowserMode.builtin,
              label: text('choiceBuiltin'),
            ),
            StarBridgeSelectOption(
              value: MenuExternalBrowserMode.external,
              label: text('choiceExternal'),
            ),
          ],
          onSelected: usable ? (mode, _) => unawaited(_select(mode)) : null,
        ),
        if (reason != null) OverlaySettingsHelp(reason),
      ],
    );
  }
}
