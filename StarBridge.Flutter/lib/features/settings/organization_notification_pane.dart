import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../common/organization_settings_surface.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_owner.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'bridge_notification_sources.dart';
import 'help_support_action.dart';
import 'notification_settings_models.dart';
import 'notification_settings_sources.dart';
import 'notification_organization_options.dart';
import 'notification_organization_controls.dart';
import 'notification_organization_preset.dart';
import 'organization_notification_leave_guard.dart';

/// Which notification source is this organization's. A community is matched
/// by the code the Host reports, never by its name: two can share a name.
NotificationSourceRule? organizationNotificationRule(
  NotificationSourcesValue value,
  String? communityCode,
) {
  for (final rule in value.sources) {
    if (communityCode == null
        ? rule.kind == NotificationSourceKind.officialFleet
        : rule.kind == NotificationSourceKind.community &&
              rule.organizationCode?.toLowerCase() ==
                  communityCode.toLowerCase()) {
      return rule;
    }
  }
  return null;
}

/// One organization's notification choice on its own settings page, through
/// the same Host editor as the notification settings page. A save holds every
/// other source's mode as read. [communityCode] is null for the main fleet. The
/// page around it scrolls.
class OrganizationNotificationPane extends StatefulWidget {
  const OrganizationNotificationPane({
    required this.create,
    this.communityCode,
    this.mainFleet = false,
    super.key,
  });

  final NotificationSourcesPort Function() create;
  final String? communityCode;
  final bool mainFleet;

  @override
  OrganizationNotificationPaneState createState() =>
      OrganizationNotificationPaneState();
}

