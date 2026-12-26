import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/appearance/holiday_theme.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/controls/semantic_action_style.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog_surface.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_snack_bar.dart';
import 'package:starbridge_flutter/design_system/styles/achievement_hall_palette.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_completion.dart';
import 'package:starbridge_flutter/features/achievements/achievement_hall_scene_card.dart';
import 'package:starbridge_flutter/features/achievements/achievement_presentation.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_appearance_center.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_module.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_directory_card.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/bridge_room_lobby.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/lobby_room_card.dart';
import 'package:starbridge_flutter/features/tools/catalog_blueprint_grid.dart';
import 'package:starbridge_flutter/features/tools/catalog_controller.dart';
import 'package:starbridge_flutter/features/tools/catalog_port.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_devices.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_index.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_port.dart';
import 'package:starbridge_flutter/shared/guide/guide_controller.dart';
import 'package:starbridge_flutter/shared/guide/guide_scope.dart';
import 'package:starbridge_flutter/shared/guide/guide_state.dart';
import 'package:starbridge_flutter/shared/guide/guide_state_adapters.dart';
import 'package:starbridge_flutter/shared/guide/guide_tour_layer.dart';
import 'package:starbridge_flutter/shared/guide/guide_tours.dart';

import '../../features/overlay_settings/overlay_appearance_preview_page_test.dart'
    show Workspace, appearance;

const _locale = Locale('zh', 'CN');

Future<void> _pump(WidgetTester tester, ThemeData theme, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: _locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: theme,
      home: Scaffold(body: child),
    ),
  );
  await tester.pump();
}

// 设备图和引导层都先画底层，再叠加文字卡片。只记录底层画笔，避免匹配卡片的装饰。
List<Invocation> _drawing(WidgetTester tester, Finder scope) {
  final layer = find
      .descendant(
        of: scope,
        matching: find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter != null,
        ),
      )
      .first;
  final canvas = TestRecordingCanvas();
  tester
      .widget<CustomPaint>(layer)
      .painter!
      .paint(canvas, tester.getSize(layer));
  return [for (final call in canvas.invocations) call.invocation];
}

