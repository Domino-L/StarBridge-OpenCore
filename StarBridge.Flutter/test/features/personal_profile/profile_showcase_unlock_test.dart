import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/shell/shell_navigation_controller.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_editor.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_modules.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_local_projection.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_read_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';

import 'profile_handoff_failure_test.dart' show ProfileLifetimeFixture;

const _locale = Locale('zh', 'CN');
const _showcaseFull = 'profile.ships.showcaseFull';
const _unlockLabel = 'profile.ships.showcaseUnlock';
final _unlock = find.byKey(const Key('profile-showcase-unlock'));
final _warning = find.byKey(const Key('profile-save-error'));

final class _Balance extends ValueNotifier<PointsBalanceState>
    implements PointsBalanceSource {
  _Balance(super.value);

  @override
  ValueListenable<PointsBalanceState> get state => this;
}

typedef _TestPoints = ({_Balance balance, PointsShopFocus focus});

_TestPoints _points(PointsBalanceState initial) {
  final balance = _Balance(initial);
  final focus = PointsShopFocus();
  addTearDown(balance.dispose);
  addTearDown(focus.dispose);
  return (balance: balance, focus: focus);
}

Future<List<String>> _saveAndReject(
  WidgetTester tester, {
  _TestPoints? points,
  String failureKey = _showcaseFull,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1440, 1400);
  addTearDown(tester.view.reset);

  final adapter = InMemoryPersonalProfileAdapter.forReview(signedIn: true);
  var projection = PersonalProfileProjection.fromSnapshot(await adapter.read());
  final opened = <String>[];
  final editor = Scaffold(
    body: SingleChildScrollView(
      child: StatefulBuilder(
        builder: (context, setState) => PersonalProfileEditorPanel(
          projection: projection,
          moduleLayout: projection.moduleLayout,
          onCancel: () {},
          onSaved: () => fail('A rejected save must leave the editor open'),
          onWallpaperChanged: (_) {},
          onSave: (_) async {
            final result = PersonalProfileActionResult(
              PersonalProfileActionOutcome.rejected,
              failureKey: failureKey,
            );
            setState(() {
              projection = projection.copyWith(failureKey: result.failureKey);
            });
            return result;
          },
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: _locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark).withReducedMotion(true),
        _locale,
      ),
      home: Actions(
        actions: {
          OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
            onInvoke: (intent) {
              opened.add(intent.route);
              return null;
            },
          ),
        },
        child: points == null
            ? editor
            : PointsScope(
                balance: points.balance,
                focus: points.focus,
                child: editor,
              ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  expect(_warning, findsNothing);
  expect(_unlock, findsNothing);

  final save = find.byKey(const Key('profile-save'));
  await tester.ensureVisible(save);
  await tester.pump();
  await tester.tap(save);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));

  _expectWarning(tester, failureKey);
  return opened;
}

void _expectWarning(WidgetTester tester, String failureKey) {
  expect(_warning, findsOneWidget);
  expect(
    tester.widget<Text>(_warning).data,
    AppStrings.resolve(_locale).text(failureKey),
  );
}

const _draftAbout = 'Favorite showcase navigation draft';
const _addedShowcaseId = 'favorite-ships-1';
final _about = find.byKey(const Key('profile-about-field'));
final _save = find.byKey(const Key('profile-save'));
final _editor = find.byType(PersonalProfileEditorPanel, skipOffstage: false);
final _profilePage = find.byType(PersonalProfilePage, skipOffstage: false);
final _returnToProfile = find.byKey(const Key('shop-return-to-profile'));
final _addedShowcase = find.byKey(const Key('profile-module-$_addedShowcaseId'));

Widget _roundTripWorkspace(FeatureDescriptor profile, _TestPoints points) {
  final shop = FeatureDescriptor(
    id: 'points-shop',
    route: pointsShopRoute,
    labelKey: '',
    descriptionKey: '',
    icon: profile.icon,
    navigationRegion: profile.navigationRegion,
    order: 0,
    buildDestination: (context) => Center(
      child: TextButton(
        key: const Key('shop-return-to-profile'),
        onPressed: () =>
            Actions.invoke(context, OpenDestinationIntent(profile.route)),
        child: const Text('Return to profile'),
      ),
    ),
  );
  var selected = profile;
  return PointsScope(
    balance: points.balance,
    focus: points.focus,
    child: StatefulBuilder(
      builder: (context, setState) => Actions(
        actions: {
          OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
            onInvoke: (intent) {
              expect(intent.route, isIn([profile.route, pointsShopRoute]));
              setState(() {
                selected = intent.route == pointsShopRoute ? shop : profile;
              });
              return null;
            },
          ),
        },
        child: ShellWorkspace(
          selected: selected,
          interaction: NavigationInteraction.keyboard,
        ),
      ),
    ),
  );
}

