import 'dart:async';

import 'package:flutter/material.dart';

import '../points_shop/points_scope.dart';

import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

import '../../app/legal/cig_fankit_notice.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'personal_profile_avatar.dart';
import '../account/account_avatar_editor.dart';
import 'personal_profile_models.dart';
import 'personal_profile_draft.dart';
import 'personal_profile_edit_row.dart';
import 'personal_profile_layout.dart';
import 'personal_profile_showcase_copy.dart';
import 'personal_profile_showcases.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'personal_profile_playstyle_editor.dart';
import 'personal_profile_schedule_editor.dart';
import 'profile_auto_zone.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_picker.dart';
import 'profile_wallpaper_shop.dart' show wallpaperDialogBuilder;
import 'profile_wallpaper_decoration.dart' show WallpaperPickerThumbnail;
import 'profile_showcase_limit_notice.dart';
import 'profile_showcase_extensions.dart';
import '../common/callsign_rules.dart';

class PersonalProfileEditorPanel extends StatefulWidget {
  const PersonalProfileEditorPanel({
    required this.projection,
    required this.onSave,
    required this.onCancel,
    required this.onSaved,
    required this.moduleLayout,
    required this.onWallpaperChanged,
    this.initialDraft,
    this.onLayoutChanged,
    this.ownerRequiresReload,
    this.achievementShowcase,
    super.key,
  });

  final PersonalProfileProjection projection;
  final Future<PersonalProfileActionResult> Function(PersonalProfileEdit edit)
  onSave;
  final VoidCallback onCancel;
  final VoidCallback onSaved;
  final List<PersonalProfileModuleLayoutItem> moduleLayout;
  final ValueChanged<String> onWallpaperChanged;
  final ValueChanged<List<PersonalProfileModuleLayoutItem>>? onLayoutChanged;
  final PersonalProfileEditorDraft? initialDraft;
  final bool? ownerRequiresReload;
  final List<String>? achievementShowcase; // The page's picks draft.

  @override
  State<PersonalProfileEditorPanel> createState() =>
      PersonalProfileEditorPanelState();
}

