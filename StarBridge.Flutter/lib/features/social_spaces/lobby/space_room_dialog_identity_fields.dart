import 'package:flutter/material.dart';

import '../../../design_system/interaction/starbridge_field_frame.dart';
import '../../../design_system/interaction/starbridge_select_form_field.dart';

class SpaceRoomDialogIdentityFields extends StatelessWidget {
  const SpaceRoomDialogIdentityFields({
    required this.enabled,
    required this.titleController,
    required this.goalController,
    required this.titleLabel,
    required this.titleError,
    required this.goalLabel,
    required this.capacityLabel,
    required this.capacity,
    required this.onCapacitySet,
    super.key,
  });

  final bool enabled;
  final TextEditingController titleController;
  final TextEditingController goalController;
  final String titleLabel;
  final String titleError;
  final String goalLabel;
  final String capacityLabel;
  final int capacity;
  final ValueChanged<int> onCapacitySet;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      StarBridgeFieldFrame(
        enabled: enabled,
        followNativeError: true,
        builder: (_, focus) => TextFormField(
          focusNode: focus,
          key: const Key('space-room-title'),
          controller: titleController,
          enabled: enabled,
          maxLength: 32,
          decoration: InputDecoration(labelText: titleLabel),
          validator: (value) =>
              (value?.trim().length ?? 0) < 2 ? titleError : null,
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
      ),
      StarBridgeFieldFrame(
        enabled: enabled,
        followNativeError: true,
        builder: (_, focus) => TextFormField(
          focusNode: focus,
          key: const Key('space-room-goal'),
          controller: goalController,
          enabled: enabled,
          maxLength: 120,
          maxLines: 2,
          decoration: InputDecoration(labelText: goalLabel),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
      ),
      StarBridgeSelectFormField<int>(
        identity: 'space-room-capacity',
        controlKey: const Key('space-room-capacity'),
        initialValue: capacity,
        decoration: InputDecoration(labelText: capacityLabel),
        items: [
          for (var n = 2; n <= 16; n++)
            DropdownMenuItem(value: n, child: Text('$n')),
        ],
        onChanged: enabled ? (n) => onCapacitySet(n!) : null,
      ),
      const SizedBox(height: 12),
    ],
  );
}
