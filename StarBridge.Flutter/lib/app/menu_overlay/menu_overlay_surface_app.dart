import '../../shared/relay_services.dart';
import 'menu_surface_presentation.dart';
import 'menu_surface_tool_ports.dart';
import '../runtime/frame_governor.dart';
import 'menu_overlay_locale.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'menu_surface_loading.dart';
import 'menu_surface_app_frame.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart'
    show InteractionSource;
import 'menu_read_source_argument.dart';
import 'menu_exec_hangar_snapshot_cache.dart';
import 'menu_profile_social.dart' show menuProfileActionArguments;
import 'menu_profile_update.dart';
import 'menu_profile_chat_open.dart';
import 'menu_bridge_preview.dart';
import 'menu_local_tools.dart';
import 'menu_native_popup.dart';
import 'menu_friends_view.dart';
import 'menu_profile_view.dart';
import 'menu_feature_view.dart';
import 'menu_relay_pages.dart';
import 'menu_page_relay.dart';
import 'menu_relay_external_browser_preferences.dart';
import 'menu_surface_features.dart';
import '../../platform/window/menu_window_preferences.dart';
import 'menu_layout_sync.dart';
import 'menu_recovery_prompt.dart';
export 'menu_surface_entry.dart' show runMenuOverlaySurface;

class MenuOverlaySurfaceApp extends StatefulWidget {
  const MenuOverlaySurfaceApp({super.key, this.workspacePreview = false});
  final bool workspacePreview;
  @override
  State<MenuOverlaySurfaceApp> createState() => _MenuOverlaySurfaceAppState();
}

class _MenuOverlaySurfaceAppState extends State<MenuOverlaySurfaceApp> {
  final _presentation = MenuSurfacePresentation();
  final _nativePopups = MenuNativePopupObserver();
  static const _channel = MethodChannel('starbridge/menu-surface');
  final _pageRelay = MenuPageRelay(_channel);
  late final _pages = MenuRelayPages(_pageRelay);
  late final _externalBrowser = MenuRelayExternalBrowserPreferences(
    _pageRelay,
    // The client's menu preview opens without live data or a page relay.
    preview: () => _wanted && _labels['liveFriends'] != true,
  );
  int _opening = -1;
  bool _wanted = false;
  late final _layoutSync = MenuLayoutSync(_savePreferences);
  bool _workspacePreview = false;
  Map<Object?, Object?> _labels = const {};
  Timer? _friendsAck;
  final _profileRevisions = <String, int>{};
  final _profiles = <String, MenuProfileView>{};
  Map<String, Object?>? _windowLayout;
  final _features = <String, MenuFeatureView>{};
  final _featureRevisions = <String, int>{};
  final _featureTimers = <String, Timer>{};
  final _featureVisible = <String>{};
  late final _featureData = MenuSurfaceFeatures(
    locale: () => menuOverlayLocale(_presentation.interaction.value.language),
    features: _features,
    revisions: _featureRevisions,
    visible: _featureVisible,
    timers: _featureTimers,
    opening: () => _opening,
    wanted: () => _wanted,
    enabled: () => _labels['liveFeatures'] == true,
    update: (apply) => setState(apply),
  );
  MenuWindowPreferences _preferences = MenuWindowPreferences.defaults;
  bool _preferencesFailed = false;
  bool _recoveryPending = false, _recoveryBusy = false, _recoveryFailed = false;
  InteractionSource _recoveryFeedbackSource = InteractionSource.programmatic;
  int _recoveryRevision = 0;
  MenuLocalToolsController? _localTools;
  int? _localToolsEpoch;
  MenuSurfaceToolPorts? _toolPorts;
  final _hangarCache = MenuExecHangarSnapshotCache();
  bool _hangarOpenFailed = false;
  bool _hangarOpening = false;
  Future<void> _openHangar() async {
    if (_hangarOpening || !_wanted || _labels['execHangar'] != true) return;
    final opening = _opening;
    setState(() {
      _hangarOpening = true;
      _hangarOpenFailed = false;
    });
    try {
      final opened = await _channel
          .invokeMethod<bool>('openExecHangar', {'opening': opening})
          .timeout(const Duration(seconds: 6));
      if (opened != true) throw const FormatException('Tool did not open');
    } on Object {
      if (mounted && _wanted && opening == _opening) {
        setState(() => _hangarOpenFailed = true);
      }
    } finally {
      if (mounted && opening == _opening) {
        setState(() => _hangarOpening = false);
      }
    }
  }

