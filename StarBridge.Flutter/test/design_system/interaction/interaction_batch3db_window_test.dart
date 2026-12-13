import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_app.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/friends_window/friends_window_app_test.dart' show snapshot;
import '../../app/tray_surface_test.dart' show native;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'interaction_batch3cx_actions_test.dart' show fire;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final input in ['pointer', 'keyboard', 'reader', 'ime']) {
      for (final result in ['accepted', 'refused', 'error']) {
        testWidgets(
          '$suite $input $result detached add searches in window with local filter isolation',
          (t) async {
            const channel = MethodChannel('starbridge/friends-surface');
            final calls = <MethodCall>[];
            final pending = Completer<bool>();
            final semantics = t.ensureSemantics();
            final initial = {
              ...snapshot(),
              'presentation': {
                'appearanceMode': 'dark',
                'locale': 'zh-CN',
                'interactionStyle': suite.name,
              },
            };
            t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
              call,
            ) async {
              calls.add(call);
              if (call.method == 'ready') return initial;
              if (call.method == 'action') return pending.future;
              return null;
            });
            try {
              size(t, const Size(600, 900));
              await t.pumpWidget(const FriendsWindowApp());
              await t.pumpAndSettle();
              final beforeFilter = calls.length;
              // D573: local filtering never becomes a remote account search.
              await t.tap(find.byKey(const ValueKey('friends-filter-toggle')));
              await t.pumpAndSettle();
              final field = find.byKey(const ValueKey('friends-filter'));
              await t.enterText(field, '北');
              await t.pump();
              final controller = t.widget<TextField>(field).controller!;
              expect(calls, hasLength(beforeFilter));
              expect(
                find.byKey(const ValueKey('friend-row-f1')),
                findsOneWidget,
              );
              expect(find.byKey(const ValueKey('friend-row-f2')), findsNothing);
              expect(calls.where((c) => c.method == 'action'), isEmpty);
              if (input == 'ime') {
                await t.testTextInput.receiveAction(TextInputAction.done);
                await t.pump();
                expect(calls.where((c) => c.method == 'action'), isEmpty);
              }
              await fire(
                t,
                input == 'ime' ? 'keyboard' : input,
                find.byKey(const ValueKey('friends-add-toggle')),
              );
              await t.pumpAndSettle();
              // Adding folds the local filter and restores the full roster;
              // opening the editor itself never sends a host command.
              expect(field, findsNothing);
              expect(controller.text, isEmpty);
              expect(
                find.byKey(const ValueKey('friend-row-f2')),
                findsOneWidget,
              );
              expect(calls.where((c) => c.method == 'action'), isEmpty);
              final account = find.byKey(
                const ValueKey('friends-account-search'),
              );
              await t.enterText(account, '  新朋友  ');
              if (input == 'ime') {
                await t.testTextInput.receiveAction(TextInputAction.search);
              } else {
                await fire(
                  t,
                  input,
                  find.byKey(const ValueKey('friends-search')),
                );
              }
              await t.pump();
              final actions = calls.where((c) => c.method == 'action').toList();
              expect(actions, hasLength(1));
              expect(actions.single.arguments, {
                'opening': 1,
                'revision': 1,
                'scope': 'friends1',
                'action': 'search',
                'key': '',
                'value': '新朋友',
                'motionSource': input == 'pointer' ? 'pointer' : 'keyboard',
              });
              // The host receives the actual search origin, including IME
              // submission and the accessibility action's keyboard fallback.
              await t.tapAt(
                t.getCenter(find.byKey(const ValueKey('friends-search'))),
              );
              await t.pump();
              expect(calls.where((c) => c.method == 'action'), hasLength(1));
              if (result == 'error') {
                pending.completeError(
                  PlatformException(code: 'synthetic-rejection'),
                );
              } else {
                pending.complete(result == 'accepted');
              }
              await t.pumpAndSettle();
              expect(
                find.text('操作未确认，请刷新列表核对后再试。'),
                result == 'accepted' ? findsNothing : findsOneWidget,
              );
              expect(t.widget<TextField>(account).controller!.text, '  新朋友  ');
              final beforeCollapse = calls.length;
              await t.tap(find.byKey(const ValueKey('friends-filter-toggle')));
              await t.pumpAndSettle();
              expect(account, findsNothing);
              expect(t.widget<TextField>(field).controller, same(controller));
              expect(controller.text, isEmpty);
              await t.enterText(field, '北');
              await t.pump();
              expect(find.byKey(const ValueKey('friend-row-f2')), findsNothing);
              await t.tap(find.byKey(const ValueKey('friends-filter-toggle')));
              await t.pumpAndSettle();
              expect(field, findsNothing);
              expect(controller.text, isEmpty);
              expect(calls, hasLength(beforeCollapse));
              expect(
                find.byKey(const ValueKey('friend-row-f2')),
                findsOneWidget,
              );
              expect(calls.where((c) => c.method == 'action'), hasLength(1));
              expect(t.takeException(), isNull);
            } finally {
              if (!pending.isCompleted) pending.complete(false);
              await t.pumpWidget(const SizedBox());
              await t.pump();
              t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                channel,
                null,
              );
              semantics.dispose();
            }
          },
        );
      }
    }
    for (final boundary in ['scope', 'disposed']) {
      testWidgets(
        '$suite actual detached filter/search $boundary retires editor or late UI',
        (t) async {
          const channel = MethodChannel('starbridge/friends-surface');
          final calls = <MethodCall>[];
          final pending = Completer<bool>();
          Map<String, Object?> payload(int opening, int revision) => {
            ...snapshot(opening: opening, revision: revision),
            'presentation': {
              'appearanceMode': 'dark',
              'locale': 'zh-CN',
              'interactionStyle': suite.name,
              'reduceMotion': true,
            },
          };
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
            call,
          ) async {
            calls.add(call);
            if (call.method == 'ready') return payload(1, 1);
            if (call.method == 'action') return pending.future;
            return null;
          });
          try {
            size(t, const Size(600, 900));
            await t.pumpWidget(const FriendsWindowApp());
            await t.pumpAndSettle();
            await t.tap(find.byKey(const ValueKey('friends-filter-toggle')));
            await t.pumpAndSettle();
            final field = find.byKey(const ValueKey('friends-filter'));
            await t.enterText(field, '北');
            await t.pump();
            final oldController = t.widget<TextField>(field).controller;
            expect(calls.where((c) => c.method == 'action'), isEmpty);
            await t.tap(find.byKey(const ValueKey('friends-add-toggle')));
            await t.pumpAndSettle();
            final account = find.byKey(
              const ValueKey('friends-account-search'),
            );
            await t.enterText(account, '新朋友');
            await t.tap(find.byKey(const ValueKey('friends-search')));
            await t.pump();
            final action = calls.singleWhere((c) => c.method == 'action');
            expect((action.arguments as Map)['action'], 'search');
            expect((action.arguments as Map)['value'], '新朋友');
            expect((action.arguments as Map)['scope'], 'friends1');
            if (boundary == 'scope') {
              await native(t.binding, channel.name, 'snapshot', payload(2, 2));
              await t.pump();
              await t.pump();
              expect(field, findsNothing);
              expect(account, findsNothing);
              pending.completeError(
                PlatformException(code: 'synthetic-late-rejection'),
              );
              await t.pumpAndSettle();
              await t.tap(find.byKey(const ValueKey('friends-filter-toggle')));
              await t.pumpAndSettle();
              expect(
                t.widget<TextField>(field).controller,
                isNot(same(oldController)),
              );
              expect(t.widget<TextField>(field).controller!.text, isEmpty);
              await native(t.binding, channel.name, 'snapshot', payload(1, 1));
              await t.pump();
              await t.pump();
              expect(t.widget<TextField>(field).controller!.text, isEmpty);
              expect(
                find.byKey(const ValueKey('friend-row-f2')),
                findsOneWidget,
              );
            } else {
              await t.pumpWidget(const SizedBox());
              pending.completeError(
                PlatformException(code: 'synthetic-late-rejection'),
              );
              await t.pump();
              await t.pump();
              expect(find.byType(FriendsWindowApp), findsNothing);
              expect(field, findsNothing);
              expect(account, findsNothing);
            }
            expect(find.text('操作未确认，请刷新列表核对后再试。'), findsNothing);
            expect(calls.where((c) => c.method == 'action'), hasLength(1));
            expect(t.takeException(), isNull);
          } finally {
            if (!pending.isCompleted) pending.complete(false);
            await t.pumpWidget(const SizedBox());
            await t.pump();
            t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              channel,
              null,
            );
          }
        },
      );
    }
  }
}
