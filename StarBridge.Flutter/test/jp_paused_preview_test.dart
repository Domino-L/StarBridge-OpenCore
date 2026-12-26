import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';

import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/communities/example_communities.dart';
import 'package:starbridge_flutter/shared/relay_service_banner.dart';

import 'features/friends/social_layout_test.dart' show loadFonts, size;

const dimensions = Size(960, 740);
const languages = ['zh-CN', 'zh-TW', 'en'];
final pictures = <String>[];

Widget directoryFixture(bool org, int lang, List<String> images) {
  String t(String cn, String tw, String en) => [cn, tw, en][lang];
  if (org) {
    final names = [
      t('北辰探索队', '北辰探索隊', 'Polaris Explorers'),
      t('远航运输团', '遠航運輸團', 'Long Haul Cargo'),
    ];
    final module = CommunitiesModule(ExampleCommunities())
      ..view = 'discover'
      ..directory = CommunityDirectory('discover', '', [
        for (int i = 0; i < 2; i++)
          CommunityCard(
            targetRef: 'group$i',
            name: names[i],
            logo: images.isEmpty ? null : images[i],
            description: i == 0
                ? t('探索航线', '探索航線', 'Exploration')
                : t('货运航线', '貨運航線', 'Cargo routes'),
            memberCount: 16 + i,
            joinMode: 'application',
            actions: const ['apply'],
          ),
      ], cachedAtUtc: DateTime(2026, 12, 16, 21, 30).toUtc());
    addTearDown(module.dispose);
    return CommunitiesPage(module: module, createPort: () => module.port);
  }
  final names = [
    t('白昼', '白晝', 'Solstice'),
    t('雪松', '雪松', 'Cedar'),
    t('远星', '遠星', 'Altair'),
    t('南风', '南風', 'Southwind'),
  ];
  return MenuFriendsPanel(
    view: MenuFriendsView(
      'ready',
      interactive: true,
      scope: 'friends1',
      syncedAt: DateTime(2026, 12, 16, 21, 30),
      rows: [
        for (int i = 0; i < 4; i++)
          (
            name: names[i],
            key: 'f$i',
            presence: 'unknown',
            avatar: images.isEmpty ? null : images[i],
          ),
      ],
      actions: const {
        'f0': ['remove'],
      },
    ),
    embedded: true,
    inWindow: true,
    onClose: () {},
    onAction: (a, k, v) {},
    onChat: (key) {},
    onProfile: (key) {},
  );
}

void fixtureStatus(
  RelayService service,
  ServiceMode mode,
  VoidCallback? update,
) {
  relayServices.apply({
    for (final s in RelayService.values)
      s.name: (s == service ? mode : ServiceMode.normal).name,
  }, update);
}

void main() {
  final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  if (root == null) return;
  final folder = Directory('$root/jp-banner');
  setUpAll(() async {
    await loadFonts();
    final tw = FontLoader('Microsoft JhengHei UI');
    for (final file in ['msjh', 'msjhbd']) {
      tw.addFont(
        File('C:/Windows/Fonts/$file.ttc')
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await tw.load();
    for (final n in [
      'collection-3',
      'contract-gauntlet-4-earned',
      'contract-hyperion-open-earned',
      'contract-orison-complete-earned',
    ]) {
      final data = await rootBundle.load('assets/achievements/$n.png');
      pictures.add(
        'data:image/png;base64,${base64Encode(data.buffer.asUint8List())}',
      );
    }
    await folder.create(recursive: true);
  });
  tearDown(relayServices.reset);
  testWidgets('paused A', (tester) async {
    final previous = debugDisableShadows;
    debugDisableShadows = false;
    try {
      size(tester, dimensions);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(const Color(0xff202831), BlendMode.src);
      for (int r = 0; r < 4; r++) {
        final org = r >= 2, update = r.isEven;
        for (int k = 0; k < 6; k++) {
          final l = k ~/ 2;
          final mode = k.isEven ? AppearanceMode.dark : AppearanceMode.light;
          final locale = AppStrings.supportedLocales[l];
          final key = GlobalKey();
          final name =
              'A-${org ? "org" : "friends"}-${update ? "update" : "none"}-${languages[l]}-${mode.name}';
          fixtureStatus(
            org ? RelayService.organizations : RelayService.friends,
            ServiceMode.paused,
            update ? () {} : null,
          );
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              debugShowCheckedModeBanner: false,
              locale: locale,
              supportedLocales: AppStrings.supportedLocales,
              localizationsDelegates: const [
                AppStringsDelegate(),
                ...GlobalMaterialLocalizations.delegates,
              ],
              theme: buildStarBridgeTheme(
                FutureRestraintStyle.resolve(mode),
                locale,
              ),
              home: RepaintBoundary(
                key: key,
                child: Scaffold(body: directoryFixture(org, l, pictures)),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: name);
          final providers = tester
              .widgetList<Image>(find.byType(Image))
              .map((w) => w.image)
              .toList();
          expect(providers, isNotEmpty, reason: name);
          await tester.runAsync(() async {
            for (final p in providers) {
              await precacheImage(
                p,
                key.currentContext!,
                onError: (e, s) => fail('$name $e'),
              );
            }
          });
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: name);
          expect(
            tester
                .widgetList<RawImage>(find.byType(RawImage))
                .where((w) => w.image != null)
                .length,
            greaterThanOrEqualTo(providers.length),
            reason: name,
          );
          expect(
            find.text(l == 2 ? 'Update now' : '立即更新'),
            update ? findsOneWidget : findsNothing,
          );
          // The banner must never truncate. Friend rows keep their own
          // single-line status slot with a tooltip, so they are not checked here.
          for (final p in tester.renderObjectList<RenderParagraph>(
            find.descendant(
              of: find.byType(RelayServiceBanner),
              matching: find.byType(RichText),
            ),
          )) {
            expect(
              p.didExceedMaxLines,
              isFalse,
              reason: '$name ${p.text.toPlainText()}',
            );
          }
          await tester.runAsync(() async {
            final image =
                await (key.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            await save(image, File('${folder.path}/$name.png'));
            final offset = Offset(16 + 976.0 * k, 56 + 800.0 * r);
            canvas.drawImage(image, offset, Paint());
            final label =
                'A  顶部横条     /     ${org ? "组织" : "好友"}     ·     ${update ? "有可用更新" : "暂无更新"}     /     ${languages[l]}     ·     ${k.isEven ? "深色" : "浅色"}';
            final painter = TextPainter(
              text: TextSpan(
                text: label,
                style: const TextStyle(
                  fontFamily: 'Source Han Sans CN',
                  color: Colors.white,
                  fontSize: 24,
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            painter.paint(canvas, offset - const Offset(0, 45));
            painter.dispose();
            image.dispose();
          });
          expect(tester.takeException(), isNull, reason: name);
        }
      }
      await tester.runAsync(() async {
        final board = recorder.endRecording();
        final img = await board.toImage(5872, 3212);
        await save(img, File('${folder.path}/A-board.png'));
        img.dispose();
        board.dispose();
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDisableShadows = previous;
    }
  });
}

Future<void> save(ui.Image image, File file) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  await file.writeAsBytes(data!.buffer.asUint8List());
}
