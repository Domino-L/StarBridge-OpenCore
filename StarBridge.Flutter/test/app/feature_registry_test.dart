import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_page.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import 'points_shop_wiring_test.dart' show PointsRegistryHost;

void _expectToolsOrder(FeatureRegistry registry) {
  expect(
    registry.all
        .where(
          (item) => item.id == 'tools' || item.navigationParentId == 'tools',
        )
        .map((item) => item.id),
    ['tools', 'keyBindings', 'missions', 'blueprints', 'execHangar'],
  );
  expect(
    registry
        .inRegion(NavigationRegion.shortcut)
        .where((item) => item.navigationParentId == 'tools')
        .map((item) => item.id),
    ['execHangar', 'keyBindings', 'missions', 'blueprints'],
  );
}

void main() {
  test(
    'messages and friends have distinct destinations and attention sources',
    () {
      final app = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      final messages = app.features.byRoute('/messages');
      final friends = app.features.byRoute('/friends');
      expect(messages.icon, StarBridgeIconSemantic.messages);
      expect(messages.navigationRegion, NavigationRegion.topBar);
      expect(friends.icon, StarBridgeIconSemantic.friends);
      expect(
        identical(messages.attentionCount, friends.attentionCount),
        isFalse,
      );
    },
  );
  const builder = _emptyBuilder;

  test('registry rejects duplicate routes', () {
    expect(
      () => FeatureRegistry([
        _feature(
          id: 'home',
          route: '/',
          region: NavigationRegion.brand,
          builder: builder,
        ),
        _feature(
          id: 'other',
          route: '/',
          region: NavigationRegion.primary,
          builder: builder,
        ),
      ]),
      throwsStateError,
    );
  });

  test('registry requires exactly one brand home destination', () {
    expect(
      () => FeatureRegistry([
        _feature(
          id: 'one',
          route: '/one',
          region: NavigationRegion.primary,
          builder: builder,
        ),
      ]),
      throwsStateError,
    );
  });

  test('registry orders navigation without a shell switch', () {
    final registry = FeatureRegistry([
      _feature(
        id: 'home',
        route: '/',
        region: NavigationRegion.brand,
        builder: builder,
      ),
      _feature(
        id: 'later',
        route: '/later',
        region: NavigationRegion.primary,
        order: 20,
        builder: builder,
      ),
      _feature(
        id: 'earlier',
        route: '/earlier',
        region: NavigationRegion.primary,
        order: 10,
        builder: builder,
      ),
    ]);
    expect(registry.inRegion(NavigationRegion.primary).map((item) => item.id), [
      'earlier',
      'later',
    ]);
  });

  test('production primary navigation order is product-locked', () {
    final production = AppComposition.forShellReview(
      windowChrome: InMemoryWindowChrome(),
    );
    expect(
      production.features
          .inRegion(NavigationRegion.primary)
          .map((item) => item.id),
      [
        'official-fleet',
        'operations',
        'party-rooms',
        'marketplace',
        'communities',
      ],
    );
  });

  test('production personal navigation keeps tools before settings', () {
    final production = AppComposition.forShellReview(
      windowChrome: InMemoryWindowChrome(),
    );

    expect(
      production.features
          .inRegion(NavigationRegion.personal)
          .map((item) => item.id),
      ['overlay-settings', 'tools', 'settings'],
    );
  });

  test('account menu lists profile, hangar, achievements, account', () {
    final production = AppComposition.forShellReview(
      windowChrome: InMemoryWindowChrome(),
    );

    expect(
      production.features
          .inRegion(NavigationRegion.accountMenu)
          .map((item) => item.id),
      ['personal-profile', 'hangar', 'achievements', 'account-and-identity'],
    );
  });

  test('the disconnected registry keeps the batch116 feature IDs', () {
    final app = AppComposition.forTest(windowChrome: InMemoryWindowChrome());
    addTearDown(app.dispose);
    _expectToolsOrder(app.features);
    expect(
      app.features.all.map((item) => item.id),
      unorderedEquals([
        'home',
        'party-rooms',
        'operations',
        'official-fleet',
        'marketplace',
        'communities',
        'hangar',
        'overlay-settings',
        'tools',
        'keyBindings',
        'execHangar',
        'missions',
        'blueprints',
        'sharing-settings',
        'settings',
        'settings-personalization',
        'settings-data',
        'notification-settings',
        'screen-reading-settings',
        'game-telemetry-settings',
        'account-and-identity',
        'messages',
        'friends',
        'notifications',
        'personal-profile',
        'achievements',
      ]),
    );
  });

  testWidgets(
    'the host registry keeps tools order and wires host key bindings',
    (tester) async {
      final host = PointsRegistryHost();
      host.session.acceptHostCapabilities(['keyBindings.read']);
      final preferences = InMemoryAppPreferences();
      final app = AppComposition.forConnectedProduct(
        nativeHost: host,
        preferences: preferences,
        windowChrome: InMemoryWindowChrome(),
      );
      try {
        _expectToolsOrder(app.features);

        final keyBindings = app.features.all.singleWhere(
          (item) => item.id == 'keyBindings',
        );
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              final page =
                  keyBindings.buildDestination(context) as KeyBindingsPage;
              expect(page.port, isNotNull);
              return const SizedBox.shrink();
            },
          ),
        );
        await tester.pumpAndSettle();
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        app.dispose();
        preferences.dispose();
        await tester.runAsync(host.close);
        await tester.pump(Duration.zero);
      }
    },
  );

  test('review and test compositions resolve the same feature set', () {
    final review = AppComposition.forShellReview(
      windowChrome: InMemoryWindowChrome(),
    );
    final test = AppComposition.forTest(windowChrome: InMemoryWindowChrome());

    expect(
      test.features.all.map((feature) => feature.id),
      review.features.all.map((feature) => feature.id),
    );
  });
}

Widget _emptyBuilder(BuildContext context) => const SizedBox.shrink();

FeatureDescriptor _feature({
  required String id,
  required String route,
  required NavigationRegion region,
  required DestinationBuilder builder,
  int order = 0,
}) {
  return FeatureDescriptor(
    id: id,
    route: route,
    labelKey: '$id.label',
    descriptionKey: '$id.description',
    icon: StarBridgeIconSemantic.home,
    navigationRegion: region,
    order: order,
    buildDestination: builder,
  );
}
