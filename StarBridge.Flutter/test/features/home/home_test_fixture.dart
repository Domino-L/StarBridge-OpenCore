import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/home/home_shelf_preferences.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_commands.dart';

Widget homeTestApp(
  Widget child, {
  bool reduceMotion = false,
  ValueChanged<String>? onOpen,
  Size? frame,
  Locale locale = const Locale('zh', 'CN'),
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(
      StyleRegistry().resolve('future-restraint-a', AppearanceMode.dark).tokens,
      locale,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reduceMotion),
          child: Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) {
                  onOpen?.call(intent.route);
                  return null;
                },
              ),
            },
            child: frame == null
                ? child
                : Align(
                    alignment: Alignment.bottomRight,
                    child: SizedBox.fromSize(size: frame, child: child),
                  ),
          ),
        ),
      ),
    ),
  );
}

void setHomeTestSize(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Finder homeKey(String key) => find.byKey(Key(key));

ScrollableState homeScroll(WidgetTester tester, String key, Axis axis) =>
    tester.state<ScrollableState>(
      find
          .descendant(
            of: homeKey(key),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  axisDirectionToAxis(widget.axisDirection) == axis,
            ),
          )
          .first,
    );

HomeShelfData fakeHomeShelf(
  HomeShelfId id, {
  int count = 12,
  int important = 0,
  VoidCallback? onCard,
  VoidCallback? onButton,
  VoidCallback? onAll,
}) => HomeShelfData(
  id: id,
  cards: [
    for (var i = 0; i < count; i++)
      HomeShelfCard(
        id: '${id.name}-$i',
        important: i >= count - important,
        onOpen: onCard,
        builder: (_) => Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('记录 ${i + 1}'),
              if (onButton != null)
                TextButton(
                  key: Key('${id.name}-button-$i'),
                  onPressed: onButton,
                  child: const Text('查看'),
                ),
            ],
          ),
        ),
      ),
  ],
  onOpenAll: onAll ?? () {},
  countDetail: id == HomeShelfId.organizations ? '5 个组织' : null,
  emptyText: id == HomeShelfId.social ? '好友都不在线' : null,
);

class MemoryHomeShelfStore implements HomeShelfStore {
  final _layouts = <String, String>{};
  // What the last read or own write saw, as the file store checks before
  // writing.
  final _seen = <String, String?>{};

  /// When set, the next reads throw this instead of returning a layout.
  Object? readError;
  int writes = 0;

  String? saved(String owner) => _layouts[owner];

  void seed(String owner, HomeShelfLayout layout) =>
      _layouts[owner] = layout.encode();

  /// Another writer replaces the saved layout behind the page's back.
  void externalWrite(String owner, HomeShelfLayout layout) =>
      _layouts[owner] = layout.encode();

  @override
  Future<HomeShelfLayout> read(String owner) async {
    final error = readError;
    if (error != null) throw error;
    _seen[owner] = _layouts[owner];
    return HomeShelfLayout.decode(_layouts[owner] ?? '{}');
  }

  @override
  Future<void> write(String owner, HomeShelfLayout layout) async {
    if (_seen.containsKey(owner) && _seen[owner] != _layouts[owner]) {
      throw const HomeShelfFileChanged();
    }
    writes++;
    _layouts[owner] = _seen[owner] = layout.encode();
  }
}

class TestHomeRooms implements PartyRoomsPort, RoomCommandsPort {
  int reads = 0;

  @override
  bool get supportsCommands => true;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<RoomReadResult> read() async {
    reads++;
    return RoomReadResult(
      RoomReadState.ready,
      directory: RoomDirectory(
        rooms: const [],
        serverTime: DateTime.utc(2026),
        tagOptions: const [RoomTag(id: 'test', text: '测试', isGameplay: true)],
      ),
    );
  }

  @override
  Future<RoomCommandResult> execute(RoomCommand _) =>
      throw UnsupportedError('The home test only opens the form');

  @override
  Future<void> close() async {}
}

/// The shared state inside a home card may shrink a little for long
/// translations, never into tiny words and a tiny button.
void expectReadableHomeCardState(WidgetTester tester) {
  final button = find.byKey(const Key('page-state-failed-action'));
  final real = tester.getSize(button).height;
  final shown = tester.getBottomLeft(button).dy - tester.getTopLeft(button).dy;
  expect(shown / real, greaterThanOrEqualTo(0.85));
  expect(tester.takeException(), isNull);
}
