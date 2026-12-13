import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_collapse_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_row.dart';
import 'package:flutter/gestures.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';

import '../support/data_root_fixture.dart';

final _button = find.byKey(const Key('navigation-collapse'));
final _page = find.byKey(const Key('page'));

void main() {
  test('sidebar copies bootstrap and reloads from the current root', () async {
    final f = DataRootFixture();
    addTearDown(f.dispose);
    final source = f.oldFile('ui-sidebar');
    final preference = NavigationSidebarPreference(
      source,
      dataRoot: f.resolver,
    );
    await preference.save(const NavigationSidebarSaved(collapsed: true));
    f.select();
    expect(preference.loadSync()!.collapsed, isTrue);
    await preference.save(const NavigationSidebarSaved(collapsed: false));
    expect(NavigationSidebarPreference(source).loadSync()!.collapsed, isTrue);
    expect(
      NavigationSidebarPreference(f.newFile('ui-sidebar'))
          .loadSync()!
          .collapsed,
      isFalse,
    );
  });

  testWidgets('single dock button toggles, persists and keeps page state', (
    t,
  ) async {
    final app = await _Harness.start(t);
    final semantics = t.ensureSemantics();
    final page = t.state(_page);
    expect(find.byType(StarBridgeActionRow), findsOneWidget);
    expect(app.label, 'Collapse sidebar');
    expect(find.text('Collapse sidebar'), findsOneWidget);
    expect(t.getSemantics(_button).label, 'Collapse sidebar');
    await t.tap(_button);
    await t.pump();
    expect(app.state.collapsed, isTrue);
    expect(app.label, 'Expand sidebar');
    expect(t.getSemantics(_button).label, 'Expand sidebar');
    expect(find.text('Collapse sidebar'), findsNothing);
    expect(find.text('Expand sidebar'), findsNothing);
    await app.saved(collapsed: true);
    await t.tap(_button);
    await t.pump();
    expect(app.state.collapsed, isFalse);
    expect(t.state(_page), same(page));
    await app.saved(collapsed: false);
    // Tear-downs run after the handle check, so dispose here.
    semantics.dispose();
  });

  testWidgets(
    'hovering collapsed rail for one second keeps 60px and shows name',
    (t) async {
      final app = await _Harness.start(t, collapsed: true);
      final inset = t.getTopLeft(_page).dx;
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(900, 400));
      await mouse.moveTo(t.getCenter(_button));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 200));
      expect(app.state.collapsed, isTrue);
      expect(t.getSize(find.byKey(const Key('pane'))).width, 60);
      expect(t.getTopLeft(_page).dx, inset);
      expect(app.label, 'Expand sidebar');
      expect(find.text('Expand sidebar'), findsOneWidget);
      await app.saved(collapsed: true);
      await mouse.removePointer();
      await t.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('Ctrl backslash toggles even with text field focus', (t) async {
    final app = await _Harness.start(t);
    await t.tap(find.byType(TextField));
    await t.pump();
    for (final collapsed in [true, false]) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.backslash);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(app.state.collapsed, collapsed);
      await app.saved(collapsed: collapsed);
    }
  });

  testWidgets('Escape propagates and leaves collapsed rail unchanged', (
    t,
  ) async {
    final app = await _Harness.start(t, collapsed: true);
    app.focus.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(app.escapes, 1);
    expect(app.state.collapsed, isTrue);
    await app.saved(collapsed: true);
  });

  for (final collapsed in [false, true]) {
    testWidgets('below 1040 forces rail without saving preference $collapsed', (
      t,
    ) async {
      final app = await _Harness.start(t, collapsed: collapsed);
      app.focus.requestFocus();
      final before = await t.runAsync(app.file.readAsString);
      t.view.physicalSize = const Size(1039, 720);
      await t.pump();
      expect(app.state.collapsed, isTrue);
      expect(app.state.narrow, isTrue);
      expect(t.getSize(find.byKey(const Key('pane'))).width, 60);
      await t.tap(_button);
      await t.pump();
      expect(app.state.collapsed, isTrue);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.backslash);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(app.state.collapsed, isTrue);
      expect(await t.runAsync(app.file.readAsString), before);
      t.view.physicalSize = const Size(1040, 720);
      await t.pump();
      expect(app.state.narrow, isFalse);
      expect(app.state.collapsed, collapsed);
      expect(
        t.getSize(find.byKey(const Key('pane'))).width,
        (collapsed ? ShellLayoutMode.iconOnly : ShellLayoutMode.compact)
            .navigationWidth(t.element(_button).tokens.density),
      );
      expect(await t.runAsync(app.file.readAsString), before);
    });
  }

  test(
    'legacy two and three key files migrate; new schema round trips',
    () async {
      final directory = Directory.current.createTempSync('dock-preference-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/ui-sidebar');
      for (final pinned in [true, false]) {
        for (final personal in [null, false, true]) {
          file.writeAsStringSync(
            jsonEncode({
              'pinned': pinned,
              'collapsed': false,
              'personalPinned': ?personal,
              'hoverExpand': false,
            }),
          );
          final preference = NavigationSidebarPreference(file);
          final saved = preference.loadSync()!;
          expect(saved.collapsed, !pinned);
          expect(await preference.save(saved), isTrue);
          expect(jsonDecode(file.readAsStringSync()), {
            'collapsed': !pinned,
            'hoverExpand': false,
          });
        }
      }
      for (final legacy in [true, false, 0, null]) {
        file.writeAsStringSync(
          jsonEncode({'collapsed': true, 'personalPinned': legacy}),
        );
        expect(NavigationSidebarPreference(file).loadSync()!.collapsed, isTrue);
      }
      final preference = NavigationSidebarPreference(file);
      const saved = NavigationSidebarSaved(collapsed: true);
      expect(await preference.save(saved), isTrue);
      expect(NavigationSidebarPreference(file).loadSync(), saved);
      for (final invalid in ['bad', '{"collapsed":"true"}', '{}', 'x' * 129]) {
        file.writeAsStringSync(invalid);
        expect(NavigationSidebarPreference(file).loadSync(), isNull);
      }
    },
  );
}

