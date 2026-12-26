import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import 'key_bindings_controls.dart';
import 'key_bindings_devices.dart';
import 'key_bindings_index.dart';
import 'key_bindings_keyboard.dart';
import 'key_bindings_list.dart';
import 'key_bindings_layouts.dart';
import 'key_bindings_names.dart';
import 'key_bindings_page_parts.dart';
import 'key_bindings_port.dart';
import 'key_bindings_shortcuts.dart';
import 'key_bindings_split.dart';

const keyBindingsRoute = '/tools/key-bindings';

/// Shows the player's key bindings on a keyboard, with a list that follows it.
/// The files are read when the page opens or the player asks again; nothing here
/// polls or animates, so it costs nothing while it sits open.
final class KeyBindingsPage extends StatefulWidget {
  const KeyBindingsPage({
    super.key,
    this.port,
    this.shortcuts,
    this.onBack,
    this.shortcutsChanged,
  });
  final KeyBindingsPort? port;

  /// StarBridge's own shortcuts, for the line saying two programs share a key; read
  /// again when [shortcutsChanged] fires.
  final Future<Set<String>> Function()? shortcuts;
  final Listenable? shortcutsChanged;
  final VoidCallback? onBack;

  @override
  State<KeyBindingsPage> createState() => _KeyBindingsPageState();
}

