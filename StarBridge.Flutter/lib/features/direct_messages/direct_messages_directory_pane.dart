import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'direct_messages_module.dart';

/// The conversation list side of the messages page: title, back to friends,
/// refresh, search, the conversations/requests chips and the list itself.
/// Split out of direct_messages_page.dart (unchanged) so the page has room.
class DirectMessagesDirectoryPane extends StatelessWidget {
  const DirectMessagesDirectoryPane({
    super.key,
    required this.module,
    required this.searchController,
    required this.onSearch,
    required this.onBack,
    required this.leaveDraft,
    required this.directory,
    this.tradeSwitch,
    this.filters,
  });

  final DirectMessagesModule module;
  final TextEditingController searchController;
  final ValueChanged<String> onSearch;
  final VoidCallback onBack;
  final Future<bool> Function() leaveDraft;
  final Widget directory;
  final Widget? tradeSwitch;

  /// An extra filter row above the list (the chat window's groups, C7).
  final Widget? filters;

  @override
  Widget build(BuildContext context) {
    String t(String key) => AppStrings.of(context).text('direct.$key');
    return ColoredBox(
      color: context.tokens.surfaces.panel.fill,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?tradeSwitch,
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    t('conversations'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                StarBridgeIconAction(
                  controlKey: const ValueKey('chat-back-friends'),
                  label: t('backFriends'),
                  icon: const StandardIcon(
                    StandardIconSemantic.people,
                    size: 19,
                  ),
                  onActivate: (source) => unawaited(
                    runStarBridgeActivation<void>(source, () async {
                      if (await leaveDraft()) onBack();
                    }),
                  ),
                ),
                StarBridgeIconAction(
                  controlKey: const ValueKey('chat-refresh-directory'),
                  label: t('refresh'),
                  icon: const StandardIcon(
                    StandardIconSemantic.refresh,
                    size: 19,
                  ),
                  onActivate: module.busy || module.directoryRefreshing
                      ? null
                      : (_) => module.refresh(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: StarBridgeFieldFrame(
              enabled: true,
              builder: (_, focus) => TextField(
                focusNode: focus,
                key: const ValueKey('chat-search'),
                controller: searchController,
                onChanged: onSearch,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: t('search'),
                  // The decorator stretches its prefix to 48 px; centre the
                  // icon so it keeps its own size.
                  prefixIcon: const Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: StandardIcon(StandardIconSemantic.search, size: 18),
                  ),
                ),
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            ),
          ),
          ?filters,
          Padding(
            padding: const EdgeInsets.all(8),
            // One two-way switch, the same control as elsewhere in the app.
            child: StarBridgeSegmentedControl<bool>(
              controlKey: const Key('direct-messages-filter'),
              segments: [
                for (final requests in [false, true])
                  StarBridgeSegment(
                    value: requests,
                    label: t(requests ? 'requests' : 'conversations'),
                  ),
              ],
              value: module.requests,
              onActivate: module.busy
                  ? null
                  : (requests, _) async {
                      if (await leaveDraft()) module.group(requests);
                    },
            ),
          ),
          Expanded(child: directory),
        ],
      ),
    );
  }
}
