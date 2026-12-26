import '../../shared/relay_services.dart';
import '../../design_system/interaction/faded_name_tip.dart';

import 'dart:async';
import 'dart:io';

import '../diagnostics/loading_diagnostics.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../design_system/scrolling/starbridge_scroll_behavior.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_caption_action.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../menu_overlay/menu_read_source_argument.dart';

import '../../design_system/icons/window_control_icon.dart';
import '../../design_system/styles/window_caption_palette.dart';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../localization/app_strings.dart';
import '../menu_overlay/menu_friends_view.dart';
import '../../shared/auxiliary_window_memory.dart';
import '../runtime/frame_governor.dart';
import '../social_windows/window_presentation.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

void runFriendsWindow() {
  LoadingDiagnostics.runAuxiliary(
    Platform.environment,
    LoadingAuxiliarySurface.friends,
    () => runApp(const FriendsWindowApp()),
  );
}

/// Presentation only: no bootstrap, credentials, Host or message polling.
class FriendsWindowApp extends StatefulWidget {
  const FriendsWindowApp({super.key});
  @override
  State<FriendsWindowApp> createState() => _FriendsWindowAppState();
}

class _FriendsWindowAppState extends State<FriendsWindowApp> {
  final _memory = AuxiliaryWindowMemory();
  static const _channel = MethodChannel('starbridge/friends-surface');
  WindowPresentation _presentation = const WindowPresentation();
  StarBridgeTokens get _clientTokens => _presentation.tokens;
  AppStrings get _strings => AppStrings.resolve(_presentation.locale);
  MenuFriendsView _view = const MenuFriendsView('loading');
  int _opening = 0, _revision = -1;
  bool _pending = false, _failed = false;
  // A current snapshot supersedes only startup failure, not action failures.
  bool _hasSnapshot = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'captureIdleState') {
        final state = _memory.capture();
        state['canReclaim'] = state['canReclaim'] == true && !_pending;
        return state;
      }
      if (call.method == 'snapshot') _accept(call.arguments);
      // The window has no maximize control (D622); windowState is ignored.
    });
    unawaited(_ready());
  }

  Future<void> _ready() async {
    try {
      _accept(await _channel.invokeMethod<Object?>('ready'));
    } on PlatformException {
      if (mounted && !_hasSnapshot) setState(() => _failed = true);
    } on MissingPluginException {
      if (mounted && !_hasSnapshot) setState(() => _failed = true);
    }
  }

  void _accept(Object? payload) {
    if (!mounted || payload is! Map) return;
    final opening = payload['opening'], revision = payload['revision'];
    if (opening is! int ||
        revision is! int ||
        opening < _opening ||
        (opening == _opening && revision < _revision)) {
      return;
    }
    final newOpening = opening > _opening;
    if (!_hasSnapshot) _memory.restore(payload['retainedState']);
    if (newOpening && opening > 0) {
      LoadingMetrics.current?.route('/friends');
      LoadingMetrics.current?.auxiliaryOpening(
        LoadingAuxiliarySurface.friends,
        LoadingAuxiliaryPhase.snapshot,
        opening,
      );
    }
    setState(() {
      _opening = opening;
      _revision = revision;
      _view = MenuFriendsView.parse(payload['view']);
      relayServices.acceptWindow(
        _view.services,
        () => unawaited(_action('serviceUpdate', '', '')),
      );
      _presentation = WindowPresentation.decode(payload['presentation']);
      _hasSnapshot = true;
      _failed = false;
    });
    // This engine has its own frame governor: follow the user's setting.
    performanceModePreference.value = _presentation.performanceMode;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && opening == _opening && revision == _revision) {
        unawaited(_painted(opening));
      }
    });
    // A hidden secondary engine cannot rely on setState to request a frame.
    if (newOpening) SchedulerBinding.instance.scheduleForcedFrame();
  }

  Future<void> _painted(int opening) async {
    try {
      await _channel.invokeMethod<void>('painted', {'opening': opening});
    } on PlatformException {
      // Native timeout reports opening failure to the primary window.
    } on MissingPluginException {
      // Widget-only preview.
    }
  }

  Future<void> _windowControl(String command) async {
    try {
      await _channel.invokeMethod<void>('windowControl', command);
    } on PlatformException {
      // Window controls never replay account or social commands.
    } on MissingPluginException {
      // Widget-only preview.
    }
  }

  Widget _captionButton(String label, WindowGlyph icon, String command) =>
      SizedBox(
        width: 44,
        height: 34,
        child: StarBridgeCaptionAction(
          label: label,
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            shape: const RoundedRectangleBorder(),
            foregroundColor: _clientTokens.colors.textSecondary,
            hoverColor: command == 'close'
                ? WindowCaptionPalette.closeHover
                : _clientTokens.surfaces.selected.fill,
          ).copyWith(side: const WidgetStatePropertyAll(BorderSide.none)),
          iconSize: 15,
          onActivate: (_) => unawaited(_windowControl(command)),
          icon: WindowControlIcon(icon),
        ),
      );

  Future<void> _action(String action, String key, String value) async {
    if (_pending) return;
    final opening = _opening;
    setState(() => _pending = true);
    try {
      final accepted = await _channel.invokeMethod<bool>(
        'action',
        menuReadSourceArgument('friendsAction', {
          'opening': opening,
          'revision': _revision,
          'scope': _view.scope,
          'action': action,
          'key': key,
          'value': value,
        }),
      );
      if (mounted && opening == _opening) {
        setState(() => _failed = accepted != true);
      }
    } on PlatformException {
      if (mounted && opening == _opening) setState(() => _failed = true);
    } on MissingPluginException {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    builder: (context, child) => AuxiliaryWindowScope(
      memory: _memory,
      child: FadedNameTip(
        child: StarBridgeInteractionConfiguration(
          suite: _presentation.interactionSuite,
          reduceMotion: _presentation.reduceMotion,
          child: child!,
        ),
      ),
    ),
    scrollBehavior: const StarBridgeScrollBehavior(),
    debugShowCheckedModeBanner: false,
    locale: _presentation.locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: _presentation.theme,
    home: Scaffold(
      // Detached desktop windows are raised reading surfaces, not the menu's
      // near-black ground. Reuse the client's palette without changing overlays.
      backgroundColor: _clientTokens.surfaces.raised.fill,
      body: DecoratedBox(
        key: const ValueKey('friends-window-frame'),
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(
            color: _clientTokens.surfaces.windowFrame,
            width: _clientTokens.stroke.hairline,
          ),
        ),
        child: Column(
          children: [
            // Feedback 14 (12-03): its own band in the main window's title
            // colour. Native hit-testing owns the title's drag / double-click
            // region. The two remaining caption controls occupy 88 DIPs.
            Container(
              key: const ValueKey('friends-window-caption'),
              height: 34,
              // The line is painted over the band so the 34 px geometry paired
              // with native hit-testing is unchanged.
              color: _clientTokens.surfaces.chrome.fill,
              foregroundDecoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: _clientTokens.surfaces.chrome.border,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: 14),
                      child: Text(
                        _strings.text('navigation.friends'),
                        style: TextStyle(
                          fontSize: 12,
                          color: _clientTokens.colors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  _captionButton(
                    _strings.text('window.minimize'),
                    WindowGlyph.minimize,
                    'minimize',
                  ),
                  _captionButton(
                    _strings
                        .text('window.closeNamed')
                        .replaceAll(
                          '{title}',
                          _strings.text('navigation.friends'),
                        ),
                    WindowGlyph.close,
                    'close',
                  ),
                ],
              ),
            ),
            if (_failed)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_strings.text('socialWindow.actionUnconfirmed')),
              ),
            Expanded(
              child: AbsorbPointer(
                absorbing: _pending,
                child: LoadingContentProbe(
                  route: '/friends',
                  status: switch (_view.state) {
                    'idle' || 'loading' => LoadingContentStatus.waiting,
                    'ready' =>
                      _view.rows.isEmpty && _view.requests.isEmpty
                          ? LoadingContentStatus.empty
                          : LoadingContentStatus.data,
                    _ => LoadingContentStatus.unavailable,
                  },
                  items: _view.rows.length + _view.requests.length,
                  child: MenuFriendsPanel(
                    key: ValueKey('$_opening:${_view.scope}'),
                    embedded: true,
                    inWindow: true,
                    view: _view,
                    onClose: () => unawaited(_windowControl('close')),
                    onAction: (a, k, v) => unawaited(_action(a, k, v)),
                    onChat: (key) => unawaited(_action('chat', key, '')),
                    onProfile: (key) => unawaited(_action('profile', key, '')),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            SizedBox(
              width: double.infinity,
              child: StarBridgeActionButton(
                kind: StarBridgeActionKind.quiet,
                onActivate: _pending
                    ? null
                    : (_) => unawaited(_action('messages', '', '')),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const WindowControlIcon(WindowGlyph.chat, size: 18),
                    const SizedBox(width: 8),
                    Text(_strings.text('friendsWindow.openRecentChat')),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
