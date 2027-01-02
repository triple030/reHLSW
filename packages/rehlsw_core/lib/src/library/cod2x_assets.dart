/// Pinned official CoD2x v1.4.6.8 client overlay asset from GitHub Releases (`callofduty2x/CoD2x`).
/// Pure definitions and selective zip extraction only (no `dart:io`, no network, never extracts proprietary Miles DLL).
library;

import 'dart:typed_data';

import '../common/sha256.dart';
import 'library_download.dart' show BoundedInflate, ReleaseAsset, ZipEntry, zipDirectory, zipRead;

/// Pinned CoD2x release tag and version string.
const String cod2xPinnedTag = 'v1.4.6.8';
const String cod2xPinnedVersion = '1.4.6.8';

/// Official CoD2x GitHub Releases zip URL, size, and SHA-256.
const String cod2xZipFileName = 'CoD2x_1.4.6.8_windows.zip';
const String cod2xZipUrl = 'https://github.com/callofduty2x/CoD2x/releases/download/$cod2xPinnedTag/$cod2xZipFileName';
const int cod2xZipSize = 2577745;
const String cod2xZipSha256 = 'c33f52037e67eaa948746a93967d27d8c70ab58623abab48d07803600a6a8555';

/// Verified extracted CoD2x proxy `mss32.dll` size and SHA-256 inside [cod2xZipFileName].
const int cod2xPinnedMssSize = 6206990;
const String cod2xPinnedMssSha256 = 'b994ae0ee542490bb16f28a217c4914da7fdea413232d4e43d1e28ff46917cac';

/// Verified Stock Call of Duty 2 1.3 Miles Sound System `mss32.dll` size and SHA-256.
/// Used strictly to verify the user's OWN local stock Miles DLL before backing it up to `mss32_original.dll`.
const int cod2StockMilesSize = 370688;
const String cod2StockMilesSha256 = '7855b8fbae917cb8449f2d4361ab61b5ecec4df0a11130d797cb0aa99b4260ea';

/// Converts the pinned CoD2x release zip into a [ReleaseAsset] for `fetchToFile`.
ReleaseAsset cod2xReleaseAsset({
  String url = cod2xZipUrl,
  int size = cod2xZipSize,
  String sha256 = cod2xZipSha256,
  String tag = cod2xPinnedTag,
  String fileName = cod2xZipFileName,
}) =>
    ReleaseAsset(
      url: url,
      size: size,
      sha256: sha256,
      release: tag,
      name: fileName,
      page: 'https://github.com/callofduty2x/CoD2x/releases/tag/$tag',
    );

/// Extracts ONLY the verified CoD2x proxy `mss32.dll` from [zipBytes] using bounded zip inspection and inflation.
/// Never extracts `mss32_original.dll` or any other file from the archive.
/// Returns `(bytes, error)` where `error == null` on verified success.
(Uint8List?, String?) extractCod2xMssFromZip(
  Uint8List zipBytes,
  BoundedInflate inflate, {
  int expectedSize = cod2xPinnedMssSize,
  String expectedSha256 = cod2xPinnedMssSha256,
}) {
  const maxAllowedBytes = 16 * 1024 * 1024;
  if (expectedSize <= 0 || expectedSize > maxAllowedBytes) {
    return (null, 'Invalid CoD2x asset size expectation.');
  }
  final dir = zipDirectory(zipBytes, maxEntries: 64);
  if (dir == null || dir.isEmpty) {
    return (null, 'CoD2x archive is damaged.');
  }
  final matches = <ZipEntry>[];
  for (final entry in dir) {
    final norm = entry.name.replaceAll(r'\', '/').trim();
    if (norm.endsWith('/')) continue;
    if (norm.contains('..') || norm.startsWith('/') || norm.contains(':')) {
      return (null, 'CoD2x archive contains an unsafe path.');
    }
    if (norm.toLowerCase() == 'mss32.dll') {
      if (entry.isUnixSymlink) {
        return (null, 'CoD2x archive contains an unsupported link entry.');
      }
      matches.add(entry);
    }
  }
  if (matches.isEmpty) {
    return (null, 'mss32.dll is missing from the CoD2x archive.');
  }
  if (matches.length > 1) {
    return (null, 'CoD2x archive contains duplicate mss32.dll entries.');
  }
  final z = matches.single;
  if (z.size != expectedSize) {
    return (null, 'Extracted mss32.dll size does not match pinned CoD2x release.');
  }
  final out = zipRead(zipBytes, z, inflate, maxInMemory: maxAllowedBytes);
  if (out == null || out.length != expectedSize) {
    return (null, 'Failed to extract mss32.dll from the CoD2x archive.');
  }
  if (sha256Hex(out) != expectedSha256) {
    return (null, 'SHA-256 verification failed for extracted mss32.dll.');
  }
  return (out, null);
}
