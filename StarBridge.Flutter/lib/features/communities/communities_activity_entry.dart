import 'communities_port.dart';
import 'community_activity_navigation.dart';
import 'community_directory_models.dart';
import 'community_workspace_port.dart';
import '../../platform/bridge/activity_protocol.dart';

/// Activity openings of [CommunitiesModule], kept in their own library (no `part`).
/// The module supplies its state through the members below.
mixin CommunitiesActivityEntry {
  CommunitiesPort get port;
  CommunityCard? get selected;
  List<CommunityCard> get joined;
  bool get joinedLoaded;
  String? get joinedNext;
  bool get writing;
  int get accountRevision;
  bool get activityEntryClosed;
  int get activitySelectionRevision;
  set activityDestination((String, int, ActivityOpening?)? value);
  Future<bool> confirmLeave();
  void open(CommunityCard? card);
  Future<void> refreshJoined({bool next = false});
  void notifyListeners();

  int _activitySerial = 0;
  int _consumedActivitySerial = 0;

  bool consumeActivityDestination(int serial) {
    if (serial <= _consumedActivitySerial) return false;
    _consumedActivitySerial = serial;
    return true;
  }

  /// A settings page the sidebar menu asked for: (organization key, tab).
  /// The page hands it to that organization's workspace once.
  (String, String)? settingsDestination;

  /// Opens [card] like a sidebar click, then asks its workspace for one of
  /// its own settings pages (for example `notifications`).
  Future<void> openJoinedSettings(
    CommunityCard card,
    String tab, {
    Future<bool> Function()? activate,
    bool Function()? current,
  }) async {
    // A declined or superseded opening asks for nothing (R1 P2-1).
    if (!await openJoinedEntry(card, activate: activate, current: current)) {
      return;
    }
    if (activityEntryClosed || current?.call() == false) return;
    if (selected?.key != card.key) return;
    settingsDestination = (card.key, tab);
    notifyListeners();
  }

  /// The pending settings page for [key], taken once.
  String? takeSettingsDestination(String key) {
    final pending = settingsDestination;
    if (pending == null || pending.$1 != key) return null;
    settingsDestination = null;
    return pending.$2;
  }

  /// True when [card] ends up the shown organization (opened now, or already
  /// shown); false when the opening was declined or superseded.
  Future<bool> openJoinedEntry(
    CommunityCard card, {
    Future<bool> Function()? activate,
    bool Function()? current,
  }) async {
    if (card.displayOnly) return false;
    // A plain opening never inherits an earlier settings request.
    settingsDestination = null;
    final reprobe = communityActivityReprobe(port, card);
    final revision = accountRevision, selection = activitySelectionRevision;
    if (activate != null && !await activate()) return false;
    if (selected?.key == card.key && reprobe == null) return true;
    if (!await confirmLeave() ||
        activityEntryClosed ||
        revision != accountRevision ||
        selection != activitySelectionRevision ||
        current?.call() == false ||
        writing) {
      return false;
    }
    open(card);
    final opened = activitySelectionRevision;
    if (reprobe != null) {
      await reprobe(
        () =>
            !activityEntryClosed &&
            accountRevision == revision &&
            activitySelectionRevision == opened &&
            current?.call() != false,
      );
    }
    return true;
  }

  Future<void> openActivityEntry(String code, {ActivityOpening? opening}) async {
    final workspace = port;
    if (code.isEmpty || workspace is! CommunityWorkspacePort || activityEntryClosed) {
      return;
    }
    final serial = ++_activitySerial;
    final account = accountRevision, selection = activitySelectionRevision;
    bool current() =>
        !activityEntryClosed &&
        serial == _activitySerial &&
        selection == activitySelectionRevision &&
        account == accountRevision &&
        (opening?.current ?? true);
    final card = await findCommunityActivityTarget(
      code: code,
      workspace: workspace as CommunityWorkspacePort,
      cards: () => [?selected, ...joined],
      current: current,
      confirmLeave: confirmLeave,
      prepare: () async {
        if (!joinedLoaded) await refreshJoined();
      },
      nextCursor: () => joinedNext,
      refreshNext: () => refreshJoined(next: true),
    );
    if (card == null || !current() || writing) return;
    settingsDestination = null;
    activityDestination = (card.key, serial, opening);
    open(card);
  }
}
