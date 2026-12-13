import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_public_header.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcase_frame.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcases.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_steam_header.dart';

import '../friends/social_layout_test.dart' show loadFonts;

const _captureDir = String.fromEnvironment('PROFILE_HEADER_CAPTURE_DIR');
const _locale = Locale('zh', 'CN');
const _boundaryKey = Key('profile-header-capture');
const _visitorActionsKey = Key('capture-visitor-actions');
const _visitorLabels = ['发消息', '✓ 已是好友', '邀请进房间', '⋯'];

class _ReviewPort implements PersonalProfilePort, PersonalProfileAccountFactsReader {
  _ReviewPort({required this.isVisitor});

  final bool isVisitor;
  final _base = InMemoryPersonalProfileAdapter.forReview(signedIn: true);
  static const _facts = PersonalProfilePublicFacts(
    gameRegisteredDay: '2018-11-03',
  );

  @override
  Stream<void> get invalidations => _base.invalidations;

  @override
  Future<PersonalProfileSnapshot> read() async {
    final sample = await _base.read();
    return PersonalProfileSnapshot.available(
      callSign: sample.callSign,
      gameHandle: sample.gameHandle,
      about: sample.about,
      avatarStyle: sample.avatarStyle,
      wallpaperId: sample.wallpaperId,
      visibility: sample.visibility,
      presenceIntent: sample.presenceIntent,
      affiliations: sample.affiliations,
      availabilityWindows: sample.availabilityWindows,
      timeZoneLabel: sample.timeZoneLabel,
      gameplayMinutes: sample.gameplayMinutes,
      activityRhythm: sample.activityRhythm,
      roles: sample.roles,
      participationInterests: sample.participationInterests,
      supportCapabilities: sample.supportCapabilities,
      shipWishlist: sample.shipWishlist,
      favoriteShips: sample.favoriteShips,
      hangarSummary: sample.hangarSummary,
      moduleLayout: sample.moduleLayout,
      allowEditing: !isVisitor,
      // The local owner page has three controls. The legacy page also
      // exposes a preview button.
      local: isVisitor
          ? null
          : const PersonalProfileLocalView(
              choices: [],
              favoriteShipIds: null,
              hangarAvailable: true,
              remoteAvailable: true,
            ),
      accountFacts: _facts,
      showcaseData: const PersonalProfileShowcaseData(achievementCount: 42),
    );
  }

  @override
  Future<PersonalProfilePublicFacts?> readAccountFacts() async => _facts;

  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) =>
      _base.save(edit);

  @override
  Future<void> close() => _base.close();
}

Future<void> _captureHeader(
  WidgetTester tester,
  Finder header,
  String name,
) async {
  final capture = find.byKey(_boundaryKey);
  final boundary = tester.renderObject<RenderRepaintBoundary>(capture);
  final bounds = tester
      .getRect(header)
      .inflate(16)
      .shift(-tester.getTopLeft(capture));
  final crop = Rect.fromLTRB(
    bounds.left.floorToDouble(),
    bounds.top.floorToDouble(),
    bounds.right.ceilToDouble(),
    bounds.bottom.ceilToDouble(),
  ).intersect(Offset.zero & boundary.size);

  await tester.runAsync(() async {
    final page = await boundary.toImage();
    try {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImageRect(page, crop, Offset.zero & crop.size, ui.Paint());
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(crop.width.toInt(), crop.height.toInt());
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = await Directory(_captureDir).create(recursive: true);
          await File.fromUri(
            dir.uri.resolve('$name.png'),
          ).writeAsBytes(bytes!.buffer.asUint8List(
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ));
        } finally {
          image.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      page.dispose();
    }
  });
}

void main() {
  setUpAll(loadFonts);

  testWidgets('owner and visitor share header geometry and readable statistics', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1620, 1030);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    double? ownerStatsOffset;
    for (final isVisitor in [false, true]) {
      final module = createPersonalProfileModule(
        _ReviewPort(isVisitor: isVisitor),
      );
      addTearDown(module.dispose);
      unawaited(module.initialize());
      await tester.pumpWidget(
        MaterialApp(
          locale: _locale,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark)
                .withReducedMotion(true),
            _locale,
          ),
          home: Scaffold(
            body: RepaintBoundary(
              key: _boundaryKey,
              child: PersonalProfilePage(
                key: ValueKey(isVisitor),
                module: module,
                isVisitor: isVisitor,
                pageToolbar: isVisitor ? const SizedBox.shrink() : null,
                visitorActions: isVisitor
                    ? (_) => Wrap(
                        key: _visitorActionsKey,
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final label in _visitorLabels)
                            StarBridgeActionButton(
                              key: ValueKey(label),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              minHeight: 30,
                              onActivate: (_) {},
                              child: Text(label),
                            ),
                        ],
                      )
                    : null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final header = find.byKey(const Key('profile-identity-header'));
      final side = find.descendant(
        of: header,
        matching: find.byKey(const Key('profile-identity-header-side')),
      );
      expect(tester.getSize(side).width, PersonalProfileSteamHeader.sideWidth);
      expect(PersonalProfileSteamHeader.sideWidth, 320);

      final actions = isVisitor
          ? find.byKey(_visitorActionsKey)
          : side;
      final actionKeys = isVisitor
          ? _visitorLabels
          : ['profile-visibility', 'profile-edit', 'profile-refresh'];
      final controls = [
        for (final key in actionKeys)
          tester.getRect(
            find.descendant(of: actions, matching: find.byKey(ValueKey(key))),
          ),
      ];
      for (var index = 1; index < controls.length; index++) {
        expect(controls[index].top, closeTo(controls.first.top, 0.01));
        expect(controls[index].left, greaterThan(controls[index - 1].right));
      }
      expect(controls.last.right, closeTo(tester.getTopRight(side).dx, 0.01));

      final stats = find.descendant(
        of: side,
        matching: find.byType(ProfileBigNumber),
      );
      expect(stats, findsNWidgets(3));
      final statsOffset = tester.getTopLeft(stats.first).dy -
          tester.getTopLeft(side).dy;
      if (isVisitor) {
        expect(statsOffset, closeTo(ownerStatsOffset!, 0.01));
      } else {
        ownerStatsOffset = statsOffset;
      }
      for (var index = 0; index < 3; index++) {
        final stat = stats.at(index);
        expect(
          tester.getSize(stat).width,
          closeTo(tester.getSize(stats.first).width, 0.01),
        );
        final number = tester.widget<ProfileBigNumber>(stat);
        for (final text in [number.value, number.label]) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: stat, matching: find.text(text)),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: text);
        }
      }
      expect(tester.takeException(), isNull);

      if (_captureDir.isNotEmpty) {
        await _captureHeader(
          tester,
          header,
          isVisitor ? 'profile-header-visitor' : 'profile-header-owner',
        );
      }
    }
  });
}
