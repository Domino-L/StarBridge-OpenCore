import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/shell/chrome/shell_chrome_projection.dart';

import 'package:flutter/foundation.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import 'personal_profile_editor.dart';
import 'profile_background_reset_notice.dart';
import '../gameplay_time/gameplay_time_controller.dart';
import '../gameplay_time/gameplay_account_total.dart';
import 'personal_profile_models.dart';
import 'personal_profile_read_status.dart';
import 'personal_profile_draft.dart';
import 'personal_profile_public_header.dart';
import 'personal_profile_trade_strip.dart';
import 'personal_profile_module_grid.dart';
import 'personal_profile_summary.dart';
import 'personal_profile_showcase_frame.dart';
import 'personal_profile_side_rail.dart';
import 'personal_profile_steam_header.dart';

/// The available profile: banners, the identity card, the section heading
/// and the module grid. Split from personal_profile_page.dart (2026-10-20)
/// so the page stays under the 800-line limit.
class PersonalProfileView extends StatelessWidget {
  const PersonalProfileView({
    super.key,
    required this.readSource,
    required this.readPhase,
    required this.editorKey,
    this.initialDraft,
    this.ownerRequiresReload,
    required this.onVisibility,
    required this.projection,
    this.presence,
    this.ownerFacts,
    this.gameplayTime,
    required this.visitorPreview,
    this.isVisitor = false,
    this.visitorActions,
    this.offline = false,
    this.readOnlyOwnerImportPending = false,
    required this.editing,
    required this.layout,
    required this.onPreview,
    required this.onExitPreview,
    required this.onEdit,
    required this.onCancelEdit,
    required this.onSaved,
    required this.onSave,
    required this.onRefresh,
    required this.onLayoutChanged,
    required this.onWallpaperChanged,
    this.achievementPicks,
    this.onAchievementPicksChanged,
  });

  final PersonalProfileEditorDraft? initialDraft;
  final InteractionSource readSource;
  final int readPhase;
  final bool? ownerRequiresReload;
  final PersonalProfileProjection projection;
  final PersonalProfilePublicFacts? ownerFacts;
  final VoidCallback? onVisibility;
  final GameplayTimeController? gameplayTime;
  final ValueListenable<ShellChromeProjection>? presence;
  final bool visitorPreview;
  final bool isVisitor;
  final Widget Function(PersonalProfileProjection)? visitorActions;
  final bool offline;
  final bool readOnlyOwnerImportPending;
  final bool editing;
  final List<PersonalProfileModuleLayoutItem> layout;
  final VoidCallback onPreview;
  final VoidCallback onExitPreview;
  final VoidCallback onEdit;
  final GlobalKey<PersonalProfileEditorPanelState> editorKey;
  final VoidCallback onCancelEdit;
  final VoidCallback onSaved;
  final VoidCallback onRefresh;
  final Future<PersonalProfileActionResult> Function(PersonalProfileEdit edit)
  onSave;
  final ValueChanged<List<PersonalProfileModuleLayoutItem>> onLayoutChanged;
  final ValueChanged<String> onWallpaperChanged;

  /// The owner's achievement picks shown on the page (the draft while
  /// editing).
  final List<String>? achievementPicks;
  final ValueChanged<List<String>>? onAchievementPicksChanged;

  // No public window: the rail keeps its trade block with a quiet "not set
  // yet" line instead of an empty column (user 12-12, replaces 10-21).
  Widget get _visitorTradeStrip => ProfileTradeStrip(
    data: projection.publicTradeWindow?.toStripData(),
    isSelf: false,
  );

