import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/direct_message_refresh.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/chat_flash_preference.dart';
import 'package:starbridge_flutter/app/social_windows/chat_window_title.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/settings/chat_flash_setting_panel.dart';
import 'package:starbridge_flutter/features/settings/in_memory_notification_settings_adapter.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_module.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_page.dart';
import 'package:flutter/rendering.dart';

import 'dart:ui' as ui;

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/app/composition/chat_flash_composition.dart';
import 'package:starbridge_flutter/platform/window/taskbar_attention_binding.dart';

import '../features/friends/social_layout_test.dart' show app, loadFonts;
import 'direct_message_refresh_test.dart' show InboxPort;
import '../support/data_root_fixture.dart';

Conversation _row(String ref, int unread, {String name = 'Peer'}) =>
    Conversation(ref, name, '', DateTime.utc(2026), unread, 'friend');

/// ChatFlash074 (user 11-21): the chat window flashes for new direct
/// messages; the main engine reports arrivals, the badge, the main-window
/// flash without messages, the setting and the chat window's title.
void main() {
  test(
    'chat flash copies the saved choice and writes to the switched root',
    () async {
      final f = DataRootFixture();
      addTearDown(f.dispose);
      final source = f.oldFile('ui-chat-flash')..writeAsStringSync('minimized');
      final preference = ChatFlashPreference(source, dataRoot: f.resolver);
      addTearDown(preference.dispose);
      await preference.ready;
      expect(preference.value, ChatFlashMode.minimized);
      f.select();
      expect(await preference.set(ChatFlashMode.never), isTrue);
      expect(f.newFile('ui-chat-flash').readAsStringSync(), 'never');
      expect(source.readAsStringSync(), 'minimized');
    },
  );

  setUpAll(() async {
    // Real glyphs only for the opt-in picture of the new row.
    if (Platform.environment['STARBRIDGE_CAPTURE_CHATFLASH'] == '1') {
      await loadFonts();
    }
  });
  final signedOut = const AccountProjection.loading().copyWith(
    sessionState: AccountSessionState.signedOut,
  );
  final signedIn = signedOut.copyWith(
    sessionState: AccountSessionState.legacySignedIn,
  );

  testWidgets('an arrival is an unread increase over an earlier read of the '
      'same account; the first read and reads that clear never count', (
    tester,
  ) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort()..pending = Completer();
    final source = DirectMessageRefresh(port, account);
    await tester.pump(const Duration(milliseconds: 1));
    port.pending!.complete([_row('peer', 2)]);
    await tester.pump();
    expect(source.unread.value, 2);
    expect(source.arrivals.value, 0, reason: 'first read is the baseline');

    Future<void> read(List<Conversation> rows) async {
      port.pending = Completer();
      port.activity.add(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      port.pending!.complete(rows);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
    }

    await read([_row('peer', 3)]);
    expect(source.unread.value, 3);
    expect(source.arrivals.value, 1);
    await read([_row('peer', 0)]);
    expect(source.arrivals.value, 1, reason: 'reading never counts');
    await read([_row('peer', 0), _row('other', 1)]);
    expect(source.arrivals.value, 2);

    // Signing out drops the baseline: the next account's first read
    // (with its existing unread) is not an arrival.
    account.value = signedOut;
    await tester.pump();
    expect(source.unread.value, 0);
    // Signing in reads at once: that first read (with 5 waiting) is the new
    // baseline, not an arrival.
    port.pending = Completer();
    account.value = signedIn;
    await tester.pump(const Duration(milliseconds: 1));
    port.pending!.complete([_row('peer', 5)]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(source.unread.value, 5);
    expect(source.arrivals.value, 2);
    // After that baseline a further increase is an arrival again.
    await read([_row('peer', 6)]);
    expect(source.arrivals.value, 3);
    source.dispose();
    account.dispose();
    await tester.pump();
  });

  test(
    'the binding sends the split state and one signal per arrival',
    () async {
      final pending = ValueNotifier(true);
      final arrivals = ValueNotifier(4);
      final mode = ValueNotifier('always');
      final sent = <Map<String, Object?>>[];
      var arrived = 0;
      final binding = TaskbarAttentionBinding(
        scope: TaskbarAttentionScope(),
        changes: [pending, mode],
        pending: () => pending.value,
        reduceMotion: () => false,
        publish: (value) async => sent.add(value),
        chatFlash: TaskbarChatFlash(
          flashPending: () => false,
          messagesPending: () => pending.value,
          mode: () => mode.value,
          arrivals: arrivals,
        ),
        publishArrival: () async => arrived++,
      );
      await Future<void>.delayed(Duration.zero);
      expect(sent.last, {
        'pending': true,
        'reduceMotion': false,
        'flashPending': false,
        'messagesPending': true,
        'flashMode': 'always',
        'quiet': false,
      });
      expect(arrived, 0, reason: 'the starting count is not an arrival');
      arrivals.value = 5;
      await Future<void>.delayed(Duration.zero);
      expect(arrived, 1);
      arrivals.value = 7;
      await Future<void>.delayed(Duration.zero);
      expect(arrived, 2, reason: 'one signal per increase');
      mode.value = 'never';
      await Future<void>.delayed(Duration.zero);
      expect(sent.last['flashMode'], 'never');
      binding.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(sent.last, {'pending': false, 'reduceMotion': true});
      arrivals.value = 8;
      await Future<void>.delayed(Duration.zero);
      expect(arrived, 2, reason: 'nothing after disposal');
      pending.dispose();
      arrivals.dispose();
      mode.dispose();
    },
  );

  test('chat window title: unread total in brackets, the open conversation, '
      'the app name; in all three languages', () {
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      final idle = chatWindowTitle(strings, selected: null, rows: const []);
      expect(idle, strings.text('chatFlash.windowTitleIdle'));
      expect(idle, isNot(contains('chatFlash')));
      final open = chatWindowTitle(
        strings,
        selected: _row('a', 0, name: '麦克'),
        rows: [
          _row('a', 0, name: '麦克'),
          _row('b', 2),
          _row('c', 0),
        ],
      );
      expect(open, startsWith('(2) 麦克 · '));
      expect(open, isNot(contains('{conversation}')));
      final read = chatWindowTitle(
        strings,
        selected: _row('a', 0, name: '麦克'),
        rows: [_row('a', 0, name: '麦克')],
      );
      expect(read, startsWith('麦克 · '), reason: 'no brackets without unread');
    }
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    expect(
      chatWindowTitle(
        strings,
        selected: _row('a', 0, name: '露娜'),
        rows: [
          _row('a', 0, name: '露娜'),
          _row('b', 3),
        ],
      ),
      '(3) 露娜 · 聊天 · SCM 星海舰桥',
    );
    final long = chatWindowTitle(
      strings,
      selected: _row('a', 0, name: 'x' * 300),
      rows: const [],
    );
    expect(long, endsWith('· 聊天 · SCM 星海舰桥'));
    // Control characters in a name never reach the native title (R1 P3).
    final control = chatWindowTitle(
      strings,
      selected: _row('a', 0, name: 'Pi\nlot\u0007'),
      rows: const [],
    );
    expect(control, 'Pi lot · 聊天 · SCM 星海舰桥');
    expect(long.length, lessThan(200));
  });

  test('the setting is kept on this device and defaults to always', () async {
    final directory = await Directory.systemTemp.createTemp('chat-flash-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/ui-chat-flash');
    final first = ChatFlashPreference(file);
    await first.ready;
    expect(first.value, ChatFlashMode.always);
    expect(await first.set(ChatFlashMode.minimized), isTrue);
    final second = ChatFlashPreference(file);
    await second.ready;
    expect(second.value, ChatFlashMode.minimized);
    await file.writeAsString('garbage');
    final third = ChatFlashPreference(file);
    await third.ready;
    expect(
      third.value,
      ChatFlashMode.always,
      reason: 'unknown reads as default',
    );
    // Two quick choices: the last one is what the device keeps (R1 P3).
    final quick = ChatFlashPreference(file);
    await quick.ready;
    final firstWrite = quick.set(ChatFlashMode.never);
    final secondWrite = quick.set(ChatFlashMode.minimized);
    await Future.wait([firstWrite, secondWrite]);
    final reread = ChatFlashPreference(file);
    await reread.ready;
    expect(reread.value, ChatFlashMode.minimized);
    expect(
      directory.listSync().whereType<File>().where(
        (f) => f.path.endsWith('.tmp'),
      ),
      isEmpty,
      reason: 'no temporary file is left behind',
    );
    quick.dispose();
    reread.dispose();
    for (final preference in [first, second, third]) {
      preference.dispose();
    }
  });

  testWidgets('settings › notifications offers the three choices and applies '
      'one at once', (tester) async {
    final preference = ChatFlashPreference(null);
    addTearDown(preference.dispose);
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: ChatFlashSettingPanel(preference: preference),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['来私信时任务栏闪烁', '总是', '只在最小化时', '从不']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('从不'));
    await tester.pumpAndSettle();
    expect(preference.value, ChatFlashMode.never);
    await tester.tap(find.text('只在最小化时'));
    await tester.pumpAndSettle();
    expect(preference.value, ChatFlashMode.minimized);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  Widget localized(Locale locale, Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(
      StyleRegistry()
          .resolve(StyleRegistry.fallbackStyleId, AppearanceMode.dark)
          .tokens,
      locale,
    ),
    home: Scaffold(body: child),
  );

  for (final locale in AppStrings.supportedLocales) {
    for (final width in [280.0, 900.0]) {
      testWidgets('the setting row fits $width px in $locale', (tester) async {
        tester.view.physicalSize = Size(width, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final preference = ChatFlashPreference(null);
        addTearDown(preference.dispose);
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: localized(
              locale,
              SingleChildScrollView(
                child: ChatFlashSettingPanel(preference: preference),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'no overflow');
        final strings = AppStrings.resolve(locale);
        expect(find.text(strings.text('chatFlash.title')), findsOneWidget);
        // Opt-in picture of the new row for the user (STARBRIDGE_CAPTURE_CHATFLASH=1).
        if (Platform.environment['STARBRIDGE_CAPTURE_CHATFLASH'] == '1' &&
            width == 900) {
          await tester.runAsync(() async {
            final image =
                await (key.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory('build/reviews').create(recursive: true);
            await File(
              'build/reviews/chat-flash-setting-${locale.toLanguageTag()}.png',
            ).writeAsBytes(data!.buffer.asUint8List());
            image.dispose();
          });
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('Settings › Notifications shows the row only when the '
      'composition hands it the preference', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final module = createNotificationSettingsModule(
      InMemoryNotificationSettingsAdapter.forReview(),
    );
    addTearDown(module.dispose);
    await tester.runAsync(module.initialize);
    final preference = chatFlashPreferenceFor(module);
    expect(
      chatFlashPreferenceFor(module),
      same(preference),
      reason: 'one preference per composition, shared with the taskbar',
    );
    // Settle by fixed frames (the review adapter's page has no idle work).
    Future<void> frames() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(app(NotificationSettingsPage(module: module)));
    await frames();
    expect(find.byType(ChatFlashSettingPanel), findsNothing);
    await tester.pumpWidget(
      app(NotificationSettingsPage(module: module, chatFlash: preference)),
    );
    await frames();
    expect(find.byType(ChatFlashSettingPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
