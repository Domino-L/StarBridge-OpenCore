import 'dart:convert';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';

// Solid blue RGB, 60 x 23 (the same aspect ratio as a 2400 x 920 promo).
Uint8List solidPng() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAADwAAAAXCAIAAADY9bvQAAAANElEQVR4nO3OAQ0A'
  'MAgDMExh7uKu7TI+SJMKaPW549T3gXQwaWnpANLS0gGkpaUDSEtvSz/w/6/+Vm84'
  'VAAAAABJRU5ErkJggg==',
);

/// Keep installed artwork for captures. Only substitute missing test images.
class TestArtBundle extends CachingAssetBundle {
  TestArtBundle(this._images, {AssetBundle? source})
    : _source = source ?? rootBundle;

  final Set<String> _images;
  final AssetBundle _source;

  @override
  Future<ByteData> load(String key) async {
    try {
      return await _source.load(key);
    } on FlutterError {
      if (!_images.any(key.startsWith)) rethrow;
      return ByteData.sublistView(solidPng());
    }
  }
}
