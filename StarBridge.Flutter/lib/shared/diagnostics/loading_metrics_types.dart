enum LoadingMilestone { dartEntry, firstRaster, stopped }

enum LoadingContentStatus { waiting, data, empty, partial, unavailable, failed }

final class LoadingRenderedContent {
  const LoadingRenderedContent(this.status, this.us, this.items);
  final LoadingContentStatus status;
  final int us, items;
}

enum LoadingTourPhase { begin, navigate, settled, timeout, blocked, complete }

enum LoadingAuxiliarySurface {
  friends,
  messages,
  notifications,
  menu;

  String get route => this == messages ? 'window:messages' : '/$name';
}

// shown is the visible native window; contentPainted is the Flutter handoff.
enum LoadingAuxiliaryPhase { request, snapshot, shown, contentPainted }

enum LoadingMenuPhase {
  request,
  preferencesFinished,
  recoveryFinished,
  hostReportFinished,
  nativeRequest,
  nativeReply,
  visible,
  hidden,
  unavailable,
  settled,
}

/// Fixed native reasons for a hidden menu. Unknown values are dropped.
enum LoadingMenuHideReason {
  request,
  close,
  dismiss,
  shortcut,
  tool,
  detach,
  reconfigure,
  deactivated,
  externalSwitch,
  switchedBeforeReveal,
  handoffRefused,
  inputTimeout,
  frameTimeout,
  targetInvalid,
  localModalLost,
  closeMessage,
  display,
  composition,
  timerFailed,
}

enum LoadingVisualPart { hangarThumbnail, communityImage }

enum LoadingImageSurface { communityLogo, communityWorkspaceImage }

enum LoadingImageRegression { redecode, cleared }

enum LoadingImageBodyEncoding { encoded, decoded, unknown }