class OrganizationNotificationPaneState
    extends State<OrganizationNotificationPane> {
  late final NotificationSourcesPort _port = widget.create();
  late final StreamSubscription<void> _invalidations;
  NotificationSourcesValue? _value;
  bool _failed = false, _saving = false, _saveFailed = false;
  int _epoch = 0;
  NotificationOrganizationOptions? _draftOptions;
  NotificationSourceMode? _draftMode;
  StarBridgeDialogRoute<bool>? _draftLeaveRoute;
  Future<NotificationSourcesValue> Function()? _pendingWrite;
  bool _pendingClearsOptions = false;
  late final VoidCallback _removeLeaveGuard;
  Future<bool>? _pendingLeave;
  StarBridgeDialogRoute<String>? _leaveRoute;

  bool get _frozen => _saving || _pendingWrite != null;

  @override
  void initState() {
    super.initState();
    _removeLeaveGuard = registerOrganizationNotificationLeaveGuard(
      confirmLeave,
    );
    _invalidations = _port.invalidations.listen((_) => unawaited(_read()));
    unawaited(_read());
  }

  @override
  void didUpdateWidget(OrganizationNotificationPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.communityCode != widget.communityCode) unawaited(_read());
  }

  @override
  void dispose() {
    _epoch++;
    _removeLeaveGuard();
    retireStarBridgeDialog(_leaveRoute);
    retireStarBridgeDialog(_draftLeaveRoute);
    _draftLeaveRoute = null;
    unawaited(_invalidations.cancel());
    _port.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final epoch = ++_epoch;
    retireStarBridgeDialog(_leaveRoute);
    retireStarBridgeDialog(_draftLeaveRoute);
    _draftLeaveRoute = null;
    _leaveRoute = null;
    _pendingLeave = null;
    setState(() {
      _failed = false;
      _saveFailed = false;
      _saving = false;
      _value = null;
      _draftOptions = null;
      _draftMode = null;
      _pendingWrite = null;
    });
    try {
      final value = await _port.read();
      if (mounted && epoch == _epoch) setState(() => _value = value);
    } on Object {
      if (mounted && epoch == _epoch) setState(() => _failed = true);
    }
  }

  Future<void> _saveOptions(
    NotificationSourcesValue value,
    NotificationSourceRule rule,
  ) async {
    if (_frozen || !identical(value, _value)) return;
    final port = _port, options = _draftOptions;
    if (widget.mainFleet) {
      final modes = {...value.modes, rule.sourceRef: _draftMode ?? rule.mode};
      if (_changedCount(rule) == 0 || options?.valid == false) return;
      await _submit(
        () =>
            port is OrganizationNotificationSourcesPort &&
                value.supportsOrganizationOptions &&
                options != null &&
                options != rule.organizationOptions
            ? port.saveOrganizationOptions(value, modes, {
                rule.sourceRef: options,
              })
            : port.save(value, modes),
        clearOptions: true,
      );
      return;
    }
    if (port is! OrganizationNotificationSourcesPort ||
        _changedCount(rule) == 0 ||
        options?.valid == false) {
      return;
    }
    final modes = {...value.modes, rule.sourceRef: _draftMode ?? rule.mode};
    await _submit(
      () => port.saveOrganizationOptions(value, modes, {
        rule.sourceRef: ?options,
      }),
      clearOptions: true,
    );
  }

  void _draft(
    NotificationSourcesValue value,
    NotificationSourceRule rule,
    OrganizationChoice next,
  ) {
    if (_frozen || !identical(value, _value)) return;
    setState(() {
      // Back to what is saved means there is nothing left to save.
      _draftMode = next.mode == rule.mode ? null : next.mode;
      _draftOptions = next.options == rule.organizationOptions
          ? null
          : next.options;
    });
  }

  // A community's reminder choice takes effect at once, as its mode always
  // did; switch and time edits still wait for the save button.
  Future<void> _choosePreset(
    NotificationSourcesValue value,
    NotificationSourceRule rule,
    OrganizationChoice chosen,
  ) async {
    final port = _port;
    if (_frozen ||
        !identical(value, _value) ||
        port is! OrganizationNotificationSourcesPort) {
      return;
    }
    final fleet = widget.communityCode == null;
    final next = applyOrganizationPreset(
      (mode: rule.mode, options: rule.organizationOptions),
      organizationPreset(chosen, fleet: fleet),
      fleet: fleet,
    );
    // Unsaved quiet hours stay a draft; the choice replaces unsaved switches.
    final draft = _draftOptions;
    final pending = draft == null
        ? null
        : next.options.copyWith(
            quietEnabled: draft.quietEnabled,
            startMinute: draft.startMinute,
            endMinute: draft.endMinute,
          );
    void settle() {
      _draftMode = null;
      _draftOptions = pending == next.options ? null : pending;
    }

    if (next.mode == rule.mode && next.options == rule.organizationOptions) {
      setState(settle);
      return;
    }
    final modes = {...value.modes, rule.sourceRef: next.mode};
    await _submit(() async {
      final saved = next.options == rule.organizationOptions
          ? await port.save(value, modes)
          : await port.saveOrganizationOptions(value, modes, {
              rule.sourceRef: next.options,
            });
      if (mounted && identical(value, _value)) settle();
      return saved;
    });
  }

  Future<bool> _save(
    NotificationSourcesValue value,
    NotificationSourceRule rule,
    NotificationSourceMode mode,
  ) async {
    if (_frozen || !identical(value, _value)) return false;
    return _submit(
      () => _port.save(value, {...value.modes, rule.sourceRef: mode}),
    );
  }

  Future<bool> _submit(
    Future<NotificationSourcesValue> Function() write, {
    bool clearOptions = false,
  }) async {
    if (_saving) return false;
    final epoch = ++_epoch;
    setState(() {
      _saving = true;
      _pendingWrite = write;
      _pendingClearsOptions = clearOptions;
    });
    try {
      // Retain the original lease and payload. The Bridge's signature cache
      // then reuses the original operationId on an explicit retry.
      final saved = await write();
      if (!mounted || epoch != _epoch) return false;
      setState(() {
        _value = saved;
        _saving = false;
        _saveFailed = false;
        _pendingWrite = null;
        if (clearOptions) {
          _draftOptions = null;
          _draftMode = null;
        }
      });
      return true;
    } catch (error) {
      if (!mounted || epoch != _epoch) return false;
      setState(() {
        _saving = false;
        _saveFailed = true;
        // Only a definite non-write permits a new edit/operation. Missing or
        // malformed receipts and transport failures remain unresolved.
        if (error is BridgeRemoteException &&
            error.code == 'notificationPolicies.save_failed') {
          _pendingWrite = null;
        }
      });
      return false;
    }
  }

  Future<bool> _retryWrite() {
    final write = _pendingWrite;
    if (write == null || _saving) return Future.value(false);
    return _submit(write, clearOptions: _pendingClearsOptions);
  }

  Future<bool> confirmLeave() {
    final pending = _pendingLeave;
    if (pending != null) return pending;
    late final Future<bool> request;
    request = _askLeave().whenComplete(() {
      if (identical(_pendingLeave, request)) _pendingLeave = null;
    });
    _pendingLeave = request;
    return request;
  }

  String _copy(String cn, String tw, String en) {
    final locale = AppStrings.of(context).locale;
    if (locale.languageCode != 'zh') return en;
    return locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK'
        ? tw
        : cn;
  }

  Future<bool> _askLeave() async {
    if (!mounted || _saving) return false;
    if (_pendingWrite == null) {
      final value = _value;
      final rule = value == null
          ? null
          : organizationNotificationRule(value, widget.communityCode);
      if (rule == null || _changedCount(rule) == 0) {
        return true;
      }
      return _askDiscardDraft(rule);
    }
    final epoch = _epoch;
    StarBridgeDialogRoute<String>? route;
    bool current() => mounted && epoch == _epoch && _pendingWrite != null;
    final choice = await showStarBridgeDialog<String>(
      context,
      barrierDismissible: false,
      onRouteCreated: (value) {
        route = value;
        _leaveRoute = value;
      },
      builder: (dialogContext) => StarBridgeDialogOwnerGuard(
        isCurrent: current,
        child: AlertDialog(
          key: const Key('organization-notification-leave-dialog'),
          title: Text(_copy('保存结果尚未确认', '儲存結果尚未確認', 'Save result unconfirmed')),
          content: Text(
            _copy(
              '请重试原操作，或放弃本次更改后离开。放弃不会撤销可能已保存的设置。',
              '請重試原操作，或放棄本次變更後離開。放棄不會撤銷可能已儲存的設定。',
              'Retry the original operation, or discard these changes to leave. Discarding will not undo settings that may already have been saved.',
            ),
          ),
          actions: [
            for (final action in ['stay', 'discard', 'retry'])
              HelpSupportAction(
                controlKey: Key('organization-notification-leave-$action'),
                onActivate: (source) {
                  if (!current()) return;
                  dismissStarBridgeDialog(
                    dialogContext,
                    source: source,
                    result: action,
                  );
                },
                child: Text(
                  action == 'stay'
                      ? _copy('留在此页', '留在此頁', 'Stay on this page')
                      : AppStrings.of(context).text('privacy.local.$action'),
                ),
              ),
          ],
        ),
      ),
    );
    if (identical(_leaveRoute, route)) _leaveRoute = null;
    if (!current()) return false;
    if (choice == 'retry') return _retryWrite();
    if (choice == 'discard') {
      await _read();
      return mounted;
    }
    return false;
  }

  int _changedCount(NotificationSourceRule rule) {
    final saved = rule.organizationOptions;
    final draft = _draftOptions ?? saved;
    return [
      _draftMode != null && _draftMode != rule.mode,
      draft.announcement != saved.announcement,
      draft.chat != saved.chat,
      draft.tasks != saved.tasks,
      draft.quietEnabled != saved.quietEnabled ||
          draft.startMinute != saved.startMinute ||
          draft.endMinute != saved.endMinute,
    ].where((changed) => changed).length;
  }

  void _discardDraft() => setState(() {
    _draftMode = null;
    _draftOptions = null;
    _saveFailed = false;
  });

  Future<bool> _askDiscardDraft(NotificationSourceRule rule) async {
    final epoch = _epoch;
    bool current() => mounted && epoch == _epoch && _changedCount(rule) > 0;
    final strings = AppStrings.of(context);
    final discard = await showStarBridgeDialog<bool>(
      context,
      onRouteCreated: (route) => _draftLeaveRoute = route,
      builder: (dialogContext) => StarBridgeDialogOwnerGuard(
        isCurrent: current,
        child: AlertDialog(
          key: const Key('organization-notification-draft-leave'),
          title: Text(
            strings
                .text('settings.notification.organization.fleet.pendingChanges')
                .replaceAll('{count}', '${_changedCount(rule)}'),
          ),
          actions: [
            for (final choice in [false, true])
              HelpSupportAction(
                controlKey: ValueKey(
                  'organization-notification-draft-leave-$choice',
                ),
                onActivate: (source) {
                  if (current()) {
                    dismissStarBridgeDialog(
                      dialogContext,
                      source: source,
                      result: choice,
                    );
                  }
                },
                child: Text(
                  strings.text(
                    choice
                        ? 'settings.notification.organization.fleet.discard'
                        : 'settings.notification.organization.fleet.stay',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    _draftLeaveRoute = null;
    if (discard != true || !current()) return false;
    _discardDraft();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final value = _value;
    if (_failed) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              strings.text(
                widget.mainFleet
                    ? 'settings.notification.organization.fleet.readFailed'
                    : 'settings.notification.sources.title',
              ),
            ),
            const SizedBox(height: 12),
            HelpSupportAction(
              controlKey: const Key('organization-notification-retry'),
              kind: StarBridgeActionKind.secondary,
              onActivate: (_) => _read(),
              child: Text(
                strings.text(
                  widget.mainFleet
                      ? 'settings.notification.organization.fleet.reload'
                      : 'privacy.local.retry',
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (value == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final rule = organizationNotificationRule(value, widget.communityCode);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.mainFleet)
          OrganizationSettingsHeading(
            strings.text('settings.notification.organization.fleet.title'),
            strings.text(
              'settings.notification.organization.fleet.description',
            ),
          )
        else ...[
          Text(
            strings.text('settings.notification.organization.description'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
        ],
        if (rule == null)
          Text(strings.text('settings.notification.sources.empty.title'))
        else ...[
          NotificationSourceRuleRow(
            rule: rule,
            preset:
                value.supportsOrganizationOptions &&
                    _port is OrganizationNotificationSourcesPort
                ? NotificationOrganizationPresetSelector(
                    sourceRef: rule.sourceRef,
                    fleet: widget.communityCode == null,
                    choice: (
                      mode: _draftMode ?? rule.mode,
                      options: _draftOptions ?? rule.organizationOptions,
                    ),
                    onChanged: _frozen
                        ? null
                        : (next) => widget.mainFleet
                              ? _draft(value, rule, next)
                              : _choosePreset(value, rule, next),
                  )
                : null,
            enabled: !_frozen,
            mainFleet: widget.mainFleet,
            selectedMode: _draftMode,
            onChanged: (mode) async {
              if (!widget.mainFleet) return _save(value, rule, mode);
              if (_frozen || !identical(value, _value)) return false;
              setState(() => _draftMode = mode);
              return true;
            },
          ),
          if (value.supportsOrganizationOptions &&
              _port is OrganizationNotificationSourcesPort) ...[
            NotificationOrganizationControls(
              key: ValueKey(rule.sourceRef),
              sourceRef: rule.sourceRef,
              official: widget.communityCode == null,
              mainFleet: widget.mainFleet,
              mode: _draftMode ?? rule.mode,
              value: _draftOptions ?? rule.organizationOptions,
              enabled: !_frozen,
              onChanged: (next) => _draft(value, rule, next),
            ),
            if (!widget.mainFleet) const SizedBox(height: 16),
            if (!widget.mainFleet)
              HelpSupportAction(
                controlKey: const Key('organization-notification-save-options'),
                kind: StarBridgeActionKind.primary,
                onActivate:
                    !_frozen &&
                        _changedCount(rule) > 0 &&
                        _draftOptions?.valid != false
                    ? (_) => _saveOptions(value, rule)
                    : null,
                child: Text(
                  strings.text('settings.notification.organization.save'),
                ),
              ),
          ] else ...[
            const SizedBox(height: 12),
            Text(strings.text('settings.notification.organization.upgrade')),
          ],
        ],
        if (_saveFailed) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _pendingWrite == null
                  ? strings.text('settings.notification.error.writeFailed')
                  : _copy(
                      '保存结果尚未确认。请重试原操作或放弃本次更改。',
                      '儲存結果尚未確認。請重試原操作或放棄本次變更。',
                      'The save result is unconfirmed. Retry the original operation or discard these changes.',
                    ),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          if (_pendingWrite != null) ...[
            HelpSupportAction(
              controlKey: const Key('organization-notification-retry-write'),
              onActivate: !_saving ? (_) => _retryWrite() : null,
              child: Text(strings.text('privacy.local.retry')),
            ),
            HelpSupportAction(
              controlKey: const Key('organization-notification-discard-write'),
              onActivate: !_saving ? (_) => _read() : null,
              child: Text(strings.text('privacy.local.discard')),
            ),
          ],
        ],
      ],
    );
    const key = Key('organization-notification-pane');
    if (!widget.mainFleet) {
      return Padding(key: key, padding: const EdgeInsets.all(24), child: body);
    }
    final count = rule == null ? 0 : _changedCount(rule);
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: SingleChildScrollView(child: body)),
        if (rule != null && count > 0)
          OrganizationSettingsSaveBar(
            message: strings
                .text('settings.notification.organization.fleet.pendingChanges')
                .replaceAll('{count}', '$count'),
            discardLabel: strings.text(
              'settings.notification.organization.fleet.discard',
            ),
            saveLabel: strings.text(
              'settings.notification.organization.fleet.save',
            ),
            discardKey: const Key('organization-notification-discard-options'),
            saveKey: const Key('organization-notification-save-options'),
            onDiscard: _frozen ? null : _discardDraft,
            onSave: _frozen || _draftOptions?.valid == false
                ? null
                : () => _saveOptions(value, rule),
          ),
      ],
    );
  }
}
