import 'dart:async';

import '../../design_system/components/starbridge_avatar.dart';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/shell/widgets/attention_badge.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../social_spaces/message_groups.dart';
import '../social_spaces/social_space_controls.dart';
import '../social_spaces/social_space_conversation.dart';
import '../social_spaces/social_space_dialogs.dart';
import 'communication_time_formatter.dart';
import 'direct_message_directory.dart';
import 'direct_messages_module.dart';

String _t(BuildContext context, String key) =>
    AppStrings.of(context).text('direct.$key');

/// C7: 全部 / 好友 / 群 / 交易 with their unread counts, the group invitations
/// line and "new group". Showing it is what lets the groups read: the page's
/// group chat is active only while this bar is in a visible, resumed window.
class MessageGroupsFilterBar extends StatefulWidget {
  const MessageGroupsFilterBar({
    required this.groups,
    required this.module,
    required this.leaveDraft,
    this.groupsOnly = false,
    super.key,
  });
  final MessageGroups groups;
  final DirectMessagesModule? module;
  final Future<bool> Function() leaveDraft;

  /// The menu's comms tool (groups side): no filters, invitations and create.
  final bool groupsOnly;

  @override
  State<MessageGroupsFilterBar> createState() => _MessageGroupsFilterBarState();
}

class _MessageGroupsFilterBarState extends State<MessageGroupsFilterBar>
    with WidgetsBindingObserver {
  bool _inViewport = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inViewport = NativeViewportScope.isActive(context);
    scheduleMicrotask(_sync);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    if (!mounted) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    widget.groups.hold(
      this,
      _inViewport &&
          (lifecycle == null ||
              lifecycle == AppLifecycleState.resumed ||
              lifecycle == AppLifecycleState.inactive),
    );
  }

  @override
  void didUpdateWidget(MessageGroupsFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // R1 P2: a new groups instance (capability back) is held at once.
    if (!identical(oldWidget.groups, widget.groups)) {
      oldWidget.groups.hold(this, false);
      _sync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.groups.hold(this, false);
    super.dispose();
  }

  int _count(MessagesFilter filter) {
    final rows = widget.module?.visible ?? const [];
    int sum(bool Function(String) state) => rows
        .where((row) => state(row.state))
        .fold(0, (total, row) => total + row.unread);
    return switch (filter) {
      MessagesFilter.all => sum((_) => true) + widget.groups.unread,
      MessagesFilter.friends => sum((state) => state == 'friend'),
      MessagesFilter.groups => widget.groups.unread,
      MessagesFilter.trade => sum((state) => state == 'trade'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.groupsOnly)
            // Keep suite chip geometry; narrow panes scroll instead of wrapping
            // the last filter onto a line of its own.
            ScrollConfiguration(
              behavior: ScrollConfiguration.of(context)
                  .copyWith(scrollbars: false),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 2,
                  children: [
                    for (final filter in MessagesFilter.values)
                      StarBridgeChoiceChip(
                        controlKey: Key('messages-filter-${filter.name}'),
                        label: _count(filter) > 0
                            ? '${_t(context, 'filter.${filter.name}')} ${_count(filter)}'
                            : _t(context, 'filter.${filter.name}'),
                        selected: groups.filter == filter,
                        onSelected: (_) => groups.setFilter(filter),
                      ),
                  ],
                ),
              ),
            ),
          if (widget.groupsOnly ||
              groups.filter == MessagesFilter.groups ||
              groups.invitations > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (groups.invitations > 0)
                    StarBridgeActionButton(
                      controlKey: const Key('messages-group-invitations'),
                      kind: StarBridgeActionKind.quiet,
                      onActivate: (_) =>
                          showSpaceInvitations(context, groups.chat),
                      child: Text(
                        '${_t(context, 'groupInvites').replaceAll('{count}', '${groups.invitations}')} · ${_t(context, 'groupInvitesOpen')}',
                      ),
                    ),
                  if (groups.filter == MessagesFilter.groups)
                    StarBridgeActionButton(
                      controlKey: const Key('messages-group-create'),
                      kind: StarBridgeActionKind.quiet,
                      // The menu greys it out: create in the main window.
                      onActivate:
                          groups.chat.usable &&
                              !SpaceClientOnlyScope.blocks(context, 'create')
                          ? (_) => showSpaceSettings(context, groups.chat)
                          : null,
                      child: Text(
                        SpaceClientOnlyScope.blocks(context, 'create')
                            ? '${_t(context, 'groupCreate')} · ${AppStrings.of(context).text('spaces.clientOnly')}'
                            : _t(context, 'groupCreate'),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The groups as rows of the one conversation list (newest first).
List<DirectoryExtraRow> messageGroupRows(
  BuildContext context,
  MessageGroups groups, {
  required Future<bool> Function() leaveDraft,
  required VoidCallback leaveConversation,
}) {
  if (!groups.showsGroups) return const [];
  // Newest first, so the merge into the conversation list keeps time order.
  final sorted = [...groups.groups]
    ..sort(
      (a, b) =>
          (groups.line(b.ref)?.time ?? DateTime.fromMillisecondsSinceEpoch(0))
              .compareTo(
                groups.line(a.ref)?.time ??
                    DateTime.fromMillisecondsSinceEpoch(0),
              ),
    );
  return [
    for (final group in sorted)
      DirectoryExtraRow(
        key: ('group', group.ref),
        name: group.name,
        time:
            groups.line(group.ref)?.time ??
            DateTime.fromMillisecondsSinceEpoch(0),
        build: (context) {
          final line = groups.line(group.ref);
          final selected = groups.selected?.ref == group.ref;
          return Material(
            color: Colors.transparent,
            child: StarBridgeActionRow(
              controlKey: ValueKey(('messages-group', group.ref)),
              semanticLabel: group.name,
              semanticSelected: selected,
              onActivate: (_, source) => unawaited(
                runStarBridgeActivation<void>(source, () async {
                  if (!await leaveDraft()) return;
                  leaveConversation();
                  groups.open(group);
                }),
              ),
              child: ListTile(
                selected: selected,
                selectedTileColor: context.tokens.colors.accent.withValues(
                  alpha: .15,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                // D791: the app's rounded-square avatar frame.
                leading: const StarBridgeAvatar(
                  size: 36,
                  image: Center(
                    child: StandardIcon(StandardIconSemantic.people, size: 18),
                  ),
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        group.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (line != null && line.time.millisecondsSinceEpoch > 0)
                      Text(
                        communicationTime(
                          line.time,
                          AppStrings.of(context).locale,
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
                subtitle: Row(
                  children: [
                    Text(
                      _t(context, 'groupTag'),
                      style: TextStyle(
                        fontSize: 11,
                        color: context.tokens.colors.accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        line?.preview ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    AttentionCount(count: line?.unread ?? 0),
                  ],
                ),
              ),
            ),
          );
        },
      ),
  ];
}

/// The selected group's chat, in the history pane.
Widget messageGroupConversation(MessageGroups groups, {bool narrow = false}) =>
    _ShownGroups(
      groups: groups,
      child: SpaceConversation(
        key: ValueKey((groups.chat.scope, groups.selected!.ref)),
        model: groups.chat,
        space: groups.selected!,
        showBack: narrow,
      ),
    );

/// R1 P1-1: an open group chat keeps the groups readable on its own (a narrow
/// layout shows it without the filter bar).
class _ShownGroups extends StatefulWidget {
  const _ShownGroups({required this.groups, required this.child});
  final MessageGroups groups;
  final Widget child;

  @override
  State<_ShownGroups> createState() => _ShownGroupsState();
}

class _ShownGroupsState extends State<_ShownGroups>
    with WidgetsBindingObserver {
  bool _inViewport = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Held at once, so a narrow swap from the list never drops to none.
    widget.groups.hold(this, true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inViewport = NativeViewportScope.isActive(context);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  // R2 P1: a minimised, hidden or covered window does not count as shown,
  // so new messages there count again and nothing reads.
  void _sync() {
    if (!mounted) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    widget.groups.hold(
      this,
      _inViewport &&
          (lifecycle == null ||
              lifecycle == AppLifecycleState.resumed ||
              lifecycle == AppLifecycleState.inactive),
    );
  }

  @override
  void didUpdateWidget(_ShownGroups oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.groups, widget.groups)) {
      oldWidget.groups.hold(this, false);
      _sync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.groups.hold(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
