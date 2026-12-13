import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_select_form_field.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'account_models.dart';
import 'account_module.dart';
import 'account_view_components.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import 'account_operation_motion.dart';

/// Account page card for language and time zone preferences.
class AccountProfilePreferencesCard extends StatefulWidget {
  const AccountProfilePreferencesCard({
    required this.projection,
    required this.module,
    super.key,
  });

  final AccountProjection projection;
  final AccountModule module;

  @override
  State<AccountProfilePreferencesCard> createState() =>
      _AccountProfilePreferencesCardState();
}

class _AccountProfilePreferencesCardState
    extends State<AccountProfilePreferencesCard> {
  String get _locale => widget.module.preferencesDraft.locale;
  String get _timeZone => widget.module.preferencesDraft.timeZone;

  @override
  void initState() {
    super.initState();
    widget.module.preferencesDraft.addListener(_draftChanged);
  }

  void _draftChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.module.preferencesDraft.removeListener(_draftChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final owner = widget.module;
    final editable = widget.projection.canEditPreferences;
    final localeValues = <String>{
      '',
      ...widget.projection.localeOptions,
      if (_locale.isNotEmpty) _locale,
    };
    final zones = <String, AccountTimeZoneOption>{
      for (final zone in widget.projection.timeZoneOptions) zone.value: zone,
    };
    if (_timeZone.isNotEmpty && !zones.containsKey(_timeZone)) {
      zones[_timeZone] = AccountTimeZoneOption(
        value: _timeZone,
        label: _timeZone,
        offset: '',
      );
    }
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AccountCardHeading(
            semantic: StarBridgeIconSemantic.profile,
            titleKey: 'account.preferences.title',
            bodyKey: 'account.preferences.body',
          ),
          SizedBox(height: tokens.space.lg),
          if (!widget.projection.supportsPreferenceWrite) ...[
            Text(strings.text('account.preferences.readOnly')),
            SizedBox(height: tokens.space.md),
          ],
          if (widget.projection.operation ==
              AccountOperation.savingPreferences) ...[
            Text(strings.text('account.preferences.authorizing')),
            SizedBox(height: tokens.space.md),
          ],
          if (widget.projection.profileFreshness ==
              AccountProfileFreshness.cached) ...[
            AccountInlineNotice(
              icon: StarBridgeIconSemantic.cache,
              textKey: 'account.preferences.cachedReadOnly',
              color: tokens.colors.warning,
              background: tokens.colors.warningSoft,
            ),
            SizedBox(height: tokens.space.md),
          ],
          StarBridgeSelectFormField<String>(
            identity: 'account-locale',
            controlKey: const Key('account-locale-control'),
            key: const Key('account-locale-field'),
            initialValue: _locale,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: strings.text('account.preferences.locale'),
            ),
            items: localeValues
                .map(
                  (value) => DropdownMenuItem(
                    value: value,
                    child: Text(
                      _localeLabel(strings, value),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(growable: false),
            onChanged: editable
                ? (value) =>
                      widget.module.preferencesDraft.setLocale(value ?? '')
                : null,
          ),
          SizedBox(height: tokens.space.md),
          StarBridgeSelectFormField<String>(
            identity: 'account-time-zone',
            controlKey: const Key('account-time-zone-control'),
            key: const Key('account-time-zone-field'),
            initialValue: _timeZone,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: strings.text('account.preferences.timeZone'),
            ),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(strings.text('account.value.notSet')),
              ),
              ...zones.values.map(
                (zone) => DropdownMenuItem(
                  value: zone.value,
                  child: Text(
                    zone.offset.isEmpty
                        ? zone.label
                        : '(${zone.offset}) ${zone.label}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            onChanged: editable
                ? (value) =>
                      widget.module.preferencesDraft.setTimeZone(value ?? '')
                : null,
          ),
          SizedBox(height: tokens.space.lg),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: StarBridgeActionButton(
              // Quiet until there is something to save (D511).
              kind: widget.module.preferencesDraft.hasChanges
                  ? StarBridgeActionKind.primary
                  : StarBridgeActionKind.secondary,
              controlKey: const Key('account-save-preferences'),
              onActivate: editable
                  ? (source) {
                      if (!mounted ||
                          !identical(owner, widget.module) ||
                          !owner.projection.value.canEditPreferences) {
                        return;
                      }
                      unawaited(
                        runAccountMotionCommand(
                          owner,
                          AccountOperation.savingPreferences,
                          source,
                          () => owner.savePreferences(
                            locale: _locale.isEmpty ? null : _locale,
                            timeZone: _timeZone.isEmpty ? null : _timeZone,
                          ),
                        ),
                      );
                    }
                  : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  widget.projection.operation ==
                          AccountOperation.savingPreferences
                      ? SizedBox.square(
                          dimension: 16,
                          child: AccountOperationWaiting(module: owner),
                        )
                      : StarBridgeIcon(StarBridgeIconSemantic.save),
                  SizedBox(width: tokens.space.xs),
                  Flexible(
                    child: Text(
                      strings.text(
                        widget.projection.operation ==
                                AccountOperation.savingPreferences
                            ? 'account.preferences.saving'
                            : 'account.preferences.save',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.module.preferencesDraft.hasChanges) ...[
            SizedBox(height: tokens.space.sm),
            Text(
              strings.text('account.preferences.draft'),
              key: const Key('account-preferences-unsaved'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: StarBridgeActionButton(
                kind: StarBridgeActionKind.quiet,
                controlKey: const Key('account-preferences-discard'),
                onActivate: widget.projection.isBusy
                    ? null
                    : (_) {
                        if (!mounted ||
                            !identical(owner, widget.module) ||
                            owner.projection.value.isBusy) {
                          return;
                        }
                        owner.preferencesDraft.discard();
                      },
                child: Text(strings.text('account.preferences.discard')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _localeLabel(AppStrings strings, String value) {
    return switch (value) {
      '' => strings.text('account.value.notSet'),
      'zh-CN' => strings.text('account.locale.zhCN'),
      'en-US' => strings.text('account.locale.enUS'),
      _ => value,
    };
  }
}
