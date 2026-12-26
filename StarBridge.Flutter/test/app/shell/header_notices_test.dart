import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/composition/shell_top_bar_composition.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/runtime/game_recognition_notice.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_top_bar.dart';
import 'package:starbridge_flutter/app/shell/widgets/window_controls.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/settings/application_update_status.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import '../../features/settings/local_privacy_page_test.dart' show app, viewport;

const _notice = GameRecognitionNotice(
  kind: GameRecognitionNoticeKind.playtimePaused,
  reason: GameRecognitionNoticeReason.playtimeIdentity,
);
final _warning = find.byKey(const Key('game-recognition-indicator'));
final _update = find.byKey(const Key('application-update-indicator'));

ApplicationUpdateStatus _check(String? version) => ApplicationUpdateStatus.parse({
  'schemaVersion': 1,
  'state': version == null ? 'up-to-date' : 'available',
  'currentVersion': '0.7.4.2',
  'availableVersion': version,
  'notes': null,
});

void main() {
  setUpAll(loadFonts);

  for (final (locale, warning, update, reason, tooltip, linked, pending)
      in const [
        (
          Locale('zh', 'CN'),
          'Handle 未核对',
          '有新版本',
          '本机游戏日志里的 Handle 还没和已验证的 Handle 核对上（游戏时长也暂停记录） · 打开账号与识别',
          '0.7.4.3 可以更新 · 打开更新',
          'RSI 账号已绑定，相关操作可用。',
          '账号还在连接，游戏时长稍后继续记录。',
        ),
        (
          Locale('zh', 'TW'),
          'Handle 未核對',
          '有新版本',
          '本機遊戲日誌裡的 Handle 還沒和已驗證的 Handle 核對上（遊戲時長也暫停記錄） · 打開帳號與識別',
          '0.7.4.3 可以更新 · 打開更新',
          'RSI 帳號已綁定，相關操作可用。',
          '帳號還在連線，遊戲時長稍後繼續記錄。',
        ),
        (
          Locale('en'),
          'Handle not matched',
          'Update available',
          "The Handle in this PC's game log does not match your verified Handle yet (playtime is paused too) · Open Account and recognition",
          '0.7.4.3 is ready · Open update',
          'Your RSI account is linked; related actions are available.',
          'Your account is still connecting. Playtime recording continues shortly.',
        ),
      ]) {
    testWidgets('$locale labels, tooltips and compact controls', (tester) async {
      final strings = AppStrings.resolve(locale);
      expect(strings.text('account.identity.writesAllowed'), linked);
      expect(strings.text('gameplay.ownerPending'), pending);
      final recognition = ValueNotifier<GameRecognitionNotice?>(_notice);
      final version = ValueNotifier<String?>('0.7.4.3');
      addTearDown(recognition.dispose);
      addTearDown(version.dispose);
      var accountClicks = 0, updateClicks = 0;
      for (final mode in ShellLayoutMode.values) {
        await tester.pumpWidget(
          app(
            Center(
              child: composeAccountIndicators(
                mode: mode,
                recognition: recognition,
                update: version,
                onOpenAccount: () => accountClicks++,
                onOpenUpdate: (_) => updateClicks++,
              ),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        final labels = mode == ShellLayoutMode.wide
            ? findsOneWidget
            : findsNothing;
        expect(find.text(warning), labels);
        expect(find.text(update), labels);
        for (final (target, icon, message) in [
          (_warning, StarBridgeIconSemantic.warning, reason),
          (_update, StarBridgeIconSemantic.refresh, tooltip),
        ]) {
          expect(target, findsOneWidget);
          final glyph = find.descendant(
            of: target,
            matching: find.byType(StarBridgeIcon),
          );
          expect(tester.widget<StarBridgeIcon>(glyph).semantic, icon);
          expect(
            find.byWidgetPredicate(
              (w) => w is StarBridgeTooltip && w.message == message,
            ),
            findsOneWidget,
          );
          await tester.tap(target);
          await tester.pumpAndSettle();
        }
        expect(accountClicks, mode.index + 1);
        expect(updateClicks, mode.index + 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('background work suppresses offers until available again', (
    tester,
  ) async {
    final source = ApplicationUpdateAvailability();
    addTearDown(source.dispose);
    await tester.pumpWidget(
      app(
        Center(
          child: composeAccountIndicators(
            mode: ShellLayoutMode.wide,
            recognition: null,
            update: source,
            onOpenAccount: () {},
            onOpenUpdate: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_update, findsNothing);
    void auto(String state, [String? version]) => source.automatic({
      'schemaVersion': 1,
      'state': state,
      'version': version,
    });

    auto('notifyOnly', '0.7.4.3');
    await tester.pump();
    expect(_update, findsOneWidget);
    auto('idle');
    await tester.pump();
    expect(_update, findsNothing);
    // Automatic updates off: the Host still names a newer release.
    auto('disabled', '0.7.4.3');
    await tester.pump();
    expect(_update, findsOneWidget);
    auto('disabled');
    await tester.pump();
    expect(_update, findsNothing);
    source.checked(_check('0.7.4.3'));
    auto('disabled');
    await tester.pump();
    expect(_update, findsOneWidget);
    for (final state in ['downloading', 'installing']) {
      auto(state, '0.7.4.3');
      source.checked(_check('0.7.4.3'));
      await tester.pump();
      expect(_update, findsNothing);
      auto('ready', '0.7.4.3');
      await tester.pump();
      expect(_update, findsOneWidget);
    }
    auto('installed');
    await tester.pump();
    expect(_update, findsNothing);
    source.checked(_check('0.7.4.3'));
    await tester.pump();
    expect(_update, findsOneWidget);
    source.checked(_check(null));
    await tester.pump();
    expect(_update, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('a release that was taken back goes out, a failed check does not', () {
    final source = ApplicationUpdateAvailability();
    addTearDown(source.dispose);
    void auto(
      String state, [
      String? version,
      bool testChannel = false,
      bool? installable,
    ]) => source.automatic({
      'schemaVersion': 1,
      'state': state,
      'version': version,
      'testChannel': testChannel,
      'manualInstallable': installable ?? version != null,
    });

    // Found by hand, named by the Host, then paused or blocked.
    auto('disabled');
    auto('disabled', '0.7.4.3');
    source.checked(_check('0.7.4.3'));
    expect(source.value, '0.7.4.3');
    auto('disabled');
    expect(source.value, isNull);
    // An older find does not come back after a newer one was taken back.
    source.checked(_check('0.7.4.3'));
    auto('disabled', '0.7.4.4');
    auto('disabled');
    expect(source.value, isNull);
    // Automatic updates on: the manual result stands until it is taken back,
    // also when the Host shows nothing but an idle scheduler.
    auto('idle', null, false, true);
    source.checked(_check('0.7.4.3'));
    auto('checking', null, false, true);
    auto('failed', null, false, true);
    expect(source.value, '0.7.4.3');
    auto('idle', null, false, false);
    expect(source.value, isNull);
    auto('disabled');
    expect(source.value, isNull);
    // A paused release goes out as well.
    auto('notifyOnly', '0.7.4.3');
    auto('paused', '0.7.4.3');
    expect(source.value, isNull);
    auto('pausedForGame');
    expect(source.value, isNull);
    source.checked(_check('0.7.4.3'));
    // Another channel starts over, in either state.
    auto('disabled', null, true);
    expect(source.value, isNull);
    source.checked(_check('0.7.4.3'));
    auto('idle');
    expect(source.value, isNull);
  });

  testWidgets(
    '1280 desktop bar keeps both marks between account and window controls',
    (tester) async {
      viewport(tester, const Size(1280, 800));
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
      );
      final recognition = ValueNotifier<GameRecognitionNotice?>(_notice);
      final version = ValueNotifier<String?>('0.7.4.3');
      addTearDown(composition.dispose);
      addTearDown(recognition.dispose);
      addTearDown(version.dispose);
      final mode = ShellLayoutResolver.resolve(1280);
      await tester.pumpWidget(
        app(
          ShellTopBar(
            selected: composition.features.byRoute('/settings/account'),
            topBarDestinations: composition.features.inRegion(
              NavigationRegion.topBar,
            ),
            accountMenuDestinations: composition.features.inRegion(
              NavigationRegion.accountMenu,
            ),
            projection: ShellChromeProjection(
              overlay: InMemoryShellChrome.connectedProjection.overlay,
              accountLabel: 'Pilot-Example',
              accountSignedIn: true,
              presenceKey: 'presence.online',
              syncKey: 'sync.current',
              friendAttentionCount: 0,
              notificationCount: 0,
            ),
            shellChrome: composition.shellChrome,
            windowChrome: composition.windowChrome,
            mode: mode,
            onSelect: (_) {},
            onAccountLogin: () {},
            onAccountLogout: () {},
            onAccountIssueAction: () {},
            sharingIndicator: composeAccountIndicators(
              mode: mode,
              recognition: recognition,
              update: version,
              onOpenAccount: () {},
              onOpenUpdate: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Handle 未核对'), findsOneWidget);
      expect(find.text('有新版本'), findsOneWidget);
      final account = tester.getRect(find.byKey(const Key('account-command')));
      final warning = tester.getRect(_warning);
      final update = tester.getRect(_update);
      final controls = tester.getRect(find.byType(WindowControls));
      expect(account.right, lessThanOrEqualTo(warning.left));
      expect(warning.right, lessThanOrEqualTo(update.left));
      expect(update.right, lessThanOrEqualTo(controls.left));
      expect(controls.right, lessThanOrEqualTo(1280));
      expect(update.height, warning.height);
      expect(update.center.dy, warning.center.dy);
      recognition.value = const GameRecognitionNotice(
        kind: GameRecognitionNoticeKind.paused,
        reason: GameRecognitionNoticeReason.readError,
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(_warning).height, warning.height);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
