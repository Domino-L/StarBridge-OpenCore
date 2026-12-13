import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'remote_image_cache_policy.dart';
import 'remote_image_transfer_metrics.dart';
import 'remote_image_uri.dart';

/// One anonymous HTTP image read. Redirects are followed by hand (at most
/// five) so a validator is only sent to the resource it belongs to.
final class RemoteImageHttpRead {
  RemoteImageHttpRead({
    required this.requests,
    required this.current,
    required this.cancelTransport,
  });

  final Set<HttpClientRequest> requests;
  final bool Function() current;
  final void Function() cancelTransport;
  HttpClientRequest? request;
  RemoteImageTransferMetrics? measurement;
  bool reusable = false;

  Future<RemoteImageFetch?> run(
    HttpClient client,
    Uri uri, {
    required int limit,
    required bool redirects,
    Uint8List? storedBytes,
    String? validator,
    String? validatorTarget,
    RemoteImageCachePolicy? previousPolicy,
  }) async {
    Future<bool> discard(Stream<List<int>> response) async {
      request?.abort();
      try {
        await response.listen(null).cancel();
        return true;
      } on Object {
        cancelTransport();
        return false;
      }
    }

    var target = uri;
    RemoteImageCachePolicy? chain;
    for (var hop = 0; hop <= 5; hop++) {
      if (!current()) return null;
      // Retain only a fingerprint, not redirected URLs or signed parameters.
      final targetKey = sha256
          .convert(utf8.encode(target.toString()))
          .toString();
      final validate = validator != null && validatorTarget == targetKey;
      measurement?.finish();
      measurement = RemoteImageTransferMetrics.start(hop);
      final sent = request = await client.getUrl(target);
      if (!current()) {
        sent.abort();
        return null;
      }
      requests.add(sent);
      // An automatic redirect can forward an ETag to a different resource.
      sent.followRedirects = false;
      if (validate) {
        sent.headers.set(HttpHeaders.ifNoneMatchHeader, validator);
      }
      final response = await sent.close();
      final body = measurement?.observe(response) ?? response;
      if (!current()) return null;
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final location = singleImageHeader(
          response.headers,
          HttpHeaders.locationHeader,
          2048,
        );
        chain = RemoteImageCachePolicy.read(response.headers).restrict(chain);
        final drained = await discard(body);
        requests.remove(sent);
        if (!drained || !redirects || hop == 5 || location == null) {
          return null;
        }
        final next = remoteImageUri(target.resolve(location).toString());
        if (next == null) return null;
        target = next;
        continue;
      }
      if (response.statusCode == HttpStatus.notModified) {
        if (!validate || storedBytes == null) {
          return null;
        }
        final etag = imageEtag(response.headers);
        if (etag != null &&
            opaqueImageEtag(etag) != opaqueImageEtag(validator)) {
          return null;
        }
        // A validated304 has no body. Consume its stream before returning
        // the client to the idle pool; otherwise a healthy revalidation
        // would lose connection reuse or retain an unread response.
        await for (final chunk in body) {
          if (!current() || chunk.isNotEmpty) return null;
        }
        if (!current()) return null;
        reusable = true;
        return RemoteImageFetch(
          storedBytes,
          etag ?? validator,
          RemoteImageCachePolicy.read(
            response.headers,
            previous: previousPolicy,
          ).restrict(chain),
          response.headers,
          validatorTarget: targetKey,
          redirected: hop > 0,
        );
      }
      if (const {401, 403, 404, 410}.contains(response.statusCode)) {
        final result = RemoteImageFetch.denied(
          RemoteImageCachePolicy.read(response.headers).restrict(chain),
          response.headers,
          redirected: hop > 0,
        );
        await discard(body);
        return result;
      }
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > limit) {
        await discard(body);
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body) {
        if (!current() || bytes.length + chunk.length > limit) {
          sent.abort();
          return null;
        }
        bytes.add(chunk);
      }
      if (!current() || bytes.isEmpty) return null;
      reusable = true;
      return RemoteImageFetch(
        bytes.takeBytes(),
        imageEtag(response.headers),
        RemoteImageCachePolicy.read(response.headers).restrict(chain),
        response.headers,
        validatorTarget: targetKey,
        redirected: hop > 0,
      );
    }
    return null;
  }

  /// Same order as before the split: drop the request, let the caller return
  /// the connection and transport records, then end the measurement.
  void finish(void Function() releaseTransport) {
    final sent = request;
    if (sent != null) requests.remove(sent);
    releaseTransport();
    measurement?.finish();
  }
}
