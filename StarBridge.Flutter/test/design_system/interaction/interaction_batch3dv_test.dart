import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_activation_origin.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';

import '../../features/settings/event_sharing_workspace_fixture.dart';

import 'package:starbridge_flutter/features/settings/help_support_waiting.dart';

import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3do_test.dart' show loadFonts, scopedApp, size;

const _timeout = Timeout(Duration(seconds: 45));

Future<void> eventMotionFrames(WidgetTester t, {int count = 4}) async {
  for (var i = 0; i < count; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// A wire fixture only. The real page creates the single real controller.
class EventMotionBridge {
  EventMotionBridge() {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 4)
      ..acceptHostCapabilities(const ['eventSharing.settings']);
    subscription = host.incoming.listen((request) {
      requests.add(request);
      if (request.name == 'account.getCurrent') {
        unawaited(
          reply(request, const {'schemaVersion': 1, 'state': 'signedIn'}),
        );
      }
    });
  }
  static const joined = '2026-09-01T00:00:00.1234567+00:00';
  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> subscription;
  final requests = <BridgeEnvelope>[];
  List<BridgeEnvelope> named(String name) =>
      requests.where((r) => r.name == name).toList();
  List<BridgeEnvelope> get reads => named('eventSharing.read');
  List<BridgeEnvelope> get saves => named('eventSharing.save');
  List<BridgeEnvelope> get directories => named('privacy.communityTargets');
  Map<String, Object?> snapshot({BridgeEnvelope? save}) => {
    'widening': 'available',
    'state': 'inactive',
    'snapshot': {
      'schemaVersion': 1,
      'revision': save == null
          ? 1
          : (save.payload['expectedRevision'] as int) + 1,
      'operationId': save?.payload['operationId'] ?? '0' * 32,
      'appliedAt': '2026-10-16T00:00:00Z',
      'publicationEnabled': save?.payload['publicationEnabled'] ?? true,
      'settings':
          save?.payload['settings'] ??
          {
            'room': {'enabled': true, 'selectedTypes': 47},
            'communities': [
              for (final code in ['A', 'B'])
                {
                  'code': code,
                  'joinedAt': joined,
                  'choice': {'enabled': true, 'selectedTypes': 47},
                },
            ],
          },
    },
  };
  Map<String, Object?> directory() => {
    'schemaVersion': 2,
    'primaryFleetCode': null,
    'communities': [
      for (final code in ['A', 'B'])
        {'code': code, 'name': 'Test Community $code', 'joinedAt': joined},
    ],
  };
  Future<void> reply(
    BridgeEnvelope request,
    Map<String, Object?> payload, {
    bool failed = false,
  }) => host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      accountContext: const BridgeAccountContext(
        environment: 'test',
        authority: 'scm',
        subject: '3dv-synthetic',
      ),
      status: failed ? 'error' : 'ok',
      error: failed
          ? const BridgeErrorBody(
              code: 'events.write_unconfirmed',
              message: 'fixture refusal',
              retryable: false,
            )
          : null,
      payload: payload,
    ),
  );
  Future<void> close() async {
    await subscription.cancel();
    await session.close();
    await host.close();
  }
}

Widget eventMotionApp(
  EventMotionBridge bridge,
  InteractionSuite suite, {

  bool reduce = false,
  bool light = false,
  bool themeOnly = false,
  double scale = 1,
  Locale locale = const Locale('zh', 'CN'),
}) {
  final content = Column(
    children: [
      Expanded(child: EventSharingTestWorkspace(session: bridge.session)),
    ],
  );
  final body = content;
  final base = scopedApp(
    Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: SizedBox.expand(child: body),
      ),
    ),
    suite,
    reduce: reduce,
    light: light,
    locale: locale,
  ) as MaterialApp;
  return themeOnly
      ? MaterialApp(
          theme: base.theme,
          themeAnimationDuration: Duration.zero,
          locale: base.locale,
          supportedLocales: base.supportedLocales,
          localizationsDelegates: base.localizationsDelegates,
          home: base.home,
        )
      : base;
}

