import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'help_support_action.dart';
import 'v2/settings_layout.dart';

class HelpSupportFeedbackContent extends StatelessWidget {
  const HelpSupportFeedbackContent({required this.onWrite, super.key});

  final ValueChanged<InteractionSource> onWrite;

  static const contacts = <HelpSupportContact>[
    HelpSupportContact(id: 'teamGroup', value: '588620092'),
    HelpSupportContact(id: 'email', value: 'scstarbridge.app@gmail.com'),
  ];

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return SettingsGroup(
      title: strings.text('help.topic.feedback'),
      rows: [
        SettingsRow(
          controlKey: const Key('help-write-feedback'),
          title: strings.text('help.feedback.inApp.title'),
          hint: strings.text('help.feedback.description'),
          onActivate: onWrite,
          trailing: const SettingsChevron(),
        ),
        for (final contact in contacts) _ContactRow(contact: contact),
      ],
    );
  }
}

class HelpSupportContact {
  const HelpSupportContact({required this.id, required this.value});
  final String id;
  final String value;
  String get _keySuffix => switch (id) {
    'teamGroup' => 'team-group',
    _ => id,
  };
  Key get cardKey => Key('help-feedback-$_keySuffix');
  Key get copyKey => Key('help-copy-feedback-$_keySuffix');
  String text(AppStrings strings, String part) =>
      strings.text('help.feedback.$id.$part');
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({required this.contact});

  final HelpSupportContact contact;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;

    return SettingsRow(
      key: contact.cardKey,
      title: contact.text(strings, 'title'),
      hint: contact.id == 'teamGroup'
          ? strings.text('help.feedback.teamGroup.body')
          : null,
      trailing: Wrap(
        spacing: tokens.space.md,
        runSpacing: tokens.space.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SelectableText(
            contact.value,
            style: Theme.of(context).textTheme.bodyMedium,
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
          HelpSupportAction(
            kind: StarBridgeActionKind.secondary,
            controlKey: contact.copyKey,
            onActivate: (source) => _copy(context, source),
            child: Text(contact.text(strings, 'copy')),
          ),
        ],
      ),
    );
  }

  Future<void> _copy(BuildContext context, InteractionSource source) async {
    await Clipboard.setData(ClipboardData(text: contact.value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        starBridgeSnackBarFromContext(
          context,
          starBridgeTimedSnackBar(
            tone: ActionTone.success,
            content: Text(contact.text(AppStrings.of(context), 'copied')),
          ),
          source: source,
        ),
      );
  }
}
