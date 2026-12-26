import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../shell/chrome/presence_label.dart';
import '../shell/chrome/shell_chrome_projection.dart';
import 'account_presence_scope.dart';

/// The own profile's app status, with the confirmed invisible rule applied.
/// The key is 'presence.invisible' while the user is invisible and
/// 'presence.unknown' while a change is being written; [showsGame] is then
/// false and the caller leaves the game state out, as the home page does.
class OwnPresenceBuilder extends StatelessWidget {
  const OwnPresenceBuilder({
    required this.presence,
    required this.builder,
    super.key,
  });

  final ValueListenable<ShellChromeProjection> presence;
  final Widget Function(
    BuildContext context,
    ShellChromeProjection current,
    String presenceKey,
    bool showsGame,
  )
  builder;

  @override
  Widget build(BuildContext context) {
    final manual = AccountPresenceScope.maybeOf(
      context,
    )?.connection?.source.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([presence, manual]),
      builder: (context, _) {
        final current = presence.value;
        final visibility = ownVisibilityKey(current, manual);
        return builder(
          context,
          current,
          visibility ?? current.presenceKey,
          visibility == null,
        );
      },
    );
  }
}
