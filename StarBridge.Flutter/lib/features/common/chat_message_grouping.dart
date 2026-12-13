const chatMessageGroupWindow = Duration(minutes: 5);

typedef ChatMessageGroupEntry = ({
  String? senderRef,
  bool isSelf,
  DateTime time,
});

bool chatMessageNewDay(DateTime? previous, DateTime current) {
  if (previous == null) return true;
  final a = previous.toLocal(), b = current.toLocal();
  return a.year != b.year || a.month != b.month || a.day != b.day;
}

bool chatMessageContinues(
  ChatMessageGroupEntry? before,
  ChatMessageGroupEntry current, {
  required bool breakBefore,
}) =>
    before != null &&
    !breakBefore &&
    before.isSelf == current.isSelf &&
    before.senderRef == current.senderRef &&
    current.time.difference(before.time).abs() < chatMessageGroupWindow;
