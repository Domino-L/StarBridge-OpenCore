import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/legal/cig_fankit_notice.dart';
import '../../app/localization/app_strings.dart';
import '../../app/shell/chrome/shell_chrome_projection.dart';

import 'package:flutter/foundation.dart';

import '../../design_system/scrolling/starbridge_edge_scroll.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_owner.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import 'personal_profile_editor.dart';
import '../account/account_avatar_editor.dart';
import '../gameplay_time/gameplay_time_controller.dart';
import 'personal_profile_layout.dart';
import 'personal_profile_models.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import 'personal_profile_module.dart';
import 'personal_profile_port.dart';
import 'personal_profile_public_header.dart';
import 'personal_profile_read_status.dart';
import 'personal_profile_view_state.dart';
import 'personal_profile_draft.dart';
import 'personal_profile_access.dart';
import 'personal_profile_visibility.dart';
import 'personal_profile_visibility_dialog.dart';
import 'profile_wallpaper_download_backdrop.dart';
import 'profile_wallpaper_packs.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_credit.dart';
import 'personal_profile_achievement_showcase.dart';
import 'personal_profile_notice_placement.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import 'personal_profile_view.dart';
import 'profile_showcase_editor_entry.dart';

class PersonalProfilePage extends StatefulWidget {
  const PersonalProfilePage({
    required this.module,
    this.presence,
    this.gameplayTime,
    this.isVisitor = false,
    this.offline = false,
    this.readOnlyOwnerImportPending = false,
    this.visitorAvatarImageData,
    this.visitorActions,
    this.pageToolbar,
    this.wallpaperLookup,
    this.viewState,
    this.access,
    super.key,
  });

  final PersonalProfileModule module;
  final PersonalProfileViewState? viewState;
  final PersonalProfileAccess? access;
  final bool isVisitor;
  final bool offline;
  final bool readOnlyOwnerImportPending;
  final String? visitorAvatarImageData;
  final Widget Function(PersonalProfileProjection)? visitorActions;

  /// Navigation overlays the wallpaper without reducing its viewport.
  final Widget? pageToolbar;
  final WallpaperImageLookup? wallpaperLookup;
  final GameplayTimeController? gameplayTime;
  final ValueListenable<ShellChromeProjection>? presence;

  @override
  State<PersonalProfilePage> createState() => _PersonalProfilePageState();
}

class _PersonalProfilePageState extends State<PersonalProfilePage> {
  // Where the Fan Kit notice goes; see ProfileNoticeRoom.
  final _noticeFloats = ValueNotifier<bool?>(null);
  final ScrollController _scrollController = ScrollController();
  final _editorKey = GlobalKey<PersonalProfileEditorPanelState>();
  PersonalProfileViewState? _view;
  bool _restoringView = false;
  PersonalProfileEditorDraft? _restoredDraft;
  bool _visitorPreview = false;
  bool _editing = false;
  bool _editorRequestQueued = false;
  PersonalProfileEditingSession? _editingOwner;
  List<PersonalProfileModuleLayoutItem>? _layoutDraft;
  List<String>? _achievementDraft;
  bool _achievementsActivated = false;
  String? _wallpaperDraft;
  int _wallpaperReadEpoch = 0;
  // The backdrop drew the Fan Kit stand-in for an unavailable pack image.
  bool _backdropFallback = false;
  (String, int, bool, WallpaperImageLookup?)? _creditSource;
  bool _profileWasRefreshing = false;
  PersonalProfilePublicFacts? _ownerFacts;
  bool _factsRequested = false;
  int _factsEpoch = 0;

  void _resetAccountFacts() {
    _factsEpoch++;
    _factsRequested = false;
    _ownerFacts = null;
  }

  Future<void> _readAccountFacts() async {
    final module = widget.module;
    if (widget.isVisitor ||
        widget.offline ||
        module.projection.value.availability !=
            PersonalProfileAvailability.available ||
        module is! PersonalProfileAccountFactsReader) {
      return;
    }
    _factsRequested = true;
    final epoch = ++_factsEpoch;
    PersonalProfilePublicFacts? facts;
    try {
      facts = await (module as PersonalProfileAccountFactsReader)
          .readAccountFacts();
    } on Object {
      facts = null;
    }
    if (mounted && epoch == _factsEpoch && identical(widget.module, module)) {
      setState(() => _ownerFacts = facts);
    }
  }

