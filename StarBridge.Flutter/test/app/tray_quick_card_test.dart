import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/tray/tray_application_binding.dart';
import 'package:starbridge_flutter/app/tray/tray_now_row.dart';
import 'package:starbridge_flutter/app/tray/tray_person_row.dart';
import 'package:starbridge_flutter/app/tray/tray_presence_segments.dart';
import 'package:starbridge_flutter/app/tray/tray_quick_panel.dart';
import 'package:starbridge_flutter/app/tray/tray_star_arrival.dart';
import 'package:starbridge_flutter/app/tray/tray_surface_coordinator.dart';
import 'package:starbridge_flutter/app/tray/tray_surface_snapshot.dart';
import 'package:starbridge_flutter/design_system/brand/brand_lockup.dart';
import 'package:starbridge_flutter/design_system/brand/brand_lockup_spec.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/game_log/game_log_controller.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/settings/community_member_override.dart';
import 'package:starbridge_flutter/features/settings/community_sharing.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_controller.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

import '../_support/official_fleet_motion_helpers.dart' show loadFonts;
import '../features/onboarding/connection_mode_test.dart'
    show ModePort, modeFact;
import '../support/tray_brand_images.dart';

// 0.7.4 TODO 24 (tray B quick card). Decisions (调度 11-22):
// - "now": ongoing rally -> current room -> no row; the hangar stays out.
// - location: confirmed, active session, org/room sharing has location and
//   publication is on; friend sharing is not counted.
// - avatar: at most 128 KB inline image, otherwise the initial.
// - holiday: the menu overlay's holiday id rule.
// - no update row in this step.

Widget _app(Widget child, {Locale locale = const Locale('zh', 'CN')}) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
      .tokens;
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(
      body: Center(child: SizedBox(width: 336, child: child)),
    ),
  );
}

final _zh = AppStrings.resolve(const Locale('zh', 'CN'));
final _t0 = DateTime.utc(2026, 11, 22, 12);

OfficialFleetRally _rally({DateTime? expiresAt, String state = 'active'}) =>
    OfficialFleetRally(
      rallyId: 'r1',
      text: '现在就来',
      minutes: 10,
      startedAt: _t0.subtract(const Duration(minutes: 2)),
      expiresAt: expiresAt ?? _t0.add(const Duration(minutes: 8)),
      state: state,
      coming: 1,
      cannot: 0,
      pending: 2,
      starterName: '银翼',
    );

PartyRoom _room({bool host = false}) => PartyRoom(
  id: 'room-1',
  title: '派罗争夺区车队',
  goal: '',
  capacity: 6,
  isPublic: true,
  eligibility: '',
  admissionMode: '',
  passwordRequired: false,
  voice: '',
  language: '',
  expiresAt: DateTime.utc(2100),
  recruitmentClosesAt: null,
  viewerIsHost: host,
  members: const [
    RoomMember(
      callsign: '甲',
      gameId: '',
      isHost: true,
      presence: '',
      location: '',
      ship: '',
      shard: '',
    ),
  ],
);

GameLogView _game({
  String locationState = 'confirmed',
  String sessionState = 'ready',
  bool visible = true,
  String serverState = 'connected',
}) => GameLogView(
  visible: visible,
  serverState: serverState,
  state: 'identified',
  match: 'match',
  sessionState: sessionState,
  locationState: locationState,
  locationNameZhHans: '罗威尔',
  locationEnglishName: 'Lorville',
);