  Future<Object?> _localToolCall(
    String action,
    Map<String, Object?> arguments,
  ) async {
    if (!_wanted || _labels['nativeTools'] != true) {
      throw PlatformException(code: 'menu.closed');
    }
    final epoch = _localToolsEpoch;
    final result = await _channel.invokeMethod<Object?>('localTool', {
      'opening': _opening,
      'action': action,
      ...arguments,
    });
    if (!mounted || epoch != _localToolsEpoch) {
      throw PlatformException(code: 'menu.closed');
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'snapshot') _accept(call.arguments);
      if (call.method == 'bridgeEvent') _pageRelay.accept(call.arguments);
      _presentation.accept(
        call,
        opening: _opening,
        wanted: _wanted,
        liveFriends: _labels['liveFriends'] == true,
        update: (apply) => setState(apply),
        preferencesFailed: () => _preferencesFailed = true,
        services: (data) => relayServices.acceptWindow(
          data,
          () => unawaited(
            _notify('friendsAction', {
              'opening': _opening,
              'action': 'serviceUpdate',
              'key': '',
              'value': '',
            }),
          ),
        ),
        websiteRoot: (root) {
          final current = _preferences;
          if (MenuWindowPreferences.scmWebsiteRoots.contains(root)) {
            _preferences = MenuWindowPreferences(
              current.revision,
              current.layout,
              current.settings,
              scmWebsiteRoot: root,
            );
          }
        },
      );
      if (call.method == 'featureView') {
        _featureData.accept(call);
      }
      if (call.method == 'imageMaintenance') {
        final receipt = _featureData.retire(call.arguments);
        await WidgetsBinding.instance.endOfFrame;
        return receipt;
      }
      if (call.method == 'profileView') {
        final update = parseMenuProfileUpdate(
          call.arguments,
          enabled: _wanted && _labels['liveFriends'] == true,
          opening: _opening,
          openWindows: _profiles.keys,
          revisions: _profileRevisions,
        );
        if (update != null) {
          setState(() {
            _profileRevisions[update.window] = update.revision;
            _profiles[update.window] = update.view;
          });
        }
      }
      _presentation.acceptSocial(
        call,
        opening: _opening,
        wanted: _wanted,
        liveComms: _labels['liveComms'] == true,
        liveFriends: _labels['liveFriends'] == true,
        update: (apply) => setState(apply),
        acknowledgeFriends: () => _friendsAck?.cancel(),
      );
    });
    unawaited(MenuSurfaceLoading.ready(_channel, _accept));
  }

  void _accept(Object? value) {
    if (!mounted || value is! Map) return;
    final opening = value['opening'];
    final wanted = value['wanted'];
    if (opening is! int || opening < 0 || wanted is! bool) return;
    if (opening < _opening || (opening == _opening && !_wanted && wanted)) {
      return;
    }
    if (wanted &&
        ['contextLabel', 'returnLabel', 'settingsLabel'].any(
          (key) => value[key] is! String || (value[key] as String).isEmpty,
        )) {
      return;
    }
    final newOpening = opening != _opening;
    final visibilityChanged = wanted != _wanted;
    if (newOpening || visibilityChanged) {
      MenuSurfaceLoading.snapshot(opening, wanted);
    }
    setState(() {
      // A local-only native epoch changes on account/session detach, never on
      // ordinary menu hiding. Keep tools across openings, not across accounts.
      final epoch = value['localToolsEpoch'];
      if (epoch is int && epoch >= 0) {
        if (epoch != _localToolsEpoch) {
          _hangarCache.clear();
          _localTools?.dispose();
          _localTools = null;
          _localToolsEpoch = epoch;
        }
        if (wanted && value['nativeTools'] == true) {
          _localTools ??= MenuLocalToolsController(
            _localToolCall,
            locale: () =>
                menuOverlayLocale(_presentation.interaction.value.language),
          );
          _localTools!.screenshotDirectoryAvailable =
              value['screenshotDirectory'] == true;
        }
      } else {
        // Older/malformed envelopes do not authorize retained local images.
        _localTools?.dispose();
        _localTools = null;
        _localToolsEpoch = null;
      }
      _opening = opening;
      _featureData.adopt(value['resourceEpoch'] ?? 0);
      _wanted = wanted;
      _workspacePreview = value['workspacePreview'] == true;
      _presentation.interaction.open(
        opening,
        wanted,
        value['interactionPresentation'],
      );
      performanceModePreference.value =
          _presentation.interaction.value.performanceMode;
      _labels = wanted ? Map<Object?, Object?>.from(value) : const {};
      _pageRelay.fromSnapshot(opening, wanted, value);
      if (newOpening || !wanted) {
        _hangarOpening = false;
        _hangarOpenFailed = false;
        _recoveryPending =
            wanted &&
            value['liveFriends'] == true &&
            value['recoveryPending'] == true;
        _recoveryBusy = false;
        _recoveryFailed = false;
        _recoveryFeedbackSource = InteractionSource.programmatic;
        _toolPorts = MenuSurfaceToolPorts(
          _channel,
          opening,
          wanted,
          value,
          (flag) =>
              mounted &&
              _wanted &&
              opening == _opening &&
              _labels[flag] == true,
        );
        _presentation.reset();
        if (newOpening && wanted) {
          try {
            final prefs = value['preferences'];
            if (prefs is String && prefs.length <= 32768) {
              _preferences =
                  MenuWindowPreferences.parse(jsonDecode(prefs)) ??
                  MenuWindowPreferences.defaults;
              _windowLayout = _preferences.layout;
            }
          } on Object {
            /* Keep in-memory geometry on malformed preference data. */
          }
          if (_recoveryPending) {
            // A damaged envelope must not mount tools behind confirmation.
            _windowLayout = {
              ...(_windowLayout ?? _preferences.layout),
              'open': <String>[],
            };
          }
          _preferencesFailed = value['preferencesFailed'] == true;
        }
        for (final timer in _featureTimers.values) {
          timer.cancel();
        }
        _featureTimers.clear();
        _featureRevisions.clear();
        _features.clear();
        _featureVisible.clear();
        _friendsAck?.cancel();
        _presentation.resetSocial();
        _profileRevisions.clear();
        _profiles.clear();
      }
    });
    if (newOpening && wanted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _wanted && _opening == opening) {
          unawaited(_notify('painted', opening));
        }
      });
    }
  }

  Future<void> _notify(String method, [Object? argument]) async {
    final opening = _opening;
    argument = menuReadSourceArgument(method, argument);
    if (method == 'friendsVisible' &&
        argument is Map &&
        argument['visible'] == false) {
      _friendsAck?.cancel();
    }
    if (method == 'friendsAction' &&
        !(argument is Map && argument['action'] == 'serviceUpdate')) {
      _friendsAck?.cancel();
      _friendsAck = Timer(
        const Duration(seconds: 5),
        () => _friendsFailure(opening),
      );
    }
    try {
      await _channel.invokeMethod<void>(method, argument);
    } on PlatformException {
      if (method == 'featureAction' || method == 'featureVisible') {
        _featureFailure(opening, argument);
      }
      if (method == 'friendsAction') _friendsFailure(opening);
      if (method == 'commsCompose' &&
          mounted &&
          _wanted &&
          opening == _opening) {
        setState(() => _presentation.commsDisconnected = true);
      }
      if (method == 'profileAction' &&
          mounted &&
          _wanted &&
          opening == _opening) {
        _profileFailure(argument);
      }
      // Dismiss is retryable (button/hotkey/Alt-Tab); no fake close success.
    } on MissingPluginException {
      if (method == 'featureAction' || method == 'featureVisible') {
        _featureFailure(opening, argument);
      }
      if (method == 'friendsAction') _friendsFailure(opening);
      if (method == 'commsCompose' &&
          mounted &&
          _wanted &&
          opening == _opening) {
        setState(() => _presentation.commsDisconnected = true);
      }
      if (method == 'profileAction' &&
          mounted &&
          _wanted &&
          opening == _opening) {
        _profileFailure(argument);
      }
      // Native lifetime ended. Do not launch another client to recover.
    }
  }

  void _profileFailure(Object? argument) {
    if (argument is Map && _profiles.containsKey(argument['window'])) {
      setState(
        () => _profiles[argument['window'] as String] = const MenuProfileView(
          'unavailable',
        ),
      );
    }
  }

  void _featureFailure(int opening, Object? argument) {
    if (!mounted || !_wanted || opening != _opening || argument is! Map) return;
    final tool = argument['tool'];
    if (tool is! String || !_featureVisible.contains(tool)) return;
    _featureTimers.remove(tool)?.cancel();
    setState(
      () => _features[tool] = MenuFeatureView(
        'unavailable',
        notice: menuText(context, 'menu.overlay.errors.disconnected'),
      ),
    );
  }

  void _friendsFailure(int opening) {
    if (!mounted || !_wanted || opening != _opening) return;
    _friendsAck?.cancel();
    setState(
      () => _presentation.friends = MenuFriendsView(
        _presentation.friends.state,
        rows: _presentation.friends.rows,
        incoming: _presentation.friends.incoming,
        interactive: true,
        section: _presentation.friends.section,
        query: _presentation.friends.query,
        feedback: 'unknown',
        requiresRefresh: true,
      ),
    );
  }

  void _profileAction(String action, String window, String source, String key) {
    // The preview owns opaque window keys only; account references stay primary.
    if (action == 'close') {
      _profiles.remove(window);
      _profileRevisions.remove(window);
    } else if (action == 'open') {
      _profiles[window] = const MenuProfileView('loading');
    }
    final args = menuProfileActionArguments(
      _opening,
      action,
      window,
      source,
      key,
    );
    unawaited(_notify('profileAction', args));
  }

  @override
  void dispose() {
    for (final timer in _featureTimers.values) {
      timer.cancel();
    }
    _friendsAck?.cancel();
    _layoutSync.cancel();
    _channel.setMethodCallHandler(null);
    _pages.dispose();
    _localTools?.dispose();
    _nativePopups.dispose();
    super.dispose();
  }

  Future<void> _chooseRecovery(String action) async {
    if (!_wanted || !_recoveryPending || _recoveryBusy) return;
    final opening = _opening;
    setState(() {
      _recoveryBusy = true;
      _recoveryFailed = false;
      _recoveryFeedbackSource = captureStarBridgeActivationSource()();
    });
    try {
      final reply = await _channel
          .invokeMethod<String>('recoveryAction', {
            'opening': opening,
            'action': action,
          })
          .timeout(const Duration(seconds: 6));
      if (!mounted || !_wanted || opening != _opening) return;
      if (reply == null || reply.length > 32768) {
        throw const FormatException('Invalid recovery reply');
      }
      final preferences = MenuWindowPreferences.parse(jsonDecode(reply));
      if (preferences == null) {
        throw const FormatException('Invalid recovery preferences');
      }
      setState(() {
        _preferences = preferences;
        _windowLayout = preferences.layout;
        _recoveryPending = false;
        _recoveryBusy = false;
        ++_recoveryRevision;
      });
    } on Object {
      if (mounted && _wanted && opening == _opening) {
        setState(() {
          _recoveryBusy = false;
          _recoveryFailed = true;
        });
      }
    }
  }

  void _savePreferences() {
    if (!_wanted || _recoveryPending || _labels['preferences'] is! String) {
      return;
    }
    // Transfer the latest geometry while this opening is still authorized.
    // The primary engine coalesces disk writes even if Alt-Tab hides us now.
    unawaited(
      _notify('preferencesChanged', {
        'opening': _opening,
        'payload': MenuLayoutSync.payload(_preferences, _windowLayout),
      }),
    );
  }

  @override
  Widget build(BuildContext context) => MenuSurfaceLoading.content(
    wanted: _wanted,
    child: MenuSurfaceAppFrame(
      interaction: _presentation.interaction.value,
      observer: _nativePopups,
      toolPages: MenuToolPageOpener(_channel, () => _wanted ? _opening : null),
      child: TickerMode(
        enabled: _wanted,
        child: (widget.workspacePreview || _workspacePreview)
            ? MenuBridgePreview(
                key: ValueKey('$_opening:$_localToolsEpoch:$_recoveryRevision'),
                recoveryOverlay: _recoveryPending
                    ? MenuRecoveryPrompt(
                        busy: _recoveryBusy,
                        failed: _recoveryFailed,
                        busySource: _recoveryFeedbackSource,
                        onChoose: _chooseRecovery,
                      )
                    : null,
                visible: _wanted,
                startupMode:
                    const {
                      'safe',
                      'unverified',
                    }.contains(_labels['startupMode'])
                    ? _labels['startupMode'] as String
                    : 'normal',
                attention: _presentation.attention,
                hangar: _toolPorts?.hangar,
                hangarOpenFailed: _hangarOpenFailed,
                hangarInitial: _hangarCache.current,
                onHangarSnapshot: _hangarCache.accept,
                onOpenHangar: _toolPorts?.hangar == null
                    ? null
                    : () => unawaited(_openHangar()),
                notice: _presentation.notice,
                onNoticeHold: _labels['liveFriends'] == true
                    ? (sequence) => unawaited(
                        _notify('noticeHold', {
                          'opening': _opening,
                          'sequence': sequence,
                        }),
                      )
                    : null,
                initialSettings: _preferences.settings,
                scmWebsiteRoot: _preferences.scmWebsiteRoot,
                shortcutSettings: _toolPorts?.shortcutSettings,
                browserResume: _toolPorts?.browserResume,
                screenshotDirectory: _toolPorts?.screenshotDirectory,
                externalBrowser: _externalBrowser,
                system24Hour: _labels['system24Hour'] is bool
                    ? _labels['system24Hour'] as bool
                    : null,
                preferencesFailed: _preferencesFailed,
                contextValues: _presentation.contextValues,
                onSettingsChanged: (settings) {
                  _preferences = _preferences.withSettingsPatch(settings);
                  _savePreferences();
                },
                localCall: _labels['nativeTools'] == true
                    ? (action, arguments) => _channel.invokeMethod<Object?>(
                        'localTool',
                        {'opening': _opening, 'action': action, ...arguments},
                      )
                    : null,
                localToolsController: _localTools,
                initialLayout: _windowLayout,
                onLayoutChanged: (layout) {
                  _windowLayout = layout;
                  _layoutSync.changed();
                },
                profiles: Map.unmodifiable(_profiles),
                ownerWallpaperLookup: _pageRelay.active
                    ? _pageRelay.readOwnerWallpaper
                    : null,
                features: Map.unmodifiable(_features),
                relayPages: _pages.pages,
                onRelayPageOpen: _pages.explicitOpen,
                onFeatureVisible: _labels['liveFeatures'] == true
                    ? (tool, visible) {
                        visible
                            ? _featureVisible.add(tool)
                            : _featureVisible.remove(tool);
                        if (!visible) _featureTimers.remove(tool)?.cancel();
                        if (visible) {
                          final opening = _opening;
                          _featureTimers[tool] = Timer(
                            const Duration(seconds: 18),
                            () => _featureFailure(opening, {'tool': tool}),
                          );
                        }
                        unawaited(
                          _notify('featureVisible', {
                            'opening': _opening,
                            'tool': tool,
                            'visible': visible,
                          }),
                        );
                      }
                    : null,
                onFeatureAction: _labels['liveFeatures'] == true
                    ? (tool, key, value) {
                        _featureTimers.remove(tool)?.cancel();
                        final opening = _opening;
                        _featureTimers[tool] = Timer(
                          const Duration(seconds: 5),
                          () {
                            if (mounted && _wanted && _opening == opening) {
                              setState(
                                () => _features[tool] = MenuFeatureView(
                                  'unavailable',
                                  notice: menuText(
                                    context,
                                    'menu.overlay.errors.checkResult',
                                  ),
                                ),
                              );
                            }
                          },
                        );
                        unawaited(
                          _notify('featureAction', {
                            'opening': _opening,
                            'tool': tool,
                            'key': key,
                            'value': value,
                          }),
                        );
                      }
                    : null,
                onProfileAction: _labels['liveFriends'] == true
                    ? _profileAction
                    : null,
                friends: _labels['liveFriends'] == true
                    ? _presentation.friends
                    : null,
                comms: _labels['liveComms'] == true
                    ? _presentation.comms
                    : null,
                commsDisconnected: _presentation.commsDisconnected,
                onCommsVisibilityChanged: _labels['liveComms'] == true
                    ? menuCommsVisibilityNotifier(_notify, () => _opening)
                    : null,
                onCommsAction: _labels['liveComms'] == true
                    ? (action, key) => unawaited(
                        _notify(
                          'commsAction',
                          menuCommsActionArguments(_opening, action, key),
                        ),
                      )
                    : null,
                onProfileMessage: _labels['liveComms'] == true
                    ? menuProfileChatRequest(
                        _channel,
                        () => mounted && _wanted ? _opening : null,
                      )
                    : null,
                onCommsCompose: _labels['liveComms'] == true
                    ? (action, key, text, revision) => unawaited(
                        _notify('commsCompose', {
                          'opening': _opening,
                          'action': action,
                          'key': key,
                          'text': text,
                          'revision': revision,
                        }),
                      )
                    : null,
                onFriendsVisible: _labels['liveFriends'] == true
                    ? (visible) => unawaited(
                        _notify('friendsVisible', {
                          'opening': _opening,
                          'visible': visible,
                        }),
                      )
                    : null,
                onFriendsAction: _labels['liveFriends'] == true
                    ? (action, key, value) => unawaited(
                        _notify('friendsAction', {
                          'opening': _opening,
                          'action': action,
                          'key': key,
                          'value': value,
                        }),
                      )
                    : null,
                onDismiss: () => unawaited(_notify('dismiss')),
              )
            : !_wanted
            ? const SizedBox.expand()
            : MenuSurfaceFallback(
                contextLabel: _labels['contextLabel']! as String,
                returnLabel: _labels['returnLabel']! as String,
                settingsLabel: _labels['settingsLabel']! as String,
                onReturn: () => unawaited(_notify('dismiss')),
              ),
      ),
    ),
  );
}
