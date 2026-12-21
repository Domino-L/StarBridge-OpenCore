/// Top-bar recognition notice value (D715). Lives outside features so the
/// shell indicator can show it; the game log monitor produces it.
enum GameRecognitionNoticeKind { paused, confirmHandle, playtimePaused }

enum GameRecognitionNoticeReason {
  readError,
  handleMismatch,
  handleChanged,
  confirmRequired,
  playtimeIdentity,
}

final class GameRecognitionNotice {
  const GameRecognitionNotice({required this.kind, required this.reason});

  final GameRecognitionNoticeKind kind;
  final GameRecognitionNoticeReason reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GameRecognitionNotice &&
          kind == other.kind &&
          reason == other.reason;

  @override
  int get hashCode => Object.hash(kind, reason);
}
