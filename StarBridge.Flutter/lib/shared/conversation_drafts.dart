import 'package:flutter/widgets.dart';

/// Local composer payload. It is never a message or a send instruction.
typedef ConversationDraft = Map<String, Object?>;

abstract interface class ConversationDrafts {
  Future<ConversationDraft> read(String key);
  void write(String key, ConversationDraft value);
  Future<void> flush();
}

class ConversationDraftScope extends InheritedWidget {
  const ConversationDraftScope({
    required this.drafts,
    required super.child,
    super.key,
  });
  final ConversationDrafts drafts;
  static ConversationDrafts? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ConversationDraftScope>()
      ?.drafts;
  @override
  bool updateShouldNotify(ConversationDraftScope oldWidget) =>
      drafts != oldWidget.drafts;
}
