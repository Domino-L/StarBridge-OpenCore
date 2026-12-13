import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/app/presence/connected_manual_presence.dart';
import 'package:starbridge_flutter/app/runtime/sharing_status_monitor.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/brand_home_button.dart';
import 'package:starbridge_flutter/app/shell/widgets/global_quiet_top_bar.dart';
import 'package:starbridge_flutter/app/shell/widgets/sharing_status_indicator.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_top_bar.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_window_drag.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance_capsule.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/daily_sign/daily_sign_fakes.dart' show DailySignTestHost;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import '../../features/onboarding/connection_mode_test.dart' show modeWire;
import '../sharing_status_notice_test.dart' show NoticePrivacy;

// Adapted from the library-private _Source in points_balance_capsule_test.dart.
final class _Balance implements PointsBalanceSource {
  @override
  final state = ValueNotifier<PointsBalanceState>(
    const PointsBalanceKnown(2998),
  );
}

FeatureDescriptor _destination(
  String id,
  StarBridgeIconSemantic icon,
  NavigationRegion region,
  int order,
) => FeatureDescriptor(
  id: id,
  route: '/$id',
  labelKey: 'navigation.$id',
  descriptionKey: 'navigation.$id.description',
  icon: icon,
  navigationRegion: region,
  order: order,
  buildDestination: (_) => const SizedBox.shrink(),
);

/// 12-05 用户定：顶栏上除了按钮和输入框都能拖动窗口。逐点量：产品的判定必须和
/// 真实按钮的位置一致（按钮 = 顶栏里的 InkWell / InkResponse，品牌另算），其余
/// 都是窗口拖动区；再在每一段的中点真的按住拖一下，确认拖动区拖窗口、按钮不拖。
enum _Hit { drag, control, brand }

_Hit _classify(
  WidgetTester tester,
  Offset point,
  RenderObject bar,
  Rect brand,
) {
  if (brand.contains(point)) return _Hit.brand;
  return TopBarWindowDrag.isControlAt(bar, point, tester.view.viewId)
      ? _Hit.control
      : _Hit.drag;
}

