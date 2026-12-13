import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/features/communities/community_ship_context_menu.dart';
import 'package:starbridge_flutter/features/communities/community_ships_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_context_menu.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_page.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';

import '../communities/community_ships_test.dart' show shipRow;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

/// Context menu step 5: local hangar cards and rows, and shared ship cards,
/// rows and owner tiles get right-click menus of the actions they already
/// have; nothing at ship level is red or confirmed.
void main() {
  late List<String> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  testWidgets('local ship: details, favorite, edit, copy the shown name', (
    t,
  ) async {
    final log = <String>[];
    late List<StarBridgeMenuEntry> full, favored, bare;
    await _host(t, (context) {
      full = localHangarShipMenu(
        context,
        const LocalHangarShip(id: 'a', title: 'Cutlass Black', nickname: '黑鸦'),
        details: () => log.add('details'),
        favorite: () => log.add('favorite'),
        edit: () => log.add('edit'),
      );
      favored = localHangarShipMenu(
        context,
        const LocalHangarShip(
          id: 'b',
          title: 'Cutlass Black',
          isFavorite: true,
        ),
        favorite: () {},
      );
      bare = localHangarShipMenu(
        context,
        const LocalHangarShip(id: 'c', title: 'Cutlass Black', fromLog: true),
      );
      return const SizedBox();
    });
    expect(
      [for (final e in full) e.id],
      ['details', 'favorite', 'edit', 'copy-name'],
    );
    expect(full[1].label, '收藏舰船');
    expect(full[2].label, '编辑昵称与备注…');
    expect(favored.first.label, '取消收藏');
    expect(
      [for (final e in bare) e.id],
      ['copy-name'],
      reason: 'actions the page cannot offer are left out',
    );
    for (final e in [...full, ...favored]) {
      expect(e.tone, StarBridgeMenuTone.normal);
    }
    full.first.onActivate!(InteractionSource.pointer);
    full.last.onActivate!(InteractionSource.pointer);
    await t.pumpAndSettle();
    expect(log, ['details']);
    expect(clipboard, ['黑鸦'], reason: 'the nickname the card shows');
  });

  testWidgets('shared ship: details and copy; the report stays in the pane', (
    t,
  ) async {
    final log = <String>[];
    final ship = CommunitySharedShip.parse(shipRow());
    final unnamed = CommunitySharedShip.parse(shipRow()..['displayName'] = '');
    late List<StarBridgeMenuEntry> menu, fallback, noDetails;
    await _host(t, (context) {
      menu = communityShipMenu(context, ship, details: () => log.add('open'));
      fallback = communityShipMenu(context, unnamed, details: () {});
      noDetails = communityShipMenu(context, ship);
      return const SizedBox();
    });
    expect([for (final e in menu) e.id], ['details', 'copy-name']);
    expect(menu.first.label, '查看档案');
    expect([for (final e in noDetails) e.id], ['copy-name']);
    menu.first.onActivate!(InteractionSource.pointer);
    menu.last.onActivate!(InteractionSource.pointer);
    fallback.last.onActivate!(InteractionSource.pointer);
    await t.pumpAndSettle();
    expect(log, ['open']);
    expect(clipboard, ['Shared ship', 'fixture-ship']);
  });

  testWidgets('hangar page: right-click a card opens details, the editor and '
      'bookmarks through the page', (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final port = _Port();
    await t.pumpWidget(
      scopedApp(
        LocalHangarPage(port: port, onRead: () {}),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    final card = find.byKey(const ValueKey('hangar-open-a'));
    expect(card, findsOneWidget);

    await _rightClick(t, t.getCenter(card));
    expect(find.text('查看详情'), findsOneWidget);
    expect(find.text('复制船名'), findsOneWidget);
    await t.tap(find.text('收藏舰船'));
    await t.pumpAndSettle();
    expect(port.favorites, [('a', true)]);

    await _rightClick(t, t.getCenter(card));
    await t.tap(find.text('编辑昵称与备注…'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('hangar-nickname')), findsOneWidget);
    await t.tap(find.byKey(const Key('hangar-personal-cancel')));
    await t.pumpAndSettle();

    await _rightClick(t, t.getCenter(card));
    await t.tap(find.text('查看详情'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('hangar-detail-close')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('shared ship region: menu at the pointer; a plain tile reads '
      'as one node, a tile with buttons keeps them apart', (t) async {
    final log = <String>[];
    final ship = CommunitySharedShip.parse(shipRow());
    await _host(
      t,
      (context) => Column(
        children: [
          CommunityShipMenuRegion(
            ship: ship,
            details: () => log.add('open'),
            child: const SizedBox(key: Key('row'), width: 300, height: 60),
          ),
          CommunityShipMenuRegion(
            ship: ship,
            details: () {},
            rowButtons: false,
            child: const SizedBox(key: Key('tile'), width: 300, height: 60),
          ),
        ],
      ),
    );
    StarBridgeContextMenu menuOf(String key) => t.widget(
      find
          .ancestor(
            of: find.byKey(Key(key)),
            matching: find.byType(StarBridgeContextMenu),
          )
          .first,
    );
    expect(menuOf('row').mergeSemantics, isFalse);
    expect(menuOf('tile').mergeSemantics, isTrue);
    await _rightClick(t, t.getCenter(find.byKey(const Key('row'))));
    await t.tap(find.text('查看档案'));
    await t.pumpAndSettle();
    expect(log, ['open']);
  });
}

Future<void> _host(WidgetTester t, Widget Function(BuildContext) build) async {
  await t.pumpWidget(
    scopedApp(Builder(builder: build), InteractionSuite.standard),
  );
  await t.pumpAndSettle();
}

class _Port
    implements
        LocalHangarPort,
        LocalHangarFavoritesPort,
        LocalHangarPersonalDataPort {
  final favorites = <(String, bool)>[];
  LocalHangarSnapshot value = LocalHangarSnapshot(
    revision: 3,
    ships: const [LocalHangarShip(id: 'a', title: 'Carrack')],
    inventorySavedAt: DateTime.utc(2026, 10, 16),
  );
  @override
  bool get favoritesAvailable => true;
  @override
  bool get personalDataAvailable => true;
  @override
  Future<LocalHangarSnapshot> read() async => value;
  @override
  Future<LocalHangarSnapshot> save(
    String operationId,
    int expectedRevision, {
    bool confirmEmpty = false,
  }) async => value;
  @override
  Future<LocalHangarSnapshot> setFavorite(
    String shipId,
    bool favorite,
    int expectedRevision,
  ) async {
    favorites.add((shipId, favorite));
    return value = LocalHangarSnapshot(
      revision: value.revision + 1,
      ships: [
        LocalHangarShip(id: shipId, title: 'Carrack', isFavorite: favorite),
      ],
      inventorySavedAt: value.inventorySavedAt,
    );
  }

  @override
  Future<LocalHangarSnapshot> readPersonalDataReceipt() async => value;
  @override
  Future<LocalHangarSnapshot> savePersonalData(
    String shipId,
    String? nickname,
    String? notes,
    int expectedRevision, {
    required String operationId,
  }) async => value;
}

Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}
