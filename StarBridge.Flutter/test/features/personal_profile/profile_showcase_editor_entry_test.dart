import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_access.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_editor.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_showcase_editor_entry.dart';

/// 0.7.4 S3 part 2: the points shop's "去个人页摆放" opens the own profile in
/// the showcase editor (PROFILE-SHOWCASE-074-DESIGN.md section 10).
Widget _app(Widget child, {List<String>? opened}) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark).withReducedMotion(true),
    const Locale('zh', 'CN'),
  ),
  home: opened == null
      ? Scaffold(body: child)
      : Actions(
          actions: {
            OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
              onInvoke: (intent) {
                opened.add(intent.route);
                return null;
              },
            ),
          },
          child: Scaffold(body: child),
        ),
);

Future<PersonalProfileModule> _module(WidgetTester tester) async {
  final module = createPersonalProfileModule(
    InMemoryPersonalProfileAdapter.forReview(signedIn: true),
  );
  addTearDown(module.dispose);
  await tester.runAsync(module.initialize);
  return module;
}

Future<void> _page(
  WidgetTester tester,
  PersonalProfileModule module, {
  bool offline = false,
  bool isVisitor = false,
  PersonalProfileAccess? access,
  Size window = const Size(1440, 1400),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = window;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _app(
      PersonalProfilePage(
        module: module,
        offline: offline,
        isVisitor: isVisitor,
        access: access,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _editor = find.byType(PersonalProfileEditorPanel);
final _grid = find.byKey(const Key('profile-module-grid'));
final _about = find.byKey(const Key('profile-about-field'));

/// A page whose owner may not edit (read-only access).
final class _ReadOnlyAccess implements PersonalProfileAccess {
  @override
  bool get permitsEditing => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(ProfileShowcaseEditorRequest.reset);
  tearDown(ProfileShowcaseEditorRequest.reset);

  testWidgets('opens the profile route and leaves one request', (tester) async {
    final opened = <String>[];
    late BuildContext context;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
        opened: opened,
      ),
    );
    await tester.pumpAndSettle();
    expect(openOwnProfileShowcaseEditor(context), isTrue);
    expect(opened, ['/profile']);
    expect(ProfileShowcaseEditorRequest.pending, isTrue);
    expect(ProfileShowcaseEditorRequest.take(), isTrue);
    expect(ProfileShowcaseEditorRequest.pending, isFalse);
    expect(ProfileShowcaseEditorRequest.take(), isFalse, reason: 'one-shot');
  });

  testWidgets(
    'without a destination action it returns false and asks nothing',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(openOwnProfileShowcaseEditor(context), isFalse);
      expect(ProfileShowcaseEditorRequest.pending, isFalse);
    },
  );

  testWidgets('the own editable page opens its editor at the showcases', (
    tester,
  ) async {
    final module = await _module(tester);
    // A short window: the showcases start below the fold.
    await _page(tester, module, window: const Size(1440, 560));
    expect(_editor, findsNothing);
    ProfileShowcaseEditorRequest.ask();
    await tester.pumpAndSettle();
    expect(_editor, findsOneWidget);
    expect(ProfileShowcaseEditorRequest.pending, isFalse, reason: 'taken');
    final top = tester.getTopLeft(_grid).dy;
    expect(top, inInclusiveRange(0, 560), reason: 'scrolled to the showcases');
    // A second request while editing does not reopen or reset the editor.
    await tester.enterText(_about, 'kept draft');
    await tester.pump();
    ProfileShowcaseEditorRequest.ask();
    await tester.pumpAndSettle();
    expect(_editor, findsOneWidget);
    expect(find.text('kept draft'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a request made before the page opens is answered on open', (
    tester,
  ) async {
    final module = await _module(tester);
    ProfileShowcaseEditorRequest.ask();
    await _page(tester, module);
    expect(_editor, findsOneWidget);
    expect(ProfileShowcaseEditorRequest.pending, isFalse);
  });

  testWidgets('an offline page leaves the request alone and stays read-only', (
    tester,
  ) async {
    final module = await _module(tester);
    ProfileShowcaseEditorRequest.ask();
    await _page(tester, module, offline: true);
    expect(_editor, findsNothing);
    // It may be the frozen view before the online page; the request waits
    // for that page or lapses.
    expect(ProfileShowcaseEditorRequest.pending, isTrue);
  });

  testWidgets('a read-only page takes the request without editing', (
    tester,
  ) async {
    final module = await _module(tester);
    ProfileShowcaseEditorRequest.ask();
    await _page(tester, module, access: _ReadOnlyAccess());
    expect(_editor, findsNothing);
    expect(ProfileShowcaseEditorRequest.pending, isFalse);
  });

  testWidgets('a refreshing page waits and opens the editor afterwards', (
    tester,
  ) async {
    final module = await _module(tester);
    await _page(tester, module);
    final refresh = module.refresh();
    expect(
      module.projection.value.operation,
      PersonalProfileOperation.refreshing,
    );
    // The in-memory read finishes on the next microtask, so check before
    // any pump: a refreshing page must not take the request.
    ProfileShowcaseEditorRequest.ask();
    expect(ProfileShowcaseEditorRequest.pending, isTrue, reason: 'waits');
    await tester.runAsync(() => refresh);
    await tester.pumpAndSettle();
    expect(_editor, findsOneWidget);
    expect(ProfileShowcaseEditorRequest.pending, isFalse);
  });

  test('a request lapses after ten seconds', () {
    var now = DateTime(2026, 11, 25, 12);
    ProfileShowcaseEditorRequest.clock = () => now;
    ProfileShowcaseEditorRequest.ask();
    now = now.add(const Duration(seconds: 10));
    expect(ProfileShowcaseEditorRequest.pending, isTrue);
    now = now.add(const Duration(seconds: 1));
    expect(ProfileShowcaseEditorRequest.pending, isFalse);
    expect(ProfileShowcaseEditorRequest.take(), isFalse);
  });

  testWidgets('a visitor page never answers the request', (tester) async {
    final module = await _module(tester);
    ProfileShowcaseEditorRequest.ask();
    await _page(tester, module, isVisitor: true);
    expect(_editor, findsNothing);
    expect(ProfileShowcaseEditorRequest.pending, isTrue);
  });
}
