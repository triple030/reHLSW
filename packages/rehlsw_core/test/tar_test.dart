// 08 G33c: tar and tar.gz clients (Xash3D, neoRTCW for Linux, Warsow tarballs) unpack staged with the zip rules; hostile
// archives (slip, absolute, links, devices, lies about sizes, cut short, huge names) never write outside or half.
import 'dart:convert';
import 'dart:io' show GZipCodec;
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show ioChunkInflater;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'library_test.dart' show makeZip;

/// One tar header block (ustar) with a right checksum unless [badSum].
Uint8List header(String name, int size, {int type = 0x30, String prefix = '', bool badSum = false, String link = '', int mode = 0x1A4}) {
  final h = Uint8List(512);
  void put(int at, String s) => h.setRange(at, at + s.length, latin1.encode(s));
  put(0, name.length > 100 ? name.substring(0, 100) : name);
  put(100, mode.toRadixString(8).padLeft(7, '0'));
  put(124, size.toRadixString(8).padLeft(11, '0'));
  put(136, '00000000000');
  h[156] = type;
  put(157, link);
  put(257, 'ustar');
  put(263, '00');
  put(345, prefix);
  for (var i = 148; i < 156; i++) {
    h[i] = 0x20;
  }
  var sum = h.fold<int>(0, (a, b) => a + b);
  if (badSum) sum++;
  put(148, '${sum.toRadixString(8).padLeft(6, '0')}\u0000 ');
  return h;
}

Uint8List tar(List<(Uint8List, List<int>)> entries, {bool end = true}) {
  final b = BytesBuilder();
  for (final (h, data) in entries) {
    b.add(h);
    b.add(data);
    if (data.length % 512 != 0) b.add(Uint8List(512 - data.length % 512));
  }
  if (end) b.add(Uint8List(1024));
  return b.takeBytes();
}

(Uint8List, List<int>) file(String name, List<int> data, {int type = 0x30, String prefix = '', int mode = 0x1A4}) =>
    (header(name, data.length, type: type, prefix: prefix, mode: mode), data);

final ClientItem client = ClientItem(name: 'Xash3D', required: true);
final ClientItem stripped = ClientItem(name: 'Warsow', required: true, strip: 1);

(MemLibFs, StagedFiles) stage() {
  final fs = MemLibFs();
  return (fs, StagedFiles(fs, '/games/X'));
}

int unpack(StagedFiles st, Uint8List t, {bool gz = false, ClientItem? it}) =>
    st.addTarSource(BytesSource(gz ? Uint8List.fromList(GZipCodec().encode(t)) : t), it ?? client, gzip: gz, stream: ioChunkInflater, allowPrograms: true);

