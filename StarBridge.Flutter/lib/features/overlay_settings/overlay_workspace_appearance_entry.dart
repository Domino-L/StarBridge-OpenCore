import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_row.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/styles/approved_appearance_thumbnail.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'overlay_workspace_models.dart';
import 'overlay_workspace_projection.dart';
import 'overlay_workspace_rules.dart';

class OverlayWorkspaceAppearanceEntry extends StatelessWidget {
  const OverlayWorkspaceAppearanceEntry({
    required this.projection,
    required this.onPressed,
    super.key,
  });

  final OverlayWorkspaceProjection projection;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final snapshot = projection.snapshot!;
    final skin = overlayWorkspaceCurrentAppearanceId(
      projection.settings!,
      snapshot.appearances,
    );
    final appearance = snapshot.appearances
        .cast<OverlayWorkspaceAppearance?>()
        .firstWhere((entry) => entry?.id == skin, orElse: () => null);
    final locale = Localizations.localeOf(context);
    final english = locale.languageCode == 'en';
    final name = appearance == null
        ? _copy(context, 'overlay.workspace.appearance.unknown')
        : english
        ? appearance.displayNameEn
        : appearance.displayNameZh;
    final status = appearance?.isAvailable == false
        ? _copy(context, 'overlay.workspace.appearance.requiresQualification')
        : _copy(context, 'overlay.workspace.appearance.available');
    final statusColor = appearance?.isAvailable == false
        ? tokens.colors.warning
        : tokens.colors.success;
    return SizedBox(
      height: tokens.density.controlHeight + tokens.space.sm,
      child: Material(
        color: tokens.surfaces.ground.fill,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: tokens.surfaces.panel.border),
          borderRadius: tokens.shape.small,
        ),
        child: StarBridgeActionRow(
          controlKey: const Key('overlay-appearance-center-entry'),
          semanticLabel:
              '${_copy(context, 'overlay.workspace.appearance.current')} · $name · $status',
          onActivate: (_, _) => onPressed(),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: tokens.space.sm),
            child: Row(
              children: [
                ApprovedAppearanceThumbnail(skinId: skin),
                SizedBox(width: tokens.space.sm),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _copy(context, 'overlay.workspace.appearance.current'),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: tokens.colors.textSecondary),
                      ),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ],
                  ),
                ),
                SizedBox(width: tokens.space.sm),
                Text(
                  status,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: statusColor),
                ),
                SizedBox(width: tokens.space.xs),
                StarBridgeIcon(
                  StarBridgeIconSemantic.forward,
                  size: tokens.icons.small,
                  color: tokens.colors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _copy(BuildContext context, String key) =>
    AppStrings.of(context).text(key);

class OverlayAppearanceRequest extends ChangeNotifier {
  bool _pending = false;

  void ask() {
    _pending = true;
    notifyListeners();
  }

  bool take() {
    final pending = _pending;
    _pending = false;
    return pending;
  }
}

/// A route section request is local to this overlay destination.
class OverlayAppearanceEntryRequest
    extends InheritedNotifier<OverlayAppearanceRequest> {
  const OverlayAppearanceEntryRequest({
    required super.notifier,
    required super.child,
    super.key,
  });

  static bool take(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<OverlayAppearanceEntryRequest>()
          ?.notifier
          ?.take() ??
      false;
}