class PersonalProfileEditorPanelState
    extends State<PersonalProfileEditorPanel> {
  late final TextEditingController _callSignController;

  // An account callsign is the one SCM callsign (11-15): legacy rules, at most 10.
  // Only a changed name must follow them; an existing longer name may stay.
  bool get _callSignTooLong =>
      widget.projection.local?.accountCallSign == true &&
      _callSignController.text.trim() != widget.projection.callSign.trim() &&
      !CallsignRules.valid(_callSignController.text);
  late final TextEditingController _aboutController;
  late int _avatarStyle;
  // The current editor retains avatar styles from restored drafts.
  void restoreAvatarStyle(int style) => setState(() => _avatarStyle = style);

  late String _wallpaperId;
  late PersonalProfileVisibility _visibility;
  bool _sending = false;
  bool get _saving =>
      _sending ||
      widget.projection.operation == PersonalProfileOperation.saving;
  bool _requiresReload = false;
  final _formKey = GlobalKey<FormState>();
  PersonalProfilePlayStyle? _playStyle;
  PersonalProfileSchedule? _schedule;
  bool? _showPlayStyle;
  bool get _playStyleVisible =>
      _showPlayStyle ??
      widget.moduleLayout.any(
        (item) =>
            item.moduleId == PersonalProfileModuleIds.skilledRoles &&
            item.isVisible,
      );

  List<PersonalProfileModuleLayoutItem> get _moduleLayout {
    final visible = _showPlayStyle;
    if (visible == null) return widget.moduleLayout;
    const id = PersonalProfileModuleIds.skilledRoles;
    final stored = widget.projection.moduleLayout
        .where((item) => item.moduleId == id)
        .firstOrNull;
    final current = widget.moduleLayout
        .where((item) => item.moduleId == id)
        .firstOrNull;
    final item =
        stored ??
        current ??
        const PersonalProfileModuleLayoutItem(
          moduleId: id,
          size: PersonalProfileModuleSize.two,
          isVisible: false,
          position: -1,
        );
    final updated = item.copyWith(
      isVisible: visible,
      position: visible && item.position < 0
          ? _nextPosition(id)
          : item.position,
    );
    return [
      for (final entry in widget.moduleLayout)
        entry.moduleId == id ? updated : entry,
      if (current == null) updated,
    ];
  }

  int _nextPosition(String id) => widget.moduleLayout
      .where((item) => item.isVisible && item.moduleId != id)
      .fold<int>(
        0,
        (end, item) => item.position >= end
            ? (item.position ~/ PersonalProfileLayout.columnCount + 1) *
                  PersonalProfileLayout.columnCount
            : end,
      );

  void _toggleRail(String id, bool visible) {
    final stored = widget.projection.moduleLayout
        .where((item) => item.moduleId == id)
        .firstOrNull;
    final layout = widget.moduleLayout
        .where((item) => item.moduleId != id)
        .toList();
    // Returning to the default also restores the absence of a stored entry.
    if (visible == (stored?.isVisible ?? true)) {
      if (stored != null) layout.add(stored);
    } else {
      layout.add(
        PersonalProfileModuleLayoutItem(
          moduleId: id,
          size: PersonalProfileModuleSize.three,
          isVisible: visible,
          position: visible ? _nextPosition(id) : -1,
        ),
      );
    }
    widget.onLayoutChanged!(layout);
  }

  PersonalProfileSchedule get _currentSchedule =>
      _schedule ??
      PersonalProfileSchedule(
        timeZoneId: widget.projection.timeZoneLabel,
        rhythm: widget.projection.activityRhythm,
        windows: widget.projection.availabilityWindows,
      );

  bool _validationError = false;
  StarBridgeDialogRoute<String>? _backgroundRoute;
  bool _requestedSlotsOnEntry = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_requestedSlotsOnEntry || PointsScope.maybeOf(context)?.slots == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _requestedSlotsOnEntry) return;
      final slots = PointsScope.maybeOf(context)?.slots;
      if (slots == null) return;
      _requestedSlotsOnEntry = true;
      slots.refresh();
    });
  }

  @override
  void initState() {
    super.initState();
    _callSignController = TextEditingController(
      text: widget.projection.callSign,
    );
    _aboutController = TextEditingController(text: widget.projection.about);
    _avatarStyle = widget.projection.avatarStyle;
    _wallpaperId = widget.projection.wallpaperId;
    _visibility = widget.projection.visibility;
    if (widget.initialDraft case final draft?) {
      final edit = draft.edit;
      _callSignController.text = edit.callSign;
      _aboutController.text = edit.about;
      restoreAvatarStyle(edit.avatarStyle);
      _wallpaperId = edit.wallpaperId;
      _visibility = edit.visibility;
      _playStyle = edit.playStyle;
      _schedule = edit.schedule;
      _requiresReload = draft.requiresReload;
      _validationError = draft.validationError;
    }
  }

  PersonalProfileEditorDraft captureDraft() => PersonalProfileEditorDraft(
    PersonalProfileEdit(
      callSign: _callSignController.text,
      about: _aboutController.text,
      avatarStyle: _avatarStyle,
      wallpaperId: _wallpaperId,
      visibility: _visibility,
      moduleLayout: List.unmodifiable(_moduleLayout),
      playStyle: _playStyle,
      schedule: _schedule,
      achievementShowcase: widget.achievementShowcase,
    ),
    requiresReload: _requiresReload || _saving,
    validationError: _validationError,
  );
  @override
  void dispose() {
    retireStarBridgeDialog(_backgroundRoute, includeClosing: true);
    _callSignController.dispose();
    _aboutController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final showOnProfile = strings.text('profile.position.showOnProfile');
    final autoZone = ProfileAutoZoneScope.of(context);
    Widget visibilityRow(
      String id,
      String title,
      bool value,
      ValueChanged<bool> change,
    ) => ProfileEditLabeledRow(
      label: title,
      trailing: StarBridgeSwitch(
        controlKey: Key('profile-$id-visible'),
        value: value,
        label: '$title · $showOnProfile',
        onChanged: _saving ? null : change,
      ),
    );
    final form = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.projection.local == null)
            Container(
              padding: EdgeInsetsDirectional.fromSTEB(
                tokens.space.md,
                tokens.space.sm,
                tokens.space.sm,
                tokens.space.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.surfaces.status.fill,
                borderRadius: tokens.shape.small,
                border: Border.all(
                  color: tokens.surfaces.status.border,
                  width: tokens.stroke.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    strings.text('profile.edit.visibility'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  SizedBox(height: tokens.space.xs),
                  StarBridgeSelectFormField<PersonalProfileVisibility>(
                    identity: 'profile-visibility',
                    controlKey: const Key('profile-visibility-trigger'),
                    semanticLabel: strings.text('profile.edit.visibility'),
                    key: const Key('profile-visibility-selector'),
                    initialValue: _visibility,
                    isExpanded: true,
                    items: [
                      for (final visibility
                          in PersonalProfileVisibility.values.where(
                            (v) =>
                                v !=
                                PersonalProfileVisibility
                                    .friendsFleetAndOrganizations,
                          ))
                        DropdownMenuItem(
                          key: Key(_visibilityKey(visibility)),
                          value: visibility,
                          child: Text(strings.text(visibility.labelKey)),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (visibility) {
                            if (visibility != null) {
                              setState(() => _visibility = visibility);
                            }
                          },
                  ),
                  SizedBox(height: tokens.space.xs),
                  Text(
                    strings.text(_visibilityDescriptionKey(_visibility)),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: tokens.colors.textSecondary),
                  ),
                ],
              ),
            ),
          ProfileEditSection(
            title: profileShowcaseCopy(context, 'editBasics'),
            children: [
              ProfileEditLabeledRow(
                label: strings.text('profile.edit.avatar'),
                child: Row(
                  children: [
                    PersonalProfileAvatar(
                      key: const Key('profile-current-avatar'),
                      callSign: widget.projection.callSign,
                      styleIndex: _avatarStyle,
                      imageData: widget.projection.avatarImageData,
                      size: tokens.density.controlHeight,
                    ),
                    SizedBox(width: tokens.space.sm),
                    const Flexible(child: AccountAvatarEditor()),
                  ],
                ),
              ),
              ProfileEditLabeledRow(
                label: strings.text('profile.edit.wallpaper'),
                note: strings.text('profile.edit.wallpaperDescription'),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: tokens.space.md,
                    runSpacing: tokens.space.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _CurrentBackgroundSelection(
                        wallpaperId: _wallpaperId,
                        preset: PersonalProfileWallpaperCatalog.resolve(
                          _wallpaperId,
                        ),
                        onChoose: _saving ? null : _chooseBackground,
                      ),
                      const CigFankitNoticeButton(
                        key: Key('profile-editor-cig-fankit-notice'),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: tokens.space.sm),
              ProfileEditLabeledRow(
                label: strings.text('profile.edit.callSign'),
                topAligned: true,
                child: Semantics(
                  label: strings.text('profile.edit.callSign'),
                  child: StarBridgeFieldFrame(
                    enabled: !_saving,
                    builder: (_, focus) => TextField(
                      key: const Key('profile-call-sign-field'),
                      focusNode: focus,
                      controller: _callSignController,
                      maxLength: 32,
                      decoration: InputDecoration(
                        // The game ID line joins the call sign note (plan A).
                        // A sentence ends itself; no dot after its full stop.
                        helperText:
                            [
                              if (widget.projection.local?.accountCallSign ==
                                  true)
                                strings.text('profile.callsign.hint'),
                              '${strings.text('profile.edit.gameHandle')} '
                                  '@${widget.projection.gameHandle}',
                            ].join(
                              strings.locale.languageCode == 'en' ? ' · ' : ' ',
                            ),
                        helperMaxLines: 3,
                        errorText: _callSignTooLong
                            ? strings.text('profile.callsign.tooLong')
                            : null,
                        // Account callsigns count with the legacy rule (CJK counts 2).
                        counterText:
                            widget.projection.local?.accountCallSign == true
                            ? '${CallsignRules.weight(_callSignController.text.trim())}'
                                  '/${CallsignRules.maxWeight}'
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                      contextMenuBuilder: starBridgeTextContextMenu,
                    ),
                  ),
                ),
              ),
              SizedBox(height: tokens.space.xs),
              ProfileEditLabeledRow(
                label: strings.text('profile.edit.about'),
                topAligned: true,
                child: Semantics(
                  label: strings.text('profile.edit.about'),
                  child: StarBridgeFieldFrame(
                    enabled: !_saving,
                    builder: (_, focus) => TextField(
                      key: const Key('profile-about-field'),
                      focusNode: focus,
                      controller: _aboutController,
                      minLines: 2,
                      maxLines: 7,
                      maxLength: 500,
                      decoration: const InputDecoration(),
                      contextMenuBuilder: starBridgeTextContextMenu,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (widget.projection.local case final local?) ...[
            ProfileEditSection(
              title: showOnProfile,
              children: [
                if (widget.onLayoutChanged != null)
                  for (final id in PersonalProfileShowcaseIds.railSwitches)
                    visibilityRow(
                      id,
                      profileShowcaseCopy(
                        context,
                        id == PersonalProfileShowcaseIds.salute
                            ? 'salute'
                            : 'progress',
                      ),
                      PersonalProfileShowcases.railVisible(
                        widget.moduleLayout,
                        id,
                      ),
                      (value) => _toggleRail(id, value),
                    ),
                visibilityRow(
                  'play-style',
                  strings.text('profile.position.title'),
                  _playStyleVisible,
                  (value) => setState(() => _showPlayStyle = value),
                ),
              ],
            ),
            ProfileEditSection(
              title: strings.text('profile.position.title'),
              children: [
                PersonalProfilePlayStyleEditor(
                  rhythmControl: ProfileActivityRhythmField(
                    value: _currentSchedule.rhythm,
                    onChanged: _saving
                        ? null
                        : (rhythm) {
                            final current = _currentSchedule;
                            setState(
                              () => _schedule = PersonalProfileSchedule(
                                timeZoneId: current.timeZoneId,
                                rhythm: rhythm,
                                windows: current.windows,
                              ),
                            );
                          },
                  ),
                  initial: _playStyle,
                  projection: widget.projection,
                  enabled: !_saving,
                  onChanged: (value) => _playStyle = value,
                ),
                PersonalProfileScheduleEditor(
                  autoZone: autoZone?.enabled,
                  autoZoneInherited: autoZone?.inherited ?? false,
                  onAutoZoneChanged: autoZone?.onChanged,
                  initiallyChanged: _schedule != null,
                  initial: _currentSchedule,
                  timeZones: local.timeZones,
                  enabled: !_saving,
                  onChanged: (value) => _schedule = value,
                ),
              ],
            ),
          ],
        ],
      ),
    );
    final actions = Wrap(
      spacing: tokens.space.sm,
      runSpacing: tokens.space.sm,
      children: [
        StarBridgeActionButton(
          controlKey: const Key('profile-edit-cancel'),
          onActivate: _saving ? null : (_) => widget.onCancel(),
          child: Text(strings.text('common.cancel')),
        ),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.primary,
          controlKey: const Key('profile-save'),
          onActivate:
              _saving ||
                  (widget.ownerRequiresReload ?? _requiresReload) ||
                  _callSignController.text.trim().isEmpty ||
                  _callSignTooLong
              ? null
              : (_) => _save(),
          child: Text(
            strings.text(
              _saving
                  ? 'profile.edit.saving'
                  : widget.projection.local != null
                  ? 'profile.local.save'
                  : 'common.save',
            ),
          ),
        ),
      ],
    );
    return StarBridgeSurface(
      key: const Key('profile-editor-panel'),
      role: SurfaceRole.raised,
      padding: EdgeInsets.all(tokens.space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              // Plan A: the note sits on the title line.
              final title = Wrap(
                spacing: tokens.space.md,
                runSpacing: tokens.space.xxs,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  Text(
                    strings.text('profile.edit.title'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  Text(
                    strings.text(
                      widget.projection.local?.localOnlyEdits == true
                          ? 'profile.local.onlySaved'
                          : widget.projection.local != null
                          ? widget.projection.local!.accountCallSign
                                ? 'profile.local.accountDescription'
                                : 'profile.local.description'
                          : 'profile.edit.description',
                    ),
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: tokens.colors.textSecondary),
                  ),
                ],
              );
              if (constraints.maxWidth < 680) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    title,
                    SizedBox(height: tokens.space.md),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: actions,
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: title),
                  SizedBox(width: tokens.space.lg),
                  actions,
                ],
              );
            },
          ),
          SizedBox(height: tokens.space.lg),
          Divider(
            height: tokens.stroke.hairline,
            color: tokens.surfaces.raised.border,
          ),
          SizedBox(height: tokens.space.lg),
          if (widget.projection.failureKey case final failure?) ...[
            _saveFailureNotice(failure),
            if (failure == 'profile.wallpaper.openDownloadStatus')
              StarBridgeActionButton(
                controlKey: const Key('profile-wallpaper-open-status'),
                onActivate: _chooseBackground,
                child: Text(strings.text('profile.wallpaper.decorations')),
              ),
            SizedBox(height: tokens.space.md),
          ],
          if (_validationError) ...[
            Text(
              strings.text('profile.collab.invalid'),
              key: const Key('profile-validation-error'),
              style: TextStyle(color: tokens.colors.warning),
            ),
            SizedBox(height: tokens.space.md),
          ],
          ExcludeFocus(
            excluding: _saving,
            child: AbsorbPointer(
              absorbing: _saving,
              child: Form(key: _formKey, child: form),
            ),
          ),
        ],
      ),
    );
  }

  Widget _saveFailureNotice(String failure) {
    if (failure == 'profile.ships.showcaseFull') {
      return ProfileShowcaseLimitNotice(
        achievement:
            ProfileAchievementSlots.count(widget.moduleLayout) >
            ProfileAchievementSlots.count(widget.projection.moduleLayout),
        layout: widget.moduleLayout,
        saved:
            widget.projection.local?.confirmedModuleLayout ??
            widget.projection.moduleLayout,
        onLayoutChanged: _saving ? null : widget.onLayoutChanged,
        saveRejected: true,
      );
    }

    return Text(
      AppStrings.of(context).text(failure),
      key: const Key('profile-save-error'),
      style: TextStyle(color: context.tokens.colors.warning),
    );
  }

  Future<void> _save() async {
    if (_saving || (widget.ownerRequiresReload ?? _requiresReload)) return;
    if (!(_formKey.currentState?.validate() ?? false)) {
      setState(() => _validationError = true);
      return;
    }
    setState(() {
      _sending = true;
      _validationError = false;
    });
    final result = await widget.onSave(
      PersonalProfileEdit(
        callSign: _callSignController.text,
        about: _aboutController.text,
        avatarStyle: _avatarStyle,
        wallpaperId: _wallpaperId,
        visibility: _visibility,
        moduleLayout: _moduleLayout,
        playStyle: _playStyle,
        schedule: _schedule,
        achievementShowcase: widget.achievementShowcase,
      ),
    );
    if (!mounted) {
      return;
    }
    if (result.outcome == PersonalProfileActionOutcome.completed) {
      widget.onSaved();
      return;
    }
    setState(() {
      _sending = false;
      _requiresReload = result.requiresReload;
    });
  }

  Future<void> _chooseBackground(InteractionSource source) async {
    final selectedId = await showStarBridgeDialog<String>(
      context,
      source: source,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      onRouteCreated: (route) {
        _backgroundRoute = route;
        unawaited(
          route.completed.then((_) {
            if (identical(_backgroundRoute, route)) _backgroundRoute = null;
          }),
        );
      },
      builder: wallpaperDialogBuilder(
        context,
        (context) => Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: SafeArea(
            child: ProfileWallpaperPickerDialog(
              selectedId: _wallpaperId,
              currentId: widget.projection.wallpaperId,
            ),
          ),
        ),
      ),
    );
    if (!mounted || selectedId == null || selectedId == _wallpaperId) {
      return;
    }
    setState(() => _wallpaperId = selectedId);
    widget.onWallpaperChanged(selectedId);
  }
}

