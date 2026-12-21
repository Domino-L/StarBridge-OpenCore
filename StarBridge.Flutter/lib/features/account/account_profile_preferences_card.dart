import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_compact_select.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/time_zone_label.dart';
import '../settings/v2/settings_layout.dart';
import 'account_models.dart';
import 'account_module.dart';
import 'account_operation_motion.dart';

/// Display a selection optimistically only while its command is in flight.
/// The next projection owns the result, including refusals and cancellation.
class AccountProfilePreferencesCard extends StatefulWidget {
  const AccountProfilePreferencesCard({
    required this.projection,
    required this.module,
    this.message,
    super.key,
  });

  final AccountProjection projection;
  final AccountModule module;
  final Widget? message;

  @override
  State<AccountProfilePreferencesCard> createState() =>
      _AccountProfilePreferencesCardState();
}

class _AccountProfilePreferencesCardState
    extends State<AccountProfilePreferencesCard> {
  String? _pendingLocale;
  String? _pendingZone;

  void _select(
    String value,
    InteractionSource source, {
    required bool language,
  }) {
    if (!mounted) return;
    final owner = widget.module;
    final current = owner.projection.value;
    if (!current.canEditPreferences ||
        current.generation != widget.projection.generation) {
      return;
    }
    final profile = current.profile!;
    final previous = language ? profile.locale : profile.timeZone;
    if (value == (previous ?? '')) return;
    final selected = value.isEmpty ? null : value;
    // Only the changed field may differ from the latest confirmed snapshot.
    _pendingLocale = language ? value : null;
    _pendingZone = language ? null : value;
    unawaited(
      runAccountMotionCommand(
        owner,
        AccountOperation.savingPreferences,
        source,
        () => owner.savePreferences(
          locale: language ? selected : profile.locale,
          timeZone: language ? profile.timeZone : selected,
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(AccountProfilePreferencesCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.projection.operation != AccountOperation.savingPreferences) {
      _pendingLocale = _pendingZone = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final projection = widget.projection;
    final saving = projection.operation == AccountOperation.savingPreferences;
    final locale =
        (saving ? _pendingLocale : null) ?? projection.profile?.locale ?? '';
    final zone =
        (saving ? _pendingZone : null) ?? projection.profile?.timeZone ?? '';
    final locales = {'', ...projection.localeOptions, locale};
    final zones = {
      for (final entry in projection.timeZoneOptions) entry.value: entry,
    };
    final unset = strings.text('account.value.notSet');
    final language = strings.text('account.preferences.locale');
    final timeZone = strings.text('account.preferences.timeZone');
    final editable = projection.canEditPreferences;
    // Limit the closed menu to its row, including long host-supplied labels.
    Widget compact(StarBridgeCompactSelect<String> select) => ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 168, maxWidth: 310),
      child: IntrinsicWidth(stepWidth: 16, child: select),
    );
    return SettingsGroup(
      title: strings.text('account.preferences.title'),
      footnote: strings.text('account.preferences.body'),
      rows: [
        SettingsRow(
          id: 'account-locale-control',
          title: language,
          trailing: compact(
            StarBridgeCompactSelect<String>(
              isExpanded: true,
              selectedMaxLines: 1,
              selectedOverflow: TextOverflow.ellipsis,
              identity: 'account-locale',
              semanticLabel: language,
              controlKey: const Key('account-locale-control'),
              key: const Key('account-locale-field'),
              value: locale,
              options: [
                for (final code in locales)
                  StarBridgeSelectOption(
                    value: code,
                    label: switch (code) {
                      '' => unset,
                      'zh-CN' => strings.text('account.locale.zhCN'),
                      'zh-TW' => strings.text('account.locale.zhTW'),
                      'en-US' => strings.text('account.locale.enUS'),
                      _ => code,
                    },
                  ),
              ],
              onSelected: editable
                  ? (v, source) => _select(v, source, language: true)
                  : null,
            ),
          ),
        ),
        SettingsRow(
          id: 'account-time-zone-control',
          title: timeZone,
          trailing: compact(
            StarBridgeCompactSelect<String>(
              isExpanded: true,
              selectedMaxLines: 1,
              selectedOverflow: TextOverflow.ellipsis,
              identity: 'account-time-zone',
              semanticLabel: timeZone,
              controlKey: const Key('account-time-zone-control'),
              key: const Key('account-time-zone-field'),
              value: zone,
              options: [
                for (final id in {'', ...zones.keys, zone})
                  StarBridgeSelectOption(
                    value: id,
                    label: id.isEmpty
                        ? unset
                        : _zoneLabel(context, id, zones[id]),
                  ),
              ],
              onSelected: editable
                  ? (v, source) => _select(v, source, language: false)
                  : null,
            ),
          ),
        ),
        if (saving)
          SettingsRow(
            key: const Key('account-preferences-pending'),
            title: strings.text('account.preferences.saving'),
            hint: strings.text('account.preferences.authorizing'),
            below: AccountOperationWaiting(module: widget.module),
          ),
        if (widget.message case final message?)
          SettingsGroupNote(child: message),
        if (!projection.supportsPreferenceWrite)
          SettingsRow(title: strings.text('account.preferences.readOnly')),
        if (projection.profileFreshness == AccountProfileFreshness.cached)
          Padding(
            padding: EdgeInsets.all(context.tokens.space.md),
            child: Text(
              strings.text('account.preferences.cachedReadOnly'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: context.tokens.colors.warning),
            ),
          ),
      ],
    );
  }

  String _zoneLabel(
    BuildContext context,
    String id,
    AccountTimeZoneOption? zone,
  ) {
    final name = timeZoneLabel(context, id, fallback: zone?.label);
    final offset = zone?.offset ?? '';
    return offset.isEmpty ? name : '($offset) $name';
  }
}
