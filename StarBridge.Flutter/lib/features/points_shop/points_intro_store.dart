import '../../shared/guide/guide_state.dart';

/// Remembers that the one-time "这是你的公民点数" tip was shown.
abstract interface class PointsIntroStore {
  Future<bool> seen();
  Future<void> markSeen();
}

/// Keeps the flag in the existing per-profile guide memory (Host
/// `guide.state.v1`, `seen` ids), like the other show-once teaching hints.
/// Without guide memory (older Host, unavailable profile) the tip is skipped
/// rather than shown on every start.
final class GuidePointsIntroStore implements PointsIntroStore {
  GuidePointsIntroStore(this.port);

  static const id = 'points.intro';
  final GuideStatePort port;

  @override
  Future<bool> seen() async {
    if (!port.supported) return true;
    try {
      final state = await port.read();
      return !state.available || state.seen.contains(id);
    } on Object {
      return true;
    }
  }

  @override
  Future<void> markSeen() async {
    if (!port.supported) return;
    try {
      await port.update([GuideOp.markSeen(id)]);
    } on Object {
      // A tip that may show again is better than a failed title bar.
    }
  }
}

final class InMemoryPointsIntroStore implements PointsIntroStore {
  InMemoryPointsIntroStore({this.isSeen = false});
  bool isSeen;
  int marks = 0;

  @override
  Future<bool> seen() async => isSeen;

  @override
  Future<void> markSeen() async {
    isSeen = true;
    marks++;
  }
}
