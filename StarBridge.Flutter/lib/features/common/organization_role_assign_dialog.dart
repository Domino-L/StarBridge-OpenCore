import '../../design_system/icons/standard_icon.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'management_member_copy.dart';
import 'organization_member_row.dart';

class OrganizationRoleOption {
  const OrganizationRoleOption(
    this.id,
    this.name,
    this.color, {
    this.reason,
    this.note,
    this.partialDrop,
  });
  final String id, name;
  final Color? color;
  final String? reason, note, partialDrop;
}

/// Shared body. Each host keeps its original confirmation and write lifecycle.
class OrganizationRoleAssignDialog extends StatelessWidget {
  const OrganizationRoleAssignDialog({
    required this.options,
    required this.initial,
    required this.selected,
    required this.onChanged,
    this.multiple = false,
    this.revokeOnly = false,
    super.key,
  });
  final List<OrganizationRoleOption> options;
  final Set<String> initial, selected;
  final ValueChanged<Set<String>>? onChanged;
  final bool multiple, revokeOnly;
  @override
  Widget build(BuildContext context) {
    String t(String key) => managementText(context, key);
    final diff = [
      for (final o in options)
        if (o.partialDrop != null)
          "${t('drop')} ${o.name} ${o.partialDrop}"
        else if (initial.contains(o.id) != selected.contains(o.id))
          "${t(selected.contains(o.id) ? 'add' : 'drop')} ${o.name}",
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          t(
            revokeOnly
                ? 'onlyRevoke'
                : multiple
                ? 'multi'
                : 'single',
          ),
        ),
        if (options.isEmpty) Text(t('noOptions')),
        for (final o in options) _option(context, o),
        if (multiple) Text(diff.isEmpty ? t('unchanged') : diff.join(' · ')),
      ],
    );
  }

  Widget _option(BuildContext context, OrganizationRoleOption o) {
    final checked = selected.contains(o.id);
    final enabled = onChanged != null && o.reason == null;
    final key = ValueKey('assign-option-${o.id}');
    final badge = StarBridgeTooltip(
      message: o.name,
      child: OrganizationMemberRoleBadge(label: o.name, color: o.color),
    );
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: context.tokens.surfaces.panel.border),
        borderRadius: BorderRadius.circular(6),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: multiple
          ? StarBridgeCheckboxTile(
              key: key,
              label: o.name,
              value: checked,
              titleWidget: badge,
              subtitle: o.reason ?? o.note,
              onChanged: !enabled
                  ? null
                  : (v) {
                      final next = {...selected};
                      if (v) {
                        next.add(o.id);
                      } else {
                        next.remove(o.id);
                      }
                      onChanged!(next);
                    },
            )
          : StarBridgeActionRow(
              controlKey: key,
              semanticLabel: o.name,
              semanticSelected: checked,
              onActivate: enabled ? (_, _) => onChanged!({o.id}) : null,
              child: ListTile(
                selected: checked,
                enabled: enabled,
                contentPadding: EdgeInsets.zero,
                title: badge,
                trailing: StandardIcon(
                  checked
                      ? StandardIconSemantic.radioButtonChecked
                      : StandardIconSemantic.radioButtonUnchecked,
                  size: 20,
                ),
              ),
            ),
    );
  }
}
