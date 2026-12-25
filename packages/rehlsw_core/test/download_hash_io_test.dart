import 'dart:async';
import 'dart:convert';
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

String _streamSha256(List<int> data, List<int> cuts) {
  final h = Sha256Hasher();
  var off = 0;
  var ci = 0;
  while (off < data.length) {
    final step = cuts[ci % cuts.length];
    ci++;
    if (step == 0) {
      h.add(const <int>[]);
      continue;
    }
    final end = off + step > data.length ? data.length : off + step;
    if (data is Uint8List) {
      h.add(Uint8List.sublistView(data, off, end));
    } else {
      h.add(data.sublist(off, end));
    }
    off = end;
  }
  return hexOf(h.close());
}

String _streamMd5(List<int> data, List<int> cuts) {
  final h = Md5Hasher();
  var off = 0;
  var ci = 0;
  while (off < data.length) {
    final step = cuts[ci % cuts.length];
    ci++;
    if (step == 0) {
      h.add(const <int>[]);
      continue;
    }
    final end = off + step > data.length ? data.length : off + step;
    if (data is Uint8List) {
      h.add(Uint8List.sublistView(data, off, end));
    } else {
      h.add(data.sublist(off, end));
    }
    off = end;
  }
  return hexOf(h.close());
}

void main() {
  group('Sha256Hasher', () {
    test('matches FIPS 180-4 test vectors', () {
      expect(sha256Hex(const []), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(sha256Hex(utf8.encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(
        sha256Hex(utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
      expect(
        sha256Hex(utf8.encode('abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu')),
        'cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1',
      );
      final millionA = Uint8List(1000000)..fillRange(0, 1000000, 0x61);
      expect(sha256Hex(millionA), 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');
    });

    test('edge lengths, unaligned slices, non-Uint8List, and streaming splits match', () {
      const lengths = [0, 1, 55, 56, 63, 64, 65, 127, 128, 129, 1000];
      const cutPlans = [
        [1],
        [7, 0, 13, 64, 5],
        [63, 64, 65],
        [17, 131, 3, 257],
      ];
      for (final len in lengths) {
        final raw = _pattern(len);
        final expected = sha256Hex(raw);
        final asList = List<int>.from(raw);
        expect(sha256Hex(asList), expected, reason: 'plain List<int> len=$len');

        // Unaligned sublistView inside a larger buffer (offsets 1, 3, 5, 17).
        for (final pad in const [1, 3, 5, 17]) {
          final padded = Uint8List(pad + len + 7);
          padded.setRange(pad, pad + len, raw);
          final view = Uint8List.sublistView(padded, pad, pad + len);
          expect(sha256Hex(view), expected, reason: 'sublistView pad=$pad len=$len');
          expect(_streamSha256(view, const [11, 64, 3, 129]), expected, reason: 'stream sublistView pad=$pad len=$len');
        }

        for (final cuts in cutPlans) {
          expect(_streamSha256(raw, cuts), expected, reason: 'stream Uint8List len=$len cuts=$cuts');
          expect(_streamSha256(asList, cuts), expected, reason: 'stream List<int> len=$len cuts=$cuts');
        }
      }
    });

    test('throws StateError after close', () {
      final h = Sha256Hasher();
      h.add(const [1, 2, 3]);
      h.close();
      expect(() => h.add(const [4]), throwsStateError);
      expect(h.close, throwsStateError);
    });
  });

  group('Md5Hasher', () {
    test('matches RFC 1321 test vectors', () {
      expect(hexOf(md5(const [])), 'd41d8cd98f00b204e9800998ecf8427e');
      expect(hexOf(md5(utf8.encode('a'))), '0cc175b9c0f1b6a831c399e269772661');
      expect(hexOf(md5(utf8.encode('abc'))), '900150983cd24fb0d6963f7d28e17f72');
      expect(hexOf(md5(utf8.encode('message digest'))), 'f96b697d7cb7938d525a2f31aaf161d0');
      expect(hexOf(md5(utf8.encode('abcdefghijklmnopqrstuvwxyz'))), 'c3fcd3d76192e4007dfb496cca67e13b');
      expect(
        hexOf(md5(utf8.encode('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'))),
        'd174ab98d277d9f5a5611c2c9f419d9f',
      );
      expect(
        hexOf(md5(utf8.encode('12345678901234567890123456789012345678901234567890123456789012345678901234567890'))),
        '57edf4a22be3c955ac49da2e2107b67a',
      );
    });

    test('supports custom start words', () {
      const start = [0x11223344, 0x55667788, 0x99aabbcc, 0xddeeff00];
      final data = _pattern(200);
      final oneShot = hexOf(md5(data, start: start));
      final h = Md5Hasher(start: start);
      h.add(Uint8List.sublistView(data, 0, 57));
      h.add(Uint8List.sublistView(data, 57, 200));
      expect(hexOf(h.close()), oneShot);
    });

    test('edge lengths, unaligned slices, non-Uint8List, and streaming splits match', () {
      const lengths = [0, 1, 55, 56, 63, 64, 65, 127, 128, 129, 1000];
      const cutPlans = [
        [1],
        [7, 0, 13, 64, 5],
        [63, 64, 65],
        [17, 131, 3, 257],
      ];
      for (final len in lengths) {
        final raw = _pattern(len);
        final expected = hexOf(md5(raw));
        final asList = List<int>.from(raw);
        expect(hexOf(md5(asList)), expected, reason: 'plain List<int> len=$len');

        for (final pad in const [1, 3, 5, 17]) {
          final padded = Uint8List(pad + len + 7);
          padded.setRange(pad, pad + len, raw);
          final view = Uint8List.sublistView(padded, pad, pad + len);
          expect(hexOf(md5(view)), expected, reason: 'sublistView pad=$pad len=$len');
          expect(_streamMd5(view, const [11, 64, 3, 129]), expected, reason: 'stream sublistView pad=$pad len=$len');
        }

        for (final cuts in cutPlans) {
          expect(_streamMd5(raw, cuts), expected, reason: 'stream Uint8List len=$len cuts=$cuts');
          expect(_streamMd5(asList, cuts), expected, reason: 'stream List<int> len=$len cuts=$cuts');
        }
      }
    });

    test('throws StateError after close', () {
      final h = Md5Hasher();
      h.add(const [1, 2, 3]);
      h.close();
      expect(() => h.add(const [4]), throwsStateError);
      expect(h.close, throwsStateError);
    });
  });

  group('DownloadHash selective hashing', () {
    test('defaults to both SHA-256 and MD5, or computes only the requested digest', () {
      final data = _pattern(500);
      final wantSha = sha256Hex(data);
      final wantMd5 = hexOf(md5(data));

      final both = DownloadHash()
        ..add(data)
        ..close();
      expect(both.sha256, wantSha);
      expect(both.md5, wantMd5);

      final shaOnly = DownloadHash(sha256: true, md5: false)
        ..add(data)
        ..close();
      expect(shaOnly.sha256, wantSha);
      expect(shaOnly.md5, '');
      final shaAsset = ReleaseAsset(url: 'https://example.test/a', size: data.length, sha256: wantSha, name: 'a');
      expect(verifyDigest(shaOnly.sha256, shaOnly.md5, shaAsset), ('SHA-256', wantSha));

      final md5Only = DownloadHash(sha256: false, md5: true)
        ..add(data)
        ..close();
      expect(md5Only.sha256, '');
      expect(md5Only.md5, wantMd5);
      final md5Asset = ReleaseAsset(url: 'https://example.test/b', size: data.length, md5: wantMd5, name: 'b');
      expect(md5Asset.hasHash, isFalse);
      expect(verifyDigest(md5Only.sha256, md5Only.md5, md5Asset), (null, ''));
    });
  });

  group('IoLibFs buffered writer', () {
    late Directory tmp;
    const fs = IoLibFs();

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('rehlsw_writer_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('handles empty, small, exact-buffer, and oversize writes across list types', () {
      const bufSize = 256 * 1024;

      // Empty file
      final emptyPath = '${tmp.path}${Platform.pathSeparator}empty.bin';
      final wEmpty = fs.openWrite(emptyPath);
      wEmpty.close();
      expect(File(emptyPath).readAsBytesSync(), isEmpty);

      // Small buffered writes flushed on close
      final smallPath = '${tmp.path}${Platform.pathSeparator}small.bin';
      final smallA = _pattern(100);
      final smallB = List<int>.from(_pattern(333));
      final wSmall = fs.openWrite(smallPath);
      wSmall.add(const <int>[]);
      wSmall.add(smallA);
      wSmall.add(smallB);
      wSmall.close();
      expect(File(smallPath).readAsBytesSync(), Uint8List.fromList([...smallA, ...smallB]));

      // Boundary around 256 KB: small + exact 256 KB + 1 byte + oversize 600 KB + sublistView tail
      final bigPath = '${tmp.path}${Platform.pathSeparator}big.bin';
      final part1 = _pattern(1000);
      final part2 = _pattern(bufSize);
      final part3 = _pattern(bufSize - 1);
      final part4 = _pattern(1);
      final part5 = _pattern(600 * 1024 + 77);
      final padded = _pattern(5000);
      final part6 = Uint8List.sublistView(padded, 13, 4013);
      final part7 = List<int>.from(_pattern(512));

      final wBig = fs.openWrite(bigPath);
      for (final p in <List<int>>[part1, part2, const <int>[], part3, part4, part5, part6, part7]) {
        wBig.add(p);
      }
      wBig.close();

      final expected = BytesBuilder(copy: false)
        ..add(part1)
        ..add(part2)
        ..add(part3)
        ..add(part4)
        ..add(part5)
        ..add(part6)
        ..add(part7);
      final got = File(bigPath).readAsBytesSync();
      expect(got.length, expected.length);
      expect(sha256Hex(got), sha256Hex(expected.takeBytes()));
    });
  });

  group('fetchToFile parallel HTTP Range downloads', () {
    late Directory tmp;
    const fs = IoLibFs();

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('rehlsw_par_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('downloads 4 parallel 206 streams after single redirect, verifies SHA-256, reports monotonic progress, and cleans up .part.*', () async {
      final size = parallelDownloadMinBytes + 137;
      final payload = _pattern(size);
      final expectedSha = sha256Hex(payload);
      final requests = <(String, String?)>[];
      final transport = _FakeRangeTransport(
        payload: payload,
        redirectFrom: 'https://origin.test/big.bin',
        redirectTo: 'https://cdn.test/big.bin',
        onRequest: (url, range) => requests.add((url, range)),
      );
      final outPath = '${tmp.path}${Platform.pathSeparator}big.bin';
      final asset = ReleaseAsset(
        url: 'https://origin.test/big.bin',
        size: size,
        sha256: expectedSha,
        name: 'big.bin',
      );
      final seenProgress = <int>[];
      final check = await fetchToFile(
        Downloader(transport),
        asset,
        fs,
        outPath,
        progress: seenProgress.add,
      );

      expect(check, 'SHA-256');
      expect(File(outPath).existsSync(), isTrue);
      final diskBytes = File(outPath).readAsBytesSync();
      expect(diskBytes.length, size);
      expect(sha256Hex(diskBytes), expectedSha);

      // Stream 0 hit origin -> cdn once; streams 1..3 hit cdn directly without redundant redirects.
      expect(requests.where((r) => r.$1 == 'https://origin.test/big.bin').length, 1);
      expect(requests.where((r) => r.$1 == 'https://cdn.test/big.bin').length, 4);

      // Progress must be strictly monotonic and reach total size.
      expect(seenProgress, isNotEmpty);
      for (var i = 1; i < seenProgress.length; i++) {
        expect(seenProgress[i], greaterThanOrEqualTo(seenProgress[i - 1]));
      }
      expect(seenProgress.last, size);

      // No leftover .part or .part.i files.
      expect(Directory(tmp.path).listSync().map((e) => e.path).toList(), [outPath]);
    });

    test('falls back to single stream on same response when server returns 200 OK instead of 206', () async {
      final size = parallelDownloadMinBytes + 19;
      final payload = _pattern(size);
      final expectedSha = sha256Hex(payload);
      var reqCount = 0;
      final transport = _FakeRangeTransport(
        payload: payload,
        ignoreRangeReturn200: true,
        onRequest: (_, _) => reqCount++,
      );
      final outPath = '${tmp.path}${Platform.pathSeparator}fallback.bin';
      final asset = ReleaseAsset(
        url: 'https://cdn.test/fallback.bin',
        size: size,
        sha256: expectedSha,
        name: 'fallback.bin',
      );

      final check = await fetchToFile(Downloader(transport), asset, fs, outPath);
      expect(check, 'SHA-256');
      expect(reqCount, 1);
      expect(sha256Hex(File(outPath).readAsBytesSync()), expectedSha);
      expect(Directory(tmp.path).listSync().map((e) => e.path).toList(), [outPath]);
    });

    test('cleans up all .part and .part.1..3 files on mid-download error in one stream', () async {
      final size = parallelDownloadMinBytes + 64;
      final payload = _pattern(size);
      final transport = _FakeRangeTransport(
        payload: payload,
        failStreamIndex: 2,
      );
      final outPath = '${tmp.path}${Platform.pathSeparator}err.bin';
      final asset = ReleaseAsset(
        url: 'https://cdn.test/err.bin',
        size: size,
        sha256: sha256Hex(payload),
        name: 'err.bin',
      );

      await expectLater(
        fetchToFile(Downloader(transport), asset, fs, outPath),
        throwsA(isA<DownloadRefused>()),
      );
      expect(Directory(tmp.path).listSync(), isEmpty);
    });

    test('cancels all parallel streams and cleans up all .part files on cancel', () async {
      final size = parallelDownloadMinBytes + 64;
      final payload = _pattern(size);
      final cancel = Completer<void>();
      final transport = _FakeRangeTransport(
        payload: payload,
        stallAllStreams: true,
      );
      final outPath = '${tmp.path}${Platform.pathSeparator}cancel.bin';
      final asset = ReleaseAsset(
        url: 'https://cdn.test/cancel.bin',
        size: size,
        sha256: sha256Hex(payload),
        name: 'cancel.bin',
      );

      final run = fetchToFile(
        Downloader(transport),
        asset,
        fs,
        outPath,
        cancel: cancel.future,
        progress: (got) {
          if (got > 0 && !cancel.isCompleted) {
            cancel.complete();
          }
        },
      );
      await expectLater(run, throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')));
      expect(transport.cancelledCount, greaterThanOrEqualTo(1));
      expect(Directory(tmp.path).listSync(), isEmpty);
    });

    test('rejects corrupted byte in chunk 2 and cleans up all temp files', () async {
      final size = parallelDownloadMinBytes + 111;
      final payload = _pattern(size);
      final expectedSha = sha256Hex(payload);
      final corruptPos = (size ~/ 4) * 2 + 42;
      final transport = _FakeRangeTransport(
        payload: payload,
        corruptByteAt: corruptPos,
      );
      final outPath = '${tmp.path}${Platform.pathSeparator}corrupt.bin';
      final asset = ReleaseAsset(
        url: 'https://cdn.test/corrupt.bin',
        size: size,
        sha256: expectedSha,
        name: 'corrupt.bin',
      );

      await expectLater(
        fetchToFile(Downloader(transport), asset, fs, outPath),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('checksum'))),
      );
      expect(Directory(tmp.path).listSync(), isEmpty);
    });
  });
}

class _FakeRangeTransport implements DownloadTransport {
  _FakeRangeTransport({
    required this.payload,
    this.redirectFrom,
    this.redirectTo,
    this.ignoreRangeReturn200 = false,
    this.failStreamIndex,
    this.stallAllStreams = false,
    this.corruptByteAt,
    this.onRequest,
  });

  final Uint8List payload;
  final String? redirectFrom;
  final String? redirectTo;
  final bool ignoreRangeReturn200;
  final int? failStreamIndex;
  final bool stallAllStreams;
  final int? corruptByteAt;
  final void Function(String url, String? range)? onRequest;
  int cancelledCount = 0;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final range = headers['range'] ?? headers['Range'];
    onRequest?.call(url, range);
    if (redirectFrom != null && url == redirectFrom) {
      return DownloadResponse(302, {'location': redirectTo!}, const Stream<List<int>>.empty());
    }
    if (ignoreRangeReturn200 || range == null) {
      return _streamSlice(0, payload.length - 1, status: 200);
    }
    final m = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
    if (m == null) {
      return DownloadResponse(416, const {}, const Stream<List<int>>.empty());
    }
    final from = int.parse(m.group(1)!);
    final to = int.parse(m.group(2)!);
    final streamIdx = from == 0 ? 0 : (from ~/ (payload.length ~/ 4));
    if (failStreamIndex != null && streamIdx == failStreamIndex) {
      return DownloadResponse(500, const {}, const Stream<List<int>>.empty());
    }
    return _streamSlice(from, to, status: 206);
  }

  DownloadResponse _streamSlice(int from, int to, {required int status}) {
    final slice = Uint8List.fromList(Uint8List.sublistView(payload, from, to + 1));
    if (corruptByteAt != null && corruptByteAt! >= from && corruptByteAt! <= to) {
      slice[corruptByteAt! - from] ^= 0xff;
    }
    final headers = <String, String>{
      'content-length': '${slice.length}',
      if (status == 206) 'content-range': 'bytes $from-$to/${payload.length}',
    };
    final ctrl = StreamController<List<int>>();
    var stopped = false;
    void doCancel() {
      if (!stopped) {
        stopped = true;
        cancelledCount++;
      }
      if (!ctrl.isClosed) unawaited(ctrl.close());
    }

    ctrl.onListen = () async {
      const step = 256 * 1024;
      for (var off = 0; off < slice.length; off += step) {
        if (stopped || ctrl.isClosed) return;
        final end = off + step > slice.length ? slice.length : off + step;
        ctrl.add(Uint8List.sublistView(slice, off, end));
        await Future<void>.delayed(Duration.zero);
        if (stallAllStreams) {
          // Hold open until cancelled.
          return;
        }
      }
      if (!ctrl.isClosed) await ctrl.close();
    };
    ctrl.onCancel = doCancel;
    return DownloadResponse(status, headers, ctrl.stream, cancel: doCancel);
  }
}
