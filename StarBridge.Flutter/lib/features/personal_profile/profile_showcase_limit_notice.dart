import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../points_shop/points_scope.dart';
import '../points_shop/points_shop_models.dart'
    show favoriteShowcaseSlotItemId, achievementShowcaseSlotItemId;
import 'profile_showcase_extensions.dart';
import 'personal_profile_showcase_copy.dart';
import 'personal_profile_favorite_modules.dart';
import 'personal_profile_layout.dart';
import 'personal_profile_models.dart';

class ProfileShowcaseLimitNotice extends StatefulWidget {
  const ProfileShowcaseLimitNotice({
    required this.layout,
    required this.saved,
    this.onLayoutChanged,
    this.saveRejected = false,
    this.achievement = false,
    super.key,
  });

  final List<PersonalProfileModuleLayoutItem> layout;
  final List<PersonalProfileModuleLayoutItem> saved;
  final ValueChanged<List<PersonalProfileModuleLayoutItem>>? onLayoutChanged;
  final bool saveRejected, achievement;

  @override
  State<ProfileShowcaseLimitNotice> createState() =>
      _ProfileShowcaseLimitNoticeState();
}

class _ProfileShowcaseLimitNoticeState
    extends State<ProfileShowcaseLimitNotice> {
  PointsSlotTotals? _slots;

  /// After a rejection the ledger is read again; until that read answers,
  /// the client's total may be older than the one HK refused against.
  bool _awaitingLedger = false;

  List<PersonalProfileModuleLayoutItem> get layout => widget.layout;
  List<PersonalProfileModuleLayoutItem> get saved => widget.saved;
  ValueChanged<List<PersonalProfileModuleLayoutItem>>? get onLayoutChanged =>
      widget.onLayoutChanged;
  bool get saveRejected => widget.saveRejected;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final slots = PointsScope.maybeOf(context)?.slots;
    if (!identical(slots, _slots)) {
      _slots?.changes.removeListener(_ledgerAnswered);
      _slots = slots?..changes.addListener(_ledgerAnswered);
    }
    if (saveRejected && !_awaitingLedger) _rereadLedger();
  }

  @override
  void didUpdateWidget(ProfileShowcaseLimitNotice old) {
    super.didUpdateWidget(old);
    if (saveRejected && !old.saveRejected) _rereadLedger();
  }

  @override
  void dispose() {
    _slots?.changes.removeListener(_ledgerAnswered);
    super.dispose();
  }

  void _rereadLedger() {
    final slots = _slots;
    if (slots == null) return;
    _awaitingLedger = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(slots, _slots)) slots.refresh();
    });
  }

  void _ledgerAnswered() {
    if (_awaitingLedger && mounted) setState(() => _awaitingLedger = false);
  }

  @override
  Widget build(BuildContext context) {
    final slots = _slots;
    return ListenableBuilder(
      listenable: slots?.changes ?? const AlwaysStoppedAnimation(null),
      builder: (context, _) {
        if (widget.achievement) {
          final total = slots?.totalOf(achievementShowcaseSlotItemId);
          final count = layout
              .where(
                (e) =>
                    e.isVisible &&
                    ProfileAchievementSlots.ids.contains(e.moduleId),
              )
              .length;
          if (!saveRejected && (total == null || count < total)) {
            return const SizedBox.shrink();
          }
          return PointsShopAvailabilityBuilder(
            builder: (context, available) => Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: context.tokens.space.sm,
              children: [
                Text(
                  profileShowcaseCopy(
                    context,
                    saveRejected ? 'achievementRejected' : 'achievementLimit',
                  ).replaceAll('{n}', '$total'),
                  key: Key(
                    saveRejected
                        ? 'profile-save-error'
                        : 'profile-achievement-limit',
                  ),
                  style: TextStyle(color: context.tokens.colors.warning),
                ),
                if (available &&
                    (total ?? 1) < ProfileAchievementSlots.ids.length)
                  StarBridgeActionButton(
                    controlKey: Key(
                      saveRejected
                          ? 'profile-save-achievement-unlock'
                          : 'profile-achievement-unlock',
                    ),
                    onActivate: (_) => openPointsShop(
                      context,
                      focusItemId: achievementShowcaseSlotItemId,
                    ),
                    child: Text(profileShowcaseCopy(context, 'redeem')),
                  ),
              ],
            ),
          );
        }
        final total = slots?.totalOf(favoriteShowcaseSlotItemId);
        final count = ProfileFavoriteModules.visibleCount(layout);
        final allowed = ProfileFavoriteModules.allowed(total, saved);
        final excess = count - allowed;
        if (!saveRejected && (total == null || excess <= 0)) {
          return const SizedBox.shrink();
        }
        // After a rejection only a ledger read since then says how many to
        // remove (R1 P2). Until it answers, or without a ledger, the button
        // shows but cannot be pressed.
        final ledgerFresh = total != null && !_awaitingLedger;
        final extras = ProfileFavoriteModules.emptyExtras(
          layout,
          saved,
          saveRejected && !ledgerFresh
              ? count - ProfileFavoriteModules.visibleCount(saved)
              : excess,
        ).map((item) => item.moduleId).toSet();
        final canRemove = !saveRejected || (ledgerFresh && excess > 0);
        final strings = AppStrings.of(context);
        final warning = Text(
          saveRejected
              ? strings.text('profile.ships.showcaseFull')
              : strings
                    .text('profile.ships.overLimit')
                    .replaceAll('{k}', '$excess'),
          key: Key(
            saveRejected ? 'profile-save-error' : 'profile-showcase-over-limit',
          ),
          style: TextStyle(color: context.tokens.colors.warning),
        );
        return PointsShopAvailabilityBuilder(
          builder: (context, available) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              warning,
              if (available || (extras.isNotEmpty && onLayoutChanged != null))
                Wrap(
                  spacing: context.tokens.space.sm,
                  runSpacing: context.tokens.space.xs,
                  children: [
                    if (available)
                      StarBridgeActionButton(
                        controlKey: Key(
                          saveRejected
                              ? 'profile-showcase-unlock'
                              : 'profile-showcase-over-limit-unlock',
                        ),
                        onActivate: (_) => openPointsShop(
                          context,
                          focusItemId: favoriteShowcaseSlotItemId,
                        ),
                        child: Text(
                          strings.text(
                            saveRejected
                                ? 'profile.ships.showcaseUnlock'
                                : 'profile.ships.moduleLimitUnlock',
                          ),
                        ),
                      ),
                    if (extras.isNotEmpty && onLayoutChanged != null)
                      StarBridgeActionButton(
                        controlKey: Key(
                          saveRejected
                              ? 'profile-showcase-save-remove-empty'
                              : 'profile-showcase-remove-empty',
                        ),
                        onActivate: canRemove
                            ? (_) => onLayoutChanged!(
                                PersonalProfileLayout.singleColumn(
                                  layout.where(
                                    (item) => !extras.contains(item.moduleId),
                                  ),
                                ),
                              )
                            : null,
                        child: Text(
                          strings.text('profile.ships.removeEmptyExtras'),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