class _CurrentBackgroundSelection extends StatelessWidget {
  const _CurrentBackgroundSelection({
    required this.preset,
    required this.wallpaperId,
    required this.onChoose,
  });

  final PersonalProfileWallpaperPreset preset;
  final String wallpaperId;
  final ValueChanged<InteractionSource>? onChoose;

  /// A small thumbnail, the background's name and the button (plan A).
  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Wrap(
      spacing: tokens.space.sm,
      runSpacing: tokens.space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (preset.isPicture || preset.id != wallpaperId)
          SizedBox(
            width: 72,
            child: preset.id == wallpaperId
                ? ProfileWallpaperPickerPreview(preset: preset)
                : AspectRatio(
                    aspectRatio: 16 / 9,
                    child: WallpaperPickerThumbnail(id: wallpaperId),
                  ),
          ),
        Text(
          preset.isPicture
              ? preset.displayNumber
              : preset.id == wallpaperId
              ? strings.text(preset.labelKey)
              : wallpaperId,
          key: const Key('profile-background-current-name'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        StarBridgeActionButton(
          controlKey: const Key('profile-background-picker-open'),
          onActivate: onChoose,
          child: Text(strings.text('profile.edit.backgroundChoose')),
        ),
      ],
    );
  }
}

String _visibilityKey(PersonalProfileVisibility visibility) =>
    switch (visibility) {
      PersonalProfileVisibility.everyone => 'profile-visibility-public',
      PersonalProfileVisibility.friendsFleetAndOrganizations ||
      PersonalProfileVisibility.friendsAndMainFleet =>
        'profile-visibility-friends-and-main-fleet',
      PersonalProfileVisibility.friendsOnly =>
        'profile-visibility-friends-only',
      PersonalProfileVisibility.onlyMe => 'profile-visibility-private',
    };

String _visibilityDescriptionKey(
  PersonalProfileVisibility visibility,
) => switch (visibility) {
  PersonalProfileVisibility.everyone => 'profile.visibility.publicDescription',
  PersonalProfileVisibility.friendsAndMainFleet =>
    'profile.visibility.friendsAndMainFleetDescription',
  PersonalProfileVisibility.friendsFleetAndOrganizations =>
    'profile.visibility.related',
  PersonalProfileVisibility.friendsOnly =>
    'profile.visibility.friendsOnlyDescription',
  PersonalProfileVisibility.onlyMe => 'profile.visibility.privateDescription',
};
