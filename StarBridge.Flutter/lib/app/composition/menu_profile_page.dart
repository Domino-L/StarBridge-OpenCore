import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../shared/inline_image_cache.dart';

import '../../features/personal_profile/personal_profile_module.dart';
import '../../features/personal_profile/personal_profile_models.dart';
import '../../features/personal_profile/personal_profile_page.dart';
import '../../features/personal_profile/profile_wallpaper_packs.dart';
import '../../features/personal_profile/profile_background_reset_notice.dart';
import '../menu_overlay/menu_profile_view.dart';
import '../menu_overlay/menu_profile_visitor_actions.dart';
import '../localization/app_strings.dart';

/// Display-only composition: no account, transport or write port in this engine.
/// D117: friend commands go to the primary engine as names through
/// [onFriendCommand]; it revalidates and runs them.
class MenuProfileWindowPage extends StatefulWidget {
  const MenuProfileWindowPage({
    super.key,
    required this.view,
    required this.onRefresh,
    this.wallpaperLookup,
    this.window = '',
    this.onFriendCommand,
    this.onMessage,
    this.onOpenRsi,
  });
  final MenuProfileView view;
  final VoidCallback onRefresh;
  final String window;
  final void Function(String mode, String command)? onFriendCommand;
  final VoidCallback? onMessage;
  final Future<bool> Function(String handle)? onOpenRsi;
  final WallpaperImageLookup? wallpaperLookup;
  @override
  State<MenuProfileWindowPage> createState() => _MenuProfileWindowPageState();
}

class _MenuProfileWindowPageState extends State<MenuProfileWindowPage> {
  final _images = InlineImageCache();
  late final _DisplayProfile module = _DisplayProfile(() => widget.onRefresh())
    ..update(widget.view);
  @override
  void didUpdateWidget(MenuProfileWindowPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.view.state != 'ready' && widget.view.state != 'loading') {
      _images.clear();
    }
    if (!identical(oldWidget.view, widget.view)) module.update(widget.view);
  }

  @override
  void dispose() {
    module.dispose();
    _images.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = _page();
    final reset = widget.view.ownerReset;
    if (reset == null) return page;
    // This read-only renderer also serves visitors. Only encodeSelf supplies
    // the notice. A later image update can republish the same owner read.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfileBackgroundResetNotice(
          key: ValueKey((
            widget.window,
            reset.previousWallpaperId,
            reset.setId,
          )),
          reset: reset,
        ),
        Expanded(child: page),
      ],
    );
  }

  Widget _page() => InlineImageCacheScope(
    cache: _images,
    child: PersonalProfilePage(
      module: module,
      isVisitor: true,
      wallpaperLookup: widget.wallpaperLookup,
      readOnlyOwnerImportPending: widget.view.autoImportPending,
      visitorActions: switch ((widget.view.social, widget.onFriendCommand)) {
        (final social?, final command?) =>
          (profile) => MenuProfileVisitorActions(
            window: widget.window,
            social: social,
            callsign: profile.callSign,
            gameHandle: profile.gameHandle,
            onCommand: command,
            onMessage: widget.onMessage,
            onOpenRsi: widget.onOpenRsi,
            onRefresh: widget.onRefresh,
          ),
        _ => null,
      },
      pageToolbar: StarBridgeActionButton(
        controlKey: const ValueKey('menu-profile-toolbar-refresh'),
        kind: StarBridgeActionKind.quiet,
        onActivate:
            widget.view.state == 'loading' || widget.view.state == 'revoked'
            ? null
            : (_) => widget.onRefresh(),
        child: Text(AppStrings.of(context).text('profile.refresh')),
      ),
    ),
  );
}

final class _DisplayProfile implements PersonalProfileModule {
  _DisplayProfile(this.read);
  final VoidCallback read;
  @override
  final ValueNotifier<PersonalProfileProjection> projection =
      ValueNotifier<PersonalProfileProjection>(
        const PersonalProfileProjection.loading(),
      );
  void update(MenuProfileView view) {
    if (view.state == 'ready' && view.snapshot != null) {
      projection.value = PersonalProfileProjection.fromSnapshot(view.snapshot!);
    } else if (view.state == 'loading') {
      projection.value =
          projection.value.availability == PersonalProfileAvailability.available
          ? projection.value.copyWith(
              operation: PersonalProfileOperation.refreshing,
            )
          : const PersonalProfileProjection.loading();
    } else {
      projection.value = PersonalProfileProjection.fromSnapshot(
        PersonalProfileSnapshot.unavailable(
          failureKey: view.state == 'notVisible'
              ? 'profile.visitor.notVisible'
              : view.state == 'revoked'
              ? 'profile.visitor.refreshMembers'
              : 'profile.error.unavailable',
        ),
      );
    }
  }

  @override
  Future<PersonalProfileActionResult> initialize() => refresh();
  @override
  Future<PersonalProfileActionResult> refresh() async {
    read();
    return const PersonalProfileActionResult(
      PersonalProfileActionOutcome.completed,
    );
  }

  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) async =>
      const PersonalProfileActionResult(PersonalProfileActionOutcome.rejected);
  @override
  void renameCommunity(String code, String name) {}
  @override
  void dispose() => projection.dispose();
}
