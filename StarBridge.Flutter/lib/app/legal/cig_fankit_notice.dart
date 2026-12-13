import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionScope;

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_native_icon_action.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../localization/app_strings.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

abstract final class CigFankitLegalNotice {
  static const requiredEnglish =
      'This site is not endorsed by or affiliated with the Cloud Imperium '
      'or Roberts Space Industries group of companies. All game content and '
      'materials are copyright Cloud Imperium Rights LLC and Cloud Imperium '
      'Rights Ltd.. Star Citizen®, Squadron 42®, Roberts Space Industries®, '
      'and Cloud Imperium® are registered trademarks of Cloud Imperium Rights '
      'LLC. All rights reserved.';
}

Future<void> showCigFankitNoticeDialog(
  BuildContext context, {
  bool officialMedia = false,
}) {
  return showStarBridgeDialog<void>(
    context,
    builder: (context) => StarBridgeInteractionConfiguration(
      suite: InteractionScope.of(context).suite,
      reduceMotion: InteractionScope.of(context).reduceMotion,
      child: _CigFankitNoticeDialog(officialMedia: officialMedia),
    ),
  );
}

class CigFankitNoticeButton extends StatelessWidget {
  const CigFankitNoticeButton({super.key, this.officialMedia = false});

  /// D58: a picture from an official CIG release, not the Fan Kit.
  final bool officialMedia;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final title = strings.text('legal.fankit.inlineAction');
    return StarBridgeActionButton(
      kind: StarBridgeActionKind.secondary,
      semanticLabel: title,
      onActivate: (_) =>
          showCigFankitNoticeDialog(context, officialMedia: officialMedia),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StarBridgeIcon(
            StarBridgeIconSemantic.legalNotice,
            size: tokens.icons.small,
          ),
          SizedBox(width: tokens.space.xs),
          Flexible(child: Text(title)),
        ],
      ),
    );
  }
}

class CigFankitNoticeContent extends StatelessWidget {
  const CigFankitNoticeContent({super.key});

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StarBridgeIcon(
              StarBridgeIconSemantic.legalNotice,
              color: tokens.colors.info,
              size: tokens.icons.large,
            ),
            SizedBox(width: tokens.space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.text('legal.fankit.title'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  SizedBox(height: tokens.space.xxs),
                  Text(
                    strings.text('legal.fankit.summary'),
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: tokens.colors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: tokens.space.lg),
        Container(
          padding: EdgeInsets.all(tokens.space.md),
          decoration: BoxDecoration(
            color: tokens.colors.infoSoft,
            borderRadius: tokens.shape.small,
            border: Border.all(
              color: tokens.colors.info,
              width: tokens.stroke.hairline,
            ),
          ),
          child: Text(
            strings.text('legal.fankit.nonCommercial'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        SizedBox(height: tokens.space.lg),
        Text(
          strings.text('legal.fankit.requiredNotice'),
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
        SizedBox(height: tokens.space.xs),
        SelectableText(
          CigFankitLegalNotice.requiredEnglish,
          key: const Key('cig-fankit-required-notice'),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.55),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
        const _CommunityMark(),
        SizedBox(height: tokens.space.lg),
        Divider(color: tokens.surfaces.panel.border),
        SizedBox(height: tokens.space.md),
        Text(
          strings.text('legal.fankit.watermark'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
        SizedBox(height: tokens.space.xs),
        Text(
          strings.text('legal.fankit.makerMarks'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
        SizedBox(height: tokens.space.xs),
        Text(
          strings.text('legal.fankit.source'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
      ],
    );
  }
}

/// The Fan Kit's "Made By The Community" mark, shown as supplied. Only the
/// official package carries it; without the file the notice reads as text.
class _CommunityMark extends StatelessWidget {
  const _CommunityMark();
  static final _isTestRun = Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Widget build(BuildContext context) {
    if (_isTestRun) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(top: context.tokens.space.md),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Image.asset(
          'assets/ships/catalog-maker-community-${dark ? 'dark' : 'light'}.png',
          height: 72,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// D58: the notice for pictures from official CIG releases.
class CigOfficialMediaNoticeContent extends StatelessWidget {
  const CigOfficialMediaNoticeContent({super.key});

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          strings.text('legal.cigOfficial.title'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        SizedBox(height: context.tokens.space.sm),
        SelectableText(
          strings.text('legal.cigOfficial.notice'),
          key: const Key('cig-official-media-notice'),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.55),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
      ],
    );
  }
}

class _CigFankitNoticeDialog extends StatelessWidget {
  const _CigFankitNoticeDialog({required this.officialMedia});
  final bool officialMedia;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
        child: StarBridgeSurface(
          role: SurfaceRole.floating,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.text('legal.page.title'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  StarBridgeNativeIconAction(
                    controlKey: const Key('cig-fankit-notice-close'),
                    label: strings.text('legal.close'),
                    onActivate: (source) =>
                        dismissStarBridgeDialog<void>(context, source: source),
                    icon: const StarBridgeIcon(
                      StarBridgeIconSemantic.windowClose,
                    ),
                  ),
                ],
              ),
              SizedBox(height: tokens.space.md),
              Flexible(
                child: SingleChildScrollView(
                  child: officialMedia
                      ? const CigOfficialMediaNoticeContent()
                      : const CigFankitNoticeContent(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