final class _KeyBindingsPageState extends State<KeyBindingsPage>
    with KeyBindingsShortcuts {
  final _search = TextEditingController();
  final _anchor = LayerLink();
  final _panel = OverlayPortalController();
  String _channel = 'LIVE';
  String _device = 'keyboard';
  String _scene = 'flight';
  String _layer = '';
  String _gamepadLayer = '';
  String _selected = '';
  bool _expanded = false;
  KeyBindingAction? _action;
  final _foldedGroups = <String>{};
  int _stick = 1;
  KeyBindingsSnapshot? _snapshot;
  KeyBindingsIndex? _index;
  bool _busy = false, _failed = false, _onlyChanged = false;
  int _request = 0;
  String? _language;
  KeyBindingsKeyboardSize? _size;
  bool _manySideButtons = false;
  // the wished list height (a resize only clamps what shows); measured parts below
  double _lowerHeight = 476, _topHeight = 230, _between = 108, _toolbar = 52;

  bool _lowerOpen = true, _helpOpen = false;

  /// The chosen names language folder; null follows the interface.
  String? _localization;
  // The first answer sets the remembered view; later ones must not undo a choice.
  bool _viewApplied = false;
  // Saves wait for the saved view, so they never write defaults over it; what the
  // player chose meanwhile wins over it and is saved once it arrives.
  bool _loaded = false;
  final _chosen = <String>{};

  String t(String key) => AppStrings.of(context).text('keyBindings.$key');

  @override
  void initState() {
    super.initState();
    watchShortcuts(widget.shortcuts, widget.shortcutsChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = keyBindingLanguage(AppStrings.of(context));
    if (language == _language) return;
    _language = language;
    // Names come with the answer, so a new interface language reads again.
    scheduleMicrotask(() {
      if (mounted) unawaited(_read());
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final port = widget.port;
    final language = _language;
    if (port == null || language == null) return;
    final request = ++_request;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final snapshot = await port.read(
        _channel,
        language,
        localization: _localization,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _close();
        _snapshot = snapshot;
        _index = KeyBindingsIndex(AppStrings.of(context), snapshot);
        _busy = false;
        _applyView(snapshot.view);
        if (!_loaded && _chosen.isNotEmpty) unawaited(_remember(null, true));
        _loaded = true;
      });
    } on Object {
      if (!mounted || request != _request) return;
      setState(() {
        _snapshot = null;
        _index = null;
        _busy = false;
        _failed = true;
      });
    }
  }

  void _applyView(KeyBindingsView? view) {
    if (_viewApplied || view == null) return;
    _viewApplied = true;
    bool keep(String field) => !_chosen.contains(field);
    if (keep('keyboard')) {
      _size = KeyBindingsKeyboardSize.values
          .where((s) => s.name == view.keyboard)
          .firstOrNull;
    }
    if (keep('mouse')) _manySideButtons = view.mouse == 'many';
    final height = view.listHeight?.toDouble();
    if (keep('listHeight') && height != null) _lowerHeight = height;
    if (keep('listOpen')) _lowerOpen = view.listOpen ?? _lowerOpen;
    if (keep('notesOpen')) _helpOpen = view.notesOpen ?? _helpOpen;
    // A search under way keeps its list in sight.
    if (_search.text.isNotEmpty) _lowerOpen = true;
    // Applied for the next read; this one already used the default.
    if (view.localization != null &&
        _localization == null &&
        keep('localization')) {
      _localization = view.localization;
      scheduleMicrotask(() {
        if (mounted) unawaited(_read());
      });
    }
  }

  // One save at a time, each with the whole view as it is when it runs.
  Future<void> _saving = Future.value();
  bool _saveFailed = false;

  // The keyboard size only when the player chose one; otherwise the width picks it.
  Future<void> _remember(String? field, [bool flush = false]) {
    if (field != null) _chosen.add(field);
    if (!_loaded && !flush) return Future.value();
    return _saving = _saving.then((_) async {
      try {
        await widget.port?.saveView(
          KeyBindingsView(
            keyboard: _size?.name,
            mouse: _manySideButtons ? 'many' : 'standard',
            localization: _localization,
            listHeight: _lowerHeight.clamp(160.0, 4000.0).round(),
            listOpen: _lowerOpen,
            notesOpen: _helpOpen,
          ),
        );
        if (mounted && _saveFailed) setState(() => _saveFailed = false);
      } on Object {
        // The choice still holds for this visit; say it will not be remembered.
        if (mounted) setState(() => _saveFailed = true);
      }
    });
  }

  void _switchChannel(String channel) {
    if (channel == _channel) return;
    setState(() {
      _channel = channel;
      _snapshot = null;
      _index = null;
      _close();
    });
    unawaited(_read());
  }

  void _close() {
    _selected = '';
    _action = null;
    if (_panel.isShowing) _panel.hide();
  }

  void _openKey(String token) {
    final index = _index;
    setState(() {
      if (isKeyBindingModifier(token) &&
          (index?.layerCounts(_scene)[token] ?? 0) > 0) {
        _layer = _layer == token ? '' : token;
        _close();
        return;
      }
      if (_selected == token && _panel.isShowing) {
        _close();
        return;
      }
      _action = null;
      _selected = token;
      if (!_panel.isShowing) _panel.show();
    });
  }

  void _openRow(KeyBindingAction action, KeyBindingRef? ref) {
    setState(() {
      _close();
      _action = action;
      if (ref != null) {
        _layer = ref.modifiers;
        _selected = ref.key;
      }
    });
  }

  /// The game log is chosen on this settings page; its own title names it.
  String _atLogPage(String key) => t(key).replaceFirst(
    '{0}',
    AppStrings.of(context).text('settings.accountIdentity'),
  );

  /// A read that yields no keys of the player's says why, over a quiet keyboard.
  String? _blocking(KeyBindingsSnapshot? snapshot) {
    if (widget.port == null) return t('unavailable');
    if (_failed) return t('failed');
    return switch (snapshot?.state) {
      'notInstalled' => _atLogPage('state.notInstalled'),
      'multiple' => _atLogPage('state.multiple'),
      'unreadable' => t('state.unreadable'),
      'format' => t('state.format'),
      _ => null,
    };
  }

  String? _note(KeyBindingsSnapshot? snapshot) {
    if (snapshot == null) return null;
    final hasDefaults = snapshot.defaultsVersion != null;
    return switch (snapshot.state) {
      'ok' when snapshot.maps.isEmpty => t('state.empty'),
      'noFile' => t(hasDefaults ? 'state.noFileDefaults' : 'state.noFile'),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final snapshot = _snapshot;
    final index = _index;
    final secondary = TextStyle(color: tokens.colors.textSecondary);
    final query = KeyBindingsIndex.squash(_search.text);
    final version = snapshot?.defaultsVersion;
    final blocking = _blocking(snapshot);
    final note = _note(snapshot);
    return LoadingContentProbe(
      route: keyBindingsRoute,
      status: widget.port == null
          ? LoadingContentStatus.unavailable
          : _failed
          ? LoadingContentStatus.failed
          : snapshot == null
          ? LoadingContentStatus.waiting
          : snapshot.maps.isEmpty
          ? LoadingContentStatus.empty
          : LoadingContentStatus.data,
      items: snapshot?.maps.length ?? 0,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth - tokens.space.lg * 2;
          final size = _size ?? defaultKeyboardSize(width);
          final layout = keyboardLayouts[size]!;
          final across = width / layout.width;
          final view = KeyboardViewState(
            size: size,
            scene: _scene,
            layer: _layer,
            query: query,
            allLayers: index != null && !index.hasDefaults,
            selected: _selected,
            panelOpen: _panel.isShowing,
            shortcuts: shortcuts,
            quiet: blocking != null,
            onlyChanged: _onlyChanged,
          );
          final keyboard = _device == 'keyboard';
          final side = keyboard && !_expanded && width >= 880 && _lowerOpen;
          final previewWidth = (width * .59 - 44).clamp(0.0, 1058.0);
          final margin = constraints.maxHeight < 900 ? 8.0 : tokens.space.lg;
          final free = constraints.maxHeight - 2 * margin - _topHeight;
          final chrome = _toolbar + tokens.space.xs;
          final autoHeight =
              keyboard &&
              constraints.maxHeight <= 1100 &&
              snapshot?.view?.listHeight == null;
          double getHeight() => autoHeight && !_chosen.contains('listHeight')
              ? 160.0
              : _lowerHeight;
          final desiredHeight = getHeight();
          final (:most, :least, :lower, :unit) = keyBindingsRoom(
            window: constraints.maxHeight,
            above: margin * 2 + _topHeight,
            across: across,
            rows: layout.height,
            list: _lowerOpen ? desiredHeight : null,
            keyboard: keyboard,
            between: _between,
            chrome: chrome,
            folded: _toolbar,
          );
          final shownUnit = side
              ? (previewWidth / layout.width).clamp(18.0, 46.0)
              : unit;
          final stage = _stage(index, view, shownUnit, blocking);
          final captions = <Widget>[
            if (keyboard && index != null && blocking == null)
              KeyBindingsMissingKeys(
                index: index,
                view: view,
                anchor: _anchor,
                onKey: _openKey,
              ),
            if (keyboard)
              KeyBindingsLegend(style: secondary.copyWith(fontSize: 12.5)),
          ];
          double to(double by) =>
              keyBindingsResized(getHeight(), by, least, most);
          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: tokens.space.lg,
              vertical: margin,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KeyBindingsMeasured(
                  onHeight: (height) => setState(() => _topHeight = height),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(strings, version, snapshot, secondary),
                      SizedBox(height: tokens.space.md),
                      Wrap(
                        spacing: tokens.space.lg,
                        runSpacing: tokens.space.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (keyboard && width >= 880)
                            StarBridgeActionButton(
                              kind: StarBridgeActionKind.secondary,
                              controlKey: const Key('key-bindings-expand'),
                              onActivate: (_) => setState(() {
                                _expanded = !_expanded;
                                _lowerOpen = true;
                                if (_panel.isShowing) _panel.hide();
                              }),
                              child: Text(
                                t(
                                  _expanded
                                      ? 'detail.collapse'
                                      : 'detail.expand',
                                ),
                              ),
                            ),
                          keyBindingsChoices(
                            'device',
                            [
                              for (final device in const [
                                'keyboard',
                                'mouse',
                                'gamepad',
                                'stick',
                              ])
                                (device, t('tab.$device'), true),
                            ],
                            _device,
                            (value) => setState(() {
                              _device = value;
                              _close();
                            }),
                          ),
                          keyBindingsChoices(
                            'scene',
                            [
                              for (final scene in keyBindingScenes)
                                (scene, t('scene.$scene'), true),
                            ],
                            _scene,
                            (value) => setState(() {
                              _scene = value;
                              _close();
                            }),
                          ),
                        ],
                      ),
                      SizedBox(height: tokens.space.sm),
                      Divider(height: 1, color: tokens.surfaces.panel.border),
                      SizedBox(height: tokens.space.sm),
                      _stageControls(index, size, secondary),
                      SizedBox(height: tokens.space.sm),
                      if (note != null) ...[
                        Text(
                          note,
                          key: const Key('key-bindings-state'),
                          style: secondary,
                        ),
                        SizedBox(height: tokens.space.sm),
                      ],
                    ],
                  ),
                ),
                if (!side) ...[
                  stage,
                  keyBindingsBetween(
                    (height) => setState(() => _between = height),
                    [
                      ...captions,
                      KeyBindingsSplitter(
                        open: _lowerOpen,
                        onToggle: () {
                          setState(() => _lowerOpen = !_lowerOpen);
                          unawaited(_remember('listOpen'));
                        },
                        onResize: (by) => setState(() {
                          _lowerHeight = to(by);
                          _chosen.add('listHeight');
                        }),
                        onSettled: () => unawaited(_remember('listHeight')),
                      ),
                    ],
                  ),
                ],
                KeyBindingsLower(
                  preview: side
                      ? SizedBox(
                          width: previewWidth,
                          child: Column(children: [stage, ...captions]),
                        )
                      : null,
                  selected: _action,
                  shortcuts: shortcuts,
                  folded: _foldedGroups,
                  toggle: (group) => setState(() {
                    if (!_foldedGroups.add(group)) _foldedGroups.remove(group);
                  }),
                  index: index,
                  snapshot: snapshot,
                  query: query,
                  scene: _scene,
                  device: switch (_device) {
                    'gamepad' => 'gamepad',
                    'stick' => 'joystick',
                    _ => 'keyboardMouse',
                  },
                  mouse: switch (_device) {
                    'keyboard' => false,
                    'mouse' => true,
                    _ => null,
                  },
                  instance: _device == 'stick' ? _stick : null,
                  onlyChanged: _onlyChanged,
                  blocked: blocking != null,
                  search: _search,
                  onSearch: () => setState(() {
                    _close();
                    if (_search.text.isNotEmpty) _lowerOpen = true;
                  }),
                  onOnlyChanged: (value) => setState(() {
                    _close();
                    _onlyChanged = value;
                  }),
                  onOpen: _openRow,

                  listHeight: _lowerOpen
                      ? ((side ? free : lower) - chrome).clamp(
                          80.0,
                          double.infinity,
                        )
                      : null,

                  onToolbarHeight: (h) => setState(() => _toolbar = h),
                  helpOpen: _helpOpen,
                  onHelp: () {
                    setState(() {
                      _helpOpen = !_helpOpen;
                      // The notes sit beside the list, so they bring it back.
                      if (_helpOpen) _lowerOpen = true;
                    });
                    if (_helpOpen) _chosen.add('listOpen');
                    unawaited(_remember('notesOpen'));
                  },
                ),
                OverlayPortal(
                  controller: _panel,
                  overlayChildBuilder: (_) => index == null || _selected.isEmpty
                      ? const SizedBox.shrink()
                      : KeyBindingsKeyPopover(
                          link: _anchor,
                          size: view.size,
                          keyToken: _selected,
                          unit: shownUnit,
                          child: KeyBindingsKeyPanel(
                            index: index,
                            keyToken: _selected,
                            layer: _layer,
                            scene: _scene,
                            shortcuts: shortcuts,
                            onClose: () => setState(_close),
                          ),
                        ),
                  child: const SizedBox.shrink(),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _header(
    AppStrings strings,
    String? version,
    KeyBindingsSnapshot? snapshot,
    TextStyle secondary,
  ) {
    final tokens = context.tokens;
    final onBack = widget.onBack;
    final small = secondary.copyWith(fontSize: 12);
    final names = switch (snapshot?.namesState) {
      'ok' => t('notice.playerNames'),
      'bundled' => t(
        'notice.bundledNames',
      ).replaceFirst('{version}', version ?? ''),
      _ => t('notice.ownNames'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onBack != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.quiet,
              onActivate: (_) => onBack(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StarBridgeIcon(
                    StarBridgeIconSemantic.back,
                    size: tokens.icons.small,
                  ),
                  SizedBox(width: tokens.space.xs),
                  Flexible(
                    child: Text(
                      strings.text('tools.back'),
                      overflow: TextOverflow.fade,
                      softWrap: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('title'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(t('description'), style: secondary),
                ],
              ),
            ),
            const SizedBox(width: 16),
            keyBindingsServer(t('detail.server'), _channel, _switchChannel),
            const SizedBox(width: 12),
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              controlKey: const Key('key-bindings-reload'),
              onActivate: _busy || widget.port == null ? null : (_) => _read(),
              child: Text(t(_busy ? 'reading' : 'reload')),
            ),
          ],
        ),
        // Shown while a choice exists even where nothing is listed, so it can be cleared.
        if (snapshot != null &&
            (snapshot.localizations.isNotEmpty ||
                _localization != null ||
                snapshot.localizationFallback)) ...[
          const SizedBox(height: 8),
          buildKeyBindingsNamesLanguage(
            context,
            snapshot: snapshot,
            style: small,
            localization: _localization,
            t: t,
            onSelected: (value) {
              setState(() => _localization = value.isEmpty ? null : value);
              unawaited(_remember('localization'));
              unawaited(_read());
            },
          ),
        ],
        const SizedBox(height: 8),
        Text(
          [
            if (version != null)
              t(
                'notice.full',
              ).replaceFirst('{version}', snapshot?.defaultsRelease ?? version)
            else
              t('notice.changedOnly'),
            if (version != null && _channel != 'LIVE') t('notice.otherVersion'),
            names,
            t('notice.refresh'),
          ].join(' '),
          key: const Key('key-bindings-notice'),
          style: small,
        ),
      ],
    );
  }

  Widget _stageControls(
    KeyBindingsIndex? index,
    KeyBindingsKeyboardSize size,
    TextStyle secondary,
  ) => keyBindingsStageControls(
    context,
    secondary: secondary,
    counts: index?.layerCounts(_scene) ?? const <String, int>{},
    device: _device,
    layer: _device == 'gamepad' ? _gamepadLayer : _layer,
    stick: _stick,
    size: size,
    manySideButtons: _manySideButtons,
    saveFailed: _saveFailed,
    onLayerChanged: (value) => setState(() {
      if (_device == 'gamepad') {
        _gamepadLayer = value;
      } else {
        _layer = value;
        if (_device == 'keyboard') _close();
      }
    }),
    onStickChanged: (value) => setState(() => _stick = value),
    onSizeChanged: (value) {
      setState(() {
        _size = value;
        _close();
      });
      unawaited(_remember('keyboard'));
    },
    onMouseStyleChanged: (many) {
      setState(() => _manySideButtons = many);
      unawaited(_remember('mouse'));
    },
  );

  Widget _stage(
    KeyBindingsIndex? index,
    KeyboardViewState view,
    double unit,
    String? blocking,
  ) {
    final tokens = context.tokens;
    final Widget stage = _device == 'keyboard'
        ? Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: KeyBindingsScaledKeyboard(
                size: view.size,
                unit: unit,
                builder: (unit) => KeyBindingsKeyboard(
                  index: index,
                  view: view,
                  unit: unit,
                  onKey: _openKey,
                  anchor: _anchor,
                ),
              ),
            ),
          )
        : KeyBindingsDeviceStage(
            device: switch (_device) {
              'mouse' => KeyBindingsDevice.mouse,
              'gamepad' => KeyBindingsDevice.gamepad,
              _ => KeyBindingsDevice.stick,
            },
            index: blocking == null ? index : null,
            scene: _scene,
            layer: _device == 'gamepad' ? _gamepadLayer : _layer,
            manySideButtons: _manySideButtons,
            stick: _stick,
            query: view.query,
            strings: AppStrings.of(context),
            onlyChanged: _onlyChanged,
          );
    if (blocking == null) return stage;
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(opacity: .3, child: IgnorePointer(child: stage)),
        Container(
          key: Key(_failed ? 'key-bindings-failed' : 'key-bindings-state'),
          constraints: const BoxConstraints(maxWidth: 480),
          padding: EdgeInsets.all(tokens.space.md),
          color: tokens.surfaces.panel.fill,
          child: Text(blocking, textAlign: TextAlign.center),
        ),
      ],
    );
  }
}
