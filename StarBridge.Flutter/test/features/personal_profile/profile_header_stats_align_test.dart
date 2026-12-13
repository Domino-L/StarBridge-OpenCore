import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_public_header.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcase_frame.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_side_rail.dart';

import '../friends/social_layout_test.dart' show loadFonts;

const _locale = Locale('zh', 'CN');
const _visitorActionsKey = Key('capture-visitor-actions');
const _visitorLabels = ['发消息', '✓ 已是好友', '邀请进房间', '⋯'];

class _ReviewPort
    implements PersonalProfilePort, PersonalProfileAccountFactsReader {
  _ReviewPort({required this.isVisitor});

  final bool isVisitor;
  final _base = InMemoryPersonalProfileAdapter.forReview(signedIn: true);
  static const _facts = PersonalProfilePublicFacts(
    gameRegisteredDay: '2018-11-03',
  );

  @override
  Stream<void> get invalidations => _base.invalidations;

  @override
  Future<PersonalProfileSnapshot> read() async {
    final sample = await _base.read();
    return PersonalProfileSnapshot.available(
      callSign: sample.callSign,
      gameHandle: sample.gameHandle,
      about: sample.about,
      avatarStyle: sample.avatarStyle,
      wallpaperId: sample.wallpaperId,
      visibility: sample.visibility,
      presenceIntent: sample.presenceIntent,
      affiliations: sample.affiliations,
      availabilityWindows: sample.availabilityWindows,
      timeZoneLabel: sample.timeZoneLabel,
      gameplayMinutes: sample.gameplayMinutes,
      activityRhythm: sample.activityRhythm,
      roles: sample.roles,
      participationInterests: sample.participationInterests,
      supportCapabilities: sample.supportCapabilities,
      shipWishlist: sample.shipWishlist,
      favoriteShips: sample.favoriteShips,
      hangarSummary: sample.hangarSummary,
      moduleLayout: sample.moduleLayout,
      allowEditing: !isVisitor,
      // The local owner page has three controls. The legacy page also
      // exposes a preview button.
      local: isVisitor
          ? null
          : const PersonalProfileLocalView(
              choices: [],
              favoriteShipIds: null,
              hangarAvailable: true,
              remoteAvailable: true,
            ),
      accountFacts: _facts,
      showcaseData: const PersonalProfileShowcaseData(achievementCount: 42),
    );
  }

  @override
  Future<PersonalProfilePublicFacts?> readAccountFacts() async => _facts;

  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) =>
      _base.save(edit);

  @override
  Future<void> close() => _base.close();
}

void main() {
  setUpAll(loadFonts);

  // User 11-29: the three header numbers span exactly the rail below (game
  // time card); first on its left edge, last on its right edge.
  for (final width in [1620.0, 980.0, 720.0]) {
    for (final isVisitor in [false, true]) {
      testWidgets('header numbers line up with the rail at $width '
          '(visitor: $isVisitor)', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 1400);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final module = createPersonalProfileModule(
          _ReviewPort(isVisitor: isVisitor),
        );
        addTearDown(module.dispose);
        unawaited(module.initialize());
        await tester.pumpWidget(
          MaterialApp(
            locale: _locale,
            supportedLocales: AppStrings.supportedLocales,
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark)
                  .withReducedMotion(true),
              _locale,
            ),
            home: Scaffold(
              body: PersonalProfilePage(
                module: module,
                isVisitor: isVisitor,
                pageToolbar: isVisitor ? const SizedBox.shrink() : null,
                visitorActions: isVisitor
                    ? (_) => Wrap(
                        key: _visitorActionsKey,
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final label in _visitorLabels)
                            StarBridgeActionButton(
                              key: ValueKey(label),
                              onActivate: (_) {},
                              child: Text(label),
                            ),
                        ],
                      )
                    : null,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rail = tester.getRect(find.byType(PersonalProfileSideRail));
        final stats = find.byKey(const Key('profile-identity-header-stats'));
        expect(tester.getRect(stats).left, closeTo(rail.left, 0.01));
        expect(tester.getRect(stats).right, closeTo(rail.right, 0.01));
        final numbers = find.descendant(
          of: stats,
          matching: find.byType(ProfileBigNumber),
        );
        expect(numbers, findsNWidgets(3));
        Rect text(int index, String value) => tester.getRect(
          find.descendant(of: numbers.at(index), matching: find.text(value)),
        );
        final first = tester.widget<ProfileBigNumber>(numbers.first);
        final last = tester.widget<ProfileBigNumber>(numbers.last);
        // On the cards' text inset, not their border (board D475).
        final inset = tester.element(stats).tokens.space.md;
        expect(text(0, first.value).left, closeTo(rail.left + inset, 0.01));
        expect(text(2, last.value).right, closeTo(rail.right - inset, 0.01));
        expect(text(2, last.label).right, closeTo(rail.right - inset, 0.01));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('a value wider than its cell scales down on one line', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          _locale,
        ),
        home: const Center(
          child: SizedBox(
            width: 48,
            child: ProfileBigNumber(
              value: '12.5 年',
              label: '服役时间',
              alignment: CrossAxisAlignment.center,
              shrinkToFit: true,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final value = find.text('12.5 年');
    expect(tester.getRect(value).width, lessThanOrEqualTo(48.01));
    expect(tester.getRect(value).height, lessThan(25 * 1.1 + 0.01));
    expect(find.byType(FittedBox), findsOneWidget);
  });
}
