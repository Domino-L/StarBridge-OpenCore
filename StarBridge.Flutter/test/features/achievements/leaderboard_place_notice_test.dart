import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/leaderboard_place_notice.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/shared/visible_surface.dart';

import '../../support/decoration_clearance.dart';

const _place = {
  'schemaVersion': 1,
  'boardId': 'tsg-swift',
  'place': 37,
  'bestMs': 1122000,
  'achievedOn': '2026-12-20',
};
final _notice = find.byKey(const ValueKey('leaderboard-place-notice'));

void main() {
  test('only a complete top-100 place is accepted', () {
    expect(LeaderboardPlace.tryParse(_place)?.place, 37);
    for (final bad in <Map<String, Object?>>[
      {'schemaVersion': 2},
      {'boardId': 'other'},
      {'place': 0},
      {'place': 101},
      {'place': '37'},
      {'bestMs': 1000},
      {'bestMs': null},
    ]) {
      expect(LeaderboardPlace.tryParse({..._place, ...bad}), isNull);
    }
    for (final board in ['hyperion-swift', 'orison-swift']) {
      expect(
        LeaderboardPlace.tryParse({..._place, 'boardId': board})?.track.id,
        board,
      );
    }
  });

  testWidgets('shows once for five seconds, one place at a time', (
    tester,
  ) async {
    final h = await _mount(tester);
    expect(_notice, findsNothing);
    await h.send(tester, _place);
    await h.send(tester, {..._place, 'boardId': 'orison-swift', 'place': 2});
    expect(_notice, findsOneWidget);
    expect(find.text('进入排行榜前 100 · 打击群·闪击'), findsOneWidget);
    expect(find.text('用时 18 分 42 秒'), findsOneWidget);
    expect(find.textContaining('37', findRichText: true), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('进入排行榜前 100 · 奥里森之围·驰援'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(_notice, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('settles: no frames once its light has crossed', (tester) async {
    final h = await _mount(tester);
    await h.send(tester, _place);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(_notice, findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('waits while the window is hidden, never blocks clicks', (
    tester,
  ) async {
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    var taps = 0;
    final h = await _mount(tester, visible: visible, onTap: () => taps++);
    await h.send(tester, _place);
    await tester.pump(const Duration(minutes: 1));
    expect(_notice, findsNothing);
    visible.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_notice, findsOneWidget);
    await tester.tapAt(tester.getCenter(_notice));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(_notice, findsNothing);
  });

  testWidgets('its lines never cover the text or the ticks', (tester) async {
    for (final locale in AppStrings.supportedLocales) {
      for (final scale in [1.0, 1.5]) {
        for (final rank in [1, 7, 100]) {
          await tester.pumpWidget(
            _app(
              locale,
              MediaQuery.withClampedTextScaling(
                key: UniqueKey(),
                minScaleFactor: scale,
                maxScaleFactor: scale,
                child: LeaderboardPlaceCard(
                  place: LeaderboardPlace(
                    SwiftTrack.values.last,
                    rank,
                    1122000,
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final card = find.descendant(
            of: _notice,
            matching: find.byWidgetPredicate(
              (w) => w is CustomPaint && w.foregroundPainter != null,
            ),
          );
          final content = find.descendant(
            of: card,
            matching: find.byWidgetPredicate(
              (w) => w is RichText || w is ColoredBox,
            ),
          );
          // Title, rank, time and six ticks.
          expect(content, findsNWidgets(9));
          for (var step = 0; step < 5; step++) {
            await tester.pump(const Duration(milliseconds: 225));
            expectLineDecorationClearance(tester, card: card, content: content);
          }
          expect(tester.binding.hasScheduledFrame, isFalse);
        }
      }
    }
  });

  testWidgets('another account clears it', (tester) async {
    final h = await _mount(tester);
    await h.send(tester, _place);
    expect(_notice, findsOneWidget);
    await h.send(
      tester,
      const {'schemaVersion': 1},
      name: 'account.changed',
      generation: 2,
    );
    expect(_notice, findsNothing);
  });
}

class _Harness {
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  int _sequence = 0;

  Future<void> send(
    WidgetTester tester,
    Map<String, Object?> payload, {
    String name = leaderboardPlaceEvent,
    int generation = 1,
  }) async {
    await pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: name,
        sessionGeneration: generation,
        sequence: ++_sequence,
        payload: payload,
      ),
    );
    await tester.pump();
    await tester.pump();
  }
}

Widget _app(Locale locale, Widget child) => MaterialApp(
  locale: locale,
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    locale,
  ).copyWith(platform: TargetPlatform.windows),
  home: Scaffold(
    body: Align(alignment: Alignment.topCenter, child: child),
  ),
);

Future<_Harness> _mount(
  WidgetTester tester, {
  ValueNotifier<bool>? visible,
  VoidCallback? onTap,
}) async {
  final h = _Harness();
  addTearDown(() async {
    await h.session.close();
    await h.pair.host.close();
  });
  const locale = Locale('zh', 'CN');
  Widget notice = LeaderboardPlaceNotice(session: h.session);
  if (visible != null) {
    notice = VisibleSurfaceScope(visible: visible, child: notice);
  }
  await tester.pumpWidget(
    _app(
      locale,
      Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
            ),
          ),
          Align(alignment: Alignment.topCenter, child: notice),
        ],
      ),
    ),
  );
  await tester.pump();
  return h;
}
