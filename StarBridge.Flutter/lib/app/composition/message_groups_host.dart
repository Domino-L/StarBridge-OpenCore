import 'package:flutter/widgets.dart';

import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../features/social_spaces/message_groups.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// C7: offers SCM Core groups to the messages page for the app's lifetime,
/// only while the Host serves Core groups and rooms.
class MessageGroupsHost extends StatefulWidget {
  const MessageGroupsHost({
    required this.session,
    required this.child,
    super.key,
  });
  final BridgeClientSession? session;
  final Widget child;

  @override
  State<MessageGroupsHost> createState() => _MessageGroupsHostState();
}

class _MessageGroupsHostState extends State<MessageGroupsHost> {
  MessageGroups? _groups;
  BridgeClientSession? _session;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(MessageGroupsHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) _bind();
  }

  void _bind() {
    _session?.hostCapabilityChanges.removeListener(_changed);
    _groups?.dispose();
    _groups = null;
    _session = widget.session;
    _session?.hostCapabilityChanges.addListener(_changed);
    _changed();
  }

  void _changed() {
    final session = _session;
    final core =
        session != null &&
        session.hostCapabilities.contains(BridgeSocialSpaces.capability);
    if (core == (_groups != null)) return;
    if (core) {
      _groups = MessageGroups(session);
    } else {
      _groups?.dispose();
      _groups = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _session?.hostCapabilityChanges.removeListener(_changed);
    _groups?.dispose();
    super.dispose();
  }

  @override
  // Always the same tree: a capability change never rebuilds the app below.
  Widget build(BuildContext context) =>
      MessageGroupsScope(groups: _groups, child: widget.child);
}
