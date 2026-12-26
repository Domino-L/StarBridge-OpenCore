import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

// Written by the Host test "Wallpaper manifest without a verified manifest
// omits result on the wire" from the real bridge serializer: null values are
// left out, so a `result: null` reply carries no `result` key (user 11-23).
const _fixture =
    'test/features/personal_profile/fixtures/wallpapers/'
    'bridge-manifest-without-result.json';

void main() {
  test('public automatic requests send only candidate IDs without an owner', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    final port = BridgeProfileWallpaperPacks(session);
    final incoming = pair.host.incoming.first;
    final sent = port.queueAutomatic('mixed', ['w54']);
    final request = await incoming;
    expect(request.name, 'wallpapers.downloadPack');
    expect(request.accountContext, isNull);
    expect(request.payload['reason'], 'automatic');
    expect(request.payload['imageIds'], ['w54']);
    await pair.host.send(BridgeEnvelope(
      protocolVersion: request.protocolVersion,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      status: 'ok',
      payload: const {'schemaVersion': 1},
    ));
    expect(await sent, isEmpty);
  });

  test('automatic reply reports the skipped subset', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(connection: pair.client, sessionGeneration: 1);
    addTearDown(session.close);
    final incoming = pair.host.incoming.first;
    final sent = BridgeProfileWallpaperPacks(session).queueAutomatic('mixed', ['w54', 'w06']);
    final request = await incoming;
    await pair.host.send(BridgeEnvelope(
      protocolVersion: request.protocolVersion,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      status: 'ok',
      payload: const {
        'schemaVersion': 1,
        'result': {'skipped': ['w06']},
      },
    ));
    expect(await sent, {'w06'});
  });

  test('manifest changes require schema 1 and no account context', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(connection: pair.client, sessionGeneration: 3);
    addTearDown(session.close);
    var changes = 0;
    final subscription = BridgeProfileWallpaperPacks(session).changes.listen((_) => changes++);
    addTearDown(subscription.cancel);
    var sequence = 0;
    Future<void> send(Map<String, Object?> payload, {BridgeAccountContext? owner}) async {
      await pair.host.send(BridgeEnvelope(
        protocolVersion: 1, messageType: 'event', name: 'wallpapers.manifestChanged',
        sessionGeneration: 3, sequence: ++sequence, payload: payload, accountContext: owner,
      ));
      await Future<void>.delayed(Duration.zero);
    }
    await send(const {});
    await send(const {'schemaVersion': 2});
    await send(const {'schemaVersion': 1}, owner: const BridgeAccountContext(
      environment: 'test', authority: 'test', subject: 'fixture'));
    expect(changes, 0);
    await send(const {'schemaVersion': 1});
    expect(changes, 1);
  });

  test('a manifest change invalidates wallpaper packs', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 3,
    );
    addTearDown(session.close);
    final changed = BridgeProfileWallpaperPacks(session).changes.first;

    await pair.host.send(
      const BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'wallpapers.manifestChanged',
        sessionGeneration: 3,
        sequence: 1,
        payload: {'schemaVersion': 1},
      ),
    );
    await changed.timeout(const Duration(seconds: 1));
  });

  test('a reply without a result key is a null result, not a failure', () async {
    final wire =
        (jsonDecode(File(_fixture).readAsStringSync()) as Map)
            .cast<String, Object?>();
    expect(wire.containsKey('result'), isFalse);
    final pair = InMemoryBridgeConnection.createPair();
    final names = <String>[];
    unawaited(
      pair.host.incoming.forEach((request) async {
        names.add(request.name);
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: request.protocolVersion,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: wire,
          ),
        );
      }),
    );
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    final port = BridgeProfileWallpaperPacks(session);

    // No verified manifest: an empty list, so the panel lists built-ins.
    expect(await port.packs(), isEmpty);
    // Commands answer with no result; success must not read as a failure.
    await port.downloadPack('p01');
    await port.deletePack('p01');
    await port.retry('w54');
    expect(names, [
      'wallpapers.manifest',
      'wallpapers.downloadPack',
      'wallpapers.deletePack',
      'wallpapers.retry',
    ]);
  });

  // User 11-24 (build112): the Host says when the build has no download
  // sites; that is not an empty catalog and not a read failure.
  test('a build without download sites is reported as not configured', () async {
    final wire =
        (jsonDecode(
                  File(
                    'test/features/personal_profile/fixtures/wallpapers/'
                    'bridge-manifest-unconfigured.json',
                  ).readAsStringSync(),
                )
                as Map)
            .cast<String, Object?>();
    expect(wire['remoteConfigured'], isFalse);
    final pair = InMemoryBridgeConnection.createPair();
    unawaited(
      pair.host.incoming.forEach((request) async {
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: request.protocolVersion,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: wire,
          ),
        );
      }),
    );
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    await expectLater(
      BridgeProfileWallpaperPacks(session).packs(),
      throwsA(isA<ProfileWallpaperPacksNotConfigured>()),
    );
  });

  test('a reply with another schema version still fails', () async {
    final pair = InMemoryBridgeConnection.createPair();
    unawaited(
      pair.host.incoming.forEach((request) async {
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: request.protocolVersion,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: const {'schemaVersion': 2},
          ),
        );
      }),
    );
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    await expectLater(
      BridgeProfileWallpaperPacks(session).packs(),
      throwsFormatException,
    );
  });
  // Hong Kong-only builds (11-28): settings carry the configured lines;
  // an older Host or a bad value means every line is offered.
  test('settings read the configured lines when the Host sends them', () async {
    Future<WallpaperSettings> read(Object? lines) async {
      final pair = InMemoryBridgeConnection.createPair();
      unawaited(
        pair.host.incoming.forEach((request) async {
          await pair.host.send(
            BridgeEnvelope(
              protocolVersion: request.protocolVersion,
              messageType: 'response',
              name: request.name,
              correlationId: request.correlationId,
              sessionGeneration: request.sessionGeneration,
              status: 'ok',
              payload: {
                'schemaVersion': 1,
                'result': {
                  'line': 'jp',
                  'autoDownloadUnlocked': true,
                  'lines': ?lines,
                },
              },
            ),
          );
        }),
      );
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      addTearDown(session.close);
      return BridgeProfileWallpaperPacks(session).settings();
    }

    final hkOnly = await read(['hk']);
    expect(hkOnly.saved, (line: 'jp', autoDownloadUnlocked: true));
    expect(hkOnly.lines, {'hk'});
    expect((await read(null)).lines, isNull, reason: 'older Host');
    expect((await read('hk')).lines, isNull, reason: 'bad value');
    expect((await read([1])).lines, isNull, reason: 'bad entries');
    expect((await read(<String>[])).lines, isEmpty);
  });
}