Future<void> _pumpRoundTripFrames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _tapRoundTripControl(WidgetTester tester, Finder control) async {
  await tester.ensureVisible(control);
  await tester.pump();
  expect(control.hitTestable(), findsOneWidget);
  await tester.tap(control);
  await _pumpRoundTripFrames(tester);
}

PersonalProfileEdit _editorDraft(WidgetTester tester) => tester
    .state<PersonalProfileEditorPanelState>(_editor)
    .captureDraft()
    .edit;

Future<PersonalProfileEdit> _rejectSaveAndOpenShop(
  WidgetTester tester,
  ProfileLifetimeFixture fixture,
) async {
  final points = _points(const PointsBalanceKnown(800));
  final snapshot = projectLocalProfile(
    await fixture.port.fresh(),
    null,
    null,
    DateTime.utc(2026, 11, 26),
  );
  await fixture.mountFeature(
    tester,
    authenticated: true,
    initialSnapshot: snapshot,
    workspaceBuilder: (profile) => _roundTripWorkspace(profile, points),
  );
  await _pumpRoundTripFrames(tester);
  expect(fixture.port.reads, 1);
  expect(fixture.port.saves, 0);
  expect(_addedShowcase, findsNothing);
  final page = tester.element(_profilePage);

  await _tapRoundTripControl(tester, find.byKey(const Key('profile-edit')));
  await tester.ensureVisible(_about);
  await tester.pump();
  await tester.enterText(_about, _draftAbout);
  FocusManager.instance.primaryFocus?.unfocus();
  await _pumpRoundTripFrames(tester);
  final anchor = find.byKey(const Key('profile-add-module-anchor'));
  await _tapRoundTripControl(tester, anchor);
  final menu = tester.widget<StarBridgeMenuAnchor>(
    find.ancestor(of: anchor, matching: find.byType(StarBridgeMenuAnchor)),
  );
  const addId = ('profile-add-module', ProfileFavoriteModules.addAction);
  final entries = menu.entries.where((entry) => entry.id == addId);
  expect(
    entries,
    hasLength(1),
    reason: 'The add-module menu must offer a favorite showcase',
  );
  final row = find.byKey(ValueKey<Object>(entries.single.id));
  expect(
    row.hitTestable(),
    findsOneWidget,
    reason: 'The add-module overlay must be open',
  );
  await tester.tap(row);
  await _pumpRoundTripFrames(tester);
  expect(_addedShowcase, findsOneWidget);
  final draft = _editorDraft(tester);
  expect(draft.about, _draftAbout);
  expect(
    draft.moduleLayout.map((item) => item.moduleId),
    contains(_addedShowcaseId),
  );

  fixture.port.saveGate = Completer<PersonalProfileActionResult>.sync()
    ..complete(
      const PersonalProfileActionResult(
        PersonalProfileActionOutcome.rejected,
        failureKey: _showcaseFull,
      ),
    );
  await _tapRoundTripControl(tester, _save);
  expect(fixture.port.saves, 1);
  expect(fixture.port.savedEdit!.about, draft.about);
  expect(fixture.port.savedEdit!.moduleLayout, draft.moduleLayout);
  _expectWarning(tester, _showcaseFull);
  expect(_unlock, findsOneWidget);

  await _tapRoundTripControl(tester, _unlock);
  expect(_returnToProfile, findsOneWidget);
  expect(_profilePage, findsNothing);
  expect(_editor, findsNothing);
  expect(page.mounted, isFalse);
  expect(points.focus.value, 'slot.favorite-showcase');
  expect(fixture.port.reads, 1);
  expect(fixture.port.saves, 1);
  return draft;
}

