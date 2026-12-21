// A restricted visitor and the owner's preview share the public header.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/profile_trade_strip_host.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module_grid.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_public_header.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_trade_strip.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_download_backdrop.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../marketplace/marketplace_trade_profile_test.dart' show ProfilePort;

const _appearance = {
  'wallpaperId': 'formation-flight',
  'introduction': '一起探索星系',
};

Map<String, Object?> _payload({
  Map<String, Object?> appearance = const {},
  Object? window = const {},
  Map<String, Object?>? facts,
}) => {
  'schemaVersion': 1,
  'editable': false,
  'restricted': true,
  'visibility': 'friendsOnly',
  'publicHeader': {
    'callSign': 'Aster',
    'avatarAssetId': null,
    ...appearance,
    if (facts != null) ...{'defaulted': true, 'facts': facts},
    'tradeWindow': window == const {}
        ? {
            'days': [1, 1, 1, 1, 1, 0, 0],
            'start': '19:30',
            'end': '23:00',
            'timezoneId': 77,
            'ownerOffsetMinutes': 480,
          }
        : window,
  },
};

class _Port implements PersonalProfilePort {
  _Port(this.snapshot);
  final PersonalProfileSnapshot snapshot;
  final _changes = StreamController<void>.broadcast();
  @override
  Stream<void> get invalidations => _changes.stream;
  @override
  Future<PersonalProfileSnapshot> read() async => snapshot;
  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) async =>
      const PersonalProfileActionResult(PersonalProfileActionOutcome.rejected);
  @override
  Future<void> close() => _changes.close();
}

