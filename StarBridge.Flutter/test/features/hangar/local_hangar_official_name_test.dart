import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_names.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_official_name.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_presentation.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_ship_details.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_wall_card.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_ships.dart';

const _name = 'Example Name';
const _visitorShipId = '11111111111111111111111111111111';
const _longName = '远航者之歌·第二代纪念号远航者之歌·第二代纪念号';
const _ship = LocalHangarShip(id: 'fixture', title: 'Model', officialName: _name);

void main() {
  testWidgets('wall shows the full name after the model or nickname', (tester) async {
    for (final nickname in [null, 'Nickname']) {
      await tester.pumpWidget(_card(
        LocalHangarShip(
          id: 'fixture',
          title: 'Model',
          nickname: nickname,
          officialName: _name,
        ),
        width: 350,
      ));
      await tester.pumpAndSettle(); // localizations load asynchronously
      final primary = find.text(nickname ?? 'Model').first;
      final secondary = find.text(_name);
      expect(secondary, findsOneWidget);
      final titleBounds = tester.getRect(primary);
      final nameBounds = tester.getRect(secondary);
      expect(nameBounds.left, closeTo(titleBounds.right + 6, .1));
      expect(nameBounds.center.dy, inInclusiveRange(titleBounds.top, titleBounds.bottom));
      expect(tester.widget<Text>(secondary).style?.fontSize, 12);
    }
  });

  testWidgets('wall ellipsizes the long official name after a long model', (tester) async {
    await tester.pumpWidget(_card(
      const LocalHangarShip(
        id: 'fixture',
        title: 'Long model name',
        officialName: _longName,
      ),
      width: 345,
    ));
    await tester.pumpAndSettle(); // localizations load asynchronously
    final primary = find.text('Long model name');
    final secondary = find.text(_longName);
    expect(tester.widget<Text>(secondary).overflow, TextOverflow.ellipsis);
    expect(_paragraph(tester, primary).didExceedMaxLines, isFalse);
    expect(_paragraph(tester, secondary).didExceedMaxLines, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wall hides the name when fewer than two glyphs fit', (tester) async {
    await tester.pumpWidget(_card(_ship, width: 330));
    await tester.pumpAndSettle(); // localizations load asynchronously
    final titleWidth = tester.getSize(find.text('Model')).width.ceilToDouble();
    final nameWidth = tester.getSize(find.text(_name)).width;
    final gapAtStart = tester.getTopLeft(find.text('Model')).dx -
        tester.getTopLeft(find.byType(LocalHangarWallCard)).dx;
    // Leave room for roughly one glyph after the title and its gap.
    final narrowWidth = gapAtStart + titleWidth + 6 + nameWidth / _name.length;
    await tester.pumpWidget(_card(_ship, width: narrowWidth));
    await tester.pumpAndSettle(); // localizations load asynchronously
    expect(find.text(_name), findsNothing);
    expect(_paragraph(tester, find.text('Model')).didExceedMaxLines, isFalse);
    await tester.pumpWidget(_card(_ship, width: narrowWidth - 30));
    await tester.pumpAndSettle(); // localizations load asynchronously
    expect(find.text(_name), findsNothing);
    expect(_paragraph(tester, find.text('Model')).didExceedMaxLines, isTrue);
  });

  testWidgets('compact and unnamed cards use the existing title widget', (tester) async {
    await tester.pumpWidget(_card(_ship, width: 350, compact: true));
    await tester.pumpAndSettle(); // localizations load asynchronously
    expect(find.text(_name), findsNothing);
    expect(find.byType(LocalHangarOfficialName), findsNothing);
    await tester.pumpWidget(_card(
      const LocalHangarShip(id: 'fixture', title: 'Model'),
      width: 350,
    ));
    await tester.pumpAndSettle(); // localizations load asynchronously
    expect(find.byType(LocalHangarOfficialName), findsNothing);
    expect(tester.widget<Text>(find.text('Model')).overflow, TextOverflow.ellipsis);
    // The existing HANGAR_CARD_REVIEW goldens cover this unnamed full wall.
  });

  testWidgets('current and former details show the inline name and labeled field', (tester) async {
    for (final former in [false, true]) {
      await tester.pumpWidget(_app(SingleChildScrollView(
        child: LocalHangarShipDetails(
          ship: const LocalHangarShip(
            id: 'fixture',
            title: 'Model',
            nickname: 'Fixture nickname',
            officialName: _name,
          ),
          former: former,
          instanceIndex: 1,
          instanceCount: 1,
          onImageSaved: () {},
        ),
      )));
      await tester.pumpAndSettle(); // localizations load asynchronously
      final inline = find.text(_name);
      final field = find.text('Official name  $_name', findRichText: true);
      final nickname = find.text('Nickname  Fixture nickname', findRichText: true);
      expect(inline, findsOneWidget);
      expect(field, findsOneWidget);
      expect(tester.getTopLeft(inline).dy, lessThan(tester.getTopLeft(field).dy));
      expect(tester.getTopLeft(field).dy, lessThan(tester.getTopLeft(nickname).dy));
    }
  });

  test('search matches official names', () {
    expect(LocalHangarNames.matches(_ship, 'example name'), isTrue);
    expect(LocalHangarNames.matches(_ship, '示例号'), isFalse);
  });

  testWidgets('visitor hangar does not render an unexpected official name', (tester) async {
    final profile = parsePersonalProfileSnapshot({
      'schemaVersion': 1,
      'editable': false,
      'profile': {
        'revision': 1,
        'isPublic': true,
        'visibility': 'everyone',
        'identity': {'callSign': 'Fixture', 'gameHandle': 'Fixture'},
        'content': {
          'favoriteShipCodes': [_visitorShipId],
          'modules': [
            {
              'id': 'favorite-ships',
              'span': 3,
              'isVisible': true,
              'position': 0,
              'favoriteShipIds': [_visitorShipId],
            },
          ],
        },
        'hangar': {
          'ships': [
            {
              'code': _visitorShipId,
              'displayName': 'Fixture visitor model',
              'importedAt': '2026-11-22T00:00:00Z',
              'isInventoryEntry': true,
              'officialName': _name,
              'presentation': {'title': 'Fixture visitor model', 'officialName': _name},
            },
          ],
        },
      },
    });
    expect(profile.favoriteShips, hasLength(1));
    await tester.pumpWidget(_app(
      PersonalProfileFavoriteShips(ships: profile.favoriteShips, span: 3),
    ));
    await tester.pumpAndSettle(); // localizations load asynchronously
    expect(find.text('Fixture visitor model', findRichText: true), findsWidgets);
    expect(find.textContaining(_name, findRichText: true), findsNothing);
  });
}

RenderParagraph _paragraph(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );

Widget _card(LocalHangarShip ship, {required double width, bool compact = false}) =>
    _app(Builder(builder: (context) {
      final metrics = LocalHangarWallMetrics.of(context, width: width, compact: compact);
      return SizedBox(
        width: metrics.cellWidth,
        child: LocalHangarWallCard(
          item: LocalHangarPresentation.fromSaved(ship),
          metrics: metrics,
          showMaker: false,
          markOnImage: false,
          instanceIndex: 1,
          instanceCount: 1,
          former: false,
          cacheKey: 'fixture',
          onOpen: () {},
        ),
      );
    }));

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: const [AppStringsDelegate()],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('en'),
  ),
  home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
);
