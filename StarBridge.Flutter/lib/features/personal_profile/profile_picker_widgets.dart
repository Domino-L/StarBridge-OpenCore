import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'profile_slot_picker_drag.dart';

class ProfilePickerFrame extends StatelessWidget {
  const ProfilePickerFrame({
    required this.slots,
    required this.title,
    required this.hint,
    required this.submit,
    required this.footer,
    required this.child,
    required this.actionsPrefix,
    this.valid = true,
    super.key,
  });
  final ProfilePickerSlots slots;
  final String title, hint, submit, footer, actionsPrefix;
  final bool valid;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final strings = AppStrings.of(context);
    final description = text.bodySmall?.copyWith(
      color: tokens.colors.textSecondary,
    );
    final buttons = <Widget>[
      StarBridgeActionButton(
        kind: StarBridgeActionKind.secondary,
        controlKey: Key('$actionsPrefix-cancel'),
        onActivate: (source) =>
            dismissStarBridgeDialog(context, source: source),
        child: Text(strings.text('common.cancel')),
      ),
      StarBridgeActionButton(
        kind: StarBridgeActionKind.primary,
        controlKey: Key('$actionsPrefix-apply'),
        onActivate: !valid
            ? null
            : (source) => dismissStarBridgeDialog<List<String>>(
                context,
                source: source,
                result: slots.result,
              ),
        child: Text(
          submit
              .replaceAll('{count}', '${slots.count}')
              .replaceAll('{limit}', '${slots.capacity}'),
        ),
      ),
    ];
    final notice = Text(
      footer,
      style: description,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
    return Dialog(
      key: Key(actionsPrefix),
      insetPadding: EdgeInsets.all(tokens.space.lg),
      child: SizedBox(
        width: 1040,
        height: 680,
        child: Padding(
          padding: EdgeInsets.all(tokens.space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(hint, style: description),
              SizedBox(height: tokens.space.md),
              Expanded(child: child),
              SizedBox(height: tokens.space.md),
              LayoutBuilder(
                builder: (_, bounds) {
                  if (bounds.maxWidth < 500) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (footer.isNotEmpty) notice,
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: tokens.space.sm,
                          runSpacing: tokens.space.xs,
                          children: buttons,
                        ),
                      ],
                    );
                  }
                  return Row(
                    spacing: tokens.space.sm,
                    children: [
                      Expanded(child: notice),
                      ...buttons,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProfilePickerSearch extends StatelessWidget {
  const ProfilePickerSearch({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.onChanged,
    super.key,
  });
  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) => StarBridgeFieldFrame(
    builder: (_, focus) => TextField(
      key: fieldKey,
      focusNode: focus,
      controller: controller,
      contextMenuBuilder: starBridgeTextContextMenu,
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(labelText: label, isDense: true),
    ),
  );
}

class ProfilePickerNumber extends StatelessWidget {
  const ProfilePickerNumber(this.order, {super.key});
  final int order;
  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: context.tokens.colors.accent,
      shape: BoxShape.circle,
    ),
    child: Text(
      '$order',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        color: context.tokens.colors.onAccent,
      ),
    ),
  );
}

class ProfilePickerUsedBadge extends StatelessWidget {
  const ProfilePickerUsedBadge(this.label, {this.stretch = false, super.key});
  final String label;

  /// Span the whole bottom edge so art corner marks cannot peek out beside it.
  final bool stretch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    if (stretch) {
      return Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: Container(
          decoration: BoxDecoration(
            color: tokens.surfaces.ground.fill,
            borderRadius: tokens.shape.small,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space.xs,
            vertical: tokens.space.xs,
          ),
          margin: EdgeInsets.all(tokens.space.xs),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.bottomCenter,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          decoration: BoxDecoration(
            color: tokens.surfaces.ground.fill,
            borderRadius: tokens.shape.small,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space.sm,
            vertical: tokens.space.xs,
          ),
          margin: EdgeInsets.all(tokens.space.xs),
          child: Text(
            label,
            maxLines: 1,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ),
    );
  }
}

class ProfilePickerCard extends StatelessWidget {
  const ProfilePickerCard({
    required this.slots,
    required this.id,
    required this.controlKey,
    required this.art,
    required this.child,
    this.reason,
    this.onReason,
    this.onReasonTap,
    super.key,
  });
  final ProfilePickerSlots slots;
  final String id;
  final Key controlKey;
  final Widget child, art;
  final String? reason;
  final ValueChanged<bool>? onReason;
  final VoidCallback? onReasonTap;
  int? get order => slots.indexOf(id) < 0 ? null : slots.indexOf(id) + 1;
  bool get enabled => order != null || (!slots.full && reason == null);

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final picked = order != null;
    final draggable =
        !picked && reason == null && slots.count <= slots.capacity;
    final radius = BorderRadius.circular(8);
    final card = Semantics(
      selected: picked,
      child: Opacity(
        opacity: enabled ? 1 : .48,
        child: InkWell(
          key: controlKey,
          mouseCursor: draggable
              ? (slots.dragging
                    ? SystemMouseCursors.grabbing
                    : SystemMouseCursors.grab)
              : null,
          onTap: enabled ? () => slots.add(id) : onReasonTap,
          borderRadius: radius,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: picked ? colors.accent.withValues(alpha: .10) : null,
              border: Border.all(
                color: picked
                    ? colors.accent
                    : colors.textPrimary.withValues(alpha: .10),
                width: picked ? 1.5 : 1,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
    if (reason case final message?) {
      return StarBridgeTooltip(
        message: message,
        child: Focus(
          onFocusChange: onReason,
          child: MouseRegion(
            onEnter: (_) => onReason?.call(true),
            onExit: (_) => onReason?.call(false),
            child: card,
          ),
        ),
      );
    }
    return draggable ? slots.source(id: id, art: art, child: card) : card;
  }
}

class ProfilePickerEmpty extends StatelessWidget {
  const ProfilePickerEmpty({
    required this.title,
    this.body,
    this.openAchievements,
    this.ship = false,
    super.key,
  });
  final String title;
  final String? body;
  final VoidCallback? openAchievements;
  final bool ship;
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: tokens.space.sm,
          children: [
            StarBridgeIcon(
              ship
                  ? StarBridgeIconSemantic.hangar
                  : StarBridgeIconSemantic.achievement,
              size: 36,
              color: tokens.colors.textSecondary.withValues(alpha: .6),
            ),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: text.titleMedium,
            ),
            if (body != null)
              Text(
                body!,
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(
                  color: tokens.colors.textSecondary,
                ),
              ),
            if (openAchievements case final open?)
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                onActivate: (source) {
                  dismissStarBridgeDialog(context, source: source);
                  open();
                },
                child: Text(
                  AppStrings.of(context).text('profile.achievements.open'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
