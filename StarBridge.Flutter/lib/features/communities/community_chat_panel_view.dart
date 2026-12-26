import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../common/sanction_notice.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/organization_holo.dart';
import '../common/social_read_activity.dart';
import 'community_chat_composer.dart';
import 'community_chat_holo_parts.dart';
import 'community_chat_reply_support.dart';
import 'community_chat_controller.dart';
import 'community_chat_copy.dart';
import 'community_chat_holo_effects.dart';
import 'community_chat_panel_parts.dart';
import 'community_chat_port.dart';

Widget buildCommunityChatPanel(
  BuildContext context, {
  required CommunityChatController model,
  required CommunityChatPort port,
  required String name,
  required int fresh,
  required bool loadingOlder,
  required Widget Function() signal,
  required int observedLatest,
  required int? lastSequence,
  required bool followLatest,
  required SocialReadActivityBinding readActivity,
  required CommunityChatReplySupport replies,
  required TextEditingController text,
  required ScrollController scroll,
  required ValueChanged<InteractionSource> onBack,
  required VoidCallback onRetry,
  required VoidCallback onOlder,
  required NotificationListenerCallback<ScrollNotification> onScroll,
  required Widget Function(BuildContext, int, bool) buildItem,
  required VoidCallback onLatest,
  required ValueChanged<InteractionSource> onShare,
  required VoidCallback onSend,
}) {
  String t(String key) => communityChatText(context, key);
  final holo = OrganizationHolo.of(context);
  return CommunityChatHoloAmbient(
    child: Container(
      padding: holo ? EdgeInsets.zero : const EdgeInsets.all(16),
      decoration: holo
          ? null
          : BoxDecoration(
              color: context.tokens.surfaces.panel.fill,
              border: Border.all(color: context.tokens.surfaces.panel.border),
              borderRadius: BorderRadius.circular(6),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StarBridgeIconAction(
                controlKey: const Key('community-chat-back'),
                onActivate: model.sending ? null : onBack,
                label: t('back'),
                icon: const StandardIcon(StandardIconSemantic.arrowBack),
              ),
              Expanded(child: CommunityChatTitle('$name · ${t('title')}')),
              StarBridgeIconAction(
                controlKey: const Key('community-chat-refresh'),
                onActivate: model.loading || model.invalidated
                    ? null
                    : (_) => model.refresh(),
                label: t('refresh'),
                icon: const StandardIcon(StandardIconSemantic.refresh),
              ),
            ],
          ),
          if (holo) signal(),
          if (model.showProgress)
            SocialReadActivity(
              key: ValueKey((model, readActivity.revision)),
              source: readActivity.source,
              opening: readActivity.opening,
              label: t('refresh'),
            )
          else
            const SizedBox(height: 2),
          if (model.error != null && model.sendSanction == null)
            CommunityChatNotice(model.error!),
          if (model.receiptNoticeDue)
            CommunityChatNotice(
              communityChatReceiptCopyKey(model.receiptError),
              quiet: true,
              retry: () {
                model.forgetReceiptLapse();
                onRetry();
                WidgetsBinding.instance.scheduleFrame();
              },
            ),
          if (model.hasOlder && loadingOlder)
            const CommunityChatOlderProgress()
          else if (model.hasOlder)
            Align(
              alignment: Alignment.center,
              child: StarBridgeActionButton(
                controlKey: const Key('community-chat-older'),
                kind: StarBridgeActionKind.quiet,
                onActivate: model.loading ? null : (_) => onOlder(),
                child: Text(t('older')),
              ),
            ),
          Expanded(
            child: model.sendSanction != null
                ? Center(child: SanctionNotice(model.sendSanction!))
                : model.messages.isEmpty && model.localMessages.isEmpty
                ? holo && model.loading && !model.hasLoaded
                      ? const CommunityChatHoloSkeleton()
                      : Center(
                          child: Text(
                            model.loading ? '' : t(model.error ?? 'empty'),
                            textAlign: TextAlign.center,
                          ),
                        )
                : NotificationListener<ScrollNotification>(
                    onNotification: onScroll,
                    child: ListView.builder(
                      controller: scroll,
                      // Desktop scrollbar paints inside the viewport; keep
                      // message avatars and bubbles outside its hit area.
                      padding: const EdgeInsetsDirectional.only(end: 20),
                      itemCount:
                          model.messages.length + model.localMessages.length,
                      itemBuilder: (context, index) =>
                          buildItem(context, index, holo),
                    ),
                  ),
          ),
          if (!followLatest || model.hasNewer)
            OrganizationHoloFace(
              child: Align(
                alignment: Alignment.centerRight,
                child: StarBridgeActionButton(
                  controlKey: const Key('community-chat-latest'),
                  nativeStyle: holo
                      ? organizationHoloButton(context)
                      : OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          backgroundColor: context.tokens.surfaces.panel.fill,
                        ),
                  onActivate: (_) => onLatest(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const StandardIcon(
                        StandardIconSemantic.arrowDownward,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          holo && fresh > 0
                              ? t('newCount').replaceAll('{count}', '$fresh')
                              : t(
                                  (lastSequence ?? 0) > observedLatest
                                      ? 'newMessages'
                                      : 'latest',
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (model.sendError != null &&
              (!model.localEcho || model.localMessages.isEmpty))
            CommunityChatNotice(
              model.sendError!,
              retry: model.sendUncertain ? () => model.refresh() : null,
            ),
          if (model.localEcho && model.localMessages.length >= 20)
            CommunityChatNotice(
              'localLimit',
              retry: () => model.refresh(silent: true),
            ),
          CommunityChatDraftAttachmentBar(
            model: model,
            port: port,
            onShare: onShare,
          ),
          CommunityChatComposeExtras(model: model, support: replies),
          CommunityChatComposer(
            inputKey: const ValueKey('community-chat-input'),
            controller: text,
            enabled: !model.invalidated,
            onChanged: model.updateDraft,
            onSend: model.canSubmit ? onSend : null,
            canSend:
                model.draft.trim().isNotEmpty || model.draftAttachment != null,
          ),
        ],
      ),
    ),
  );
}