void main() {
  test('a tar.gz client: files staged in place, the program kept, strip and long names', () {
    final (fs, st) = stage();
    final longName = 'warsow_1.51/${'d' * 120}/maps.pk3';
    final t = tar([
      file('warsow_1.51/warsow.x86_64', [0x7F, 0x45, 0x4C, 0x46, 1, 2]),
      file('warsow_1.51/basewsw/data.pk3', utf8.encode('pk3')),
      (header('././@LongLink', longName.length + 1, type: 0x4C), [...utf8.encode(longName), 0]),
      file('x', utf8.encode('long')),
      file('warsow_1.51/empty.txt', const []),
      file('basewsw/b.cfg', utf8.encode('cfg'), prefix: 'warsow_1.51'),
    ]);
    expect(unpack(st, t, gz: true, it: stripped), 5);
    st.commit();
    expect(fs.exists('/games/X/warsow.x86_64'), isTrue);
    expect(utf8.decode(fs.read('/games/X/basewsw/data.pk3', max: 10)!), 'pk3');
    expect(utf8.decode(fs.read('/games/X/${'d' * 120}/maps.pk3', max: 10)!), 'long');
    expect(utf8.decode(fs.read('/games/X/basewsw/b.cfg', max: 10)!), 'cfg');
    expect(fs.read('/games/X/empty.txt', max: 10), isEmpty);
  });

  test('./ names (neoRTCW for Linux) land without the dot folder', () {
    final (fs, st) = stage();
    unpack(st, tar([file('./iowolfmp.x86_64', [0x7F, 0x45, 0x4C, 0x46]), file('./main/a.pk3', [1])]), gz: true);
    st.commit();
    expect(fs.exists('/games/X/iowolfmp.x86_64'), isTrue);
    expect(fs.exists('/games/X/main/a.pk3'), isTrue);
  });

  test('a big entry streams through in parts and keeps its exact bytes', () {
    final (fs, st) = stage();
    final big = Uint8List(3 << 20);
    for (var i = 0; i < big.length; i++) {
      big[i] = i * 7 & 0xFF;
    }
    expect(unpack(st, tar([file('big.pak', big)]), gz: true), 1);
    st.commit();
    expect(fs.read('/games/X/big.pak', max: 4 << 20), big);
  });

  test('an absolute name loses its leading slash and stays inside (G33)', () {
    final (fs, st) = stage();
    unpack(st, tar([file('/etc/evil', [1])]));
    st.commit();
    expect(fs.fileData.keys.where((k) => !k.startsWith('/games/X/')), isEmpty);
    expect(fs.exists('/games/X/etc/evil'), isTrue);
  });

  for (final bad in ['../evil.sh', 'a/../../evil', 'C:/evil.txt', 'a//b']) {
    test('slip $bad is refused, nothing outside', () {
      final (fs, st) = stage();
      expect(() => unpack(st, tar([file('ok.txt', [1]), file(bad, [2])])), throwsA(isA<DownloadRefused>()));
      st.abort();
      expect([for (final k in fs.fileData.keys) if (!k.startsWith('/games/X.part')) k], isEmpty);
    });
  }

  test('links, devices and folders are never made', () {
    final (fs, st) = stage();
    final t = tar([
      (header('lib.so', 0, type: 0x32, link: '/etc/passwd'), const <int>[]),
      (header('hard', 0, type: 0x31, link: '../../x'), const <int>[]),
      (header('dev', 0, type: 0x33), const <int>[]),
      (header('dir/', 0, type: 0x35), const <int>[]),
      file('real.txt', [1, 2, 3]),
    ]);
    expect(unpack(st, t), 1);
    st.commit();
    expect(fs.fileData.keys.where((k) => k.startsWith('/games/X/')), ['/games/X/real.txt']);
  });

  test('a wrong header checksum, a cut archive, a lying size, a huge long name: refused', () {
    expect(() => unpack(stage().$2, tar([(header('a.txt', 3, badSum: true), [1, 2, 3])])), throwsA(isA<DownloadRefused>()));
    final whole = tar([file('a.pak', List<int>.filled(2000, 1))]);
    expect(() => unpack(stage().$2, Uint8List.sublistView(whole, 0, 1200)), throwsA(isA<DownloadRefused>()));
    expect(() => unpack(stage().$2, tar([(header('a', 5000000000), const <int>[])], end: false)), throwsA(isA<DownloadRefused>()));
    expect(() => unpack(stage().$2, tar([(header('././@LongLink', 9000, type: 0x4C), List<int>.filled(9000, 0x61))])),
        throwsA(isA<DownloadRefused>()));
  });

  test('not gzip, and a broken gzip: refused', () {
    final (_, st) = stage();
    expect(() => st.addTarSource(BytesSource(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])), client, gzip: true, stream: ioChunkInflater),
        throwsA(isA<DownloadRefused>()));
    final gz = GZipCodec().encode(tar([file('a.txt', List<int>.filled(4000, 7))]));
    for (var i = 20; i < gz.length - 20; i++) {
      gz[i] = 0xFF;
    }
    expect(() => stage().$2.addTarSource(BytesSource(Uint8List.fromList(gz)), client, gzip: true, stream: ioChunkInflater),
        throwsA(isA<DownloadRefused>()));
  });

  test('an extra never brings a program under a data name', () {
    final (fs, st) = stage();
    final extra = ClientItem(name: 'maps');
    final n = st.addTarSource(BytesSource(tar([file('maps/x.pk3', [0x4D, 0x5A, 0, 0]), file('maps/y.pk3', [1])])), extra, gzip: false);
    expect(n, 1);
    st.commit();
    expect(fs.exists('/games/X/maps/x.pk3'), isFalse);
  });

  // hostile archives
  group('hostile tar (review)', () {
    final extra = ClientItem(name: 'maps');

    test('a pax path with a NUL never plants a script under a data name (Windows cuts the name at the NUL)', () {
      final (fs, st) = stage();
      final t = tar([pax({'path': 'evil.bat\u0000.pk3'}), file('x', utf8.encode('@echo off'))]);
      expect(() => st.addTarSource(BytesSource(t), extra, gzip: false), throwsA(isA<DownloadRefused>()));
      st.abort();
      expect(fs.fileData.keys.where((k) => k.contains('evil')), isEmpty);
    });

    test('a pax path that climbs out is refused', () {
      final (fs, st) = stage();
      expect(() => unpack(st, tar([pax({'path': '../../evil.exe'}), file('x', [0x4D, 0x5A, 0, 0])])), throwsA(isA<DownloadRefused>()));
      st.abort();
      expect(fs.fileData.keys.where((k) => k.contains('evil')), isEmpty);
    });

    test('a pax record cannot smuggle a path inside another value', () {
      final (fs, st) = stage();
      unpack(st, tar([pax({'comment': 'x\n20 path=planted.pk3\n'}), file('real.pk3', [1])]));
      st.commit();
      expect(fs.exists('/games/X/real.pk3'), isTrue);
      expect(fs.exists('/games/X/planted.pk3'), isFalse);
    });

    for (final bad in ['aux.pk3', 'maps/CON', 'nul', 'com1.txt', 'lpt9/a.pk3', 'dots.', 'blank ', 'a<b.pk3', 'a|b', 'a?b', 'a*b', 'tab\tx', 'a"b']) {
      test('a Windows reserved or invalid name ${jsonEncode(bad)} is refused', () {
        final (fs, st) = stage();
        expect(() => unpack(st, tar([file(bad, [1])])), throwsA(isA<DownloadRefused>()));
        st.abort();
        expect(fs.fileData.keys.where((k) => k.startsWith('/games/X/')), isEmpty);
      });
    }

    test('base-256 sizes: huge or negative never pass', () {
      Uint8List b256(List<int> field) {
        final h = header('a.pk3', 0);
        h.setRange(124, 136, field);
        for (var i = 148; i < 156; i++) {
          h[i] = 0x20;
        }
        final sum = h.fold<int>(0, (a, b) => a + b);
        h.setRange(148, 156, latin1.encode('${sum.toRadixString(8).padLeft(6, '0')}\u0000 '));
        return h;
      }

      final huge = [0x80, 0, 0, 0, 0, 0, 0, 0x10, 0, 0, 0, 0]; // 2^36
      final negative = List<int>.filled(12, 0xFF); // -1 in two's complement
      for (final f in [huge, negative]) {
        expect(() => unpack(stage().$2, tar([(b256(f), const <int>[])], end: false)), throwsA(isA<DownloadRefused>()));
      }
    });

    test('a program split after one byte by the gzip parts is still a program', () {
      final (fs, st) = stage();
      final gz = Uint8List.fromList(GZipCodec().encode(tar([file('maps/x.pk3', [0x4D, 0x5A, 0x90, 0, 3, 0, 0, 0])])));
      st.addTarSource(BytesSource(gz), extra, gzip: true, stream: _OneByte.new);
      st.commit();
      expect(fs.exists('/games/X/maps/x.pk3'), isFalse);
    });

    test('a zip entry split after one byte by the inflater is still a program', () {
      final (fs, st) = stage();
      final data = Uint8List(2 << 20)..setAll(0, [0x4D, 0x5A, 0x90, 0]);
      st.addZipSource(BytesSource(makeZip([('maps/x.pk3', data, true), ('maps/y.pk3', [1], false)])), extra, (p, m) => null, stream: _OneByte.new);
      st.commit();
      expect(fs.exists('/games/X/maps/x.pk3'), isFalse);
      expect(fs.exists('/games/X/maps/y.pk3'), isTrue);
    });

    test('a full disk is named as a write error, not as a damaged archive', () {
      final st = StagedFiles(_FullFs(), '/games/X');
      final gz = Uint8List.fromList(GZipCodec().encode(tar([file('a.pk3', [1, 2, 3, 4, 5])])));
      expect(() => st.addTarSource(BytesSource(gz), client, gzip: true, stream: ioChunkInflater, allowPrograms: true),
          throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('could not be written'))));
    });

    test('a gzip bomb of skipped entries stops at the stream bound', () {
      final (_, st) = stage();
      final only = ClientItem(name: 'maps', only: const ['maps/']);
      final gz = Uint8List.fromList(GZipCodec().encode(tar([file('junk.bin', Uint8List(2 << 20)), file('maps/a.pk3', [1])])));
      expect(gz.length, lessThan(64 * 1024));
      expect(() => st.addTarSource(BytesSource(gz), only, gzip: true, stream: ioChunkInflater, maxStream: 1 << 20),
          throwsA(isA<DownloadRefused>()));
    });
  });

  group('tar execute bits and generic compression decoders', () {
    test('records Unix executable paths when allowPrograms is true and never for extras', () {
      final (fs, st) = stage();
      final t = tar([
        file('re/redeclipse.sh', utf8.encode('#!/bin/sh\n'), mode: 0x1ED), // 0755
        file('re/bin/amd64/redeclipse_linux', [0x7F, 0x45, 0x4C, 0x46], mode: 0x1ED), // 0755
        file('re/config/readme.txt', utf8.encode('hi'), mode: 0x1A4), // 0644
        file('re/empty.sh', const <int>[], mode: 0x1C0), // 0700
      ]);
      final n = st.addTarSource(BytesSource(t), stripped, compression: TarCompression.none, allowPrograms: true);
      expect(n, 4);
      expect(st.executables, {'redeclipse.sh', 'bin/amd64/redeclipse_linux', 'empty.sh'});
      st.commit();
      expect(fs.exists('/games/X/redeclipse.sh'), isTrue);
      expect(fs.exists('/games/X/bin/amd64/redeclipse_linux'), isTrue);

      final (_, stExtra) = stage();
      final extra = ClientItem(name: 'data');
      final tExtra = tar([file('maps/readme.txt', utf8.encode('data'), mode: 0x1ED)]);
      expect(stExtra.addTarSource(BytesSource(tExtra), extra, compression: TarCompression.none, allowPrograms: false), 1);
      expect(stExtra.executables, isEmpty);
    });

    test('validates bzip2 and xz headers, missing decoders, and streams via injected decoders', () {
      final rawTar = tar([
        file('app/run.sh', utf8.encode('#!/bin/sh\n'), mode: 0x1ED),
        file('app/data.txt', utf8.encode('ok'), mode: 0x1A4),
      ]);

      // Missing decoders are rejected clearly.
      expect(
        () => stage().$2.addTarSource(BytesSource(Uint8List.fromList([0x42, 0x5A, 0x68, 0x39, ...rawTar])), stripped, compression: TarCompression.bz2),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('bzip2'))),
      );
      expect(
        () => stage().$2.addTarSource(BytesSource(Uint8List.fromList([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00, ...rawTar])), stripped, compression: TarCompression.xz),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('xz'))),
      );

      // Invalid magic headers are rejected before invoking the decoder.
      var invoked = 0;
      ChunkInflater fakeDecoder(int skipHeader) {
        invoked++;
        return _SkipHeaderInflater(skipHeader);
      }

      expect(
        () => stage().$2.addTarSource(
              BytesSource(Uint8List.fromList([0, 1, 2, 3, 4, 5])),
              stripped,
              compression: TarCompression.bz2,
              decoders: {TarCompression.bz2: () => fakeDecoder(4)},
            ),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('not a bzip2 file'))),
      );
      expect(
        () => stage().$2.addTarSource(
              BytesSource(Uint8List.fromList([0, 1, 2, 3, 4, 5])),
              stripped,
              compression: TarCompression.xz,
              decoders: {TarCompression.xz: () => fakeDecoder(6)},
            ),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('not an xz file'))),
      );
      expect(invoked, 0);

      // Valid magic + injected decoders stream tar and preserve execute bits.
      final (fsBz, stBz) = stage();
      final bzPayload = Uint8List.fromList([0x42, 0x5A, 0x68, 0x39, ...rawTar]);
      expect(
        stBz.addTarSource(
          BytesSource(bzPayload),
          stripped,
          compression: TarCompression.bz2,
          decoders: {TarCompression.bz2: () => _SkipHeaderInflater(4)},
          allowPrograms: true,
        ),
        2,
      );
      expect(stBz.executables, {'run.sh'});
      stBz.commit();
      expect(fsBz.exists('/games/X/run.sh'), isTrue);

      final (fsXz, stXz) = stage();
      final xzPayload = Uint8List.fromList([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00, ...rawTar]);
      expect(
        stXz.addTarSource(
          BytesSource(xzPayload),
          stripped,
          compression: TarCompression.xz,
          decoders: {TarCompression.xz: () => _SkipHeaderInflater(6)},
          allowPrograms: true,
        ),
        2,
      );
      expect(stXz.executables, {'run.sh'});
      stXz.commit();
      expect(fsXz.exists('/games/X/data.txt'), isTrue);

      // Path traversal inside xz/bz2 stream is refused.
      final badTar = tar([file('../escape', [1, 2, 3])]);
      final badXz = Uint8List.fromList([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00, ...badTar]);
      expect(
        () => stage().$2.addTarSource(
              BytesSource(badXz),
              client,
              compression: TarCompression.xz,
              decoders: {TarCompression.xz: () => _SkipHeaderInflater(6)},
              allowPrograms: true,
            ),
        throwsA(isA<DownloadRefused>()),
      );
    });
  });
}

