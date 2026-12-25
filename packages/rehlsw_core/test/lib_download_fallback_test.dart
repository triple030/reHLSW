import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Uint8List _pattern(int len) {
  final out = Uint8List(len);
  for (var i = 0; i < len; i++) {
    out[i] = (i * 131 + 17) & 0xff;
  }
  return out;
}

/// What a range other than the first one gets.
enum _Bad { none, status200, status416, status403, wrongRange, shortBody, status500 }

class _Net implements DownloadTransport {
  _Net(this.payload, this.bad, this.badFrom);
  final Uint8List payload;
  final _Bad bad;
  final int badFrom;
  final requests = <String?>[];
  Directory? watch;
  List<String> dirAtPlain = const [];

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final range = headers['range'];
    requests.add(range);
    if (range == null && watch != null) dirAtPlain = [for (final e in watch!.listSync()) e.path.split(Platform.pathSeparator).last];
    if (range == null) return _slice(0, payload.length - 1, 200, null);
    final m = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
    final from = int.parse(m.group(1)!), to = int.parse(m.group(2)!);
    if (from > 0 && from >= badFrom) {
      switch (bad) {
        case _Bad.status200:
          return _slice(0, payload.length - 1, 200, null);
        case _Bad.status416:
          return DownloadResponse(416, const {}, const Stream<List<int>>.empty());
        case _Bad.status403:
          return DownloadResponse(403, const {}, const Stream<List<int>>.empty());
        case _Bad.status500:
          return DownloadResponse(500, const {}, const Stream<List<int>>.empty());
        case _Bad.wrongRange:
          return _slice(from, to, 206, 'bytes 0-${to - from}/${payload.length}');
        case _Bad.shortBody:
          final r = _slice(from, to - 100, 206, 'bytes $from-$to/${payload.length}');
          return DownloadResponse(206, {...r.headers, 'content-length': '${to - from + 1}'}, r.body);
        case _Bad.none:
          break;
      }
    }
    return _slice(from, to, 206, 'bytes $from-$to/${payload.length}');
  }

  DownloadResponse _slice(int from, int to, int status, String? contentRange) {
    final b = Uint8List.sublistView(payload, from, to + 1);
    return DownloadResponse(
      status,
      {'content-length': '${b.length}', if (contentRange != null) 'content-range': contentRange},
      Stream<List<int>>.fromIterable([for (var o = 0; o < b.length; o += 256 * 1024) Uint8List.sublistView(b, o, o + 256 * 1024 > b.length ? b.length : o + 256 * 1024)]),
    );
  }
}

List<String> dirAtPlainOf(_Net n) => n.dirAtPlain;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw_l2dl_'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  for (final bad in [_Bad.status200, _Bad.status416, _Bad.status403, _Bad.wrongRange, _Bad.shortBody]) {
    test('08 G29: a part the server refuses (${bad.name}) falls back to one plain stream', () async {
      final size = parallelDownloadMinBytes + 1001;
      final payload = _pattern(size);
      final net = _Net(payload, bad, size ~/ 4 * 2)..watch = tmp;
      final out = '${tmp.path}${Platform.pathSeparator}big.bin';
      final asset = ReleaseAsset(url: 'https://cdn.test/big.bin', size: size, sha256: sha256Hex(payload), name: 'big.bin');
      final seen = <int>[];
      final check = await fetchToFile(Downloader(net), asset, const IoLibFs(), out, progress: seen.add);
      expect(check, 'SHA-256');
      expect(dirAtPlainOf(net), isNot(contains(anyOf('big.bin.part.1', 'big.bin.part.2', 'big.bin.part.3'))), reason: 'parts of the first try are gone before the plain stream');
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
      }
      expect(seen.every((x) => x <= size), isTrue);
      expect(seen.last, size);
      expect(sha256Hex(File(out).readAsBytesSync()), sha256Hex(payload));
      expect(net.requests.last, isNull, reason: 'the last request is the plain one');
      expect(Directory(tmp.path).listSync().map((e) => e.path).toList(), [out]);
    });
  }

  test('08 G29: a 500 on a part still fails and leaves nothing', () async {
    final size = parallelDownloadMinBytes + 1001;
    final payload = _pattern(size);
    final net = _Net(payload, _Bad.status500, size ~/ 4 * 2);
    final out = '${tmp.path}${Platform.pathSeparator}big.bin';
    final asset = ReleaseAsset(url: 'https://cdn.test/big.bin', size: size, sha256: sha256Hex(payload), name: 'big.bin');
    await expectLater(fetchToFile(Downloader(net), asset, const IoLibFs(), out), throwsA(isA<DownloadRefused>()));
    expect(Directory(tmp.path).listSync(), isEmpty);
  });

  test('08 G29: a cancel during the parallel parts never starts the plain stream', () async {
    final size = parallelDownloadMinBytes + 1001;
    final payload = _pattern(size);
    final net = _Net(payload, _Bad.status416, size ~/ 4 * 2);
    final cancel = Completer<void>()..complete();
    final out = '${tmp.path}${Platform.pathSeparator}big.bin';
    final asset = ReleaseAsset(url: 'https://cdn.test/big.bin', size: size, sha256: sha256Hex(payload), name: 'big.bin');
    await expectLater(
      fetchToFile(Downloader(net), asset, const IoLibFs(), out, cancel: cancel.future),
      throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
    );
    expect(net.requests.where((r) => r == null), isEmpty);
    expect(Directory(tmp.path).listSync(), isEmpty);
  });
}
