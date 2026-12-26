import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_logo_port.dart';
import 'package:starbridge_flutter/features/hangar/bridge_local_hangar_images.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_image_scope.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_images.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_presentation.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_ship_details.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_wall_card.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

const _owner = BridgeAccountContext(
  environment: 'fixture',
  authority: 'scm',
  subject: 'owner',
);
const _own = LocalHangarShip(id: 'fixture', title: 'Model');
const _catalog = LocalHangarShip(
  id: 'fixture',
  title: 'Model',
  imageScope: localHangarCatalogImageScope,
);

void main() {
  test(
    'adapter sends exact keys, shares the image revision and checks the reply',
    () async {
      final connection = _Connection();
      final session = BridgeClientSession(
        connection: connection,
        sessionGeneration: 1,
      )..acceptHostCapabilities(['hangar.localImages']);
      addTearDown(session.close);
      // Hidden until the Host says the relay supports it (it issued the ship key).
      expect(
        BridgeLocalHangarImages(
          session,
          _owner,
          1,
          'ship',
          4,
        ).imageScopeAvailable,
        isFalse,
      );
      final port = BridgeLocalHangarImages(
        session,
        _owner,
        1,
        'ship',
        4,
        imageScopeSupported: true,
      );
      expect(port.imageScopeAvailable, isTrue);

      connection.reply = {
        'imageScope': 'catalog',
        'sync': 'pending',
        'revision': 5,
      };
      final result = await port.setImageScope(localHangarCatalogImageScope);
      expect(result.catalogOnly, isTrue);
      expect(result.synced, isFalse);
      expect(port.revision, 5);
      final request = connection.requests.single;
      expect(request.name, 'hangarReader.imageScope');
      expect(request.payload.keys.toSet(), {
        'schemaVersion',
        'operationId',
        'expectedRevision',
        'shipId',
        'scope',
      });
      expect(request.payload['expectedRevision'], 4);
      expect(request.payload['scope'], 'catalog');
      expect(request.accountContext?.subject, 'owner');

      connection.reply = {'imageScope': null, 'sync': 'done', 'revision': 6};
      final back = await port.setImageScope('own');
      expect(back.catalogOnly, isFalse);
      expect(back.synced, isTrue);
      expect(connection.requests.last.payload['expectedRevision'], 5);
      expect(port.revision, 6);

      // A reply for the other choice, or without schemaVersion, is rejected.
      connection.reply = {'imageScope': null, 'sync': 'done', 'revision': 7};
      await expectLater(port.setImageScope('catalog'), throwsFormatException);
      connection
        ..reply = {'imageScope': 'catalog', 'sync': 'done', 'revision': 7}
        ..schemaVersion = false;
      await expectLater(port.setImageScope('catalog'), throwsFormatException);
      expect(port.revision, 6);
      expect(() => port.setImageScope('everyone'), throwsArgumentError);

      session.advanceGeneration(2);
      final count = connection.requests.length;
      expect(port.imageScopeAvailable, isFalse);
      await expectLater(
        port.setImageScope('own'),
        throwsA(isA<LocalHangarFailure>()),
      );
      expect(connection.requests.length, count);
    },
  );

  testWidgets('choosing catalog image only saves, refreshes and says so', (
    tester,
  ) async {
    final port = _ScopePort()..synced = false;
    var changed = 0;
    await tester.pumpWidget(
      _app(
        LocalHangarImageScopeSection(
          ship: _own,
          port: port,
          onChanged: () => changed++,
        ),
      ),
    );
    await tester.pumpAndSettle(); // localizations load asynchronously
    expect(find.text('Sharing'), findsOneWidget);
    expect(find.text('Image others see'), findsOneWidget);
    expect(find.textContaining('the image you set'), findsOneWidget);
    expect(find.byKey(const Key('hangar-image-scope-status')), findsNothing);

    await tester.tap(find.text('Catalog image only'));
    await tester.pumpAndSettle();
    expect(port.calls, ['catalog']);
    expect(changed, 1);
    expect(
      find.textContaining('Others see the catalog image only'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Saved on this computer. It will sync when you are back online.',
      ),
      findsOneWidget,
    );

    // Choosing the current value again sends nothing.
    await tester.tap(find.text('Catalog image only'));
    await tester.pumpAndSettle();
    expect(port.calls, ['catalog']);

    port.synced = true;
    await tester.tap(find.text('My image'));
    await tester.pumpAndSettle();
    expect(port.calls, ['catalog', 'own']);
    expect(changed, 2);
    expect(find.byKey(const Key('hangar-image-scope-status')), findsNothing);
    expect(find.textContaining('the image you set'), findsOneWidget);
  });

  testWidgets(
    'a failed save keeps the old choice; a conflict reloads the hangar',
    (tester) async {
      final port = _ScopePort()..failCode = 'bridge.timeout';
      var changed = 0;
      await tester.pumpWidget(
        _app(
          LocalHangarImageScopeSection(
            ship: _catalog,
            port: port,
            onChanged: () => changed++,
          ),
        ),
      );
      await tester.pumpAndSettle(); // localizations load asynchronously
      expect(
        find.textContaining('Others see the catalog image only'),
        findsOneWidget,
      );
      await tester.tap(find.text('My image'));
      await tester.pumpAndSettle();
      expect(port.calls, ['own']);
      expect(changed, 0);
      expect(find.text('Could not save. Try again.'), findsOneWidget);
      expect(
        find.textContaining('Others see the catalog image only'),
        findsOneWidget,
      );

      // A stale revision would fail every retry; the section asks for a reload.
      port.failCode = 'hangar.revision_conflict';
      await tester.tap(find.text('My image'));
      await tester.pumpAndSettle();
      expect(port.calls, ['own', 'own']);
      expect(changed, 1);
      expect(find.text('Could not save. Try again.'), findsOneWidget);
      expect(
        find.textContaining('Others see the catalog image only'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'details show the block for current ships with a scope port only',
    (tester) async {
      Future<void> show({
        required bool former,
        required LocalHangarImagePort port,
      }) async {
        await tester.pumpWidget(
          _app(
            SingleChildScrollView(
              child: LocalHangarShipDetails(
                key: UniqueKey(),
                ship: _own,
                former: former,
                images: port,
                instanceIndex: 1,
                instanceCount: 1,
                onImageSaved: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle(); // localizations load asynchronously
      }

      final section = find.byKey(const Key('hangar-image-scope-section'));
      await show(former: false, port: _ScopePort());
      expect(section, findsOneWidget);
      // It sits in "This ship", above the model facts.
      expect(
        tester.getTopLeft(section).dy,
        lessThan(tester.getTopLeft(find.text('Model').last).dy),
      );
      await show(former: true, port: _ScopePort());
      expect(section, findsNothing);
      await show(former: false, port: _ScopePort()..available = false);
      expect(section, findsNothing);
      await show(former: false, port: _ImageOnlyPort());
      expect(section, findsNothing);
    },
  );

  testWidgets('own wall card marks catalog-only ships after the name', (
    tester,
  ) async {
    final tag = find.byKey(const Key('hangar-card-catalog-image-tag'));
    for (final (ship, former, shown) in [
      (_catalog, false, true),
      (_catalog, true, false),
      (_own, false, false),
    ]) {
      await tester.pumpWidget(_card(ship, former: former));
      await tester.pumpAndSettle(); // localizations load asynchronously
      expect(tag, shown ? findsOneWidget : findsNothing);
      if (shown) {
        expect(tester.widget<Text>(tag).data, 'Catalog image');
        final name = find.text('Model').first;
        expect(
          tester.getTopLeft(tag).dx,
          greaterThan(tester.getTopRight(name).dx),
        );
      }
    }
    for (final compact in [false, true]) {
      await tester.pumpWidget(
        _card(
          const LocalHangarShip(
            id: 'fixture',
            title: 'A very long model name that cannot fit on one card line',
            imageScope: localHangarCatalogImageScope,
          ),
          compact: compact,
        ),
      );
      await tester.pumpAndSettle();
      expect(tag, findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

Widget _card(
  LocalHangarShip ship, {
  bool former = false,
  bool compact = false,
}) => _app(
  Builder(
    builder: (context) {
      final metrics = LocalHangarWallMetrics.of(
        context,
        width: 350,
        compact: compact,
      );
      return SizedBox(
        width: metrics.cellWidth,
        child: LocalHangarWallCard(
          item: LocalHangarPresentation.fromSaved(ship),
          metrics: metrics,
          showMaker: false,
          markOnImage: false,
          instanceIndex: 1,
          instanceCount: 1,
          former: former,
          cacheKey: 'fixture',
          onOpen: () {},
        ),
      );
    },
  ),
);

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: const [AppStringsDelegate()],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('en'),
  ),
  home: Scaffold(
    body: Align(alignment: Alignment.topLeft, child: child),
  ),
);

class _Connection implements BridgeConnection {
  final stream = StreamController<BridgeEnvelope>.broadcast();
  final requests = <BridgeEnvelope>[];
  Map<String, Object?> reply = const {};
  bool schemaVersion = true;
  @override
  Stream<BridgeEnvelope> get incoming => stream.stream;
  @override
  Future<void> close() => stream.close();
  @override
  Future<void> send(BridgeEnvelope request) async {
    requests.add(request);
    stream.add(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: 1,
        accountContext: _owner,
        status: 'ok',
        payload: {if (schemaVersion) 'schemaVersion': 1, ...reply},
      ),
    );
  }
}

class _ImageOnlyPort implements LocalHangarImagePort {
  @override
  bool get canPickLogo => true;
  @override
  Future<String?> readImage() async => null;
  @override
  Future<void> saveImage() async {}
  @override
  Future<void> restoreImage() async {}
  @override
  Future<CommunityLogoSource?> pickLogo() async => null;
  @override
  Future<String> cropLogo(String sourceRef, double x, double y, double size) =>
      throw UnimplementedError();
  @override
  Future<void> clearLogo() async {}
}

class _ScopePort extends _ImageOnlyPort implements LocalHangarImageScopePort {
  final calls = <String>[];
  bool available = true, synced = true;
  String? failCode;
  @override
  bool get imageScopeAvailable => available;
  @override
  Future<LocalHangarImageScopeResult> setImageScope(String scope) async {
    calls.add(scope);
    if (failCode case final code?) throw LocalHangarFailure(code);
    return LocalHangarImageScopeResult(
      catalogOnly: scope == localHangarCatalogImageScope,
      synced: synced,
    );
  }
}
