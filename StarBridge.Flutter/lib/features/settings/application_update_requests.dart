import '../../platform/bridge/bridge_client_session.dart';

final _announcedVersions = Expando<Set<String>>();
Set<String> applicationUpdateShownVersions(BridgeClientSession session) =>
    _announcedVersions[session] ??= <String>{};

typedef ApplicationUpdateRead = Future<Map<String, dynamic>> Function();
typedef ApplicationUpdatePrepare = Future<Map<String, dynamic>> Function(
  String version,
);
