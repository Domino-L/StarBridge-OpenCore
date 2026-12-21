import '../../platform/bridge/bridge_client_session.dart';

abstract interface class AutomaticUpdatePort {
  Future<bool> readEnabled();
  Future<bool> setEnabled(bool value);
  Future<SilentUpdateNotice?> readNotice();
  Future<void> markSeen(String id);
}

final class SilentUpdateNotice {
  const SilentUpdateNotice(
    this.id,
    this.kind,
    this.fromVersion,
    this.toVersion,
  );
  final String id, kind, fromVersion, toVersion;

  static SilentUpdateNotice? parse(Object? data) {
    if (data == null) return null;
    if (data is! Map ||
        data['id'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(data['id'] as String) ||
        !const ['updated', 'rollback'].contains(data['kind'])) {
      throw const FormatException('Invalid update notice');
    }
    for (final key in ['fromVersion', 'toVersion']) {
      final version = data[key];
      if (version is! String ||
          version.length > 64 ||
          !RegExp(r'^\d+\.\d+\.\d+(\.\d+)?$').hasMatch(version)) {
        throw const FormatException('Invalid update version');
      }
    }
    return SilentUpdateNotice(
      data['id'] as String,
      data['kind'] as String,
      data['fromVersion'] as String,
      data['toVersion'] as String,
    );
  }
}

final class BridgeAutomaticUpdates implements AutomaticUpdatePort {
  BridgeAutomaticUpdates(this.session);
  final BridgeClientSession? session;

  Future<Map<String, dynamic>> _request(
    String name, [
    Map<String, dynamic> fields = const {},
  ]) async {
    final host = session;
    if (host == null || !host.hostCapabilities.contains(name)) {
      throw StateError('Updates unavailable');
    }
    final generation = host.activeGeneration;
    final response = await host.request(
      name,
      payload: {'schemaVersion': 1, ...fields},
    );
    if (generation != host.activeGeneration ||
        response.payload['schemaVersion'] != 1) {
      throw const FormatException('Stale update response');
    }
    return response.payload;
  }

  bool _enabled(Map<String, dynamic> value) {
    if (value['enabled'] is! bool) {
      throw const FormatException('Invalid update preference');
    }
    return value['enabled'] as bool;
  }

  @override
  Future<bool> readEnabled() async =>
      _enabled(await _request('applicationUpdates.autoState'));
  @override
  Future<bool> setEnabled(bool value) async => _enabled(
    await _request('applicationUpdates.setAutoPreferences', {'enabled': value}),
  );
  @override
  Future<SilentUpdateNotice?> readNotice() async => SilentUpdateNotice.parse(
    (await _request('applicationUpdates.silentNotice.read'))['notice'],
  );
  @override
  Future<void> markSeen(String id) async {
    await _request('applicationUpdates.silentNotice.seen', {'id': id});
  }
}
