import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_picker_widgets.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_dialog.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_ships.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_local_projection.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';

import '../settings/local_privacy_page_test.dart' show app, viewport;

void main() {
  final a = projectProfileShip(
    const LocalHangarShip(id: 'a', title: 'Carrack', cn: '克拉克', priceUsd: 600),
  ).withFormerOwnership(true);
  final b = projectProfileShip(
    const LocalHangarShip(id: 'b', title: 'Carrack', cn: '克拉克', priceUsd: 600),
  ).withFormerOwnership(true);
  testWidgets('profile favorite picker excludes log-only former ships', (
    tester,
  ) async {
    viewport(tester, const Size(800, 900));
    final snapshot = projectLocalProfile(
      const PersonalProfileSnapshot.signedOut(),
      {
        'favoriteShipIds': ['log-only', 'ordinary'],
      },
      const LocalHangarSnapshot(
        revision: 1,
        ships: [],
        formerShips: [
          LocalHangarShip(
            id: 'log-only',
            title: 'Example Log Ship',
            fromLog: true,
          ),
          LocalHangarShip(id: 'ordinary', title: 'Example Former Ship'),
        ],
      ),
      null,
    );
    expect(snapshot.favoriteShips.map((ship) => ship.identity.runtimeId), [
      'ordinary',
    ]);
    final local = snapshot.local!;
    expect(local.retainedChoices.map((ship) => ship.identity.runtimeId), [
      'ordinary',
    ]);

    await tester.pumpWidget(
      app(
        Scaffold(
          body: ProfileFavoriteDialog(
            local: local,
            selected: const [],
            capacity: 3,
            reserved: const {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-favorite-log-only')), findsNothing);
    expect(find.textContaining('Example Log Ship'), findsNothing);
    final ordinary = find.byKey(const Key('profile-favorite-ordinary'));
    expect(ordinary, findsOneWidget);
    expect(find.text('Example Former Ship'), findsOneWidget);
    expect(find.text('曾拥有'), findsOneWidget);
    await tester.tap(ordinary);
    await tester.pumpAndSettle();
    final tile = tester.widget<ProfilePickerCard>(
      find.byWidgetPredicate(
        (widget) =>
            widget is ProfilePickerCard &&
            widget.controlKey == const Key('profile-favorite-ordinary'),
      ),
    );
    expect(tile.order, 1);
  });

  testWidgets('favorite card and details identify formerly owned model', (
    tester,
  ) async {
    viewport(tester, const Size(800, 600));
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              height: 150,
              child: PersonalProfileFavoriteShips(ships: [a], span: 1),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('曾拥有'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('profile-favorite-ship-a')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.text('曾拥有')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'each former instance stays selectable on its own; one per model',
    (tester) async {
      viewport(tester, const Size(800, 900));
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ProfileFavoriteDialog(
              local: PersonalProfileLocalView(
                choices: [a, b],
                retainedChoices: [a, b],
                favoriteShipIds: ['a'],
                hangarAvailable: true,
                remoteAvailable: false,
              ),
              selected: const ['a'],
              capacity: 3,
              reserved: const {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePickerCard), findsNWidgets(2));
      expect(find.byKey(const Key('profile-favorite-a')), findsOneWidget);
      expect(find.text('曾拥有'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(ProfilePickerCard),
          matching: find.text('克拉克'),
        ),
        findsNWidgets(2),
      );
      await tester.ensureVisible(find.byKey(const Key('profile-favorite-a')));
      await tester.tap(find.byKey(const Key('profile-favorite-slot-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile-favorite-slot-remove-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-favorite-b')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('profile-favorite-b')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile-favorite-b')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ProfilePickerCard>(
              find.byWidgetPredicate(
                (w) =>
                    w is ProfilePickerCard &&
                    w.controlKey == const Key('profile-favorite-b'),
              ),
            )
            .order,
        1,
      );
      // User 11-07: one ship per model, so the other Carrack is now closed.
      final other = tester.widget<ProfilePickerCard>(
        find.byWidgetPredicate(
          (w) =>
              w is ProfilePickerCard &&
              w.controlKey == const Key('profile-favorite-a'),
        ),
      );
      expect(other.order, isNull);
      expect(other.enabled, isFalse);
      expect(other.reason, '本模块已选同型号');
      expect(tester.takeException(), isNull);
    },
  );
}
