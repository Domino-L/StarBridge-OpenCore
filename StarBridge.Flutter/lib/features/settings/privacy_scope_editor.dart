import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'v2/settings_layout.dart';

enum PrivacyScopeTone { room, officialFleet, organization }

@immutable
final class PrivacyFieldChoice {
  const PrivacyFieldChoice({
    required this.id,
    required this.icon,
    required this.label,
    required this.description,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final String id;
  final StarBridgeIconSemantic icon;
  final String label;
  final String description;
  final bool selected;
  final bool enabled;
  final ValueChanged<bool> onChanged;
}

@immutable
final class PrivacyAudienceChoice {
  const PrivacyAudienceChoice({
    required this.id,
    required this.label,
    required this.description,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
  });

  final String id;
  final String label;
  final String description;
  final bool selected;
  final bool enabled;
  final ValueChanged<bool> onChanged;
}

/// The audience switches of one scope, as settings v2 rows.
class PrivacyAudienceEditor extends StatelessWidget {
  const PrivacyAudienceEditor({
    required this.scopeKey,
    required this.label,
    required this.choices,
    super.key,
  });
  final String scopeKey;
  final String label;
  final List<PrivacyAudienceChoice> choices;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final choice in choices)
        SettingsRow(
          key: Key('privacy-scope-$scopeKey-audience-${choice.id}'),
          title: choice.label,
          hint: choice.description,
          enabled: choice.enabled,
          trailing: StarBridgeSwitch(
            controlKey: Key('privacy-scope-$scopeKey-checkbox-${choice.id}'),
            label: choice.label,
            value: choice.selected,
            onChanged: choice.enabled ? choice.onChanged : null,
          ),
        ),
    ],
  );
}

/// One sharing scope in settings v2 grammar: the audience switch in its own
/// group, then one checkbox row per field. No icon header, no tinted card.
class PrivacyScopeEditor extends StatelessWidget {
  const PrivacyScopeEditor({
    required this.scopeKey,
    required this.tone,
    required this.icon,
    required this.title,
    required this.description,
    required this.fieldsLabel,
    required this.fields,
    this.badge,
    this.status,
    this.statusPending = false,
    this.audience,
    this.leading,
    super.key,
  });
  final String scopeKey;
  final PrivacyScopeTone tone;
  final StarBridgeIconSemantic icon;
  final String title;
  final String description;
  final String fieldsLabel;
  final List<PrivacyFieldChoice> fields;
  final String? badge;
  final String? status;
  final bool statusPending;
  final Widget? audience;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final footnote = status == null ? description : '$status · $description';
    // Without an audience switch an empty group would draw nothing, losing
    // the title and the unavailable reason: they head the fields instead.
    final alone = audience == null;
    return Column(
      key: Key('privacy-scope-$scopeKey'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!alone) ...[
          SettingsGroup(
            title: title,
            footnote: footnote,
            footnoteWarning: statusPending,
            rows: [?audience],
          ),
          SizedBox(height: tokens.space.lg),
        ],
        SettingsGroup(
          title: alone ? title : fieldsLabel,
          footnote: alone ? footnote : null,
          footnoteWarning: alone && statusPending,
          rows: [
            for (final field in fields)
              SettingsRow(
                key: Key('privacy-scope-$scopeKey-field-${field.id}'),
                title: field.label,
                enabled: field.enabled,
                trailing: SizedBox(
                  width: 32,
                  child: StarBridgeCheckboxTile(
                    controlKey: Key(
                      'privacy-scope-$scopeKey-switch-${field.id}',
                    ),
                    label: field.label,
                    value: field.selected,
                    rowBuilder: (control) => control,
                    onChanged: field.enabled ? field.onChanged : null,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
