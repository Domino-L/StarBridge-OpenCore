import '../../shared/diagnostics/loading_metrics.dart';

/// Keep auxiliary opening measurements in the same primary-owned lifecycle.
final class WindowOpeningMetrics {
  WindowOpeningMetrics(this.kind);
  final String kind;
  LoadingAuxiliarySurface? get surface => switch (kind) {
    'messages' => LoadingAuxiliarySurface.messages,
    'notifications' => LoadingAuxiliarySurface.notifications,
    _ => null,
  };
  void record(LoadingAuxiliaryPhase phase, int opening) {
    final target = surface;
    if (target != null) {
      LoadingMetrics.current?.auxiliaryOpening(target, phase, opening);
    }
  }
}
