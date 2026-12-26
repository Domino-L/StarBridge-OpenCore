import '../../design_system/icons/standard_icon.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'community_admission_controller.dart';
import 'community_invite_port.dart';
import 'community_invite_copy.dart';
import '../common/relay_migrated_page.dart';
import '../common/social_read_activity.dart';
import '../../shared/relay_services.dart';

class CommunityInviteDialog extends StatefulWidget {
  const CommunityInviteDialog({
    required this.port,
    this.example = false,
    this.initialCode,
    super.key,
  });
  final CommunityInvitePort port;
  final bool example;
  final String? initialCode;
  @override
  State<CommunityInviteDialog> createState() => _CommunityInviteDialogState();
}

class _CommunityInviteDialogState extends State<CommunityInviteDialog> {
  late final model = CommunityAdmissionController(widget.port);
  late final SocialReadActivityBinding _activity;
  final code = TextEditingController();
  Timer? timer;
  String t(String key) => inviteText(context, key);
  @override
  void initState() {
    super.initState();
    _activity = SocialReadActivityBinding(
      model,
      () => model.busy,
      initialRead: widget.initialCode != null,
    );
    model.addListener(changed);
    relayServices.addListener(changed);
    final initial = widget.initialCode;
    if (initial != null) {
      code.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !model.invalidated) unawaited(model.verify(initial));
      });
    }
    timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() {});
    });
  }

  void changed() {
    if (!mounted) return;
    if (model.invalidated) {
      code.clear();
      final route = ModalRoute.of(context);
      if (route?.isActive == true) route!.navigator?.removeRoute(route);
    } else {
      setState(() {});
    }
  }

  void close() {
    if (!model.busy) {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
        result: model.outcome,
      );
    }
  }

  Future<void> join() async {
    await model.join();
    if (mounted && !model.invalidated && model.outcome?.status == 'accepted') {
      dismissStarBridgeDialog(
        context,
        source: currentStarBridgeActivationSource,
        result: model.outcome,
      );
    }
  }

  Widget card(Widget child) => Material(
    color: context.tokens.surfaces.raised.fill,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
      side: BorderSide(color: context.tokens.surfaces.panel.border),
    ),
    child: Padding(padding: const EdgeInsets.all(16), child: child),
  );

  @override
  Widget build(BuildContext context) {
    final preview = model.preview;
    final unknown = model.outcome?.status == 'unknown';
    final error = unknown
        ? 'outcomeUnknown'
        : model.expired
        ? 'inviteInvalid'
        : model.error;
    final locale = MaterialLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: Container(
          width: 760,
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height - 72).clamp(300, 880),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t('title'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          if (preview != null)
                            Text(
                              '${preview.name} · ${preview.code}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    StarBridgeIconAction(
                      controlKey: const Key('community-admission-close-icon'),
                      label: t('close'),
                      onActivate: model.busy ? null : (_) => close(),
                      icon: const StandardIcon(StandardIconSemantic.close),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.example)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              t('example'),
                              style: TextStyle(
                                color: context.tokens.colors.warning,
                              ),
                            ),
                          ),
                        StarBridgeFieldFrame(
                          enabled: !model.busy && !unknown,
                          builder: (_, focus) => TextField(
                            focusNode: focus,
                            key: const Key('community-admission-code'),
                            controller: code,
                            maxLength: 128,
                            enabled: !model.busy && !unknown,
                            decoration: InputDecoration(labelText: t('code')),
                            onChanged: (_) => model.clearPreview(),
                            onSubmitted: (_) => unawaited(
                              runStarBridgeActivation<void>(
                                InteractionSource.keyboard,
                                () => model.verify(code.text),
                              ),
                            ),
                            contextMenuBuilder: starBridgeTextContextMenu,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: StarBridgeActionButton(
                            controlKey: const Key('community-admission-verify'),
                            onActivate: model.busy || unknown
                                ? null
                                : (_) => model.verify(code.text),
                            child: Text(t('verify')),
                          ),
                        ),
                        if (model.busy)
                          KeyedSubtree(
                            key: ValueKey(_activity.revision),
                            child: SocialReadActivity(
                              key: const ValueKey('admission-activity'),
                              source: _activity.source,
                              opening: _activity.opening,
                              label: t('working'),
                              height: 4,
                            ),
                          ),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              relayMigratedText(
                                    context,
                                    RelayService.organizations,
                                  ) ??
                                  t(error),
                              style: TextStyle(
                                color: context.tokens.colors.warning,
                              ),
                            ),
                          ),
                        if (preview != null) ...[
                          const SizedBox(height: 12),
                          card(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    const StandardIcon(
                                      StandardIconSemantic.groups,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        '${preview.name} / ${preview.code}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Text('${t('owner')}：${preview.commander}'),
                                Text('${t('members')}：${preview.memberCount}'),
                                Text(
                                  '${t('expires')}：${preview.expiresAt == null ? t('noExpiry') : '${locale.formatMediumDate(preview.expiresAt!.toLocal())} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(preview.expiresAt!.toLocal()))}'}',
                                ),
                                Text(
                                  '${t('uses')}：${preview.remainingUses < 0 ? t('unlimited') : preview.remainingUses}',
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  t(
                                    preview.alreadyMember
                                        ? 'already'
                                        : preview.membershipConflict
                                        ? 'membershipConflict'
                                        : 'direct',
                                  ),
                                ),
                                if (!preview.alreadyMember &&
                                    !preview.membershipConflict)
                                  Text(t('sharingLater')),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const Divider(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (model.busy) Text(t('working')),
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      controlKey: const Key('community-admission-close'),
                      onActivate: model.busy ? null : (_) => close(),
                      child: Text(t(unknown ? 'close' : 'cancel')),
                    ),
                    if (preview != null &&
                        !preview.alreadyMember &&
                        !preview.membershipConflict &&
                        !unknown &&
                        model.outcome == null)
                      StarBridgeActionButton(
                        kind: StarBridgeActionKind.primary,
                        controlKey: const Key(
                          'community-admission-join-review',
                        ),
                        onActivate: model.canJoin ? (_) => join() : null,
                        child: Text(t('join')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    code.dispose();
    _activity.dispose();
    model.removeListener(changed);
    relayServices.removeListener(changed);
    model.dispose();
    super.dispose();
  }
}