void main() {
  testWidgets('shop round trip restores the rejected draft and retries it', (
    tester,
  ) async {
    final fixture = ProfileLifetimeFixture();
    try {
      final draft = await _rejectSaveAndOpenShop(tester, fixture);
      await _tapRoundTripControl(tester, _returnToProfile);
      expect(_returnToProfile, findsNothing);
      expect(
        tester.widget<PersonalProfilePage>(_profilePage).module,
        same(fixture.online),
      );
      expect(_editor, findsOneWidget);
      expect(tester.widget<TextField>(_about).controller!.text, _draftAbout);
      expect(_addedShowcase, findsOneWidget);
      expect(_editorDraft(tester).moduleLayout, draft.moduleLayout);
      expect(fixture.port.reads, 1);
      expect(fixture.port.saves, 1);

      fixture.port.saveGate = Completer<PersonalProfileActionResult>();
      await _tapRoundTripControl(tester, _save);
      expect(fixture.port.saves, 2);
      expect(fixture.port.reads, 1);
      expect(fixture.port.savedEdit!.about, draft.about);
      expect(fixture.port.savedEdit!.moduleLayout, draft.moduleLayout);
      fixture.port.saveGate!.complete(
        const PersonalProfileActionResult(
          PersonalProfileActionOutcome.completed,
        ),
      );
      await _pumpRoundTripFrames(tester);
      expect(_editor, findsNothing);
      expect(fixture.port.saves, 2);
      expect(fixture.port.reads, 2);
    } finally {
      await fixture.close(tester);
    }
  });

  testWidgets('shop round trip discards the draft after an account change', (
    tester,
  ) async {
    final fixture = ProfileLifetimeFixture();
    try {
      await _rejectSaveAndOpenShop(tester, fixture);
      final fresh = await fixture.port.fresh();
      final reading = Completer<PersonalProfileSnapshot>();
      fixture.account.value = fixture.account.value.copyWith(generation: 9);
      fixture.port.activeReadGeneration = 9;
      fixture.port.nextScope = ProfileReadScope(9, fixture.port.nextScope.route);
      fixture.port.pending = reading;
      fixture.mode.snapshot = const ConnectionModeSnapshot(
        scope: 9,
        revision: 4,
        state: ConnectionModeState.online,
      );
      fixture.mode.notifyListeners();
      await _pumpRoundTripFrames(tester);
      await _tapRoundTripControl(tester, _returnToProfile);
      final identity = find.byKey(const Key('profile-identity-header'));
      expect(_returnToProfile, findsNothing);
      expect(identity, findsNothing);
      expect(_editor, findsNothing);
      expect(fixture.port.reads, 2);
      expect(fixture.port.saves, 1);

      reading.complete(fresh);
      await _pumpRoundTripFrames(tester);
      expect(identity, findsOneWidget);
      expect(_editor, findsNothing);
      expect(_about, findsNothing);
      expect(_addedShowcase, findsNothing);
      await _tapRoundTripControl(tester, find.byKey(const Key('profile-edit')));
      expect(
        tester.widget<TextField>(_about).controller!.text,
        isNot(_draftAbout),
      );
      expect(
        _editorDraft(tester).moduleLayout.map((item) => item.moduleId),
        isNot(contains(_addedShowcaseId)),
      );
      expect(fixture.port.reads, 2);
      expect(fixture.port.saves, 1);
    } finally {
      await fixture.close(tester);
    }
  });

  testWidgets('a readable balance opens the shop at the showcase slot', (
    tester,
  ) async {
    final points = _points(const PointsBalanceKnown(800));
    final opened = await _saveAndReject(tester, points: points);

    expect(_unlock, findsOneWidget);
    expect(find.text('去兑换'), findsOneWidget);
    await tester.ensureVisible(_unlock);
    await tester.pump();
    await tester.tap(_unlock);
    await tester.pump();

    expect(opened, [pointsShopRoute]);
    expect(points.focus.value, 'slot.favorite-showcase');
  });

  testWidgets('a hidden balance leaves only the showcase warning', (
    tester,
  ) async {
    final points = _points(const PointsBalanceHidden());
    await _saveAndReject(tester, points: points);

    expect(_unlock, findsNothing);
  });

  testWidgets('an editor without PointsScope, as in the game menu, has no CTA', (
    tester,
  ) async {
    await _saveAndReject(tester);

    expect(_unlock, findsNothing);
  });

  testWidgets('the entry follows balance refreshes without another save', (
    tester,
  ) async {
    final points = _points(const PointsBalanceHidden());
    await _saveAndReject(tester, points: points);
    expect(_unlock, findsNothing);

    points.balance.value = const PointsBalanceKnown(800);
    await tester.pump();
    expect(_unlock, findsOneWidget);
    _expectWarning(tester, _showcaseFull);

    points.balance.value = const PointsBalanceHidden();
    await tester.pump();
    expect(_unlock, findsNothing);
    _expectWarning(tester, _showcaseFull);
  });

  testWidgets('another save error has no exchange entry', (tester) async {
    final points = _points(const PointsBalanceKnown(800));
    await _saveAndReject(
      tester,
      points: points,
      failureKey: 'profile.error.saveFailed',
    );

    expect(_unlock, findsNothing);
  });

  test('the exchange entry has the requested wording in all three locales', () {
    const labels = [
      (Locale('zh', 'CN'), '去兑换'),
      (Locale('zh', 'TW'), '去兌換'),
      (Locale('en'), 'Get one'),
    ];
    for (final (locale, label) in labels) {
      expect(AppStrings.resolve(locale).text(_unlockLabel), label);
    }
  });
}
