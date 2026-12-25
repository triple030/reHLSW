/// Compiles a DB-IP Country Lite CSV (or .csv.gz) or converts an existing RGEO (.rgeo / .rgeo.gz)
/// into RGEO v2 compressed data/geo/geoip.rgeo.gz.
///
/// Usage:
///   dart run tools/update_geoip.dart <input.csv[.gz]|input.rgeo[.gz]> [out.rgeo.gz]
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../packages/rehlsw_core/lib/src/geo/offline_geoip.dart';

const String _defaultOutput = 'data/geo/geoip.rgeo.gz';
const List<String> _spotCheckIps = <String>[
  '193.99.144.80',
  '8.8.8.8',
  '1.1.1.1',
  '185.40.76.38',
  '1.15.62.195',
  '127.0.0.1',
];

bool _hasRgeoMagic(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == OfflineGeoIp.magic[0] &&
    bytes[1] == OfflineGeoIp.magic[1] &&
    bytes[2] == OfflineGeoIp.magic[2] &&
    bytes[3] == OfflineGeoIp.magic[3];

void main(List<String> args) {
  if (args.isEmpty || args.contains('-h') || args.contains('--help')) {
    stderr.writeln('Usage: dart run tools/update_geoip.dart <input.csv[.gz]|input.rgeo[.gz]> [output.rgeo.gz]');
    exitCode = args.isEmpty ? 64 : 0;
    return;
  }

  final inputPath = args[0];
  final outputPath = args.length >= 2 ? args[1] : _defaultOutput;

  final inputFile = File(inputPath);
  if (!inputFile.existsSync()) {
    stderr.writeln('Input file not found: $inputPath');
    exitCode = 1;
    return;
  }

  final rawBytes = inputFile.readAsBytesSync();
  final isGzip = rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B;
  final payload = Uint8List.fromList(isGzip ? gzip.decode(rawBytes) : rawBytes);

  OfflineGeoIp? sourceDb;
  final Uint8List rgeoBytes;
  if (_hasRgeoMagic(payload)) {
    sourceDb = OfflineGeoIp.fromBytes(payload);
    rgeoBytes = OfflineGeoIp.encodeRanges(sourceDb.toRanges(), version: OfflineGeoIp.formatVersionV2);
  } else {
    final csvText = utf8.decode(payload, allowMalformed: true);
    rgeoBytes = OfflineGeoIp.encodeCsv(csvText, version: OfflineGeoIp.formatVersionV2);
  }

  final compressed = GZipCodec(level: ZLibOption.maxLevel).encode(rgeoBytes);

  final outFile = File(outputPath);
  outFile.parent.createSync(recursive: true);
  outFile.writeAsBytesSync(compressed, flush: true);

  // Verify round-trip decoding and measure load time directly from the written archive.
  final diskBytes = outFile.readAsBytesSync();
  final gunzipSw = Stopwatch()..start();
  final decoded = Uint8List.fromList(gzip.decode(diskBytes));
  gunzipSw.stop();
  final parseSw = Stopwatch()..start();
  final db = OfflineGeoIp.fromBytes(decoded);
  parseSw.stop();

  if (sourceDb != null) {
    final oldRanges = sourceDb.toRanges();
    final newRanges = db.toRanges();
    if (oldRanges.length != newRanges.length) {
      stderr.writeln('Mismatch: source had ${oldRanges.length} ranges, output has ${newRanges.length}.');
      exitCode = 2;
      return;
    }
    for (var i = 0; i < oldRanges.length; i++) {
      if (oldRanges[i] != newRanges[i]) {
        stderr.writeln('Mismatch at range $i: ${oldRanges[i]} != ${newRanges[i]}');
        exitCode = 2;
        return;
      }
    }
    stdout.writeln('Verified exact range identity across all ${newRanges.length} ranges (v${sourceDb.version} -> v${db.version}).');
  }

  final rawKb = (rgeoBytes.length / 1024).toStringAsFixed(1);
  final gzKb = (compressed.length / 1024).toStringAsFixed(1);
  final parseMs = (parseSw.elapsedMicroseconds / 1000.0).toStringAsFixed(2);
  final gunzipMs = (gunzipSw.elapsedMicroseconds / 1000.0).toStringAsFixed(2);
  stdout.writeln('Wrote $outputPath (RGEO v${db.version})');
  stdout.writeln('Ranges: ${db.recordCount} | Raw: $rawKb KB (${rgeoBytes.length} B) | GZip: $gzKb KB (${compressed.length} B)');
  stdout.writeln('Load time: parse=${parseMs} ms | gunzip=${gunzipMs} ms');
  stdout.writeln('Spot checks:');
  for (final ip in _spotCheckIps) {
    final loc = db.lookup(ip);
    stdout.writeln('  $ip -> ${loc ?? 'null'}');
  }
}