  InteractionSource? _refreshIntent;
  InteractionSource _readSource = InteractionSource.programmatic;
  int _readPhase = 0;
  PersonalProfileProjection? _avatarBaseProjection;
  PersonalProfileProjection? _avatarViewProjection;
  String? _avatarViewData;
  StarBridgeDialogRoute<void>? _visibilityRoute;

  void _retireVisibility() {
    retireStarBridgeDialog(_visibilityRoute, includeClosing: true);
  }

  // A presentation-only avatar fallback must not pretend to be a fresh domain
  // projection on every window/theme rebuild. Keep one derived view per actual
  // source value and avatar value; a new module always gets a new view identity.
  PersonalProfileProjection _withAvatar(PersonalProfileProjection projection) {
    final avatar = widget.isVisitor
        ? projection.avatarImageData ?? widget.visitorAvatarImageData
        : projection.local?.accountCallSign == true
        ? projection.avatarImageData ??
              AccountAvatarScope.of(context)?.imageData
        : AccountAvatarScope.of(context)?.imageData ??
              projection.avatarImageData;
    if (!identical(_avatarBaseProjection, projection) ||
        _avatarViewData != avatar ||
        _avatarViewProjection == null) {
      _avatarBaseProjection = projection;
      _avatarViewData = avatar;
      _avatarViewProjection = projection.copyWith(avatarImageData: avatar);
    }
    return _avatarViewProjection!;
  }

  @override
  void initState() {
    super.initState();
    _view = widget.viewState;
    _scrollController.addListener(_rememberView);
    _restoreView();
    _restoreDraft();
    widget.module.projection.addListener(_onProfileChanged);
    _profileWasRefreshing =
        widget.module.projection.value.operation ==
        PersonalProfileOperation.refreshing;
    unawaited(_readAccountFacts());
    ProfileShowcaseEditorRequest.listenable.addListener(_answerEditorRequest);
    _answerEditorRequest();
  }

