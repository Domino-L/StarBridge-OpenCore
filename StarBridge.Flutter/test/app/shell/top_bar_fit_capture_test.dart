import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/app/presence/connected_manual_presence.dart';
import 'package:starbridge_flutter/app/runtime/sharing_status_monitor.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/global_quiet_top_bar.dart';
import 'package:starbridge_flutter/app/shell/widgets/overlay_scene_selector.dart';
import 'package:starbridge_flutter/app/shell/widgets/sharing_status_indicator.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_top_bar.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_actions.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance_capsule.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/daily_sign/daily_sign_fakes.dart' show DailySignTestHost;
import '../../features/friends/social_layout_test.dart'
    show capture, loadFonts, size;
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

void main() {
  setUpAll(loadFonts);

  testWidgets('full wide top bar fits a 1313x800 frame', (tester) async {
    size(tester, const Size(1313, 800));
    final frame = GlobalKey();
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
    final privacy = LocalPrivacyController(NoticePrivacy()..state = 'applied');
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
    await tester.pumpWidget(
      scopedApp(
        AccountPresenceScope(
          account: account,
          connection: presence,
          child: Builder(
            builder: (context) => RepaintBoundary(
              key: frame,
              child: SizedBox.expand(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 224,
                      child: ColoredBox(
                        color: context.tokens.surfaces.chrome.fill,
                      ),
                    ),
                    Expanded(
                      child: ColoredBox(
                        color: context.tokens.surfaces.ground.fill,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ShellTopBar(
                              selected: selected,
                              topBarDestinations: destinations,
                              accountMenuDestinations: const [],
                              projection: chrome.projection.value,
                              shellChrome: chrome,
                              mode: ShellLayoutResolver.resolve(1313),
                              windowChrome: window,
                              onSelect: (_) {},
                              onAccountLogin: () {},
                              onAccountLogout: () {},
                              onAccountIssueAction: () {},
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
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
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
    expect(find.text('多米诺'), findsOneWidget);
    final handle = find.byKey(const Key('account-identity-handle'));
    expect(handle, findsOneWidget);
    expect(tester.widget<Text>(handle).data, '@domino_CN');
    expect(find.text('2,998'), findsOneWidget);
    expect(find.text('共享中'), findsOneWidget);
    expect(quiet.available && quiet.value.active, isTrue);
    expect(quiet.value.untilUtc!.toLocal().hour, 8);
    expect(find.byKey(const Key('global-quiet-top-bar')), findsOneWidget);
    expect(destinations, hasLength(3));

    final frameRect = tester.getRect(find.byKey(frame));
    expect(frameRect, const Rect.fromLTWH(0, 0, 1313, 800));
    expect(tester.getTopLeft(find.byType(ShellTopBar)), const Offset(224, 0));
    expect(tester.getSize(find.byType(ShellTopBar)).width, 1089);
    final selector = find.byKey(const Key('overlay-scene-selector'));
    expect(selector, findsOneWidget);
    final selectorRect = tester.getRect(selector);
    final actionsRect = tester.getRect(find.byType(TopBarActions));
    expect(selectorRect.width, greaterThan(0));
    expect(selectorRect.left, greaterThanOrEqualTo(frameRect.left));
    expect(selectorRect.top, greaterThanOrEqualTo(frameRect.top));
    expect(selectorRect.right, lessThanOrEqualTo(frameRect.right));
    expect(selectorRect.bottom, lessThanOrEqualTo(frameRect.bottom));
    expect(selectorRect.right, lessThanOrEqualTo(actionsRect.left));
    expect(selectorRect.overlaps(actionsRect), isFalse);
    debugPrint('top-bar selector width: ${selectorRect.width}');

    final context = tester.element(find.byType(OverlaySceneSelector));
    final tokens = context.tokens;
    final slot = tester.renderObject<RenderBox>(
      find
          .descendant(
            of: find.byType(OverlaySceneSelector),
            matching: find.byType(LayoutBuilder),
          )
          .first,
    );
    final textMinimum =
        2 * (tokens.space.sm + tokens.space.xs) +
        tokens.icons.large +
        2 * tokens.space.xs +
        tokens.density.controlHeight +
        tokens.icons.small;
    if (slot.constraints.maxWidth < textMinimum) {
      expect(find.text('浮层信息来源'), findsNothing);
    }
    if (Platform.environment['STARBRIDGE_CAPTURE_SOCIAL'] == '1') {
      await capture(tester, frame, 'top-bar-1313x800');
    }
    expect(window.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
    // The quiet source owns a 12-hour expiry timer with a fixed test clock.
    // Cancel it before testWidgets checks pending timers; pumping cannot end it.
    disposeSources();
    // Drain delayed tooltip/interaction cleanup after unmounting.
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
