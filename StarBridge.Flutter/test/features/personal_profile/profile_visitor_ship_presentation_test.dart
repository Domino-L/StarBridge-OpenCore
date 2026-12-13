import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_manufacturers.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_maker.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_ships.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcase_frame.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_side_rail.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_snapshot_wire.dart';

import '../gameplay_time/gameplay_time_test.dart' show app;
import 'profile_favorite_model_test.dart' show idris, page;

const _former = 'ffffffffffffffffffffffffffffffff';
const _title = 'Idris-P Frigate';

Map<String, Object?> _row(
  String code,
  String title,
  String? maker, {
  bool former = false,
}) => {
  'code': code,
  'displayName': title,
  'isInventoryEntry': !former,
  if (former) 'formerlyOwned': true,
  'presentation': {
    'title': title,
    'catalogId': 'fixture-$code',
    'cn': code == idris ? '伊德里斯-P' : title,
    'manufacturer': maker,
    'priceUsd': former ? 9000 : 100,
  },
};

PersonalProfileSnapshot _snapshot({bool withHangar = true}) {
  final payload = page(modules: {'favorite-ships': [idris, _former]});
  final profile = payload['profile']! as Map<String, Object?>;
  // The page map does not accept a null value: no hangar means no key.
  if (withHangar) {
    profile['hangar'] = {
      'ships': [
        _row(idris, _title, 'AEGS'),
        _row('other-aegis', 'Other Aegis', 'Aegis Dynamics'),
        _row('other-maker', 'Other Maker', 'Fixture Works'),
        _row('unidentified', 'Unidentified', null),
        _row(_former, 'Former Ship', 'RSI', former: true),
      ],
    };
  } else {
    profile.remove('hangar');
  }
  return parsePersonalProfileSnapshot(payload);
}

void main() {
  // The bundled logo list is not loaded in tests; inject the Aegis mark the
  // way profile_favorite_maker_source_test does (R1 known limit 1).
  setUp(
    () => LocalHangarMakerLogos.instance.debugUse({
      LocalHangarMakerLogos.asset('aegis'),
    }),
  );
  tearDown(() => LocalHangarMakerLogos.instance.debugUse(const {}));

  testWidgets('visitor hero shows the maker, notice and hangar subtitle', (
    tester,
  ) async {
    final snapshot = _snapshot();
    expect(snapshot.allowEditing, isFalse);
    expect(snapshot.favoriteShips.first.identity.englishName, _title);
    await tester.pumpWidget(
      app(
        ProfileShowcaseScope(
          child: PersonalProfileFavoriteShips(
            ships: snapshot.favoriteShips,
            span: 3,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ProfileFavoriteMakerMark), findsOneWidget);
    expect(find.byType(ProfileFavoriteMakerNotice), findsOneWidget);
    expect(find.byKey(const Key('profile-favorite-maker-$idris')), findsOneWidget);
    expect(find.byKey(const Key('profile-favorite-fankit-notice')), findsOneWidget);
    expect(find.textContaining(_title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('visitor stats count distinct inventory makers for a full hangar', (
    tester,
  ) async {
    final snapshot = _snapshot();
    expect(snapshot.hangarSummary.isAvailable, isTrue);
    expect(snapshot.hangarSummary.shipCount, 4);
    expect(snapshot.hangarSummary.manufacturerCount, 2);
    expect(snapshot.hangarSummary.estimatedValueLabel, r'$400 USD');

    Widget rail(PersonalProfileSnapshot value) => app(
      PersonalProfileSideRail(
        projection: PersonalProfileProjection.fromSnapshot(value),
        isSelf: false,
      ),
    );
    await tester.pumpWidget(rail(snapshot));
    await tester.pumpAndSettle();
    final makerRow = find.ancestor(
      of: find.text('制造商'),
      matching: find.byType(Row),
    ).first;
    expect(find.descendant(of: makerRow, matching: find.text('2')), findsOneWidget);

    final unavailable = _snapshot(withHangar: false);
    expect(unavailable.hangarSummary.isAvailable, isFalse);
    await tester.pumpWidget(rail(unavailable));
    await tester.pumpAndSettle();
    expect(find.text('制造商'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // D36 (user 11-22): the picture cards carry the same mark as the list row.
  for (final formerFirst in [false, true]) {
    testWidgets(
      'picture cards mark only the former favorite (former first: $formerFirst)',
      (tester) async {
        final ships = _snapshot().favoriteShips;
        final ordered = formerFirst ? ships.reversed.toList() : ships;
        await tester.pumpWidget(
          app(
            ProfileShowcaseScope(
              child: PersonalProfileFavoriteShips(ships: ordered, span: 3),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final formerBadge = find.byKey(const Key('profile-former-$_former'));
        expect(formerBadge, findsOneWidget);
        expect(find.byKey(const Key('profile-former-$idris')), findsNothing);
        expect(find.text('曾拥有'), findsOneWidget);
        // The mark sits on the former ship's own card, hero or small card.
        expect(
          find.descendant(
            of: find.byKey(const Key('profile-favorite-ship-$_former')),
            matching: formerBadge,
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('visitor list card marks only the explicitly former favorite', (
    tester,
  ) async {
    final snapshot = _snapshot();
    expect(snapshot.favoriteShips.map((ship) => ship.formerlyOwned), [false, true]);
    await tester.pumpWidget(
      app(
        SizedBox(
          height: 180,
          child: PersonalProfileFavoriteShips(
            ships: snapshot.favoriteShips,
            span: 2,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-former-$_former')), findsOneWidget);
    expect(find.byKey(const Key('profile-former-$idris')), findsNothing);
    expect(find.text('曾拥有'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
