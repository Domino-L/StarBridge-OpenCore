import 'package:flutter/material.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_appearance_center.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';

import '../friends/social_layout_test.dart' show app, size;

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_rules.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_schema.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_visor_specs.dart';

import 'overlay_appearance_preview_page_test.dart' show Workspace, appearance;

/// 0.7.4 W5 (夜影 entry, effects spec 12): 夜影 is chosen in the appearance
/// center and saved as 0.7.3 knows it: `skin` the visor, `requestedSkin`
/// NightShadow. D441 adds NightfallSignal using the same saved visor form.
void main() {
  final base = Workspace().snapshot.settings!
      .withValue('skin', 'Visor')
      .withValue('requestedSkin', 'Visor')
      .withValue('theme', 'Drake');

  test('choosing 夜影 saves the visor plus NightShadow, palette kept', () {
    final chosen = applyOverlayWorkspaceSettingChange(
      base,
      'skin',
      'NightShadow',
    );
    expect(chosen['skin'], 'Visor');
    expect(chosen['requestedSkin'], 'NightShadow');
    expect(chosen['theme'], 'Drake', reason: 'comes back with the visor');
    expect(overlayWorkspaceShownSkin(chosen), 'NightShadow');
    expect(overlayWorkspaceDrawsVisor(chosen), isTrue);
    expect(overlayWorkspaceAppearanceRule(chosen).locksTheme, isTrue);
    expect(
      overlayWorkspaceFieldDisabledReason('theme', chosen),
      'overlay.workspace.disabled.fixedPalette',
    );

    final back = applyOverlayWorkspaceSettingChange(chosen, 'skin', 'Visor');
    expect(back['skin'], 'Visor');
    expect(back['requestedSkin'], 'Visor');
    expect(back['theme'], 'Drake');
    expect(overlayWorkspaceShownSkin(back), 'Visor');
    expect(overlayWorkspaceAppearanceRule(back).locksTheme, isFalse);
  });

  // D441 explicitly extends the visor allowlist with NightfallSignal.
  test('the default visor and the three commercial looks are offered', () {
    expect(overlayAppearancesHiddenUntilV2, isNot(contains('NightShadow')));
    expect(
      overlayAppearancesHiddenUntilV2,
      containsAll(['Default', 'HajiCitizen']),
    );
    final skin = overlayWorkspaceFieldSpecs.singleWhere(
      (f) => f.field == 'skin',
    );
    expect(skin.selectableOptions, const [
      'Visor',
      'NightShadow',
      'Verdict',
      'NightfallSignal',
    ]);
  });

  test('a saved 夜影 is kept when it cannot be used (or is not listed)', () {
    final chosen = applyOverlayWorkspaceSettingChange(
      base,
      'skin',
      'NightShadow',
    );
    final appearances = Workspace().snapshot.appearances;
    expect(
      applyOverlayWorkspaceAppearanceAvailability(chosen, appearances),
      same(chosen),
    );
  });

  test('the earlier saved form shows as 夜影', () {
    final earlier = base
        .withValue('skin', 'NightShadow')
        .withValue('requestedSkin', 'NightShadow');
    expect(overlayWorkspaceShownSkin(earlier), 'NightShadow');
    expect(
      applyOverlayWorkspaceAppearanceAvailability(
        earlier,
        Workspace().snapshot.appearances,
      ),
      same(earlier),
    );
  });

  test('D231 displays the visor for unowned or unlisted Night Shadow', () {
    final chosen = applyOverlayWorkspaceSettingChange(
      base,
      'skin',
      'NightShadow',
    );
    final nightShadow = appearance('NightShadow');
    expect(overlayWorkspaceCurrentAppearanceId(chosen, [nightShadow]), 'Visor');
    expect(overlayWorkspaceCurrentAppearanceId(chosen, []), 'Visor');
    expect(
      overlayWorkspaceCurrentAppearanceId(chosen, [
        nightShadow.copyWith(isAvailable: true),
      ]),
      'NightShadow',
    );
    expect(chosen['requestedSkin'], 'NightShadow');
  });

  testWidgets(
    'D231 shows the exchange action only when the shop is available',
    (tester) async {
      size(tester, const Size(1600, 1000));
      final balance = _Balance();
      final focus = PointsShopFocus();
      final module = OverlayWorkspaceModule(
        Workspace(
          appearances: [appearance('Visor'), appearance('NightShadow')],
        ),
      );
      await module.initialize();
      String? route;
      await tester.pumpWidget(
        app(
          PointsScope(
            balance: balance,
            focus: focus,
            child: Actions(
              actions: {
                OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                  onInvoke: (intent) => route = intent.route,
                ),
              },
              child: OverlayWorkspaceAppearanceCenter(
                projection: module.projection.value,
                module: module,
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      // The app's localizations load before the first real frame.
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('overlay-appearance-card-NightShadow')),
      );
      await tester.pumpAndSettle();
      final redeem = find.byKey(
        const Key('overlay-appearance-redeem-NightShadow'),
      );
      expect(find.text('暂不可用'), findsOneWidget);
      expect(find.text('兑换后可用'), findsNothing);
      expect(redeem, findsNothing);

      balance.state.value = const PointsBalanceKnown(0);
      await tester.pumpAndSettle();
      expect(find.text('兑换后可用'), findsOneWidget);
      expect(find.text('暂不可用'), findsNothing);
      expect(redeem, findsOneWidget);
      await tester.ensureVisible(redeem);
      await tester.tap(redeem);
      expect(route, pointsShopRoute);
      expect(focus.value, 'visor.nightshade-v2');
      await tester.pumpWidget(const SizedBox.shrink());
      module.dispose();
      focus.dispose();
      balance.state.dispose();
    },
  );

  testWidgets('D441 shows the locked Nightfall Signal card and shop link', (
    tester,
  ) async {
    size(tester, const Size(1600, 1000));
    final balance = _Balance()..state.value = const PointsBalanceKnown(0);
    final focus = PointsShopFocus();
    final module = OverlayWorkspaceModule(
      Workspace(
        appearances: [appearance('Visor'), appearance('NightfallSignal')],
      ),
    );
    await module.initialize();
    String? route;
    await tester.pumpWidget(
      app(
        PointsScope(
          balance: balance,
          focus: focus,
          child: Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) => route = intent.route,
              ),
            },
            child: OverlayWorkspaceAppearanceCenter(
              projection: module.projection.value,
              module: module,
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(
      const Key('overlay-appearance-card-NightfallSignal'),
    );
    expect(
      find.descendant(of: card, matching: find.text('夜幕之声')),
      findsOneWidget,
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('音乐律动'), findsOneWidget);
    expect(find.text('兑换后可用'), findsOneWidget);
    final redeem = find.byKey(
      const Key('overlay-appearance-redeem-NightfallSignal'),
    );
    await tester.ensureVisible(redeem);
    await tester.tap(redeem);
    expect(route, pointsShopRoute);
    expect(focus.value, 'visor.nightfall-signal');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    module.dispose();
    focus.dispose();
    balance.state.dispose();
  });

  test('item IDs match the points ledger and the Host', () {
    expect(overlayAppearanceItemIds, const {
      'Visor': 'visor.default',
      'NightShadow': 'visor.nightshade-v2',
      'Verdict': 'visor.verdict-v2',
      'NightfallSignal': 'visor.nightfall-signal',
    });
  });

  test('夜影 atmosphere defaults on and is only listed with 夜影, value kept', () {
    const field = 'visorModuleAtmosphere';
    expect(overlayWorkspaceVisorDefaults[field], isTrue);
    final chosen = applyOverlayWorkspaceSettingChange(
      base,
      'skin',
      'NightShadow',
    );
    expect(overlayWorkspaceFieldVisible(field, chosen), isTrue);
    expect(overlayWorkspaceFieldDisabledReason(field, chosen), isNull);
    expect(overlayWorkspaceFieldVisible(field, base), isFalse);
    // On or off under 夜影, away to every other look and back: unchanged.
    for (final value in [true, false]) {
      final set = applyOverlayWorkspaceSettingChange(chosen, field, value);
      for (final other in ['Visor', 'Verdict', 'NightfallSignal']) {
        final away = applyOverlayWorkspaceSettingChange(set, 'skin', other);
        expect(overlayWorkspaceFieldVisible(field, away), isFalse);
        final back = applyOverlayWorkspaceSettingChange(
          away,
          'skin',
          'NightShadow',
        );
        expect(overlayWorkspaceFieldVisible(field, back), isTrue);
        expect(back[field], value, reason: other);
      }
    }
    final spec = overlayWorkspaceFieldSpecs.singleWhere(
      (f) => f.field == field,
    );
    expect(spec.group, 'appearance');
    expect(spec.userVisible, isTrue);
  });
}

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceHidden(),
  );
}