BorderSide _stripe(WidgetTester tester, Type card, {bool bottom = false}) {
  final containers = tester.widgetList<Container>(
    find.descendant(of: find.byType(card), matching: find.byType(Container)),
  );
  return [
    for (final widget in containers)
      if (widget.decoration case BoxDecoration(border: Border border))
        if ((bottom ? border.bottom : border.left).width == 3)
          bottom ? border.bottom : border.left,
  ].single;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    final tokens = xmasHolidayTheme.applyTo(FutureRestraintStyle.resolve(mode));
    final colors = tokens.colors;
    final theme = buildStarBridgeTheme(tokens, _locale);
    group(mode == AppearanceMode.dark ? '圣诞深色' : '圣诞浅色', () {
      testWidgets('设备图已绑定名称和连线使用状态主色，已改保留警告色', (tester) async {
        const snapshot = KeyBindingsSnapshot(
          state: 'ready',
          channel: 'LIVE',
          namesState: 'bundled',
          maps: [
            KeyBindingMap('spaceship_general', [
              KeyBindingAction('v_flightready', [
                KeyBindingEntry(
                  device: 'keyboardMouse',
                  instance: 1,
                  input: 'mouse1',
                  customized: true,
                ),
              ]),
            ]),
          ],
        );
        await _pump(
          tester,
          theme,
          Builder(
            builder: (context) {
              final strings = AppStrings.of(context);
              return KeyBindingsDeviceStage(
                device: KeyBindingsDevice.mouse,
                index: KeyBindingsIndex(strings, snapshot),
                strings: strings,
                scene: 'all',
                layer: '',
              );
            },
          ),
        );
        final stage = find.byType(KeyBindingsDeviceStage);
        final spans = [
          for (final text in tester.widgetList<Text>(
            find.descendant(of: stage, matching: find.byType(Text)),
          ))
            if (text.textSpan case TextSpan(:final children?))
              ...children.whereType<TextSpan>(),
        ];
        Color? label(String name) =>
            spans.singleWhere((span) => span.text?.trim() == name).style?.color;
        expect(label('准备起飞'), colors.stateAccent);
        expect(label('已改'), colors.warning);

        // 只有一个已绑定的输入。连线紧挨其亮起的圆形端点，排除鼠标本体的轮廓。
        final calls = _drawing(tester, stage);
        final end = calls.indexWhere(
          (call) =>
              call.memberName == #drawCircle &&
              call.positionalArguments[1] == 3,
        );
        expect(end, greaterThan(0));
        final line = calls[end - 1];
        expect(line.memberName, #drawPath);
        final paint = line.positionalArguments.last as Paint;
        expect(paint.style, PaintingStyle.stroke);
        // 两边都经过画笔的单精度存储，避免透明度换算到八位时舍入不同。
        final expected = Paint()
          ..color = colors.stateAccent.withValues(alpha: .7);
        expect(paint.color, expected.color);
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

      for (final complete in [false, true]) {
        testWidgets(complete ? '成就大厅集齐后进度为金色' : '成就大厅未集齐进度使用状态主色', (
          tester,
        ) async {
          final focus = FocusNode();
          addTearDown(focus.dispose);
          final item = achievementCatalog.first;
          final collection = AchievementCollection(
            generation: 1,
            status: AchievementCollectionStatus.ready,
            catalog: [item],
            earnedAt: complete ? {item.id: DateTime.utc(2026)} : const {},
          );
          await _pump(
            tester,
            theme,
            Column(
              children: [
                AchievementHallCompletion(
                  title: '旅程',
                  earned: complete ? 1 : 0,
                  total: 1,
                  complete: complete,
                  primary: colors.textPrimary,
                  secondary: colors.textSecondary,
                ),
                SizedBox(
                  width: AchievementHallSceneCard.width,
                  child: Builder(
                    builder: (context) => AchievementHallSceneCard(
                      entries: [
                        AchievementPresentation(
                          item,
                          collection,
                          AppStrings.of(context),
                        ),
                      ],
                      selected: false,
                      buttonKey: const Key('scene'),
                      focus: focus,
                      onPressed: () {},
                      journeyComplete: complete,
                    ),
                  ),
                ),
              ],
            ),
          );
          for (final type in [
            AchievementHallCompletion,
            AchievementHallSceneCard,
          ]) {
            final bar = find.descendant(
              of: find.byType(type),
              matching: find.byType(LinearProgressIndicator),
            );
            expect(
              tester.widget<LinearProgressIndicator>(bar).color,
              complete ? AchievementHallPalette.gold.frame : colors.stateAccent,
              reason: '$type',
            );
          }
        });
      }

      testWidgets('引导目标普通步骤用状态主色描边，等待步骤用警告色', (tester) async {
        final controller = GuideController(
          InMemoryGuideState(const GuideState(available: true, eligible: true)),
        );
        final online = ValueNotifier(true);
        final local = ValueNotifier(false);
        final hub = GuideHub(
          controller: controller,
          online: online,
          localMode: local,
          navigate: (_) {},
        );
        addTearDown(() {
          hub.dispose();
          controller.dispose();
          online.dispose();
          local.dispose();
        });
        for (final id in ['market', 'hangar']) {
          final run = GuideTourRun(guideTours[id]!, 0, epoch: controller.epoch);
          hub.run.value = run;
          await _pump(
            tester,
            theme,
            GuideScope(
              hub: hub,
              child: Center(
                child: GuideAnchor(
                  key: ValueKey(id),
                  id: run.step.anchor!,
                  child: const SizedBox(width: 90, height: 40),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final calls = _drawing(tester, find.byType(GuideTourLayer));
          final outline = calls
              .where((call) => call.memberName == #drawRRect)
              .map((call) => call.positionalArguments.last as Paint)
              .singleWhere(
                (paint) =>
                    paint.style == PaintingStyle.stroke &&
                    paint.strokeWidth == 2,
              );
          expect(run.step.waits, id == 'hangar');
          expect(
            outline.color.toARGB32(),
            (run.step.waits ? colors.warning : colors.stateAccent).toARGB32(),
          );
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

      testWidgets('普通信息提示使用信息色，避开节日主色', (tester) async {
        await _pump(tester, theme, const SizedBox.expand());
        final context = tester.element(find.byType(Scaffold));
        showStarBridgeSnackBar(
          context,
          const SnackBar(content: Text('已保存')),
          tone: ActionTone.info,
        );
        await tester.pumpAndSettle();
        final surface = tester.widget<StarBridgeMeasuredSurface>(
          find.byType(StarBridgeMeasuredSurface),
        );
        expect(surface.tone, colors.info);
        expect(surface.tone, isNot(colors.accent));
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        await tester.pumpAndSettle();
      });

      testWidgets('外观中心当前卡片的正在使用标签取状态主色', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1500, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final module = OverlayWorkspaceModule(
          Workspace(appearances: [appearance('Visor')]),
        );
        addTearDown(module.dispose);
        await module.initialize();
        await _pump(
          tester,
          theme,
          OverlayWorkspaceAppearanceCenter(
            projection: module.projection.value,
            module: module,
            onBack: () {},
          ),
        );
        final badge = find.descendant(
          of: find.byKey(const Key('overlay-appearance-card-Visor')),
          matching: find.text('正在使用'),
        );
        expect(tester.widget<Text>(badge).style?.color, colors.stateAccent);
      });

      testWidgets('蓝图选中卡片底边使用状态主色', (tester) async {
        const row = {'id': 1, 'nameCn': '蓝图'};
        final controller = CatalogController(
          CatalogKind.blueprints,
          const UnavailableCatalogPort(),
        );
        addTearDown(controller.dispose);
        controller.detail = row;
        await _pump(
          tester,
          theme,
          CatalogBlueprintCard(controller: controller, row: row),
        );
        expect(
          _stripe(tester, CatalogBlueprintCard, bottom: true).color,
          colors.stateAccent,
        );
      });

      testWidgets('房间目录当前房间左条使用状态主色', (tester) async {
        final now = DateTime.utc(2026);
        final room = PartyRoom(
          id: '1',
          title: '组队',
          goal: '探索',
          capacity: 4,
          isPublic: true,
          eligibility: 'all',
          admissionMode: 'direct',
          passwordRequired: false,
          voice: 'optional',
          language: 'zh',
          expiresAt: now.add(const Duration(hours: 1)),
          recruitmentClosesAt: null,
          viewerIsHost: false,
          members: const [],
        );
        await _pump(
          tester,
          theme,
          RoomDirectoryCard(
            room: room,
            serverTime: now,
            selected: true,
            onSelect: () {},
            onJoin: null,
            supportsCommands: false,
          ),
        );
        expect(_stripe(tester, RoomDirectoryCard).color, colors.stateAccent);
      });

      testWidgets('大厅已加入房间左条使用状态主色', (tester) async {
        final room = LobbyRoom.fromJson({
          'spaceKey': '1',
          'name': '组队',
          'ownerDisplayName': '队长',
          'memberCount': 2,
          'capacity': 4,
          'admission': 'direct',
          'eligibility': 'all',
          'language': 'zh',
          'voice': 'optional',
          'gameplayTagIds': [],
          'contextTagIds': [],
          'updatedAt': '2026-01-01T00:00:00Z',
        });
        await _pump(
          tester,
          theme,
          LobbyRoomCard(
            room: room,
            joined: true,
            joining: false,
            onJoin: null,
            onOpen: () {},
          ),
        );
        expect(_stripe(tester, LobbyRoomCard).color, colors.stateAccent);
      });

      testWidgets('未登录页面的登录图标使用信息色', (tester) async {
        await _pump(tester, theme, const StarBridgePageState.signedOut());
        final login = tester
            .widgetList<StarBridgeIcon>(find.byType(StarBridgeIcon))
            .singleWhere(
              (icon) => icon.semantic == StarBridgeIconSemantic.login,
            );
        expect(login.color, colors.info);
      });
    });
  }
}