void main() {
  test('a restricted payload becomes a header-only snapshot', () {
    final snapshot = parsePersonalProfileSnapshot(_payload());
    expect(snapshot.restricted, isTrue);
    expect(snapshot.allowEditing, isFalse);
    expect(snapshot.callSign, 'Aster');
    expect(snapshot.gameHandle, '');
    expect(snapshot.about, '');
    expect(snapshot.wallpaperId, 'none');
    expect(snapshot.affiliations, isEmpty);
    expect(snapshot.affiliationStatus, 'hidden');
    expect(snapshot.moduleLayout, isEmpty);
    expect(snapshot.visibility, PersonalProfileVisibility.friendsOnly);
    expect(snapshot.publicTradeWindow!.start, '19:30');
    expect(snapshot.publicTradeWindow!.ownerOffsetMinutes, 480);
    // Never synced: no window, rather than an invented one.
    expect(
      parsePersonalProfileSnapshot(_payload(window: null)).publicTradeWindow,
      isNull,
    );
    for (final bad in [
      {
        'days': [1, 1, 1],
        'start': '19:30',
        'end': '23:00',
        'timezoneId': 77,
      },
      {
        'days': List.filled(7, 1),
        'start': '7pm',
        'end': '23:00',
        'timezoneId': 77,
      },
      {
        'days': List.filled(7, 1),
        'start': '19:30',
        'end': '23:00',
        'timezoneId': 77,
        'ownerOffsetMinutes': '480',
      },
    ]) {
      expect(
        () => parsePersonalProfileSnapshot(_payload(window: bad)),
        throwsA(isA<BridgeFormatException>()),
      );
    }
    expect(
      () => parsePersonalProfileSnapshot({..._payload(), 'editable': true}),
      throwsA(isA<BridgeFormatException>()),
    );
  });

  test(
    'the public wallpaper and introduction are independent optional strings',
    () {
      PersonalProfileSnapshot read(Map<String, Object?> fields) =>
          parsePersonalProfileSnapshot(_payload(appearance: fields));
      final page = read(_appearance);
      expect(page.wallpaperId, _appearance['wallpaperId']);
      expect(page.about, _appearance['introduction']);
      expect(read({'wallpaperId': null}).wallpaperId, 'none');
      expect(read({'introduction': null}).about, '');
      expect(read({'introduction': ''}).about, '');
      for (final key in _appearance.keys) {
        expect(() => read({key: 1}), throwsA(isA<BridgeFormatException>()));
      }
    },
  );

  test('the window is shown in the viewer\'s local time', () {
    const window = PersonalProfilePublicTradeWindow(
      days: [true, true, true, true, true, false, false],
      start: '19:30',
      end: '23:00',
      ownerOffsetMinutes: 480,
    );
    // Viewer at UTC: eight hours earlier, same days.
    final utc = window.toStripData(
      localOffset: Duration.zero,
      // Monday 12:00 UTC = Monday 20:00 for the owner: open.
      now: DateTime.utc(2026, 10, 19, 12),
    );
    expect(utc.localWindow, '11:30–15:00');
    expect(utc.localDays, [true, true, true, true, true, false, false]);
    expect(utc.openNow, isTrue);
    expect(utc.ownerWindow, '19:30–23:00 · UTC+08:00');
    expect(utc.contact, isNull);
    expect(utc.reputation, isNull);
    // Viewer at UTC-8: sixteen hours earlier, still the same day.
    final pacific = window.toStripData(
      localOffset: const Duration(hours: -8),
      now: DateTime.utc(2026, 10, 19, 2),
    );
    expect(pacific.localWindow, '03:30–07:00');
    expect(pacific.localDays, [true, true, true, true, true, false, false]);
    // An early-morning window moves to the previous day for that viewer.
    const early = PersonalProfilePublicTradeWindow(
      days: [true, false, false, false, false, false, false],
      start: '07:00',
      end: '09:00',
      ownerOffsetMinutes: 480,
    );
    final moved = early.toStripData(localOffset: const Duration(hours: -8));
    expect(moved.localWindow, '15:00–17:00');
    expect(moved.localDays, [false, false, false, false, false, false, true]);
    expect(pacific.openNow, isFalse);
    // Same zone as the owner: nothing moves and no "owner setting" note.
    final same = window.toStripData(
      localOffset: const Duration(hours: 8),
      now: DateTime.utc(2026, 10, 19, 2),
    );
    expect(same.localWindow, '19:30–23:00');
    expect(same.ownerWindow, isNull);
    // Unknown owner zone: the owner's own setting, no open/closed claim.
    const unknown = PersonalProfilePublicTradeWindow(
      days: [true, false, false, false, false, false, false],
      start: '19:30',
      end: '23:00',
    );
    expect(unknown.toStripData().localWindow, '19:30–23:00');
    expect(unknown.toStripData().openNow, isNull);
  });

  Future<void> pumpProfile(
    WidgetTester tester,
    PersonalProfileSnapshot snapshot, {
    bool visitor = true,
    MarketplaceController? market,
  }) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final module = createPersonalProfileModule(_Port(snapshot));
    addTearDown(module.dispose);
    await tester.runAsync(module.initialize);
    Widget page = PersonalProfilePage(module: module, isVisitor: visitor);
    if (market != null) {
      page = ProfileTradeStripScope(
        builder: (_, view) => ProfileTradeStripHost(market, view: view),
        child: page,
      );
    }
    const locale = Locale('zh', 'CN');
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          locale,
        ),
        home: Scaffold(body: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectPublicAppearance(WidgetTester tester) {
    final about = tester.widget<Text>(
      find.byKey(const Key('profile-steam-about')),
    );
    expect(about.data, _appearance['introduction']);
    final backdrop = tester.widget<DownloadableProfileBackdrop>(
      find.byType(DownloadableProfileBackdrop),
    );
    expect(backdrop.id, _appearance['wallpaperId']);
    expect(backdrop.visitor, isTrue);
    expect(find.textContaining('头像、名字、简介、背景和交易时段始终公开。'), findsOneWidget);
    expect(find.textContaining('@'), findsNothing);
    expect(find.byType(PersonalProfileModuleGrid), findsNothing);
  }

  testWidgets(
    'the owner preview keeps the public appearance but hides the handle',
    (tester) async {
      final market = MarketplaceController(ProfilePort())..tradeProfile = {};
      addTearDown(market.dispose);
      await pumpProfile(
        tester,
        PersonalProfileSnapshot.available(
          callSign: 'Aster',
          gameHandle: 'Aster-Pilot',
          about: _appearance['introduction']!,
          avatarStyle: 0,
          wallpaperId: _appearance['wallpaperId']!,
          visibility: PersonalProfileVisibility.friendsOnly,
          presenceIntent: PersonalProfilePresenceIntent.none,
          affiliations: const [],
          availabilityWindows: const [],
          timeZoneLabel: '',
          gameplayMinutes: null,
          activityRhythm: PersonalProfileActivityRhythm.casual,
          roles: const [],
          participationInterests: const [],
          supportCapabilities: const [],
          shipWishlist: const [],
          favoriteShips: const [],
          hangarSummary: const PersonalProfileHangarSummary.empty(),
          moduleLayout: const [],
        ),
        visitor: false,
        market: market,
      );
      expect(find.text('@Aster-Pilot'), findsOneWidget);
      await tester.tap(find.byKey(const Key('profile-preview')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-trade-missing')), findsOneWidget);
      expect(find.textContaining('头像、名字、简介和背景始终公开。'), findsOneWidget);
      await market.loadTradeProfile();
      await tester.pumpAndSettle();
      expectPublicAppearance(tester);
      expect(find.text('其余内容未公开'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a restricted visitor without trading hours sees the shorter shield',
    (tester) async {
      await pumpProfile(
        tester,
        parsePersonalProfileSnapshot(_payload(window: null)),
      );
      expect(find.byKey(const Key('profile-steam-about')), findsNothing);
      expect(find.textContaining('头像、名字、简介和背景始终公开。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a restricted visitor page shows the public header only', (
    tester,
  ) async {
    await pumpProfile(
      tester,
      parsePersonalProfileSnapshot(_payload(appearance: _appearance)),
    );
    expectPublicAppearance(tester);
    expect(find.byKey(const Key('profile-identity-header')), findsOneWidget);
    expect(find.text('Aster'), findsWidgets);
    final strip = tester.widget<ProfileTradeStrip>(
      find.byType(ProfileTradeStrip),
    );
    expect(strip.isSelf, isFalse);
    expect(strip.data, isNotNull);
    expect(strip.data!.contact, isNull);
    expect(find.byKey(const Key('profile-trade-edit')), findsNothing);
    expect(
      find.byKey(const Key('profile-private-visitor-view')),
      findsOneWidget,
    );
    expect(find.text('其余内容未公开'), findsOneWidget);
    expect(find.textContaining('仅好友可见'), findsWidgets);
    expect(find.byKey(const Key('profile-rail-organizations')), findsNothing);
    expect(find.text('不公开'), findsNothing);
    expect(find.text('始终公开'), findsOneWidget);
    // No owner tools, no module grid.
    expect(find.byKey(const Key('profile-edit')), findsNothing);
    expect(find.byKey(const Key('profile-preview')), findsNothing);
    // User 11-08: the visibility is the profile's one privacy setting. Outside
    // it the whole showcase column is hidden: no showcase of any kind, the
    // playtime included, and no stats about the page.
    for (final key in const [
      'profile-showcase-gameplay',
      'profile-showcase-hours',
      'profile-rail-stats',
      'profile-rail-play-style',
    ]) {
      expect(find.byKey(Key(key)), findsNothing, reason: key);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a never-saved profile shows public facts without a trade window claim',
    (tester) async {
      // The service answers for an owner who never saved a page: SCM name,
      // RSI avatar, default private visibility and no synced window.
      final payload = {
        ..._payload(
          window: null,
          facts: {'reputation': 128, 'siteRegisteredDay': '2025-03-12'},
        ),
        'visibility': 'private',
      };
      await pumpProfile(tester, parsePersonalProfileSnapshot(payload));
      expect(find.text('Aster'), findsWidgets);
      // No window: the trade block stays with a quiet "not set yet" line
      // (user 12-12, replacing the 10-21 "show nothing" rule).
      expect(find.byType(ProfileTradeStrip), findsOneWidget);
      expect(find.byKey(const Key('profile-trade-missing')), findsOneWidget);
      expect(find.text('对方还没有设置交易时段。'), findsOneWidget);
      expect(find.textContaining('交易时段始终公开'), findsNothing);
      expect(find.text('其余内容未公开'), findsOneWidget);
      expect(find.textContaining('仅自己可见'), findsNothing);
      expect(find.byKey(const Key('profile-rail-trade')), findsOneWidget);
      expect(find.byKey(const Key('profile-trade-summary')), findsOneWidget);
      expect(
        find.byKey(const Key('profile-visitor-account-facts')),
        findsOneWidget,
      );
      expect(find.text('SCM 信誉'), findsOneWidget);
      expect(find.text('SCM 注册'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
