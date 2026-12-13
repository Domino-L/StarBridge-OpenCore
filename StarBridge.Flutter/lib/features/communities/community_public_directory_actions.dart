import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../shared/remote_image.dart';
import '../common/bridge_public_visitor_profile.dart';
import '../common/user_interaction.dart';
import '../common/user_profile_page.dart';
import 'community_visitor_profile_port.dart';

class CommunityPublicDirectoryActions extends StatelessWidget {
  const CommunityPublicDirectoryActions(this.community, {super.key});

  final Object community;

  @override
  Widget build(BuildContext context) {
    final scope = UserInteractionScope.maybeOf(context);
    final user = scope?.port;
    final open = scope?.navigation.open;
    final organizations = community;
    final strings = AppStrings.of(context);
    final actions = <Widget>[];
    if (user != null &&
        open != null &&
        user is PublicRsiProfileEntry &&
        (user as PublicRsiProfileEntry).publicRsiProfilesAvailable) {
      actions.add(
        StarBridgeActionButton(
          controlKey: const Key('community-public-citizen'),
          kind: StarBridgeActionKind.quiet,
          child: Text(strings.text('profile.publicRsi.lookup')),
          onActivate: (activation) => unawaited(() async {
            final handle = await _ask(
              context,
              'profile.publicRsi.lookup',
              '@handle',
              publicRsiHandle,
            );
            if (handle == null || !context.mounted) return;
            await runStarBridgeActivation<void>(
              activation,
              () => open(
                context,
                (_) => UserProfilePage(
                  port: user,
                  target: UserTarget.publicRsi(handle),
                ),
                'navigation.profile',
              ),
            );
          }()),
        ),
      );
    }
    if (organizations is CommunityPublicOrganizationPort &&
        organizations.publicOrganizationsAvailable) {
      actions.add(
        StarBridgeActionButton(
          controlKey: const Key('community-public-organization'),
          kind: StarBridgeActionKind.quiet,
          child: Text(strings.text('profile.publicRsi.organization')),
          onActivate: (_) => unawaited(() async {
            final sid = await _ask(
              context,
              'profile.publicRsi.organization',
              'SID',
              publicRsiSid,
              normalize: (text) => text.toUpperCase(),
            );
            if (sid == null || !context.mounted) return;
            final profile = organizations.readPublicOrganizationBySid(sid);
            await showStarBridgeDialog<void>(
              context,
              builder: (context) =>
                  _PublicOrganizationDetails(sid: sid, profile: profile),
            );
          }()),
        ),
      );
    }
    return actions.isEmpty
        ? const SizedBox.shrink()
        : Wrap(spacing: 8, children: actions);
  }

  Future<String?> _ask(
    BuildContext context,
    String title,
    String field,
    RegExp valid, {
    String Function(String)? normalize,
  }) async {
    var value = '';
    return showStarBridgeDialog<String>(
      context,
      builder: (context) {
        final material = MaterialLocalizations.of(context);
        return StatefulBuilder(
          builder: (context, update) => StarBridgeAlertDialog(
            title: AppStrings.of(context).text(title),
            content: TextField(
              autofocus: true,
              contextMenuBuilder: starBridgeTextContextMenu,
              maxLength: field == 'SID' ? 10 : 60,
              decoration: InputDecoration(labelText: field),
              onChanged: (input) => update(() {
                final trimmed = input.trim().replaceFirst(RegExp(r'^@'), '');
                value = normalize?.call(trimmed) ?? trimmed;
              }),
              onSubmitted: (_) {
                if (valid.hasMatch(value)) {
                  dismissStarBridgeDialog(context, result: value);
                }
              },
            ),
            actions: [
              StarBridgeDialogAction.close(label: material.cancelButtonLabel),
              StarBridgeDialogAction(
                label: material.okButtonLabel,
                kind: StarBridgeActionKind.primary,
                onActivate: valid.hasMatch(value)
                    ? (source) => dismissStarBridgeDialog(
                        context,
                        source: source,
                        result: value,
                      )
                    : null,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PublicOrganizationDetails extends StatelessWidget {
  const _PublicOrganizationDetails({required this.sid, required this.profile});

  final String sid;
  final Future<Map<String, Object?>?> profile;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: profile,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final name = data?['name'];
      final description = data?['rsiDescription'];
      return StarBridgeAlertDialog(
        title: name is String && name.isNotEmpty ? '$name [$sid]' : sid,
        maxWidth: 460,
        content: SizedBox(
          width: 460,
          child: snapshot.connectionState != ConnectionState.done
              ? const LinearProgressIndicator()
              : data == null
              ? Text(AppStrings.of(context).text('profile.error.unavailable'))
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ((data['backgroundUrl'] ?? data['bannerUrl'])
                          case final String background)
                        RemoteImage(
                          background,
                          fit: BoxFit.cover,
                          width: double.infinity,
                          height: 120,
                          kind: RemoteImageResourceKind.organization,
                        ),
                      if (data['logoUrl'] case final String logo)
                        RemoteImage(
                          logo,
                          width: 64,
                          height: 64,
                          kind: RemoteImageResourceKind.organization,
                        ),
                      if (description is String) Text(description),
                    ],
                  ),
                ),
        ),
        actions: [
          StarBridgeDialogAction.close(
            label: MaterialLocalizations.of(context).closeButtonLabel,
          ),
        ],
      );
    },
  );
}