void main() {
  setUpAll(loadFonts);

  for (final width in [1313.0, 1920.0]) {
    testWidgets('顶栏 ${width.toInt()} 宽：除按钮外每一点都能拖动窗口，按钮不触发拖动', (tester) async {
      size(tester, Size(width, 800));
      final window = InMemoryWindowChrome();
      final chrome = InMemoryShellChrome(
        initial: InMemoryShellChrome.connectedProjection.copyWith(
          accountLabel: '多米诺',
          accountSignedIn: true,
          presenceKey: 'presence.online',
        ),
      );
      // AccountMenu reads this scope; AccountIdentityButton adds the '@'.
      final account = ValueNotifier<AccountProjection>(
        const AccountProjection(
          sessionState: AccountSessionState.signedIn,
          operation: AccountOperation.none,
          generation: 1,
          profileFreshness: AccountProfileFreshness.live,
          profile: AccountProfile(displayName: '多米诺'),
          identity: AccountIdentityProjection(
            state: AccountIdentityState.match,
            sensitiveWritesAllowed: false,
            authoritativeHandle: 'domino_CN',
          ),
          compatibility: AccountCompatibilityProjection.unavailable(),
          localeOptions: [],
          timeZoneOptions: [],
        ),
      );
      final balance = _Balance();
      final privacy = LocalPrivacyController(
        NoticePrivacy()..state = 'applied',
      );
      final sharing = SharingStatusMonitor(controller: privacy);

      // Use the existing in-memory transport, never a native/remote Host.
      // Local dates keep the visible deadline at 08:00 in any test time zone.
      final now = DateTime(2030, 1, 1, 20);
      final until = DateTime(2030, 1, 2, 8);
      final host = DailySignTestHost((request) {
        // Same in-memory replies as connected_manual_presence_test.dart:36-59.
        if (request.name == 'onboarding.mode.read') return modeWire('online');
        if (request.name == 'presence.read') {
          return {
            'schemaVersion': 1,
            'revision': 'missing',
            'mode': 'online',
            'state': 'ready',
          };
        }
        if (request.name != 'notificationDnd.read') {
          throw StateError('unexpected ${request.name}');
        }
        return {
          'schemaVersion': 1,
          'revision': 1,
          'current': {
            'active': true,
            'reason': 'manual',
            'untilUtc': until.toUtc().toIso8601String(),
          },
          'rallyException': false,
          'defaultDuration': {'kind': 'tomorrow8'},
          'schedules': <Object?>[],
        };
      }, supported: false);
      host.session.acceptHostCapabilities([
        'onboarding.mode.v1',
        'presence.visibility',
        for (final action in ['read', 'save', 'turnOn', 'turnOff'])
          'notificationDnd.$action',
      ]);
      final presence = ConnectedManualPresence(host.session, chrome.projection);
      final quiet = GlobalQuietSource(host.session, now: () => now);
      var sourcesDisposed = false;
      void disposeSources() {
        if (sourcesDisposed) return;
        sourcesDisposed = true;
        presence.dispose();
        quiet.dispose();
        sharing.dispose();
        privacy.dispose();
      }

      addTearDown(() async {
        disposeSources();
        (balance.state as ValueNotifier<PointsBalanceState>).dispose();
        account.dispose();
        await host.close();
      });

      final selected = _destination(
        'home',
        StarBridgeIconSemantic.home,
        NavigationRegion.primary,
        0,
      );
      final destinations = [
        _destination(
          'messages',
          StarBridgeIconSemantic.messages,
          NavigationRegion.topBar,
          0,
        ),
        _destination(
          'friends',
          StarBridgeIconSemantic.friends,
          NavigationRegion.topBar,
          1,
        ),
        _destination(
          'notifications',
          StarBridgeIconSemantic.notifications,
          NavigationRegion.topBar,
          2,
        ),
      ];

      var home = 0;
      await tester.pumpWidget(
        scopedApp(
          AccountPresenceScope(
            account: account,
            connection: presence,
            child: Builder(
              builder: (context) => SizedBox.expand(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ShellTopBar(
                      selected: selected,
                      topBarDestinations: destinations,
                      accountMenuDestinations: const [],
                      projection: chrome.projection.value,
                      shellChrome: chrome,
                      mode: ShellLayoutResolver.resolve(width),
                      windowChrome: window,
                      onSelect: (_) {},
                      onAccountLogin: () {},
                      onAccountLogout: () {},
                      onAccountIssueAction: () {},
                      brand: TopBarBrand(
                        mode: ShellLayoutResolver.resolve(width),
                        selected: true,
                        onPressed: () => home++,
                        onKeyboardPressed: () => home++,
                        onDrag: () => window.beginDrag(),
                      ),
                      pointsIndicator: PointsBalanceCapsule(
                        source: balance,
                        onOpen: () {},
                      ),
                      quietIndicator: GlobalQuietTopBar(source: quiet),
                      sharingIndicator: SharingStatusIndicator(
                        monitor: sharing,
                        compact: false,
                        onOpenSettings: () {},
                      ),
                    ),
                    const Expanded(child: SizedBox()),
                  ],
                ),
              ),
            ),
          ),
          InteractionSuite.standard,
          light: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('共享中'), findsOneWidget);

      final bar = tester.getRect(find.byType(ShellTopBar));
      expect(bar.left, 0);
      expect(bar.width, width);
      final barBox = tester.renderObject(
        find
            .descendant(
              of: find.byType(TopBarWindowDrag),
              matching: find.byType(Listener),
            )
            .first,
      );
      final brand = tester.getRect(find.byKey(const Key('top-bar-brand')));
      // 预期独立于产品里的判定：顶栏上真实的按钮（InkWell / InkResponse，
      // 包括窗口按钮；Material 按钮按整个控件算，含 48 px 最小点击区；
      // 带点击回调的 GestureDetector，如积分胶囊）和
      // 品牌占的矩形是控件，其余都应能拖。
      final controlRects = [
        for (final e
            in find
                .descendant(
                  of: find.byType(ShellTopBar),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is InkResponse ||
                        w is ButtonStyleButton ||
                        (w is GestureDetector && w.onTap != null),
                  ),
                )
                .evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ];
      expect(controlRects.length, greaterThanOrEqualTo(8));
      _Hit expected(Offset p) => brand.contains(p)
          ? _Hit.brand
          : controlRects.any((r) => r.contains(p))
          ? _Hit.control
          : _Hit.drag;
      final mismatches = <String>[];
      // 逐点：每 1 px 一列（取像素中心，避开恰在控件边线上的浮点歧义），
      // 三行（上沿内、正中、下沿内）。
      final counts = {for (final h in _Hit.values) h: 0};
      final map = StringBuffer();
      final runs = <(_Hit, double, double)>[];
      for (final y in [bar.top + 3, bar.center.dy, bar.bottom - 3]) {
        for (var x = bar.left + 1; x < bar.right - 1; x += 1) {
          final hit = _classify(tester, Offset(x + .5, y), barBox, brand);
          counts[hit] = counts[hit]! + 1;
          final want = expected(Offset(x + .5, y));
          if (hit != want) mismatches.add('($x, $y) ${hit.name}≠${want.name}');
          if (y != bar.center.dy) continue;
          if ((x - bar.left - 1) % 8 == 0) {
            map.write(switch (hit) {
              _Hit.drag => '.',
              _Hit.control => '#',
              _Hit.brand => 'B',
            });
          }
          if (runs.isNotEmpty && runs.last.$1 == hit) {
            runs.last = (hit, runs.last.$2, x);
          } else {
            runs.add((hit, x, x));
          }
        }
      }
      debugPrint(
        'top-bar hit map ${width.toInt()} (每格 8px, .=拖动 #=控件 B=品牌)\n$map',
      );
      debugPrint('top-bar hit counts ${width.toInt()}: $counts');
      expect(mismatches, isEmpty, reason: '和真实按钮位置不符的点');
      expect(counts[_Hit.drag]! > counts[_Hit.control]!, isTrue);
      // 账号卡底色、分隔线、按钮之间的缝都算顶栏。
      final console = tester.getRect(
        find.byKey(const Key('top-account-console')),
      );
      expect(
        _classify(
          tester,
          Offset(console.left + 4, bar.center.dy),
          barBox,
          brand,
        ),
        _Hit.drag,
      );

      // 每一段的中点真的按住拖一下。
      for (final (hit, from, to) in runs) {
        if (to - from < 4) continue;
        final mid = Offset((from + to) / 2, bar.center.dy);
        window.commands.clear();
        await tester.dragFrom(mid, const Offset(30, 0));
        await tester.pumpAndSettle();
        final dragged = window.commands.contains('beginDrag');
        expect(
          dragged,
          hit != _Hit.control,
          reason: '${hit.name} 段 ${from.toInt()}–${to.toInt()} 中点按住拖动',
        );
        if (find.byType(ModalBarrier).evaluate().length > 1 ||
            hit == _Hit.control) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }
      }

      // 空白处双击 → 最大化。
      final gap = runs.firstWhere((r) => r.$1 == _Hit.drag && r.$3 - r.$2 >= 4);
      final gapPoint = Offset((gap.$2 + gap.$3) / 2, bar.center.dy);
      window.commands.clear();
      await tester.tapAt(gapPoint);
      await tester.pump(kDoubleTapMinTime);
      await tester.tapAt(gapPoint);
      await tester.pumpAndSettle();
      expect(window.commands, contains('toggleMaximize'));
      // 两次单击隔太久不算双击。
      window.commands.clear();
      await tester.tapAt(gapPoint);
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(gapPoint);
      await tester.pumpAndSettle();
      expect(window.commands, isNot(contains('toggleMaximize')));

      // 按钮上按住拖动不拖窗口。
      window.commands.clear();
      await tester.dragFrom(
        tester.getCenter(find.byKey(const Key('overlay-scene-selector'))),
        const Offset(30, 0),
      );
      await tester.pumpAndSettle();
      expect(window.commands, isNot(contains('beginDrag')), reason: '按钮不触发拖动');
      if (find.byType(Overlay).evaluate().isNotEmpty) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      // 品牌：点一下回首页，按住拖动窗口。
      window.commands.clear();
      await tester.tap(find.byKey(const Key('top-bar-brand')));
      await tester.pumpAndSettle();
      expect(home, 1);
      expect(window.commands, isNot(contains('beginDrag')));
      await tester.dragFrom(
        tester.getCenter(find.byKey(const Key('top-bar-brand'))),
        const Offset(30, 0),
      );
      await tester.pumpAndSettle();
      expect(window.commands, contains('beginDrag'), reason: '品牌处拖动');
      expect(home, 1);

      await tester.pumpWidget(const SizedBox());
      disposeSources();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  }
}
