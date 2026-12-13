import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/chat_flash_preference.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/features/settings/chat_flash_setting_panel.dart';

import '../friends/social_layout_test.dart' show app;

void main() {
  testWidgets(
    'failed chat flash save keeps the choice and successful retry clears the error',
    (tester) async {
      final target = _MemoryFile('chat-flash')..failWrites = true;
      await IOOverrides.runZoned(() async {
        final preference = ChatFlashPreference(target);
        addTearDown(preference.dispose);
        await preference.ready;
        await tester.pumpWidget(
          app(ChatFlashSettingPanel(preference: preference)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('从不'));
        await tester.pumpAndSettle();

        expect(preference.value, ChatFlashMode.never);
        expect(
          tester
              .widget<StarBridgeSegmentedControl<ChatFlashMode>>(
                find.byType(StarBridgeSegmentedControl<ChatFlashMode>),
              )
              .value,
          ChatFlashMode.never,
        );
        final failure = find.byKey(
          const Key('notification-chat-flash-save-failed'),
        );
        expect(failure, findsOneWidget);
        expect(
          find.text(
            AppStrings.of(tester.element(failure)).text('chatFlash.saveFailed'),
          ),
          findsOneWidget,
        );

        target.failWrites = false;
        await tester.tap(
          find.byKey(const Key('notification-chat-flash-retry')),
        );
        await tester.pumpAndSettle();
        expect(failure, findsNothing);
        expect(preference.value, ChatFlashMode.never);
        expect(target.saved, ['never']);
        expect(target.attempts, 2);
      }, createFile: (path) => _MemoryFile(path, target: target));
    },
  );

  testWidgets('successful chat flash save shows no failure row', (
    tester,
  ) async {
    final target = _MemoryFile('chat-flash');
    await IOOverrides.runZoned(() async {
      final preference = ChatFlashPreference(target);
      addTearDown(preference.dispose);
      await preference.ready;
      await tester.pumpWidget(
        app(ChatFlashSettingPanel(preference: preference)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('从不'));
      await tester.pumpAndSettle();
      expect(preference.value, ChatFlashMode.never);
      expect(target.saved, ['never']);
      expect(
        find.byKey(const Key('notification-chat-flash-save-failed')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('notification-chat-flash-retry')),
        findsNothing,
      );
    }, createFile: (path) => _MemoryFile(path, target: target));
  });
}

// Both the destination and the preference's temporary files stay in memory.
// The real ChatFlashPreference.set() maps the injected write error to false.
class _MemoryFile implements File {
  _MemoryFile(this.path, {this.target});
  @override
  final String path;
  final _MemoryFile? target;
  bool failWrites = false;
  int attempts = 0;
  final saved = <String>[];
  String contents = '';

  @override
  Directory get parent => _MemoryDirectory();
  @override
  Future<bool> exists() async => false;
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    final destination = target!;
    destination.attempts++;
    if (destination.failWrites) throw const FileSystemException('write failed');
    this.contents = contents;
    return this;
  }

  @override
  Future<File> rename(String newPath) async {
    target!.saved.add(contents);
    return target!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryDirectory implements Directory {
  @override
  Future<Directory> create({bool recursive = false}) async => this;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
