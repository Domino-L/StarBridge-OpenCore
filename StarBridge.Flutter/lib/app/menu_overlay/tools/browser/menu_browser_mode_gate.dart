import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../platform/window/menu_external_browser_preferences.dart';
import '../../../../platform/window/menu_external_browser_reach.dart';
import '../../menu_bridge_style.dart';
import '../../menu_local_call.dart';
import '../../menu_overlay_locale.dart';
import '../../menu_relay_external_browser_preferences.dart';
import 'menu_browser_choice_prompt.dart';
import 'menu_external_browser_bar.dart';

/// Chooses between the built-in browser and the default browser's small
/// window (D346 A). Asks once when nothing is saved; never writes unless the
/// user chose something, and never treats "could not read" as "not chosen".
class MenuBrowserModeGate extends StatefulWidget {
  const MenuBrowserModeGate({
    required this.call,
    required this.builtin,
    this.preferences,
    this.provider = 'bing-global',
    this.pollInterval = const Duration(milliseconds: 800),
    super.key,
  });

  final MenuLocalCall call;

  /// When it is also a [MenuShownSignal], polling stops while the menu hides.
  final MenuExternalBrowserPreferencesPort? preferences;
  final WidgetBuilder builtin;
  final String provider;
  final Duration pollInterval;

  @override
  State<MenuBrowserModeGate> createState() => _MenuBrowserModeGateState();
}

enum _View { loading, choose, builtin, external }

class _MenuBrowserModeGateState extends State<MenuBrowserModeGate> {
  var _view = _View.loading;
  MenuExternalBrowserPreferences? _saved;
  var _status = MenuExternalBrowserStatus.idle;
  String? _browser;
  bool _fallbackNotice = false;
  Timer? _poll;
  bool _polling = false;

  /// One bounds save at a time; after a failed save no more are tried in
  /// this opening (a file this version may not write stays untouched).
  Future<void>? _boundsWork;
  bool _boundsBlocked = false;
  Future<void>? _openWork;

  /// After an unreadable first read the built-in browser shows and the read
  /// is tried again in the background. What it finds is only remembered: a
  /// page already in use is never swapped away (11-29 review); the saved
  /// choice applies the next time the browser opens.
  late MenuExternalBrowserReadRetry _retry;
  bool _unread = false, _rereading = false;

  MenuShownSignal? get _signal => switch (widget.preferences) {
    final MenuShownSignal signal => signal,
    _ => null,
  };
  bool get _shown => _signal?.shown ?? true;

  @override
  void initState() {
    super.initState();
    _signal?.shownChanges.addListener(_shownChanged);
    _retry = MenuExternalBrowserReadRetry(_reach, _reread);
    unawaited(_load());
  }

  MenuExternalBrowserReach? get _reach => switch (widget.preferences) {
    final MenuExternalBrowserReach reach => reach,
    _ => null,
  };

