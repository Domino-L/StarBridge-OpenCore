import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

const organizationSettingsSelectDecoration = InputDecoration(
  isDense: true,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
);

ShapeBorder organizationSettingsShape({Color? border, double cut = 7}) =>
    BeveledRectangleBorder(
      borderRadius: BorderRadius.only(bottomRight: Radius.circular(cut)),
      side: border == null ? BorderSide.none : BorderSide(color: border),
    );

class OrganizationSettingsSurface extends StatelessWidget {
  const OrganizationSettingsSurface({
    required this.child,
    this.border,
    this.padding = EdgeInsets.zero,
    this.cut = 7,
    super.key,
  });

  final Widget child;
  final Color? border;
  final EdgeInsetsGeometry padding;
  final double cut;

  @override
  Widget build(BuildContext context) {
    final panel = context.tokens.surfaces.panel;
    return Material(
      color: panel.fill,
      shape: organizationSettingsShape(
        border: border ?? panel.border,
        cut: cut,
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class OrganizationSettingsHeading extends StatelessWidget {
  const OrganizationSettingsHeading(this.title, this.description, {super.key});

  final String title, description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontSize: 18),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: TextStyle(
            fontSize: 14,
            color: context.tokens.colors.textSecondary,
          ),
        ),
      ],
    ),
  );
}

class OrganizationSettingsFieldRow extends StatelessWidget {
  const OrganizationSettingsFieldRow({
    this.title,
    this.description,
    required this.control,
    super.key,
  });
  final String? title, description;
  final Widget control;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null)
                Text(title!, style: const TextStyle(fontSize: 14)),
              if (description != null)
                Text(
                  description!,
                  style: TextStyle(
                    fontSize: 14,
                    color: context.tokens.colors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        control,
      ],
    ),
  );
}

class OrganizationSettingsSaveBar extends StatelessWidget {
  const OrganizationSettingsSaveBar({
    required this.message,
    required this.discardLabel,
    required this.saveLabel,
    required this.discardKey,
    required this.saveKey,
    required this.onDiscard,
    required this.onSave,
    super.key,
  });

  final String message, discardLabel, saveLabel;
  final Key discardKey, saveKey;
  final VoidCallback? onDiscard, onSave;

  @override
  Widget build(BuildContext context) {
    final label = Text(message, style: const TextStyle(fontSize: 14));
    final actions = OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      overflowAlignment: OverflowBarAlignment.end,
      children: [
        TextButton(
          key: discardKey,
          onPressed: onDiscard,
          child: Text(discardLabel, style: const TextStyle(fontSize: 14)),
        ),
        FilledButton(
          key: saveKey,
          onPressed: onSave,
          child: Text(saveLabel, style: const TextStyle(fontSize: 14)),
        ),
      ],
    );
    return OrganizationSettingsSurface(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 360
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [label, actions],
              )
            : Row(
                children: [
                  Expanded(child: label),
                  Flexible(child: actions),
                ],
              ),
      ),
    );
  }
}