  /// 0.7.4 S3 part 2: the points shop's "去个人页摆放" opens this page in
  /// the showcase editor (openOwnProfileShowcaseEditor). A page that cannot
  /// be edited takes the request and stays as it is.
  void _answerEditorRequest() {
    if (_editorRequestQueued || !_editorRequestReady()) return;
    _editorRequestQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _editorRequestQueued = false;
      // Checked again: the page may have started a refresh in between.
      if (!mounted || !_editorRequestReady()) return;
      ProfileShowcaseEditorRequest.take();
      if (!_editing) _beginEdit(widget.module.projection.value);
      if (!_editing) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final grid = profileModuleGridContext(context);
        if (grid != null) {
          unawaited(Scrollable.ensureVisible(grid));
        }
      });
      // An editor already open does not rebuild; the scroll needs a frame.
      WidgetsBinding.instance.scheduleFrame();
    });
    // A request can arrive while the page is idle; make sure a frame comes.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Whether this page takes a live request now. A visitor or offline page
  /// never does (an offline page may be the frozen view before the online
  /// one takes over; an unanswered request lapses). Loading, refreshing and
  /// saving wait: the next profile change asks again.
  bool _editorRequestReady() {
    if (widget.isVisitor ||
        widget.offline ||
        !ProfileShowcaseEditorRequest.pending) {
      return false;
    }
    final projection = widget.module.projection.value;
    return projection.availability == PersonalProfileAvailability.available &&
        projection.operation == PersonalProfileOperation.none;
  }

  void _beginEdit(PersonalProfileProjection projection) {
    if (widget.access?.permitsEditing == false ||
        widget.offline ||
        !projection.canEdit) {
      return;
    }
    final module = widget.module;
    if (module is PersonalProfileEditingSession) {
      if (!(module as PersonalProfileEditingSession).beginEditing()) {
        return;
      }
      _editingOwner = module as PersonalProfileEditingSession;
    }
    setState(() {
      _editing = true;
      _visitorPreview = false;
      _wallpaperDraft = projection.wallpaperId;
      _layoutDraft = PersonalProfileLayout.normalize(projection.moduleLayout);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The achievement showcase reads the shared collection once per page.
    final achievements = ProfileAchievementsScope.of(context);
    if (achievements != null && !_achievementsActivated && !widget.isVisitor) {
      _achievementsActivated = true;
      unawaited(achievements.activate());
    }
  }

  @override
  void didUpdateWidget(covariant PersonalProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final moduleChanged = oldWidget.module != widget.module;
    if (moduleChanged ||
        !identical(oldWidget.access, widget.access) ||
        widget.access?.permitsEditing == false) {
      _retireVisibility();
    }
    if (moduleChanged || oldWidget.viewState != widget.viewState) {
      _rememberView();
    }
    if (moduleChanged) {
      _resetAccountFacts();
      _parkDraft(oldWidget.module);
      oldWidget.module.projection.removeListener(_onProfileChanged);
      widget.module.projection.addListener(_onProfileChanged);
      _wallpaperReadEpoch++;
      _readSource = InteractionSource.programmatic;
      _readPhase++;
      _profileWasRefreshing =
          widget.module.projection.value.operation ==
          PersonalProfileOperation.refreshing;
      _avatarBaseProjection = null;
      _avatarViewProjection = null;
      _avatarViewData = null;
      _clearDraft();
      _restoreDraft();
      unawaited(_readAccountFacts());
    }
    if (moduleChanged || oldWidget.viewState != widget.viewState) {
      _view = widget.viewState;
      _restoreView();
    }
    // A frozen offline view handed over to the online page, or a module
    // that arrives already loaded: answer a waiting request now.
    if (moduleChanged || oldWidget.offline != widget.offline) {
      _answerEditorRequest();
    }
  }

  void _onProfileChanged() {
    final next = widget.module.projection.value;
    if (next.availability != PersonalProfileAvailability.available) {
      _resetAccountFacts();
    } else if (!_factsRequested) {
      unawaited(_readAccountFacts());
    }
    if (next.availability != PersonalProfileAvailability.available ||
        widget.access?.permitsEditing == false) {
      _retireVisibility();
    }
    final refreshing = next.operation == PersonalProfileOperation.refreshing;
    if (next.availability == PersonalProfileAvailability.loading ||
        refreshing && !_profileWasRefreshing) {
      // A fast refresh can finish before loading gets painted. Still retire the
      // previous image failure and its bounded retry state for this new read.
      _wallpaperReadEpoch++;
      _readSource = _refreshIntent ?? InteractionSource.programmatic;
      _readPhase++;
    }
    _profileWasRefreshing = refreshing;
    _answerEditorRequest();
    if (_editing &&
        widget.module is PersonalProfileDraftSession &&
        !(widget.module as PersonalProfileDraftSession).editingLeaseActive) {
      setState(_clearDraft);
    }
    if (!_editing &&
        next.availability == PersonalProfileAvailability.available) {
      _restoreDraft();
      if (_editing) setState(() {});
    }
    if (widget.module.projection.value.availability !=
            PersonalProfileAvailability.available &&
        (_editing || _visitorPreview)) {
      // An invalidated account may refresh before the next rendered frame.
      // Clear the old editor and grid/background drafts synchronously.
      _parkDraft(widget.module);
      setState(_clearDraft);
    }
  }

  @override
  void deactivate() {
    // Capture values before descendant GlobalKeys leave the active tree.
    // The original module decides whether its editing lease still admits them.
    if (_editing) {
      _restoredDraft =
          _editorKey.currentState?.captureDraft() ?? _restoredDraft;
    }
    super.deactivate();
  }

  void _rememberView() {
    final view = _view;
    if (view == null || !view.current || _restoringView) return;
    view.visitorPreview = _visitorPreview;
    if (_scrollController.hasClients) {
      view.scrollOffset = _scrollController.offset;
    }
  }

  void _restoreView() {
    final view = _view;
    if (view == null || !view.current) return;
    _visitorPreview = view.visitorPreview;
    _restoringView = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(_view, view) &&
          view.current &&
          _scrollController.hasClients) {
        _scrollController.jumpTo(
          view.scrollOffset.clamp(
            0,
            _scrollController.position.maxScrollExtent,
          ),
        );
        _restoringView = false;
      }
    });
  }

  void _parkDraft(PersonalProfileModule module) {
    if (!_editing || module is! PersonalProfileDraftSession) return;
    final draft = _editorKey.currentState?.captureDraft() ?? _restoredDraft;
    if (draft != null &&
        (module as PersonalProfileDraftSession).keepEditorDraft(draft)) {
      _editingOwner = null;
    }
  }

  void _restoreDraft() {
    final module = widget.module;
    if (_editing ||
        widget.access?.permitsEditing == false ||
        module is! PersonalProfileDraftSession) {
      return;
    }
    final draft = (module as PersonalProfileDraftSession).takeEditorDraft();
    if (draft == null) return;
    _editing = true;
    _restoredDraft = draft;
    _layoutDraft = draft.edit.moduleLayout;
    _achievementDraft = draft.edit.achievementShowcase;
    _wallpaperDraft = draft.edit.wallpaperId;
    _editingOwner = module is PersonalProfileEditingSession
        ? module as PersonalProfileEditingSession
        : null;
  }

  void _clearDraft() {
    _restoredDraft = null;
    _editing = false;
    _visitorPreview = false;
    _layoutDraft = null;
    _achievementDraft = null;
    _wallpaperDraft = null;
    _releaseEditing();
  }

  void _releaseEditing() {
    final owner = _editingOwner;
    _editingOwner = null;
    owner?.endEditing();
  }

  Future<PersonalProfileActionResult> _refresh() {
    // Provenance of this synchronous admission only. Deferred/background reads
    // must not inherit an earlier keyboard command; the module still owns them.
    _refreshIntent = currentStarBridgeActivationSource;
    final module = widget.module;
    final epoch = _factsEpoch;
    try {
      return module.refresh().then((result) async {
        if (mounted &&
            identical(widget.module, module) &&
            epoch == _factsEpoch) {
          await _readAccountFacts();
        }
        return result;
      });
    } finally {
      _refreshIntent = null;
    }
  }

  Future<void> _editVisibility() async {
    final module = widget.module;
    if (widget.access?.permitsEditing == false ||
        module is! ProfileVisibilityAccess) {
      return;
    }
    final owner = module is PersonalProfileEditingSession
        ? module as PersonalProfileEditingSession
        : null;
    if (owner != null && !owner.beginEditing()) return;
    final access = widget.access;
    try {
      await showStarBridgeDialog<void>(
        context,
        source: currentStarBridgeActivationSource,
        barrierDismissible: false,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        onRouteCreated: (route) {
          _visibilityRoute = route;
          unawaited(
            route.completed.then((_) {
              if (identical(_visibilityRoute, route)) _visibilityRoute = null;
            }),
          );
        },
        builder: (_) => Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: SafeArea(
            child: StarBridgeDialogOwnerGuard(
              isCurrent: () =>
                  mounted &&
                  identical(widget.module, module) &&
                  identical(widget.access, access) &&
                  widget.access?.permitsEditing != false &&
                  (module is! PersonalProfileDraftSession ||
                      (module as PersonalProfileDraftSession)
                          .editingLeaseActive) &&
                  module.projection.value.availability ==
                      PersonalProfileAvailability.available,
              child: ProfileVisibilityDialog(
                access: access?.visibility ?? module as ProfileVisibilityAccess,
              ),
            ),
          ),
        ),
      );
    } finally {
      owner?.endEditing();
    }
  }

  Future<PersonalProfileActionResult> _save(PersonalProfileEdit edit) async {
    final module = widget.module;
    final access = widget.access;
    final result = await (access?.save ?? module.save)(edit);
    if (mounted &&
        identical(widget.module, module) &&
        identical(widget.access, access) &&
        !widget.isVisitor &&
        !_visitorPreview &&
        result.outcome == PersonalProfileActionOutcome.completed &&
        result.messageKey != null) {
      showStarBridgeSnackBar(
        context,
        starBridgeTimedSnackBar(
          content: Text(AppStrings.of(context).text(result.messageKey!)),
          duration: const Duration(seconds: 4),
          startOnVisible: true,
          // "Only saved on this computer" is a caution, not a success.
          tone: ActionTone.info,
        ),
      );
    }
    return result;
  }

  @override
  void dispose() {
    _resetAccountFacts();
    _retireVisibility();
    _rememberView();
    _parkDraft(widget.module);
    widget.module.projection.removeListener(_onProfileChanged);
    ProfileShowcaseEditorRequest.listenable.removeListener(
      _answerEditorRequest,
    );
    _releaseEditing();
    _scrollController.dispose();
    _noticeFloats.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ValueListenableBuilder<PersonalProfileProjection>(
      valueListenable: widget.module.projection,
      builder: (context, projection, _) {
        if (widget.access?.permitsEditing == false) {
          projection = projection.copyWith(allowEditing: false);
        }
        projection = _withAvatar(projection);
        final hasProfile =
            projection.availability == PersonalProfileAvailability.available;
        final ownerWallpaperId = _editing
            ? _wallpaperDraft ?? projection.wallpaperId
            : projection.wallpaperId;
        final wallpaperId =
            hasProfile && !(_visitorPreview && !projection.isPublic)
            ? ownerWallpaperId
            : PersonalProfileWallpaperCatalog.noneId;
        // The default picture stands in only once a page is shown; while
        // loading or after the account changes the backdrop stays plain.
        final wallpaper = PersonalProfileWallpaperCatalog.resolve(wallpaperId);
        final pageDefault =
            hasProfile &&
            wallpaper.id == PersonalProfileWallpaperCatalog.noneId &&
            !PersonalProfileWallpaperCatalog.isPackWallpaper(wallpaperId);
        final shownWallpaperId = pageDefault
            ? PersonalProfileWallpaperCatalog.pageDefaultId
            : wallpaperId;
        final notice = switch (PersonalProfileWallpaperCatalog.noticeFor(
          shownWallpaperId,
          fallbackDrawn: _backdropFallback,
        )) {
          PersonalProfileWallpaperAttribution.cigFankit =>
            const CigFankitNoticeButton(key: Key('profile-cig-fankit-notice')),
          PersonalProfileWallpaperAttribution.cigOfficialMedia =>
            const CigFankitNoticeButton(
              key: Key('profile-cig-official-notice'),
              officialMedia: true,
            ),
          PersonalProfileWallpaperAttribution.none => null,
        };
        final visitor = widget.isVisitor || _visitorPreview;
        final lookup = widget.wallpaperLookup;
        final source = (shownWallpaperId, _wallpaperReadEpoch, visitor, lookup);
        final credit =
            _creditSource == source && showsWallpaperCredit(shownWallpaperId);
        final content = Stack(
          key: const Key('profile-page-wallpaper-stack'),
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: DownloadableProfileBackdrop(
                key: ValueKey(_wallpaperReadEpoch),
                id: shownWallpaperId,
                visitor: visitor,
                quiet: pageDefault,
                lookup: lookup,
                onCredit: (shown) {
                  final next = shown ? source : null;
                  if (mounted && _creditSource != next) {
                    setState(() => _creditSource = next);
                  }
                },
                onFallback: (drawn) {
                  if (mounted && _backdropFallback != drawn) {
                    setState(() => _backdropFallback = drawn);
                  }
                },
              ),
            ),
            ProfileWallpaperCreditClearance(
              shown: credit,
              contentMaxWidth: tokens.density.contentMaxWidth,
              child: SingleChildScrollView(
                controller: _scrollController,
                // The scrollbar lane takes part of the end padding, so the
                // scrollbar sits on the page edge and the content stays put.
                padding: EdgeInsetsDirectional.fromSTEB(
                  tokens.space.xl,
                  widget.pageToolbar == null ? tokens.space.lg : 64,
                  math.max(
                    0,
                    tokens.space.xl - StarBridgeEdgeScroll.laneOf(context),
                  ),
                  tokens.space.xxl,
                ),
                child: Align(
                  alignment: AlignmentDirectional.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: tokens.density.contentMaxWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        switch (projection.availability) {
                          PersonalProfileAvailability.loading =>
                            PersonalProfileLoadingView(
                              key: ValueKey(('profile-load', _readPhase)),
                              source: _readSource,
                            ),
                          PersonalProfileAvailability.signedOut =>
                            const PersonalProfileSignedOutView(),
                          PersonalProfileAvailability.unavailable =>
                            PersonalProfileUnavailableView(
                              failureKey:
                                  projection.failureKey ??
                                  'profile.error.unavailable',
                              onRetry: _refresh,
                              source: _readSource,
                              retrying:
                                  projection.operation ==
                                  PersonalProfileOperation.refreshing,
                            ),
                          PersonalProfileAvailability.available =>
                            PersonalProfileView(
                              readSource: _readSource,
                              readPhase: _readPhase,
                              editorKey: _editorKey,
                              onVisibility:
                                  widget.offline ||
                                      !projection.canEdit ||
                                      widget.module is! ProfileVisibilityAccess
                                  ? null
                                  : () => unawaited(_editVisibility()),
                              projection: projection,
                              ownerFacts: _ownerFacts,
                              presence: widget.presence,
                              gameplayTime: widget.gameplayTime,
                              visitorPreview: _visitorPreview,
                              isVisitor: widget.isVisitor,
                              visitorActions: widget.visitorActions,
                              offline: widget.offline,
                              readOnlyOwnerImportPending:
                                  widget.readOnlyOwnerImportPending,
                              editing: _editing,
                              layout: _editing
                                  ? _layoutDraft ??
                                        PersonalProfileLayout.normalize(
                                          projection.moduleLayout,
                                        )
                                  : PersonalProfileLayout.normalize(
                                      projection.moduleLayout,
                                    ),
                              onPreview: () =>
                                  setState(() => _visitorPreview = true),
                              onExitPreview: () =>
                                  setState(() => _visitorPreview = false),
                              onEdit: () => _beginEdit(projection),
                              onCancelEdit: () => setState(_clearDraft),
                              onSaved: () => setState(_clearDraft),
                              onWallpaperChanged: (wallpaperId) => setState(() {
                                _wallpaperDraft = wallpaperId;
                              }),
                              onLayoutChanged: (layout) => setState(() {
                                _layoutDraft = layout;
                              }),
                              achievementPicks: _editing
                                  ? _achievementDraft ??
                                        projection
                                            .showcaseData
                                            .achievementShowcase
                                  : projection.showcaseData.achievementShowcase,
                              onAchievementPicksChanged: (picks) =>
                                  setState(() {
                                    _achievementDraft = picks;
                                  }),
                              initialDraft: _restoredDraft,
                              ownerRequiresReload:
                                  widget.module is PersonalProfileDraftSession
                                  ? (widget.module
                                            as PersonalProfileDraftSession)
                                        .draftRequiresReload
                                  : null,
                              onSave: _save,
                              onRefresh: () => unawaited(_refresh()),
                            ),
                        },
                        if (notice != null)
                          ProfileNoticeSlot(
                            floats: _noticeFloats,
                            floating: false,
                            child: Padding(
                              padding: EdgeInsets.only(top: tokens.space.md),
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: notice,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (credit)
              const PositionedDirectional(
                key: Key('profile-wallpaper-credit-position'),
                end: 18,
                bottom: 8,
                child: ProfileWallpaperCredit(
                  key: Key('profile-wallpaper-credit'),
                ),
              ),
            if (widget.pageToolbar != null)
              PositionedDirectional(
                start: tokens.space.sm,
                end: tokens.space.sm,
                top: tokens.space.sm,
                height: 40,
                child: widget.pageToolbar!,
              ),
            if (notice != null)
              PositionedDirectional(
                end: tokens.space.xl,
                // Lifted clear of the corner credit (D604).
                bottom:
                    tokens.space.lg +
                    (credit ? ProfileWallpaperCreditClearance.stripHeight : 0),
                child: ProfileNoticeSlot(
                  floats: _noticeFloats,
                  floating: true,
                  child: SafeArea(child: notice),
                ),
              ),
            // Last, so adding it never shifts (and rebuilds) the page above.
            if (notice != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: ProfileNoticeRoom(
                    floats: _noticeFloats,
                    columnMaxWidth: tokens.density.contentMaxWidth,
                    sidePadding: tokens.space.xl,
                  ),
                ),
              ),
          ],
        );
        return LoadingContentProbe(
          route: '/profile',
          status: switch (projection.availability) {
            PersonalProfileAvailability.loading => LoadingContentStatus.waiting,
            PersonalProfileAvailability.available =>
              projection.operation == PersonalProfileOperation.refreshing ||
                      projection.refreshFailed
                  ? LoadingContentStatus.partial
                  : LoadingContentStatus.data,
            PersonalProfileAvailability.signedOut =>
              LoadingContentStatus.unavailable,
            PersonalProfileAvailability.unavailable =>
              LoadingContentStatus.unavailable,
          },
          items: hasProfile ? 1 : 0,
          child: content,
        );
      },
    );
  }
}