  Widget _restrictedColumn(BuildContext context) {
    Widget column(Widget? trade) => PersonalProfileSteamColumn(
      header: PersonalProfileSteamHeader(
        projection: projection,
        isSelf: !isVisitor,
        publicOnly: true,
        actions: isVisitor ? visitorActions?.call(projection) : null,
      ),
      main: PersonalProfileShield(
        visibility: projection.visibility,
        showScope: !projection.defaultedPage,
        tradePublic: trade is! ProfileTradeStrip || trade.data != null,
      ),
      rail: PersonalProfileSideRail(
        projection: projection,
        isSelf: false,
        publicOnly: true,
        ownerFacts: visitorPreview && projection.defaultedPage
            ? ownerFacts
            : null,
        trade: trade,
      ),
    );

    if (projection.restricted) return column(_visitorTradeStrip);
    final preview = ProfileTradeStripScope.build(
      context,
      ProfileTradeStripView.restrictedVisitor,
    );
    if (preview case ProfileTradePreviewSource source) {
      return source.withRestrictedPreview(column);
    }
    return column(preview);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isVisitor && !visitorPreview && !offline)
          if (projection.backgroundReset case final reset?)
            ProfileBackgroundResetNotice(key: ObjectKey(reset), reset: reset),
        if (visitorPreview) ...[
          PersonalProfileVisitorPreviewBanner(onExit: onExitPreview),
          SizedBox(height: tokens.space.md),
        ],
        if (projection.operation == PersonalProfileOperation.refreshing) ...[
          PersonalProfileReadProgress(
            key: ValueKey(('profile-refresh-wait', readPhase)),
            label: AppStrings.of(context).text('profile.syncing'),
            source: readSource,
          ),
          SizedBox(height: tokens.space.sm),
        ],
        if ((projection.refreshFailed, projection.synchronizedAtUtc) case (
          true,
          final at?,
        )) ...[
          Text(
            AppStrings.of(context)
                .text('profile.syncFailedAt')
                .replaceAll(
                  '{time}',
                  '${MaterialLocalizations.of(context).formatShortDate(at.toLocal())} '
                      '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal()))}',
                ),
            key: const Key('profile-sync-failed'),
            style: TextStyle(color: tokens.colors.warning),
          ),
          SizedBox(height: tokens.space.sm),
        ],
        if (projection.refreshFailed && !visitorPreview && !isVisitor) ...[
          StarBridgeActionButton(
            controlKey: const Key('profile-sync-retry'),
            onActivate:
                editing || projection.operation != PersonalProfileOperation.none
                ? null
                : (_) => onRefresh(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const StarBridgeIcon(StarBridgeIconSemantic.refresh),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    AppStrings.of(context).text('profile.unavailable.retry'),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: tokens.space.sm),
        ],
        // Visitors and owner previews share the same public header and shield.
        if (projection.restricted || visitorPreview && !projection.isPublic)
          _restrictedColumn(context)
        else ...[
          if (editing) ...[
            PersonalProfileEditorPanel(
              key: editorKey,
              initialDraft: initialDraft,
              ownerRequiresReload: ownerRequiresReload,
              projection: projection,
              onSave: onSave,
              onCancel: onCancelEdit,
              onSaved: onSaved,
              moduleLayout: layout,
              onLayoutChanged: onLayoutChanged,
              achievementShowcase: achievementPicks,
              onWallpaperChanged: onWallpaperChanged,
            ),
            SizedBox(height: tokens.space.md),
          ],
          ..._notices(context),
          PersonalProfileSteamColumn(
            key: const Key("profile-content-column"),
            header: _withOwnerHours(
              (hours) => PersonalProfileSteamHeader(
                projection: projection,
                isSelf: !isVisitor,
                presence: visitorPreview || isVisitor ? null : presence,
                gameplayHours: hours,
                accountFacts: !isVisitor && !offline
                    ? ownerFacts
                    : projection.accountFacts,
                showAchievementCount: !isVisitor && !visitorPreview,
                actions: isVisitor
                    ? visitorActions?.call(projection)
                    : !offline && !visitorPreview && !editing
                    ? PersonalProfileSectionHeading(
                        projection: projection,
                        showOwnerActions: true,
                        showTitle: false,
                        onPreview: onPreview,
                        onEdit: onEdit,
                        onRefresh: onRefresh,
                        onVisibility: onVisibility,
                      )
                    : null,
              ),
            ),
            main: ExcludeFocus(
              excluding: projection.operation != PersonalProfileOperation.none,
              child: AbsorbPointer(
                absorbing:
                    projection.operation != PersonalProfileOperation.none,
                child: PersonalProfileModuleGrid(
                  projection: projection,
                  visitorView: visitorPreview || isVisitor,
                  editing: editing,
                  layout: layout,
                  onLayoutChanged: onLayoutChanged,
                  isVisitor: isVisitor,
                  includeLocalTime: !visitorPreview && !isVisitor,
                  gameplayTime: isVisitor ? null : gameplayTime,
                  achievementPicks: achievementPicks,
                  onBeginEdit: offline || !projection.canEdit ? null : onEdit,
                  onAchievementPicksChanged: onAchievementPicksChanged,
                ),
              ),
            ),
            rail: _withOwnerHours(
              (hours) => PersonalProfileSideRail(
                projection: projection,
                isSelf: !isVisitor && !visitorPreview,
                preview: visitorPreview,
                ownerFacts: !isVisitor && !offline ? ownerFacts : null,
                tradeIncludesSummary: !isVisitor && !offline,
                presence: visitorPreview || isVisitor ? null : presence,
                gameplayHours: hours,
                trade: isVisitor
                    ? _visitorTradeStrip
                    : ProfileTradeStripScope.build(
                        context,
                        visitorPreview
                            ? ProfileTradeStripView.visitor
                            : ProfileTradeStripView.owner,
                      ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  int? get _documentMinutes => projection.local?.remoteAvailable == false
      ? null
      : projection.gameplayMinutes;

  /// The rail's playtime hours, the same kind for the owner and visitors
  /// (user 11-11): the account total only, never this PC's own count.
  /// Visitors read the page's total; the owner's follow the account total the
  /// gameplay controller read ([ownerAccountMinutes]), else the document.
  Widget _withOwnerHours(Widget Function(int? hours) build) {
    int? hours(int? minutes) => minutes == null ? null : minutes ~/ 60;
    if (isVisitor || visitorPreview) return build(hours(_documentMinutes));
    final controller = gameplayTime;
    if (controller == null) {
      return build(hours(ownerAccountMinutes(null, _documentMinutes)));
    }
    return ValueListenableBuilder<GameplayTimeView>(
      valueListenable: controller,
      builder: (context, state, _) =>
          build(hours(ownerAccountMinutes(state, _documentMinutes))),
    );
  }

  /// Owner notices that sit between the editor and the page column.
  List<Widget> _notices(BuildContext context) {
    final tokens = context.tokens;
    return [
      if (projection.defaultedPage && !isVisitor && !visitorPreview)
        Text(
          AppStrings.of(context).text('profile.ownerRead.neverSaved'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      if (!visitorPreview &&
          !offline &&
          (readOnlyOwnerImportPending ||
              !isVisitor && projection.local?.autoImportPending == true)) ...[
        Text(
          AppStrings.of(context).text('profile.local.autoImportPending'),
          key: const Key('profile-auto-import-pending'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: tokens.colors.textSecondary),
        ),
        SizedBox(height: tokens.space.sm),
      ],
      if (!projection.allowEditing && !visitorPreview && !isVisitor) ...[
        Row(
          children: [
            StarBridgeIcon(
              StarBridgeIconSemantic.privacy,
              size: tokens.icons.small,
              color: tokens.colors.textSecondary,
            ),
            SizedBox(width: tokens.space.xs),
            Expanded(
              child: Text(
                AppStrings.of(context).text(
                  offline
                      ? 'profile.offline.notice'
                      : 'profile.readOnly.notice',
                ),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.colors.textSecondary),
              ),
            ),
          ],
        ),
        SizedBox(height: tokens.space.sm),
      ],
      if (!projection.isPublic &&
          !visitorPreview &&
          !isVisitor &&
          !editing &&
          !offline) ...[
        PersonalProfilePublicHeaderNote(visibility: projection.visibility),
        SizedBox(height: tokens.space.sm),
      ],
      if (offline &&
          projection.local?.remoteAvailable == true &&
          projection.local?.savedAt != null) ...[
        Text(
          AppStrings.of(context)
              .text('profile.offline.confirmedAt')
              .replaceAll(
                '{time}',
                projection.local!.savedAt!.toLocal().toString(),
              ),
          key: const Key('profile-offline-confirmed-at'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        SizedBox(height: tokens.space.sm),
      ],
      if (projection.local?.needsCreation == true && !editing) ...[
        Text(
          AppStrings.of(context).text('profile.local.firstSteps'),
          key: const Key('profile-local-first-steps'),
        ),
        SizedBox(height: tokens.space.sm),
      ],
      if (projection.local?.remoteAvailable == false) ...[
        Text(
          AppStrings.of(context).text('profile.local.remoteUnavailable'),
          key: const Key('profile-local-remote-unavailable'),
        ),
        SizedBox(height: tokens.space.sm),
      ],
    ];
  }
}

String _copy(BuildContext context, String key) {
  final locale = AppStrings.of(context).locale;
  final i = locale.languageCode == 'en'
      ? 2
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? 1
      : 0;
  return const {
    'shieldTitle': [
      '其余内容未公开',
      '其餘內容未公開',
      'The rest of this profile is not public',
    ],
    'shieldBody': [
      '可见范围：{scope}。头像、名字、简介、背景和交易时段始终公开。',
      '可見範圍：{scope}。頭像、名字、簡介、背景和交易時段始終公開。',
      'Visible to: {scope}. The avatar, name, About section, background and trading hours are always public.',
    ],
    'shieldBodyNoTrade': [
      '可见范围：{scope}。头像、名字、简介和背景始终公开。',
      '可見範圍：{scope}。頭像、名字、簡介和背景始終公開。',
      'Visible to: {scope}. The avatar, name, About section and background are always public.',
    ],
    'note': [
      '访客始终能看到你的头像、名字、简介、背景和交易时段；其余内容按可见范围（{scope}）显示。',
      '訪客始終能看到你的頭像、名字、簡介、背景和交易時段；其餘內容按可見範圍（{scope}）顯示。',
      'Visitors can always see your avatar, name, About section, background and trading hours. Your visibility setting ({scope}) applies to the rest.',
    ],
  }[key]![i];
}

/// Replaces the content below the identity card for a visitor outside the
/// profile's visibility. The public header stays visible.
class PersonalProfileShield extends StatelessWidget {
  const PersonalProfileShield({
    required this.visibility,
    this.showScope = true,
    this.tradePublic = true,
    super.key,
  });
  final PersonalProfileVisibility visibility;
  final bool showScope;

  /// False when there is no trade window to show: the line then names only
  /// what the visitor can actually see.
  final bool tradePublic;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final scope = AppStrings.of(context).text(visibility.labelKey);
    // Centred at its original size (user 12-12: "不要压小"); only the extra
    // vertical padding is gone so it sits level with the trade block.
    return StarBridgeSurface(
      key: const Key('profile-private-visitor-view'),
      role: SurfaceRole.raised,
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.xxl,
        vertical: tokens.space.lg,
      ),
      child: Column(
        children: [
          StarBridgeIcon(
            StarBridgeIconSemantic.privacy,
            size: tokens.icons.large,
            color: tokens.colors.textSecondary,
          ),
          SizedBox(height: tokens.space.md),
          Text(
            _copy(context, 'shieldTitle'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (showScope) ...[
            SizedBox(height: tokens.space.xs),
            Text(
              _copy(
                context,
                tradePublic ? 'shieldBody' : 'shieldBodyNoTrade',
              ).replaceAll('{scope}', scope),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.colors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tells an owner with a non-public profile what visitors still see.
class PersonalProfilePublicHeaderNote extends StatelessWidget {
  const PersonalProfilePublicHeaderNote({required this.visibility, super.key});
  final PersonalProfileVisibility visibility;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      key: const Key('profile-public-header-note'),
      children: [
        StarBridgeIcon(
          StarBridgeIconSemantic.privacy,
          size: tokens.icons.small,
          color: tokens.colors.textSecondary,
        ),
        SizedBox(width: tokens.space.xs),
        Expanded(
          child: Text(
            _copy(context, 'note').replaceAll(
              '{scope}',
              AppStrings.of(context).text(visibility.labelKey),
            ),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.colors.textSecondary),
          ),
        ),
      ],
    );
  }
}
