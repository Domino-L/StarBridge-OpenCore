// Board preview only (D715 top-bar game recognition notice). Not a gate.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/composition/shell_top_bar_composition.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/game_recognition_indicator.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_top_bar.dart';
import 'package:starbridge_flutter/features/game_log/game_recognition_notice.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/restricted_files.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;

ShellTopBar _withNotice(ShellTopBar b, Widget notice) => ShellTopBar(
  brand: b.brand,
  accountWallpaperId: b.accountWallpaperId,
  accountWallpaperBuilder: b.accountWallpaperBuilder,
  selected: b.selected,
  titleKey: b.titleKey,
  interaction: b.interaction,
  topBarDestinations: b.topBarDestinations,
  accountMenuDestinations: b.accountMenuDestinations,
  projection: b.projection,
  shellChrome: b.shellChrome,
  mode: b.mode,
  onSelect: b.onSelect,
  onPrepareWindow: b.onPrepareWindow,
  onAccountLogin: b.onAccountLogin,
  onAccountLogout: b.onAccountLogout,
  onAccountIssueAction: b.onAccountIssueAction,
  onAuthorizationUpgrade: b.onAuthorizationUpgrade,
  windowChrome: b.windowChrome,
  quietIndicator: b.quietIndicator,
  pointsIndicator: b.pointsIndicator,
  sharingIndicator: Row(
    mainAxisSize: MainAxisSize.min,
    children: [notice, ?b.sharingIndicator],
  ),
);

ShellChromeProjection _signedIn(ShellChromeProjection b) =>
    ShellChromeProjection(
      overlay: b.overlay,
      accountLabel: 'Pilot-Example',
      presenceKey: 'presence.online',
      syncKey: b.syncKey,
      friendAttentionCount: 0,
      notificationCount: 0,
      accountSignedIn: true,
    );

void main() {
  setUpAll(loadFonts);
  const cases = [
    (
      'paused',
      GameRecognitionNotice(
        kind: GameRecognitionNoticeKind.paused,
        reason: GameRecognitionNoticeReason.readError,
      ),
    ),
    (
      'confirm',
      GameRecognitionNotice(
        kind: GameRecognitionNoticeKind.confirmHandle,
        reason: GameRecognitionNoticeReason.confirmRequired,
      ),
    ),
  ];
  for (final light in [false, true]) {
    for (final mode in [ShellLayoutMode.wide, ShellLayoutMode.iconOnly]) {
      for (final (name, notice) in cases) {
        for (final hover in [false, true]) {
          final file =
              'goldens/recognition-$name-${light ? 'light' : 'dark'}-${mode.name}${hover ? '-hover' : ''}.png';
          restrictedTestWidgets(file, (t) async {
            size(t, const Size(1280, 200));
            final app = AppComposition.forShellReview(
              windowChrome: InMemoryWindowChrome(),
            );
            try {
              await t.pumpWidget(
                scopedApp(
                  Scaffold(
                    body: Builder(
                      builder: (context) => Align(
                        alignment: Alignment.topCenter,
                        child: _withNotice(
                          composeShellTopBar(
                            composition: app,
                            selected: app.features.byRoute('/settings/account'),
                            projection: name == 'paused'
                                ? _signedIn(app.shellChrome.projection.value)
                                : app.shellChrome.projection.value,
                            mode: mode,
                            context: context,
                            onSelect: (_) {},
                            onPrivacy: () {},
                          ),
                          GameRecognitionIndicator(
                            notice: ValueNotifier<GameRecognitionNotice?>(
                              notice,
                            ),
                            onOpen: () {},
                            compact: mode != ShellLayoutMode.wide,
                          ),
                        ),
                      ),
                    ),
                  ),
                  InteractionSuite.standard,
                  light: light,
                ),
              );
              await t.pumpAndSettle();
              if (hover) {
                final g = await t.createGesture(kind: PointerDeviceKind.mouse);
                await g.addPointer(location: Offset.zero);
                await g.moveTo(
                  t.getCenter(
                    find.byKey(const Key('game-recognition-indicator')),
                  ),
                );
                await t.pump(const Duration(seconds: 2));
                await t.pumpAndSettle();
              }
              await expectLater(
                find.byType(MaterialApp),
                matchesGoldenFile(file),
              );
            } finally {
              await t.pumpWidget(const SizedBox.shrink());
              app.dispose();
            }
          }, kind: 'golden', path: 'test/app/previews/$file');
        }
      }
    }
  }
}