  @override
  void didUpdateWidget(MenuBrowserModeGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.preferences, widget.preferences)) return;
    final old = switch (oldWidget.preferences) {
      final MenuShownSignal signal => signal,
      _ => null,
    };
    old?.shownChanges.removeListener(_shownChanged);
    _signal?.shownChanges.addListener(_shownChanged);
    _retry.dispose();
    _retry = MenuExternalBrowserReadRetry(_reach, _reread);
    if (_unread) _retry.failed();
  }

  @override
  void dispose() {
    _signal?.shownChanges.removeListener(_shownChanged);
    _poll?.cancel();
    _retry.dispose();
    super.dispose();
  }

  void _shownChanged() {
    _syncPolling();
    if (_shown && _view == _View.external) unawaited(_refresh());
  }

  /// Polls only while the small window bar is shown and the menu is visible.
  void _syncPolling() {
    final wanted = mounted && _view == _View.external && _shown;
    if (wanted && _poll == null) {
      _poll = Timer.periodic(widget.pollInterval, (_) => unawaited(_refresh()));
    } else if (!wanted) {
      _poll?.cancel();
      _poll = null;
    }
  }

  void _show(_View view) {
    if (!mounted) return;
    setState(() => _view = view);
    _syncPolling();
  }

  Future<void> _load() async {
    final port = widget.preferences;
    final saved = port == null ? null : await port.readSaved();
    if (!mounted) return;
    _saved = saved;
    // In game the relay may be reconnecting; only the menu preview can
    // never read (its retry never runs while the relay is not shown).
    if (saved == null && port != null && (_reach?.reachable ?? true)) {
      _unread = true;
      _retry.failed();
    }
    switch (saved?.mode) {
      case null || MenuExternalBrowserMode.builtin:
        // Unreadable: the built-in browser, no question and no write.
        _show(_View.builtin);
      case MenuExternalBrowserMode.unset:
        _show(_View.choose);
      case MenuExternalBrowserMode.external:
        await _startExternal();
    }
  }

  Future<void> _reread() async {
    final port = widget.preferences;
    if (!_unread || _rereading || port == null || !mounted) return;
    _rereading = true;
    final MenuExternalBrowserPreferences? saved;
    try {
      saved = await port.readSaved();
    } finally {
      _rereading = false;
    }
    if (!mounted || !_unread) return;
    if (saved == null) {
      _retry.failed();
      return;
    }
    _unread = false;
    _retry.succeeded();
    _saved = saved;
  }

  Future<void> _choose(MenuBrowserChoice choice) async {
    final port = widget.preferences;
    if (choice.remember && port != null) {
      try {
        _saved = await port.update(mode: choice.mode);
      } on Object {
        // Not saved: the choice still applies to this opening.
      }
    }
    if (!mounted) return;
    if (choice.mode == MenuExternalBrowserMode.external) {
      await _startExternal();
    } else {
      _show(_View.builtin);
    }
  }

  Future<void> _startExternal() async {
    Object? detection;
    try {
      detection = await widget.call('externalBrowserDetect', const {});
    } on Object {
      detection = null;
    }
    if (!mounted) return;
    if (detection is Map && detection['supported'] == true) {
      _browser = detection['browser'] is String
          ? detection['browser'] as String
          : null;
      _status = MenuExternalBrowserStatus.idle;
      _show(_View.external);
      unawaited(_refresh());
    } else {
      await _fallBack();
    }
  }

  /// The default browser has no small window: built-in browser, and the
  /// notice once only.
  Future<void> _fallBack() async {
    final saved = _saved;
    final port = widget.preferences;
    _fallbackNotice = saved != null && !saved.fallbackNoticeShown;
    _show(_View.builtin);
    if (_fallbackNotice && port != null) {
      try {
        _saved = await port.update(fallbackNoticeShown: true);
      } on Object {
        // Shown again next time; harmless.
      }
    }
  }

  void _open(Uri uri) {
    if (_openWork != null) return;
    final work = _openWork = _openNow(uri);
    unawaited(work.whenComplete(() => _openWork = null));
  }

  Future<void> _openNow(Uri uri) async {
    setState(() => _status = MenuExternalBrowserStatus.opening);
    try {
      await widget.call('externalBrowserOpen', {
        'url': uri.toString(),
        if (_saved?.bounds case final bounds?) 'bounds': bounds.toMap(),
      });
    } on PlatformException catch (error) {
      if (!mounted || _view != _View.external) return;
      if (error.code == 'menuExternalBrowser.unsupported') {
        await _fallBack();
        return;
      }
      if (error.code == 'menuExternalBrowser.busy') return;
      setState(() => _status = MenuExternalBrowserStatus.notFound);
      return;
    } on Object {
      if (mounted) setState(() => _status = MenuExternalBrowserStatus.notFound);
      return;
    }
    await _refresh();
  }

  Future<void> _refresh() async {
    if (_polling || _view != _View.external || !_shown) return;
    _polling = true;
    try {
      final state = await widget.call('externalBrowserState', const {});
      if (!mounted || _view != _View.external || state is! Map) return;
      final status = switch (state['phase']) {
        'launching' => MenuExternalBrowserStatus.opening,
        'open' => MenuExternalBrowserStatus.open,
        'notFound' => MenuExternalBrowserStatus.notFound,
        'closed' => MenuExternalBrowserStatus.closed,
        'unsupported' => MenuExternalBrowserStatus.unsupported,
        _ => MenuExternalBrowserStatus.idle,
      };
      if (status != _status) setState(() => _status = status);
      _rememberBounds(state['bounds']);
    } on Object {
      // A hidden menu answers menu.closed; the next poll tries again.
    } finally {
      _polling = false;
    }
  }

  /// Saves where the user left the small window (the runner reports its
  /// normal bounds after the menu hid). Never holds up the status poll.
  void _rememberBounds(Object? raw) {
    final bounds = MenuExternalBrowserBounds.tryParse(raw);
    final saved = _saved, port = widget.preferences;
    if (bounds == null ||
        saved == null ||
        port == null ||
        _boundsBlocked ||
        _boundsWork != null ||
        saved.bounds == bounds) {
      return;
    }
    _boundsWork = () async {
      try {
        _saved = await port.update(bounds: bounds);
      } on Object {
        _boundsBlocked = true;
      } finally {
        _boundsWork = null;
      }
    }();
  }

  Future<void> _useBuiltin() async {
    // An open still on its way could raise the window after our close.
    final opening = _openWork;
    _show(_View.builtin);
    if (opening != null) await opening;
    try {
      await widget.call('externalBrowserClose', const {});
    } on Object {
      // The runner also closes it when the menu detaches.
    }
    // Saved only when the window choice itself was saved; a one-time choice
    // stays one-time and the question comes back next time.
    final port = widget.preferences;
    if (port != null && _saved?.mode == MenuExternalBrowserMode.external) {
      try {
        _saved = await port.update(mode: MenuExternalBrowserMode.builtin);
      } on Object {
        // Applies to this opening only.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_view) {
      _View.loading => const SizedBox.shrink(),
      _View.choose => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: MenuBrowserChoicePrompt(
          onChosen: (choice) => unawaited(_choose(choice)),
        ),
      ),
      _View.external => Align(
        alignment: Alignment.topCenter,
        child: MenuExternalBrowserBar(
          status: _status,
          browser: _browser,
          provider: widget.provider,
          onOpen: _open,
          onUseBuiltin: () => unawaited(_useBuiltin()),
        ),
      ),
      _View.builtin => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_fallbackNotice)
            Padding(
              key: const ValueKey('external-browser-fallback-notice'),
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: BridgeCaption(
                menuText(context, 'menu.overlay.externalBrowser.unsupported'),
                color: MenuBridgeColors.of(context).amber,
              ),
            ),
          Expanded(child: widget.builtin(context)),
        ],
      ),
    };
  }
}
