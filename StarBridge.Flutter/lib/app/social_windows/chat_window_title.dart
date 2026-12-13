import '../../app/localization/app_strings.dart';
import '../../features/direct_messages/direct_messages_contract.dart';

/// The separate chat window's title (ChatFlash074, user 11-21):
/// "(unread) conversation · Chat · SCM StarBridge"; no brackets without unread,
/// and the plain "Chat · SCM StarBridge" before a conversation is open. The
/// taskbar thumbnail shows it, so the window that flashes says who and how many.
String chatWindowTitle(
  AppStrings strings, {
  required Conversation? selected,
  required Iterable<Conversation> rows,
}) {
  final unread = rows.fold(
    0,
    (sum, row) => sum + (row.unread > 0 ? row.unread : 0),
  );
  // Control characters never reach the native title (it refuses them).
  var name = (selected?.name ?? '')
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ')
      .trim();
  // A long name never pushes the app name out of the title (native cap 200).
  if (name.runes.length > 48) {
    name = '${String.fromCharCodes(name.runes.take(47))}…';
  }
  final base = name.isEmpty
      ? strings.text('chatFlash.windowTitleIdle')
      : strings
            .text('chatFlash.windowTitle')
            .replaceAll('{conversation}', name);
  return unread > 0 ? '($unread) $base' : base;
}
