import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle;

import '../web/web_fetch.dart';

/// The largest GeoIP file as the site sends it, and unpacked.
const int _maxPacked = 4 * 1024 * 1024, _maxUnpacked = 16 * 1024 * 1024;

/// The unpacked GeoIP database of the site; null when it cannot be had.
Future<Uint8List?> readGeoDatabase({AssetBundle? bundle, String? baseDir}) async {
  final b = await fetchAsset('geoip.rgeo.gz', maxBytes: _maxPacked);
  // some hosts send a .gz file with a content encoding: then the browser unpacked it already
  final packed = b != null && b.length > 2 && b[0] == 0x1F && b[1] == 0x8B;
  return packed ? webGunzip(b, maxBytes: _maxUnpacked) : b;
}

Future<Uint8List?> readFlagsMeta({AssetBundle? bundle, String? baseDir}) => fetchAsset('flags_atlas.json');

Future<Uint8List?> readFlagsAtlas({AssetBundle? bundle, String? baseDir}) => fetchAsset('flags_atlas.png');
