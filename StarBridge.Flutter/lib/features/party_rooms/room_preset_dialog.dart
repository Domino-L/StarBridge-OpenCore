import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';

import 'room_preset_choices.dart';

import 'room_action_dialogs.dart';
import 'room_chat_module.dart';
import 'room_preset_port.dart';
import '../overlay_settings/overlay_preset_inspection_port.dart';
import '../overlay_settings/overlay_preset_import_preview.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';

Future<void> roomPresetDialog(
  BuildContext context,
  RoomChatModule module, {
  RoomChatMessage? message,
  InteractionSource? source,
}) async {
  if (!module.presetsAvailable) return;
  final revision = module.contextRevision;
  final result = await showStarBridgeDialog<String>(
    context,
    source: source,
    barrierDismissible: false,
    builder: (_) => _PresetDialog(
      module: module,
      message: message,
      contextRevision: revision,
    ),
  );
  if (context.mounted && result != null && message != null) {
    ScaffoldMessenger.of(context).showSnackBar(
      starBridgeTimedSnackBar(
        tone: ActionTone.success,
        content: Text('${roomActionText(context, 'presetImported')} $result'),
      ),
    );
  }
}

class _PresetDialog extends StatefulWidget {
  const _PresetDialog({
    required this.module,
    required this.contextRevision,
    this.message,
  });
  final RoomChatModule module;
  final int contextRevision;
  final RoomChatMessage? message;
  @override
  State<_PresetDialog> createState() => _PresetDialogState();
}

class _PresetDialogState extends State<_PresetDialog> {
  int get _context => widget.contextRevision;
  late final _catalog = widget.module.presets!.readPresets();
  bool _busy = false, _closing = false;
  String? _error;
  ModalRoute<dynamic>? _route, _inspectionRoute;
  @override
  void initState() {
    super.initState();
    widget.module.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  void _changed() {
    if (!mounted || _closing || widget.module.isCurrentContext(_context)) {
      return;
    }
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Context loss invalidates this flow, not whichever route is on top.
      for (final route in [_inspectionRoute, _route]) {
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      }
    });
  }

  @override
  void dispose() {
    widget.module.removeListener(_changed);
    super.dispose();
  }

  Future<void> _act(
    RoomPresetCatalog catalog,
    InteractionSource source, {
    RoomPresetChoice? choice,
  }) async {
    if (_busy || !widget.module.isCurrentContext(_context)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var writeStarted = false;
    try {
      final String? result;
      if (widget.message case final message?) {
        final inspector = widget.module.presets;
        if (inspector is OverlayPresetInspectionPort) {
          final preview = await (inspector as OverlayPresetInspectionPort)
              .inspectPreset(
                message.attachment!['overlayPresetPackage'] as String,
                catalog.revision,
              );
          if (!mounted ||
              _closing ||
              !widget.module.isCurrentContext(_context)) {
            return;
          }
          final confirmed = await showStarBridgeDialog<bool>(
            context,
            source: source,
            builder: (previewContext) {
              _inspectionRoute = ModalRoute.of(previewContext);
              return OverlayPresetImportPreview(
                name: preview.name,
                settings: preview.settings,
                layout: preview.layout,
                currentSettings: null,
                sources: preview.sources,
                removedOrganizationBindings:
                    preview.removedOrganizationBindings,
                onConfirmSource: (value) => source = value,
              );
            },
          );
          _inspectionRoute = null;
          if (!mounted ||
              _closing ||
              !widget.module.isCurrentContext(_context) ||
              confirmed != true) {
            return;
          }
        }
        writeStarted = true;
        result = await widget.module.importPreset(
          message,
          catalog.revision,
          _context,
        );
      } else {
        result =
            await widget.module.preparePreset(
              choice!,
              catalog.revision,
              _context,
            )
            ? ''
            : null;
      }
      if (!mounted || _closing) return;
      if (result != null) {
        dismissStarBridgeDialog(context, source: source, result: result);
        return;
      }
      setState(() => _error = widget.module.error ?? 'contextChanged');
    } on Object {
      if (mounted) {
        setState(
          () => _error = widget.message == null || !writeStarted
              ? 'unavailable'
              : 'presetImportUnknown',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => roomActionText(context, key);
    if (!widget.module.isCurrentContext(_context)) {
      return AlertDialog(
        content: Text(t('contextChanged')),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: (source) =>
                dismissStarBridgeDialog(context, source: source),
            child: Text(t('cancel')),
          ),
        ],
      );
    }
    final importing = widget.message != null;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(t(importing ? 'importPreset' : 'sharePreset')),
        content: SizedBox(
          width: 420,
          child: FutureBuilder<RoomPresetCatalog>(
            future: _catalog,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                  t(
                    snapshot.error is RoomChatFailure
                        ? (snapshot.error as RoomChatFailure).code
                        : 'unavailable',
                  ),
                );
              }
              final catalog = snapshot.data;
              if (catalog == null) return const LinearProgressIndicator();
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(t(importing ? 'importPresetHint' : 'sharePresetHint')),
                    const SizedBox(height: 12),
                    if (importing) ...[
                      Text(
                        widget.message!.attachment?['title'] as String? ?? '',
                      ),
                      const SizedBox(height: 12),
                      StarBridgeActionButton(
                        kind: StarBridgeActionKind.primary,
                        onActivate: _busy || _error != null
                            ? null
                            : (source) => _act(catalog, source),
                        child: Text(t(_busy ? 'working' : 'importPreset')),
                      ),
                    ] else if (catalog.presets.isEmpty)
                      Text(t('noPresets'))
                    else
                      RoomPresetChoices(
                        choices: catalog.presets,
                        enabled: !_busy,
                        onSelected: (choice, source) =>
                            _act(catalog, source, choice: choice),
                      ),
                    if (_busy) const LinearProgressIndicator(),
                    if (_error != null) Text(t(_error!)),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            onActivate: _busy
                ? null
                : (source) => dismissStarBridgeDialog(context, source: source),
            child: Text(t('cancel')),
          ),
        ],
      ),
    );
  }
}
