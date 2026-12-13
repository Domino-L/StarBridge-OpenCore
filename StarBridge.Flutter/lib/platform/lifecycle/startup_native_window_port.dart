/// The runner's startup surface shares the application lifecycle channel.
abstract interface class StartupNativeWindowPort {
  Future<StartupNativeWindowState> startupWindowState();
  Future<void> startupProgress(Map<String, Object?> progress);
  Stream<void> get startupRetryRequests;
  Stream<void> get startupWindowUnavailable;

  /// The device implementation commits the record under the runner's pinned
  /// LocalAppData/StarBridge/Startup directory. Tests can supply a local store.
  Future<bool> saveStartupWindowRecord(String language, bool startMinimized);
}

final class StartupNativeWindowState {
  const StartupNativeWindowState({
    this.active = false,
    this.language,
    this.firstPaintMs,
    this.elapsedMs,
    this.logFolder,
    this.clientVersion,
  });

  final bool active;
  final String? language;
  final int? firstPaintMs;
  final int? elapsedMs;
  final String? logFolder;
  final String? clientVersion;
}