EventSharingController eventMotionController(WidgetTester t) {
  final dynamic state = t.state(find.byType(EventSharingTestWorkspace));
  return state.controller as EventSharingController;
}

Future<EventSharingController> eventMotionReady(
  WidgetTester t,
  EventMotionBridge bridge,
) async {
  await eventMotionFrames(t, count: 2);
  expect(bridge.reads, hasLength(1));
  await bridge.reply(bridge.reads.single, bridge.snapshot());
  await eventMotionFrames(t, count: 2);
  expect(bridge.directories, hasLength(1));
  await bridge.reply(bridge.directories.single, bridge.directory());
  await eventMotionFrames(t);
  final controller = eventMotionController(t);
  expect(controller.canEdit, isTrue);
  return controller;
}

Finder eventMotionControl(String scope, String control) {
  final master = control == 'master';
  final row = master ? 'audience-events-enabled' : 'field-$control';
  return find.descendant(
    of: find.byKey(Key('privacy-scope-event-$scope-$row')),
    matching: find.byType(master ? StarBridgeSwitch : StarBridgeCheckboxTile),
  );
}

Future<void> eventMotionActivate(
  WidgetTester t,
  Finder target,
  String source,
) async {
  await t.ensureVisible(target);
  await t.pump();
  if (source == 'pointer') {
    await t.tap(target);
  } else if (source == 'keyboard') {
    final widget = t.widget(target);
    if (widget is StarBridgeCheckboxTile) {
      final control = t.widget(
        find
            .descendant(
              of: target,
              matching: find.byWidgetPredicate(
                (w) => w is Checkbox || w is SuiteCheckbox,
              ),
            )
            .first,
      );
      final focus = switch (control) {
        Checkbox value => value.focusNode!,
        SuiteCheckbox value => value.focusNode!,
        _ => throw StateError('Missing event field checkbox'),
      };
      focus.requestFocus();
    } else {
      t
          .widget<SuitePressable>(
            find
                .descendant(of: target, matching: find.byType(SuitePressable))
                .first,
          )
          .focusNode!
          .requestFocus();
    }
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    final nodes = <SemanticsNode>[];
    void visit(SemanticsNode node) {
      if (node.getSemanticsData().hasAction(SemanticsAction.tap)) {
        nodes.add(node);
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(t.getSemantics(target));
    expect(
      nodes,
      hasLength(1),
      reason: 'Activate this scope, not another identical label.',
    );
    t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
      nodes.single.id,
      SemanticsAction.tap,
    );
  }
  await t.pump();
}

Key? _waitKey(WidgetTester t) => eventMotionController(t).changes.busy
    ? t.widget(find.byKey(const Key('event-sharing-status')).first).key
    : t.widget(find.byType(HelpSupportWaiting)).key;

void _waiting(WidgetTester t, InteractionSource source, {bool reduce = false}) {
  if (eventMotionController(t).changes.busy) {
    final status = find.byKey(const Key('event-sharing-status')).first;
    final strings = AppStrings.of(t.element(status));
    expect(t.widget<Text>(status).data, strings.text('privacy.local.saving'));
    expect(find.byType(HelpSupportWaiting), findsNothing);
    return;
  }
  final wait = find.byType(HelpSupportWaiting);
  expect(wait, findsOneWidget);
  final widget = t.widget<HelpSupportWaiting>(wait);
  expect(widget.source, source);
  final strings = AppStrings.of(t.element(wait));
  expect(
    widget.label,
    contains(strings.text('settings.privacy.events.pending')),
  );
  expect(widget.label, isNot(contains(strings.text('privacy.local.saving'))));
  expect(find.byType(LinearProgressIndicator), findsNothing);
  expect(
    find.byType(SuiteProgressBar),
    reduce || source == InteractionSource.keyboard
        ? findsNothing
        : findsOneWidget,
  );
}

Future<void> eventMotionClose(WidgetTester t, EventMotionBridge bridge) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.runAsync(bridge.close);
}

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    testWidgets(
      '$suite actual event page initial read and directory retain approved neutral waiting',
      (t) async {
        size(t, const Size(1000, 900));
        final bridge = EventMotionBridge();
        try {
          await t.pumpWidget(eventMotionApp(bridge, suite));
          await eventMotionFrames(t, count: 2);
          expect(bridge.reads, hasLength(1));
          expect(find.byType(HelpSupportWaiting), findsOneWidget);
          expect(find.byType(LinearProgressIndicator), findsNothing);
          await bridge.reply(bridge.reads.single, bridge.snapshot());
          await eventMotionFrames(t, count: 2);
          expect(bridge.directories, hasLength(1));
          expect(find.byType(HelpSupportWaiting), findsOneWidget);
          await bridge.reply(bridge.directories.single, bridge.directory());
          await eventMotionFrames(t);
          expect(find.byType(HelpSupportWaiting), findsNothing);
          expect(bridge.saves, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          await t.runAsync(bridge.close);
        }
      },
      timeout: _timeout,
    );

    for (final control in ['master', 'life']) {
      for (final source in ['pointer', 'keyboard', 'reader']) {
        testWidgets(
          '$suite $control $source preserves CAS scopes and receipt while real control is pending',
          (t) async {
            final semantics = t.ensureSemantics();
            final bridge = EventMotionBridge();
            try {
              size(t, const Size(1000, 900));
              await t.pumpWidget(eventMotionApp(bridge, suite));
              final controller = await eventMotionReady(t, bridge);
              final before = controller.snapshot;
              final target = eventMotionControl('room', control);
              await eventMotionActivate(t, target, source);
              await eventMotionFrames(t, count: 2);
              _waiting(
                t,
                source == 'pointer'
                    ? InteractionSource.pointer
                    : InteractionSource.keyboard,
              );
              expect(controller.snapshot, same(before));
              expect(controller.busy, isTrue);
              expect(controller.canEdit, isFalse);
              expect(
                controller.choice(null),
                const EventSharingChoice(enabled: true, selectedTypes: 47),
              );
              expect(bridge.saves, hasLength(1));
              final request = bridge.saves.single;
              expect(
                request.payload.keys,
                unorderedEquals([
                  'schemaVersion',
                  'expectedRevision',
                  'operationId',
                  'publicationEnabled',
                  'settings',
                  'basisRevision',
                ]),
              );
              expect(request.payload['expectedRevision'], 1);
              expect(request.payload['basisRevision'], 1);
              expect(
                request.payload['operationId'],
                matches(RegExp(r'^[0-9a-f]{32}$')),
              );
              expect(request.payload['publicationEnabled'], isTrue);
              final settings = request.payload['settings'] as Map;
              expect(settings['room'], {
                'enabled': control != 'master',
                'selectedTypes': control == 'master' ? 47 : 15,
              });
              final communities = settings['communities'] as List;
              expect(communities, [
                for (final code in ['A', 'B'])
                  {
                    'code': code,
                    'joinedAt': EventMotionBridge.joined,
                    'choice': {'enabled': true, 'selectedTypes': 47},
                  },
              ]);
              if (control == 'master') {
                expect(t.widget<StarBridgeSwitch>(target).onChanged, isNotNull);
              } else {
                expect(
                  t.widget<StarBridgeCheckboxTile>(target).onChanged,
                  isNotNull,
                );
              }
              await bridge.reply(request, bridge.snapshot(save: request));
              await eventMotionFrames(t);
              expect(controller.snapshot!['revision'], 2);
              expect(controller.snapshot!['appliedAt'], '2026-10-16T00:00:00Z');
              expect(controller.choice(null).enabled, control != 'master');
              expect(
                controller.choice(null).selectedTypes,
                control == 'master' ? 47 : 15,
              );
              expect(controller.canEdit, isTrue);
              expect(find.byType(HelpSupportWaiting), findsNothing);
              expect(bridge.reads, hasLength(1));
              expect(t.takeException(), isNull);
            } finally {
              await eventMotionClose(t, bridge);
              semantics.dispose();
            }
          },
          timeout: _timeout,
        );
      }
    }

    testWidgets(
      '$suite pointer community gesture saves immediately with its own source',
      (t) async {
        final bridge = EventMotionBridge();

        try {
          size(t, const Size(1000, 900));
          await t.pumpWidget(eventMotionApp(bridge, suite));
          final controller = await eventMotionReady(t, bridge);
          await eventMotionActivate(
            t,
            eventMotionControl('B', 'life'),
            'pointer',
          );
          await eventMotionFrames(t, count: 2);
          expect(find.byKey(const Key('3dv-draft-save')), findsNothing);
          expect(controller.changes.busy, isTrue);
          expect(controller.choice('B').selectedTypes, 47);
          _waiting(t, InteractionSource.pointer);
          expect(bridge.saves, hasLength(1));
          final request = bridge.saves.single;
          final rows =
              (request.payload['settings'] as Map)['communities'] as List;
          expect(rows[1]['joinedAt'], EventMotionBridge.joined);
          expect(rows[1]['choice'], {'enabled': true, 'selectedTypes': 15});
          expect(rows[0]['choice'], {'enabled': true, 'selectedTypes': 47});
          await bridge.reply(request, bridge.snapshot(save: request));
          await eventMotionFrames(t);
          expect(controller.choice('B').selectedTypes, 15);
          expect(find.byType(HelpSupportWaiting), findsNothing);
          expect(t.takeException(), isNull);
        } finally {
          await eventMotionClose(t, bridge);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite same-frame request admission keeps first source and new busy phase',
      (t) async {
        final bridge = EventMotionBridge();
        try {
          size(t, const Size(1000, 900));
          await t.pumpWidget(eventMotionApp(bridge, suite));
          final controller = await eventMotionReady(t, bridge);
          Key? previous;
          for (final source in [
            InteractionSource.keyboard,
            InteractionSource.pointer,
          ]) {
            final index = bridge.saves.length;
            final accepted = runStarBridgeActivation<bool>(
              source,
              () => controller.saveChoices({
                null: EventSharingChoice(
                  enabled: index != 0,
                  selectedTypes: 47,
                ),
              }),
            );
            final rejected = await runStarBridgeActivation<bool>(
              source == InteractionSource.keyboard
                  ? InteractionSource.pointer
                  : InteractionSource.keyboard,
              () => controller.saveChoices({
                null: const EventSharingChoice(enabled: true, selectedTypes: 1),
              }),
            );
            expect(rejected, isFalse);
            await eventMotionFrames(t, count: 2);
            expect(bridge.saves, hasLength(index + 1));
            _waiting(t, source);
            final key = _waitKey(t);
            if (previous != null) expect(key, isNot(previous));
            previous = key;
            await bridge.reply(
              bridge.saves[index],
              bridge.snapshot(save: bridge.saves[index]),
            );
            expect(await accepted, isTrue);
            await eventMotionFrames(t);
            expect(find.byType(HelpSupportWaiting), findsNothing);
          }
          expect(bridge.saves, hasLength(2));
          expect(bridge.reads, hasLength(1));
          expect(t.takeException(), isNull);
        } finally {
          await eventMotionClose(t, bridge);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite live reduce keeps owner pending and source but stops wait decoration',
      (t) async {
        final bridge = EventMotionBridge();
        try {
          size(t, const Size(1000, 900));
          await t.pumpWidget(eventMotionApp(bridge, suite));
          final controller = await eventMotionReady(t, bridge);
          await eventMotionActivate(
            t,
            eventMotionControl('B', 'life'),
            'pointer',
          );
          await eventMotionFrames(t, count: 2);
          _waiting(t, InteractionSource.pointer);
          final key = _waitKey(t);
          await t.pumpWidget(eventMotionApp(bridge, suite, reduce: true));
          await t.pump(const Duration(milliseconds: 16));
          _waiting(t, InteractionSource.pointer, reduce: true);
          expect(_waitKey(t), key);
          expect(controller.busy, isTrue);
          expect(controller.choice('B').selectedTypes, 47);
          expect(bridge.saves, hasLength(1));
          await bridge.reply(
            bridge.saves.single,
            bridge.snapshot(save: bridge.saves.single),
          );
          await eventMotionFrames(t);
          expect(controller.choice('B').selectedTypes, 15);
          expect(find.byType(HelpSupportWaiting), findsNothing);
          expect(t.takeException(), isNull);
        } finally {
          await eventMotionClose(t, bridge);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite periodic read retains original busy disabling and neutral programmatic wait',
      (t) async {
        final bridge = EventMotionBridge();
        try {
          size(t, const Size(1000, 900));
          await t.pumpWidget(eventMotionApp(bridge, suite));
          final controller = await eventMotionReady(t, bridge);
          final before = controller.snapshot;
          await t.pump(const Duration(seconds: 15));
          await eventMotionFrames(t, count: 2);
          expect(bridge.reads, hasLength(2));
          expect(controller.busy, isTrue);
          expect(controller.canEdit, isFalse);
          expect(controller.snapshot, same(before));
          _waiting(t, InteractionSource.programmatic);
          expect(
            t
                .widget<StarBridgeCheckboxTile>(eventMotionControl('B', 'life'))
                .onChanged,
            isNull,
          );
          await bridge.reply(bridge.reads.last, bridge.snapshot());
          await eventMotionFrames(t, count: 2);
          expect(bridge.directories, hasLength(2));
          _waiting(t, InteractionSource.programmatic);
          await bridge.reply(bridge.directories.last, bridge.directory());
          await eventMotionFrames(t);
          expect(controller.canEdit, isTrue);
          expect(bridge.saves, isEmpty);
          expect(find.byType(HelpSupportWaiting), findsNothing);
          expect(t.takeException(), isNull);
        } finally {
          await eventMotionClose(t, bridge);
        }
      },
      timeout: _timeout,
    );

    testWidgets(
      '$suite refused save leaves original receipt and explicit keyboard refresh owns new wait',
      (t) async {
        final bridge = EventMotionBridge();
        try {
          size(t, const Size(1000, 900));
          await t.pumpWidget(eventMotionApp(bridge, suite));
          final controller = await eventMotionReady(t, bridge);
          final before = controller.snapshot;
          await eventMotionActivate(
            t,
            eventMotionControl('B', 'life'),
            'pointer',
          );
          await eventMotionFrames(t, count: 2);
          await bridge.reply(bridge.saves.single, const {}, failed: true);
          await eventMotionFrames(t);
          expect(controller.snapshot, same(before));
          expect(controller.error, 'events.write_unconfirmed');
          expect(controller.canEdit, isFalse);
          expect(find.byType(HelpSupportWaiting), findsNothing);
          final strings = AppStrings.of(
            t.element(find.byType(EventSharingTestWorkspace)),
          );
          expect(
            find.text(strings.text('settings.privacy.events.unavailable')),
            findsWidgets,
          );
          final refresh = runStarBridgeActivation<void>(
            InteractionSource.keyboard,
            controller.refresh,
          );
          await eventMotionFrames(t, count: 2);
          _waiting(t, InteractionSource.keyboard);
          expect(bridge.saves, hasLength(1));
          await bridge.reply(bridge.reads.last, bridge.snapshot());
          await eventMotionFrames(t, count: 2);
          await bridge.reply(bridge.directories.last, bridge.directory());
          await refresh;
          await eventMotionFrames(t);
          expect(controller.error, isNull);
          expect(controller.choice('B').selectedTypes, 47);
          expect(controller.canEdit, isTrue);
          expect(bridge.saves, hasLength(1));
          expect(t.takeException(), isNull);
        } finally {
          await eventMotionClose(t, bridge);
        }
      },
      timeout: _timeout,
    );
  }
}
