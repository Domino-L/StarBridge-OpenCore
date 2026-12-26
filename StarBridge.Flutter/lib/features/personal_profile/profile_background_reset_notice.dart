import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../points_shop/points_scope.dart';
import 'profile_background_reset_model.dart';

class ProfileBackgroundResetNotice extends StatefulWidget {
  const ProfileBackgroundResetNotice({required this.reset, super.key});

  final ProfileBackgroundReset reset;

  @override
  State<ProfileBackgroundResetNotice> createState() =>
      _ProfileBackgroundResetNoticeState();
}

class _ProfileBackgroundResetNoticeState
    extends State<ProfileBackgroundResetNotice> {
  // Reopening the same snapshot (e.g. after preview) must not replay it.
  static final _shown = Expando<bool>();
  late final bool _first;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _first = _shown[widget.reset] != true;
    _shown[widget.reset] = true;
  }

  void _close() => setState(() => _closed = true);

  @override
  Widget build(BuildContext context) {
    if (!_first || _closed) return const SizedBox.shrink();
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.space.md),
      child: StarBridgeSurface(
        role: SurfaceRole.selected,
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space.lg,
          vertical: tokens.space.md,
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: tokens.space.md,
          runSpacing: tokens.space.sm,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(strings.text('profile.wallpaper.reset')),
            ),
            PointsShopAvailabilityBuilder(
              builder: (context, available) {
                const intent = OpenDestinationIntent(pointsShopRoute);
                final action = Actions.maybeFind<OpenDestinationIntent>(
                  context,
                  intent: intent,
                );
                return Wrap(
                  spacing: tokens.space.sm,
                  children: [
                    if (available && action?.isEnabled(intent) == true)
                      StarBridgeActionButton(
                        controlKey: const Key('profile-reset-shop'),
                        onActivate: (_) {
                          if (openPointsShop(
                                context,
                                focusItemId: widget.reset.setId,
                              ) &&
                              mounted) {
                            _close();
                          }
                        },
                        child: Text(strings.text('profile.wallpaper.openShop')),
                      ),
                    StarBridgeActionButton(
                      controlKey: const Key('profile-reset-dismiss'),
                      onActivate: (_) => _close(),
                      child: Text(
                        MaterialLocalizations.of(context).closeButtonLabel,
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