LocalPrivacySettings _privacy({int fleet = 0, int room = 0}) =>
    LocalPrivacySettings(
      publicationEnabled: true,
      fleetFields: fleet,
      fleetAdministratorsCanView: true,
      fleetAllMembersCanView: true,
      fleetVisibilityGroupIds: const [],
      roomFields: room,
      roomAllMembersCanView: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  for (final (locale, assetLanguage) in [
    (const Locale('zh', 'CN'), 'zh_hans'),
    (const Locale('en', 'US'), 'en'),
  ]) {
    testWidgets('$locale tray header fits SCM, wordmark and version', (
      tester,
    ) async {
      const version = '0.7.4.108';
      final logo = GlobalKey();
      // Let MaterialApp finish loading the locale before starting the
      // one-shot arrival in its localized, fully laid out panel.
      await tester.pumpWidget(_app(const SizedBox.shrink(), locale: locale));
      await tester.pumpAndSettle();
      await precacheTrayBrandImages(
        tester,
        tester.element(find.byType(Scaffold)),
        locale,
      );
      await tester.pumpWidget(
        _app(
          TrayStarArrival(
            logoKey: logo,
            child: TrayQuickPanel(
              logoKey: logo,
              state: const TrayQuickPanelState(version: version),
              onDismiss: () {},
            ),
          ),
          locale: locale,
        ),
      );
      final lockup = find.byKey(logo);
      final arrival = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter.runtimeType.toString() == '_ArrivalStar',
      );
      // The controller is started in a post-frame callback.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(arrival, findsOneWidget);
      final dynamic painter = tester.widget<CustomPaint>(arrival).painter;
      final mark = find
          .descendant(of: lockup, matching: find.byType(Image))
          .first;
      expect(
        painter.target,
        tester.getCenter(mark) -
            tester.getTopLeft(find.byType(TrayStarArrival)),
      );
      await tester.pumpAndSettle();
      expect(arrival, findsNothing);

      final brand = tester.widget<BrandLockup>(lockup);
      expect(brand.scale, BrandLockupScale.navigationExpanded);
      expect(brand.scm, ScmLockupPlacement.left);
      final scm = find.descendant(
        of: lockup,
        matching: find.byKey(const ValueKey('brand-lockup-scm')),
      );
      final wordmark = find.descendant(
        of: lockup,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName.contains(
                'starbridge_wordmark_${assetLanguage}_text_only_',
              ),
        ),
      );
      expect(scm, findsOneWidget);
      expect(wordmark, findsOneWidget);
      expect(tester.getSize(wordmark).height, greaterThan(0));

      final versionText = find.byKey(const Key('tray-version'));
      expect(tester.widget<Text>(versionText).data, version);
      final paragraph = tester.renderObject<RenderParagraph>(versionText);
      expect(
        paragraph.size.width + 0.01,
        greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
        reason: 'The version must fit without truncation.',
      );
      expect(
        tester.getTopLeft(wordmark).dx,
        greaterThan(tester.getTopLeft(scm).dx),
      );
      expect(
        tester.getTopRight(lockup).dx,
        lessThanOrEqualTo(tester.getTopLeft(versionText).dx + 0.01),
      );
      expect(
        tester.getTopRight(wordmark).dx,
        lessThanOrEqualTo(tester.getTopLeft(versionText).dx + 0.01),
      );
      expect(tester.takeException(), isNull);
    });
  }
  group('"now" order', () {
    test('an ongoing rally comes before the current room', () {
      final pick = trayNowPick(
        rally: _rally(),
        room: _room(),
        now: _t0,
        strings: _zh,
      )!;
      expect(pick.route, '/fleet');
      expect(pick.item.title, '现在就来');
      expect(pick.item.detail, '${_zh.text('home.today.rally')} · 银翼');
      expect(pick.expiresAt, _rally().expiresAt);
      expect(pick.identity, ('rally', 'r1'));
    });

    test('an ended or expired rally falls through to the room', () {
      for (final rally in [_rally(expiresAt: _t0), _rally(state: 'ended')]) {
        final pick = trayNowPick(
          rally: rally,
          room: _room(host: true),
          now: _t0,
          strings: _zh,
        )!;
        expect(pick.route, '/rooms');
        expect(pick.item.title, '派罗争夺区车队');
        expect(pick.item.detail, '1 / 6 人 · 你是房主');
        expect(pick.expiresAt, isNull);
      }
    });

    test('nothing to show leaves the row out', () {
      expect(
        trayNowPick(rally: null, room: null, now: _t0, strings: _zh),
        isNull,
      );
    });

    test('the order lives in one list', () {
      expect(trayNowOrder, [TrayNowSource.rally, TrayNowSource.room]);
      final pick = trayNowPick(
        rally: _rally(),
        room: _room(),
        now: _t0,
        strings: _zh,
        order: const [TrayNowSource.room, TrayNowSource.rally],
      )!;
      expect(pick.route, '/rooms');
    });

    test('long labels are bounded for the snapshot', () {
      final long = 'x' * 400;
      expect(trayBoundedLabel(long).length, 256);
      expect(trayBoundedLabel('短'), '短');
    });
  });

  group('effective sharing fields', () {
    CommunitySharingScope scope({
      int fields = LocalPrivacySettings.location,
      bool all = false,
      bool admins = false,
      List<CommunityMemberOverride>? overrides,
    }) => CommunitySharingScope(
      code: 'org-1',
      joinedAt: '2026-11-01T00:00:00Z',
      fields: fields,
      administratorsCanView: admins,
      allMembersCanView: all,
      memberOverrides: overrides,
    );
    LocalPrivacySettings settings({
      int fleet = 0,
      int room = 0,
      bool fleetAudience = true,
      bool roomAudience = true,
      List<CommunitySharingScope>? communities,
    }) => LocalPrivacySettings(
      publicationEnabled: true,
      fleetFields: fleet,
      fleetAdministratorsCanView: fleetAudience,
      fleetAllMembersCanView: fleetAudience,
      fleetVisibilityGroupIds: const [],
      roomFields: room,
      roomAllMembersCanView: roomAudience,
      communities: communities,
    );
    const location = LocalPrivacySettings.location;

    test('legacy fleet bits are ignored once organisation scopes exist', () {
      expect(trayEffectiveSharedFields(settings(fleet: location)), location);
      expect(
        trayEffectiveSharedFields(settings(fleet: location, communities: [])),
        0,
      );
    });

    test('fields without any audience are not counted', () {
      expect(
        trayEffectiveSharedFields(
          settings(fleet: location, fleetAudience: false),
        ),
        0,
      );
      expect(
        trayEffectiveSharedFields(
          settings(room: location, roomAudience: false),
        ),
        0,
      );
      expect(
        trayEffectiveSharedFields(settings(communities: [scope()])) & location,
        0,
      );
    });

    test('an organisation scope alone can publish location', () {
      expect(
        trayEffectiveSharedFields(settings(communities: [scope(all: true)])) &
            location,
        location,
      );
      expect(
        trayEffectiveSharedFields(
              settings(
                communities: [
                  scope(
                    overrides: [
                      CommunityMemberOverride(
                        accountId: 'a1',
                        joinedAt: '2026-11-01T00:00:00Z',
                        fields: location,
                      ),
                    ],
                  ),
                ],
              ),
            ) &
            location,
        location,
      );
    });

    test('publication off publishes nothing', () {
      final off = LocalPrivacySettings(
        publicationEnabled: false,
        fleetFields: location,
        fleetAdministratorsCanView: true,
        fleetAllMembersCanView: true,
        fleetVisibilityGroupIds: const [],
        roomFields: location,
        roomAllMembersCanView: true,
      );
      expect(trayEffectiveSharedFields(off), 0);
    });

    test('location follows the effective fields', () {
      expect(
        trayOwnLocation(
          canSynchronize: true,
          game: _game(),
          saved: settings(fleet: location, communities: []),
          publicationEnabled: true,
          language: 'zh',
        ),
        isNull,
        reason: 'stale legacy bit after moving to organisation scopes',
      );
      expect(
        trayOwnLocation(
          canSynchronize: true,
          game: _game(),
          saved: settings(communities: [scope(admins: true)]),
          publicationEnabled: true,
          language: 'zh',
        ),
        '罗威尔',
      );
    });
  });

  group('own location', () {
    String? location({
      GameLogView? game,
      LocalPrivacySettings? saved,
      bool publication = true,
    }) => trayOwnLocation(
      canSynchronize: true,
      game: game,
      saved: saved,
      publicationEnabled: publication,
      language: 'zh',
      country: 'CN',
    );

    test('shown only when confirmed and shared with org or room', () {
      expect(
        location(
          game: _game(),
          saved: _privacy(fleet: LocalPrivacySettings.location),
        ),
        '罗威尔',
      );
      expect(
        location(
          game: _game(),
          saved: _privacy(room: LocalPrivacySettings.location),
        ),
        '罗威尔',
      );
    });

    test('every missing condition hides it', () {
      final shared = _privacy(fleet: LocalPrivacySettings.location);
      expect(location(game: null, saved: shared), isNull);
      expect(location(game: _game(), saved: null), isNull);
      expect(
        location(game: _game(), saved: shared, publication: false),
        isNull,
      );
      expect(
        location(
          game: _game(),
          saved: _privacy(
            fleet: LocalPrivacySettings.ship | LocalPrivacySettings.presence,
          ),
        ),
        isNull,
      );
      expect(
        location(
          game: _game(locationState: 'likely'),
          saved: shared,
        ),
        isNull,
      );
      expect(
        location(
          game: _game(sessionState: 'unavailable'),
          saved: shared,
        ),
        isNull,
      );
      expect(location(game: _game(visible: false), saved: shared), isNull);
      // R2 P1-1: the Host also needs a connected server and a location that
      // is eligible to synchronize.
      expect(
        location(
          game: _game(serverState: 'disconnected'),
          saved: shared,
        ),
        isNull,
      );
      expect(
        trayOwnLocation(
          canSynchronize: false,
          game: _game(),
          saved: shared,
          publicationEnabled: true,
          language: 'zh',
        ),
        isNull,
      );
    });
  });

  group('snapshot', () {
    const avatar = 'data:image/png;base64,iVBORw0KGgo=';
    Map<String, Object?> base() => const TraySurfaceSnapshot(
      scope: 7,
      state: TrayQuickPanelState(runtime: TrayRuntimeState.running),
    ).toMap();

    test('person, now and holiday round trip', () {
      final map = const TraySurfaceSnapshot(
        scope: 7,
        holidayId: 'xmas',
        state: TrayQuickPanelState(
          runtime: TrayRuntimeState.running,
          person: TrayPerson(
            name: 'Aster Lin',
            presenceKey: 'presence.inGame',
            avatar: avatar,
            location: '罗威尔',
          ),
          now: TrayNowItem(title: '现在就来', detail: '召集 · 银翼'),
        ),
      ).toMap();
      final back = TraySurfaceSnapshot.parse(map);
      expect(back.holidayId, 'xmas');
      expect(back.state.person!.name, 'Aster Lin');
      expect(back.state.person!.presenceKey, 'presence.inGame');
      expect(back.state.person!.avatar, avatar);
      expect(back.state.person!.location, '罗威尔');
      expect(back.state.now!.title, '现在就来');
      expect(back.state.now!.detail, '召集 · 银翼');
    });

    test('an old snapshot without the new keys still parses', () {
      final back = TraySurfaceSnapshot.parse(base());
      expect(back.state.person, isNull);
      expect(back.state.now, isNull);
      expect(back.holidayId, isNull);
    });

    // Base64 for exactly n decoded bytes (n % 3 == 1 needs "==" padding).
    String png(int bytes) {
      final groups = (bytes + 2) ~/ 3;
      final padding = groups * 3 - bytes;
      return 'data:image/png;base64,'
          '${'A' * (groups * 4 - padding)}${'=' * padding}';
    }

    test('avatar limit is 128 KiB of decoded bytes, exactly', () {
      const limit = 128 * 1024;
      expect(TraySurfaceSnapshot.avatarAllowed(png(limit)), isTrue);
      // 131,073 bytes has the same Base64 length as 131,072 bytes (R1 P1-2):
      // only the padding tells them apart.
      expect(png(limit + 1).length, png(limit).length);
      expect(TraySurfaceSnapshot.avatarAllowed(png(limit + 1)), isFalse);
      expect(TraySurfaceSnapshot.avatarAllowed(png(limit + 2)), isFalse);
      expect(
        TraySurfaceSnapshot.avatarAllowed(png(10).replaceFirst('png', 'jpeg')),
        isTrue,
      );
      for (final bad in [
        'C:/avatar.png',
        'https://x/a.png',
        'data:image/gif;base64,AAAA',
        'data:image/png;base64,',
        'data:image/png;base64,AAA',
      ]) {
        expect(TraySurfaceSnapshot.avatarAllowed(bad), isFalse, reason: bad);
      }
    });

    test('the sender leaves a rejected avatar out; the rest still goes', () {
      expect(trayAvatarForSnapshot(png(10)), png(10));
      expect(trayAvatarForSnapshot(png(128 * 1024 + 1)), isNull);
      expect(trayAvatarForSnapshot('C:/Users/me/avatar.png'), isNull);
      expect(trayAvatarForSnapshot('  '), isNull);
      expect(trayAvatarForSnapshot(null), isNull);
      final map = TraySurfaceSnapshot(
        scope: 7,
        state: TrayQuickPanelState(
          runtime: TrayRuntimeState.running,
          person: TrayPerson(
            name: 'Aster',
            presenceKey: 'presence.online',
            avatar: trayAvatarForSnapshot(png(128 * 1024 + 1)),
          ),
        ),
      ).toMap();
      final back = TraySurfaceSnapshot.parse(map);
      expect(back.state.person!.name, 'Aster');
      expect(back.state.person!.avatar, isNull);
    });

    test('rejects non-inline avatars, bad holiday ids and bad serials', () {
      for (final bad in <Map<String, Object?>>[
        {...base(), 'personName': 'A', 'personAvatar': png(128 * 1024 + 1)},
        {...base(), 'personName': 'A', 'personAvatar': 'C:/avatar.png'},
        {...base(), 'personName': 'A', 'personAvatar': 'https://x/a.png'},
        {...base(), 'holidayId': 'XMAS!'},
        {...base(), 'nowTitle': 'x' * 257},
        {...base(), 'nowSerial': -1},
        {...base(), 'nowSerial': 'one'},
      ]) {
        expect(
          () => TraySurfaceSnapshot.parse(bad),
          throwsFormatException,
          reason: bad.keys.last,
        );
      }
    });

    test('an old snapshot shape (hand-written, no new keys) parses', () {
      final back = TraySurfaceSnapshot.parse({
        'schemaVersion': 1,
        'scope': 7,
        'runtime': 'running',
        'overlay': 'unavailable',
        'canChangePresence': false,
        'canToggleOverlay': false,
        'dark': true,
        'reduceMotion': false,
      });
      expect(back.state.person, isNull);
      expect(back.state.now, isNull);
      expect(back.holidayId, isNull);
      expect(back.nowSerial, 0);
      expect(back.trayLeftClick, TrayLeftClick.mainWindow);
      expect(
        TraySurfaceSnapshot.parse({
          ...back.toMap(),
          'trayLeftClick': 'quickCard',
        }).trayLeftClick,
        TrayLeftClick.quickCard,
      );
    });
  });

  group('person row', () {
    testWidgets('rounded square avatar with initial and in-game location', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const TrayPersonRow(
            person: TrayPerson(
              name: 'aster',
              presenceKey: 'presence.inGame',
              location: '罗威尔',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box = tester.widget<Container>(
        find.byKey(const Key('tray-person-avatar')),
      );
      final decoration = box.decoration! as BoxDecoration;
      final tokens = tester.element(find.byType(TrayPersonRow)).tokens;
      expect(decoration.shape, BoxShape.rectangle);
      expect(decoration.borderRadius, tokens.shape.small);
      expect(decoration.border!.top.width, tokens.stroke.hairline);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('aster'), findsOneWidget);
      expect(find.textContaining('罗威尔', findRichText: true), findsOneWidget);
    });

    testWidgets('location only shows while in game', (tester) async {
      await tester.pumpWidget(
        _app(
          const TrayPersonRow(
            person: TrayPerson(
              name: 'Aster',
              presenceKey: 'presence.online',
              location: '罗威尔',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('罗威尔', findRichText: true), findsNothing);
      expect(find.byKey(const Key('tray-person-status')), findsOneWidget);
    });

    testWidgets('unconfirmed status shows nothing, never 连接待确认', (
      tester,
    ) async {
      for (final key in [null, 'presence.unknown']) {
        await tester.pumpWidget(
          _app(
            TrayPersonRow(
              person: TrayPerson(name: 'Aster', presenceKey: key),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tray-person-status')), findsNothing);
        expect(find.textContaining('待确认'), findsNothing);
      }
    });
  });

  group('panel rows', () {
    testWidgets('"now" row opens through the panel guard', (tester) async {
      var opened = 0;
      await tester.pumpWidget(
        _app(
          TrayQuickPanel(
            state: const TrayQuickPanelState(
              runtime: TrayRuntimeState.running,
              now: TrayNowItem(title: '现在就来', detail: '召集 · 银翼'),
            ),
            onDismiss: () {},
            onOpenNow: () async => opened++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('现在就来'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('tray-now-open')));
      await tester.tap(find.byKey(const Key('tray-now-open')));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('no now, no person, no update row', (tester) async {
      await tester.pumpWidget(
        _app(
          TrayQuickPanel(
            state: const TrayQuickPanelState(runtime: TrayRuntimeState.running),
            onDismiss: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tray-now')), findsNothing);
      expect(find.byKey(const Key('tray-person')), findsNothing);
      expect(find.byKey(const Key('tray-update')), findsNothing);
      expect(find.byKey(const Key('tray-presence-segments')), findsNothing);
    });
  });

  group('presence segments', () {
    testWidgets('same entries as the avatar menu; selecting writes the mode', (
      tester,
    ) async {
      final writes = <PresenceVisibility>[];
      final source = ValueNotifier(
        const ManualPresenceSnapshot(
          scope: 1,
          confirmedMode: PresenceVisibility.online,
          canChange: true,
          automaticKey: 'presence.online',
        ),
      );
      final controller = ManualPresenceController(
        source: source,
        write: (mode, scope) async => writes.add(mode),
      );
      addTearDown(controller.dispose);
      addTearDown(source.dispose);
      await tester.pumpWidget(
        _app(TrayPresenceSegments(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('在线'), findsOneWidget);
      expect(find.text('隐身'), findsOneWidget);
      expect(find.text('离线'), findsNothing);
      await tester.tap(find.byKey(const Key('tray-manual-presence-invisible')));
      await tester.pumpAndSettle();
      expect(writes, [PresenceVisibility.invisible]);
      expect(find.textContaining('待确认'), findsNothing);
    });
  });

  group('coordinator', () {
    const channel = MethodChannel('starbridge/tray-primary');
    Future<Object?> action(WidgetTester tester, Map<String, Object?> args) {
      const codec = StandardMethodCodec();
      final reply = Completer<Object?>();
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall('action', args)),
        (data) {
          try {
            reply.complete(codec.decodeEnvelope(data!));
          } on PlatformException catch (error) {
            reply.complete(error.code);
          }
        },
      );
      return reply.future;
    }

    testWidgets('openNow runs only while a "now" item is projected', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      var opened = 0;
      final snapshot = ValueNotifier(
        const TraySurfaceSnapshot(
          scope: 3,
          state: TrayQuickPanelState(runtime: TrayRuntimeState.running),
        ),
      );
      final coordinator = TraySurfaceCoordinator(
        snapshot: snapshot,
        openNow: () async => opened++,
      );
      addTearDown(coordinator.dispose);
      expect(
        await action(tester, {'action': 'openNow', 'scope': 3}),
        'tray.unavailable',
      );
      snapshot.value = const TraySurfaceSnapshot(
        scope: 3,
        state: TrayQuickPanelState(
          runtime: TrayRuntimeState.running,
          now: TrayNowItem(title: '现在就来'),
        ),
      );
      // A click without the serial the user saw, or with an older one, is
      // refused: the row may have changed to another item meanwhile.
      expect(
        await action(tester, {'action': 'openNow', 'scope': 3}),
        'tray.context_changed',
      );
      snapshot.value = const TraySurfaceSnapshot(
        scope: 3,
        nowSerial: 5,
        state: TrayQuickPanelState(
          runtime: TrayRuntimeState.running,
          now: TrayNowItem(title: '派罗争夺区车队'),
        ),
      );
      expect(
        await action(tester, {'action': 'openNow', 'scope': 3, 'now': 4}),
        'tray.context_changed',
      );
      expect(opened, 0);
      expect(
        await action(tester, {'action': 'openNow', 'scope': 3, 'now': 5}),
        isA<Map>(),
      );
      expect(opened, 1);
      expect(
        await action(tester, {'action': 'restartUpdate', 'scope': 3}),
        'tray.invalid_action',
        reason: 'no update row in this step; the Dart side refuses it',
      );
    });
  });

  // 0.7.4 TODO 24 step 2: the tray icon dot value travels in the snapshot;
  // the native side only stores it until the user approves the dot design.
  // R1: the dot comes from the controller's confirmed, current state;
  // confirmed invisibility always wins over live observations.
  group('tray dot from the presence controller', () {
    ManualPresenceController controller(
      ManualPresenceSnapshot snapshot, {
      ConnectionModeControl? mode,
    }) {
      final source = ValueNotifier(snapshot);
      addTearDown(source.dispose);
      final c = ManualPresenceController(
        source: source,
        connectionMode: mode,
        write: (_, _) async {},
      );
      addTearDown(c.dispose);
      return c;
    }

    ManualPresenceSnapshot live(
      PresenceVisibility? confirmed,
      int? status, {
      bool authority = true,
      String automatic = 'presence.online',
    }) => ManualPresenceSnapshot(
      scope: 1,
      confirmedMode: confirmed,
      hasRealtimeAuthority: authority,
      realtimeStatus: status,
      automaticKey: automatic,
      canChange: true,
    );

    test('confirmed invisibility wins over a live online or in-game value', () {
      for (final status in [0, 1, 2, 3]) {
        expect(
          trayDotForPresence(
            controller(live(PresenceVisibility.invisible, status)),
          ),
          'offline',
          reason: 'realtime $status',
        );
      }
    });

    test('unconfirmed visibility draws nothing even with a live value', () {
      expect(trayDotForPresence(controller(live(null, 1))), isNull);
      expect(trayDotForPresence(controller(live(null, 2))), isNull);
    });

    test('no current realtime authority draws nothing', () {
      expect(
        trayDotForPresence(
          controller(live(PresenceVisibility.online, null, authority: false)),
        ),
        isNull,
      );
    });

    test('confirmed visible with live authority follows the live value', () {
      expect(
        trayDotForPresence(controller(live(PresenceVisibility.online, 1))),
        'online',
      );
      expect(
        trayDotForPresence(controller(live(PresenceVisibility.online, 2))),
        'inGame',
      );
      expect(
        trayDotForPresence(controller(live(PresenceVisibility.inGame, 0))),
        'offline',
      );
      expect(trayDotForPresence(null), isNull);
    });

    test('offline mode is offline; a switching mode draws nothing', () async {
      for (final (state, expected) in [
        ('offline', 'offline'),
        ('switching', null),
        ('online', 'online'),
      ]) {
        final port = ModePort()..current = modeFact(state);
        final mode = ConnectionModeController(port);
        addTearDown(mode.dispose);
        await mode.refresh();
        expect(
          trayDotForPresence(
            controller(live(PresenceVisibility.online, 1), mode: mode),
          ),
          expected,
          reason: state,
        );
      }
    });

    test('a pending change draws nothing', () async {
      final pending = Completer<void>();
      final source = ValueNotifier(live(PresenceVisibility.online, 1));
      addTearDown(source.dispose);
      final c = ManualPresenceController(
        source: source,
        write: (_, _) => pending.future,
      );
      addTearDown(c.dispose);
      unawaited(c.select(PresenceVisibility.invisible));
      await pumpEventQueue();
      expect(c.busy, isTrue);
      expect(trayDotForPresence(c), isNull);
      pending.complete();
    });
  });

  group('tray dot', () {
    test('only confirmed statuses map to a dot; invisible looks offline', () {
      expect(trayDotFor('presence.inGame'), 'inGame');
      expect(trayDotFor('presence.online'), 'online');
      expect(trayDotFor('presence.invisible'), 'offline');
      expect(trayDotFor('presence.manualOffline'), 'offline');
      expect(trayDotFor('presence.offline'), 'offline');
      for (final key in [null, 'presence.unknown', 'presence.away', '']) {
        expect(trayDotFor(key), isNull, reason: '$key');
      }
    });

    test('round trips, rejects other values, old snapshots carry none', () {
      for (final dot in ['inGame', 'online', 'offline', null]) {
        final back = TraySurfaceSnapshot.parse(
          TraySurfaceSnapshot(
            scope: 7,
            trayDot: dot,
            state: const TrayQuickPanelState(runtime: TrayRuntimeState.running),
          ).toMap(),
        );
        expect(back.trayDot, dot);
      }
      final base = const TraySurfaceSnapshot(
        scope: 7,
        state: TrayQuickPanelState(runtime: TrayRuntimeState.running),
      ).toMap();
      for (final bad in ['invisible', 'Online', 1, '']) {
        expect(
          () => TraySurfaceSnapshot.parse({...base, 'trayDot': bad}),
          throwsFormatException,
          reason: '$bad',
        );
      }
      expect(
        TraySurfaceSnapshot.parse({...base}..remove('trayDot')).trayDot,
        isNull,
      );
    });
  });
}
