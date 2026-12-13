import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';
import 'social_spaces_controller.dart';

/// Unconfirmed group sends are independent of the currently edited draft.
/// Rebuilding a window never replays them automatically.
class GroupPendingDrafts extends StatefulWidget {
  const GroupPendingDrafts({
    required this.model,
    required this.drafts,
    required this.draftKey,
    required this.revision,
    required this.confirm,
    super.key,
  });
  final SocialSpacesController model;
  final ConversationDrafts? drafts;
  final String draftKey;
  final int revision;
  final Future<void> Function(DraftSubmission) confirm;
  @override
  State<GroupPendingDrafts> createState() => _GroupPendingDraftsState();
}

class _GroupPendingDraftsState extends State<GroupPendingDrafts> {
  List<DraftSubmission> _pending = [];
  int _epoch = 0;
  @override
  void initState() {
    super.initState();
    widget.model.addListener(_refresh);
    _refresh();
  }

  @override
  void didUpdateWidget(GroupPendingDrafts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.removeListener(_refresh);
      widget.model.addListener(_refresh);
    }
    if (oldWidget.revision != widget.revision ||
        oldWidget.draftKey != widget.draftKey ||
        oldWidget.drafts != widget.drafts) {
      _refresh();
    }
  }

  void _refresh() => unawaited(_load());
  Future<void> _load() async {
    final epoch = ++_epoch;
    try {
      final values =
          await widget.drafts?.pendingSubmissions(widget.draftKey) ?? [];
      if (!mounted || epoch != _epoch) return;
      final confirmed = {
        for (final message in widget.model.messages)
          if (message.isSelf) message.clientMessageId,
      };
      for (final token in values.toList()) {
        if (confirmed.contains(token.id)) {
          await widget.confirm(token);
          values.remove(token);
        }
      }
      if (mounted && epoch == _epoch) setState(() => _pending = values);
    } catch (_) {
      // Preserve the last visible retry state if persistence is unavailable.
    }
  }

  Future<void> _retry(DraftSubmission token) async {
    if (widget.model.sending) return;
    final sent = await widget.model.send(
      (token.value['text'] as String).trim(),
      replyToId: (token.value['reply'] as Map?)?['id'] as int?,
      clientMessageId: token.id,
    );
    if (!mounted) return;
    if (sent) await widget.confirm(token);
    _refresh();
  }

  @override
  void dispose() {
    _epoch++;
    widget.model.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final token in _pending)
        Row(
          children: [
            Expanded(child: Text(token.value['text'] as String, maxLines: 2)),
            StarBridgeActionButton(
              controlKey: ValueKey('group-retry-${token.id}'),
              onActivate: widget.model.sending ? null : (_) => _retry(token),
              child: Text(AppStrings.of(context).text('direct.send.retry')),
            ),
          ],
        ),
    ],
  );
}
