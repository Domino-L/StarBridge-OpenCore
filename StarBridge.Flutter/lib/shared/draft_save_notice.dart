import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import 'conversation_drafts.dart';

abstract interface class DraftPersistenceStatus {
  ValueListenable<Set<String>> get failedDrafts;
}

/// Quiet persistence feedback beside the composer; no draft content lives here.
class DraftSaveNotice extends StatelessWidget {
  const DraftSaveNotice(this.draftKey, {super.key});
  final String? draftKey;

  @override
  Widget build(BuildContext context) {
    final drafts = ConversationDraftScope.maybeOf(context);
    if (drafts is! DraftPersistenceStatus || draftKey == null) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<Set<String>>(
      valueListenable: (drafts as DraftPersistenceStatus).failedDrafts,
      builder: (context, failed, _) => failed.contains(draftKey)
          ? Text(
              '草稿未能保存',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Colors.grey),
            )
          : const SizedBox.shrink(),
    );
  }
}