class _Harness {
  _Harness(this.tester, this.file, this.preference);
  final WidgetTester tester;
  final File file;
  final NavigationSidebarPreference preference;
  final focus = FocusNode();
  int escapes = 0;
  NavigationCollapseState get state =>
      NavigationCollapseScope.maybeOf(tester.element(_button))!;
  String get label => tester
      .widget<StarBridgeActionRow>(
        find.ancestor(of: _button, matching: find.byType(StarBridgeActionRow)),
      )
      .semanticLabel!;

  static Future<_Harness> start(
    WidgetTester t, {
    bool collapsed = false,
  }) async {
    final directory = (await t.runAsync(
      () async => Directory.current.createTempSync('dock-widget-'),
    ))!;
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/ui-sidebar');
    final preference = NavigationSidebarPreference(file);
    await t.runAsync(
      () => preference.save(NavigationSidebarSaved(collapsed: collapsed)),
    );
    final app = _Harness(t, file, preference);
    addTearDown(app.focus.dispose);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 720);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en', 'US'),
        localizationsDelegates: const [AppStringsDelegate()],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          const Locale('en', 'US'),
        ),
        home: Material(
          child: NavigationSidebarPreferenceScope(
            preference: preference,
            child: Focus(
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  app.escapes++;
                }
                return KeyEventResult.ignored;
              },
              child: ShellNavigationLayout(
                builder: (context, mode) {
                  return Stack(
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            width: mode.navigationWidth(context.tokens.density),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                Focus(
                                  focusNode: app.focus,
                                  child: const _Page(key: Key('page')),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: mode.navigationWidth(context.tokens.density),
                        child: Align(
                          key: const Key('pane'),
                          alignment: Alignment.bottomLeft,
                          child: NavigationSidebarControls(
                            iconsOnly: mode == ShellLayoutMode.iconOnly,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    return app;
  }

  Future<void> saved({required bool collapsed}) async {
    // The preference writes synchronously: the file is current once the
    // change returns.
    final content = await tester.runAsync(file.readAsString);
    expect(jsonDecode(content!), {
      'collapsed': collapsed,
      'hoverExpand': false,
    });
  }
}

class _Page extends StatefulWidget {
  const _Page({super.key});
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 100, child: TextField());
}
