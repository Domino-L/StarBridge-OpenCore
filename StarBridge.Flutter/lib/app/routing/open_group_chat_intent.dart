import 'package:flutter/widgets.dart';

/// C7: a reminder asks the messages page to open an SCM Core group (null: just
/// show the groups). The app's groups host answers it; the shell only routes.
class OpenGroupChatIntent extends Intent {
  const OpenGroupChatIntent(this.key);
  final String? key;
}
