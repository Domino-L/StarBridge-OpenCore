import 'dart:convert';
import 'dart:typed_data';

import 'bridge_client_session.dart';

bool isPublicImageSource(Uri uri) {
  if (uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.toString().contains('%')) {
    return false;
  }
  const mediaHosts = {
    'media.robertsspaceindustries.com',
    'cdn.robertsspaceindustries.com',
    'img.flowcld.com',
    'img.flowcld.xyz',
    'img.flowcld.top',
    'cdn.flowcld.com',
    'cdn.flowcld.xyz',
    'cdn.flowcld.top',
  };
  final rsiMedia =
      const {
        'robertsspaceindustries.com',
        'www.robertsspaceindustries.com',
      }.contains(uri.host) &&
      uri.path.startsWith('/media/');
  return (mediaHosts.contains(uri.host) || rsiMedia) &&
      RegExp(
        r'\.(png|jpe?g|webp|gif|avif)$',
        caseSensitive: false,
      ).hasMatch(uri.path);
}

Future<Uint8List?> readPublicImage(
  BridgeClientSession session,
  Uri uri, {
  required int maxBytes,
  required bool followRedirects,
  required bool Function() current,
  required Set<BridgeRequestOperation> operations,
}) async {
  final bytes = BytesBuilder(copy: false);
  String? transfer;
  int? length;
  try {
    while (current()) {
      final operation = transfer == null
          ? session.beginRequest(
              'publicImages.open',
              payload: {
                'schemaVersion': 1,
                'source': uri.toString(),
                'maxBytes': maxBytes,
                'followRedirects': followRedirects,
              },
            )
          : session.beginRequest(
              'publicImages.read',
              payload: {
                'schemaVersion': 1,
                'transfer': transfer,
                'offset': bytes.length,
              },
            );
      final response = await (() async {
        operations.add(operation);
        try {
          return await operation.future;
        } finally {
          operations.remove(operation);
        }
      })();
      if (!current() || response.status != 'ok') return null;
      final body = response.payload;
      final id = body['transfer'];
      final count = body['length'];
      final chunk = body['chunk'];
      if (body['schemaVersion'] != 1 ||
          id is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
          (transfer != null && transfer != id) ||
          count is! int ||
          count <= 0 ||
          count > maxBytes ||
          (length != null && length != count) ||
          body['offset'] != bytes.length ||
          chunk is! String ||
          chunk.length > 349528) {
        return null;
      }
      final decoded = base64Decode(chunk);
      final remaining = count - bytes.length;
      if (decoded.length != (remaining < 262144 ? remaining : 262144)) {
        return null;
      }
      bytes.add(decoded);
      if (bytes.length == count) return bytes.takeBytes();
      transfer = id;
      length = count;
    }
  } on Object {
    return null;
  }
  return null;
}