class _SkipHeaderInflater implements ChunkInflater {
  _SkipHeaderInflater(this._skip);
  int _skip;

  @override
  bool add(Uint8List packed, bool Function(Uint8List part) out) {
    if (_skip >= packed.length) {
      _skip -= packed.length;
      return true;
    }
    final slice = _skip > 0 ? Uint8List.sublistView(packed, _skip) : packed;
    _skip = 0;
    return out(slice);
  }

  @override
  bool finish(bool Function(Uint8List part) out) => true;
}

/// A pax extended header (type x) with its records, each "LEN key=value\n".
(Uint8List, List<int>) pax(Map<String, String> kv) {
  final b = BytesBuilder();
  kv.forEach((k, v) {
    final body = utf8.encode(' $k=$v\n');
    final d = '${body.length}'.length;
    var len = body.length + d;
    if ('$len'.length > d) len++;
    b.add([...utf8.encode('$len'), ...body]);
  });
  final data = b.takeBytes();
  return (header('PaxHeaders/x', data.length, type: 0x78), data);
}

/// An inflater that hands out every unpacked byte alone (zlib may cut its output anywhere).
class _OneByte implements ChunkInflater {
  final ChunkInflater _in = ioChunkInflater();
  bool Function(Uint8List) _each(bool Function(Uint8List) out) => (p) {
        for (final x in p) {
          if (!out(Uint8List.fromList([x]))) return false;
        }
        return true;
      };
  @override
  bool add(Uint8List packed, bool Function(Uint8List part) out) => _in.add(packed, _each(out));
  @override
  bool finish(bool Function(Uint8List part) out) => _in.finish(_each(out));
}

/// A disk that is full: every write fails.
class _FullFs extends MemLibFs {
  @override
  LibFsWriter openWrite(String path) => _FullWriter();
}

class _FullWriter implements LibFsWriter {
  @override
  void add(List<int> bytes) => throw StateError('No space left on device');
  @override
  void close() {}
}
