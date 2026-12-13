// D434/D435: the lobby screens the user reviews on the board, drawn by Flutter
// with fake data. Always checks every screen draws without an exception;
// writes PNGs only when STARBRIDGE_TEST_VISUAL_DIR is set.
//  - client: lobby list, lobby with a tag filter, lobby unavailable (503),
//    the old create-room dialog, and room settings with its lobby listing;
//  The menu's rooms tool reuses this same page (C6); its relay names are
//  covered in room_lobby_test.dart.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/bridge_room_lobby.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;

const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'lobby-screens',
);
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';
const _mine = '0000000000000000000000000000000c';

Map<String, Object?> _room(
  String key,
  String name,
  String host, {
  String admission = 'direct',
  String eligibility = 'everyone',
  int members = 3,
  int capacity = 8,
  List<String> gameplay = const ['pve_bounty'],
  List<String> context = const [],
  String language = 'zh-CN',
  String voice = 'suggested',
  String? closes,
  String? expires = '2026-11-30T04:00:00Z',
}) => {
  'spaceKey': key,
  'name': name,
  'ownerDisplayName': host,
  'ownerAvatar': null,
  'memberCount': members,
  'capacity': capacity,
  'admission': admission,
  'eligibility': eligibility,
  'gameplayTagIds': gameplay,
  'contextTagIds': context,
  'tagCatalogVersion': 1,
  'language': language,
  'voice': voice,
  'recruitmentClosesAt': closes,
  'expiresAt': expires,
  'updatedAt': '2026-11-29T10:00:00Z',
};

final _lobby = [
  _room(_mine, '今晚货运 · 斯坦顿', '舰长 Vega', gameplay: const ['logistics']),
  _room(
    '00000000000000000000000000000021',
    '赏金猎人集合',
    'Orion',
    voice: 'required',
    language: 'zh-en',
    closes: '2026-11-29T23:30:00Z',
  ),
  _room(
    '00000000000000000000000000000022',
    '新手采矿带飞',
    'Lyra',
    admission: 'approval',
    eligibility: 'friends',
    gameplay: const ['industry'],
    language: 'any',
    voice: 'none',
    expires: null,
  ),
  _room(
    '00000000000000000000000000000023',
    '周末舰队演习',
    '',
    members: 8,
    gameplay: const ['combat'],
  ),
];

final class _Host {
  _Host({this.unavailable = false}) {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities(const {
        'account.getCurrent',
        BridgeSocialSpaces.capability,
        BridgeRoomLobby.capability,
      });
    pair.host.incoming.listen(_answer);
  }
  final bool unavailable;
  late final dynamic connection;
  late final BridgeClientSession session;

  Future<void> _answer(BridgeEnvelope request) async {
    if (request.name == 'bridge.cancel') return;
    String? error;
    final Object? data;
    if (request.name == 'roomLobby.discover') {
      error = unavailable ? 'roomLobby.room_service_unavailable' : null;
      data = {'items': _lobby, 'nextCursor': null};
    } else if (request.name == 'roomLobby.listingRead') {
      data = {
        'public': true,
        'admission': 'direct',
        'eligibility': 'everyone',
        'gameplayTagIds': ['logistics'],
        'contextTagIds': const <String>[],
        'tagCatalogVersion': 1,
        'language': 'zh-CN',
        'voice': 'suggested',
        'recruitmentClosesAt': null,
        'spaceKey': _mine,
        'updatedAt': '2026-11-29T10:00:00Z',
      };
    } else {
      data = switch (request.payload['operation']) {
        _ when request.name == 'account.getCurrent' => null,
        'list' => {
          'items': [
            {
              'kind': 'PARTY',
              'spaceKey': _mine,
              'isOwner': true,
              'name': '今晚货运 · 斯坦顿',
              'description': '',
              'joinMode': 'APPROVAL',
              'capacity': 8,
              'expiresAt': '2026-11-30T04:00:00Z',
            },
          ],
          'nextAfter': null,
        },
        'history' => {
          'generation': request.sessionGeneration,
          'latestSequence': 0,
          'lastReadSequence': 0,
          'messages': const [],
        },
        'members' => const [],
        'applications' => {'items': const [], 'nextAfter': null},
        'deactivate' => true,
        _ => null,
      };
    }
    await connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: _owner,
        status: error == null ? 'ok' : 'error',
        error: error == null
            ? null
            : BridgeErrorBody(code: error, message: 'Fixture', retryable: true),
        payload: request.name == 'account.getCurrent'
            ? const {'schemaVersion': 1, 'state': 'signedIn'}
            : {'schemaVersion': 1, if (error == null) 'data': data},
      ),
    );
  }
}

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('zh', 'CN'),
  ),
  home: home,
);

void main() {
  setUpAll(() async {
    if (_dir.isNotEmpty) await loadFonts();
  });
  Future<void> settle(WidgetTester tester, [int steps = 20]) async {
    for (var i = 0; i < steps; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shoot(WidgetTester tester, GlobalKey key, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    if (_dir.isEmpty) return;
    await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_dir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> finish(
    WidgetTester tester, [
    List<VoidCallback> disposers = const [],
  ]) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (final dispose in disposers) {
      dispose();
    }
    await tester.pump(const Duration(minutes: 11));
  }

  Future<GlobalKey> client(WidgetTester tester, _Host host, Size screen) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = screen;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: _app(Scaffold(body: SocialSpacesPage(session: host.session))),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('大厅'));
    await settle(tester);
    return key;
  }

  for (final screen in const [Size(1920, 1080), Size(1280, 720)]) {
    final w = screen.width.toInt();

    testWidgets('client lobby list $w', (tester) async {
      final key = await client(tester, _Host(), screen);
      expect(find.byKey(const Key('lobby-list')), findsOneWidget);
      await shoot(tester, key, 'lobby-list-$w');
      await finish(tester);
    });

    testWidgets('client lobby with a tag filter $w', (tester) async {
      final key = await client(tester, _Host(), screen);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('lobby-filter')),
          matching: find.text('战斗'),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('room-filter-combat')).first);
      await settle(tester);
      await shoot(tester, key, 'lobby-filter-$w');
      await finish(tester);
    });

    testWidgets('client lobby unavailable $w', (tester) async {
      final key = await client(tester, _Host(unavailable: true), screen);
      expect(find.text('大厅暂时不可用。'), findsOneWidget);
      await shoot(tester, key, 'lobby-unavailable-$w');
      await finish(tester);
    });

    testWidgets('client create-room dialog (old layout) $w', (tester) async {
      final key = await client(tester, _Host(), screen);
      await tester.tap(find.byKey(const Key('social-spaces-create')));
      await settle(tester);
      expect(find.byKey(const Key('space-room-password')), findsOneWidget);
      await shoot(tester, key, 'lobby-create-dialog-$w');
      await finish(tester);
    });

    testWidgets('client room settings with its listing $w', (tester) async {
      final key = await client(tester, _Host(), screen);
      await tester.tap(find.text('我的房间'));
      await settle(tester);
      await tester.tap(find.text('今晚货运 · 斯坦顿').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('social-spaces-settings')));
      await settle(tester);
      expect(find.byKey(const Key('space-room-submit')), findsOneWidget);
      await shoot(tester, key, 'lobby-settings-dialog-$w');
      await finish(tester);
    });
  }
}
