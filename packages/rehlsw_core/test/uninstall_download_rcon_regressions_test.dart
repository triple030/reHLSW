/// Regression tests: sibling .undo cleanup on Uninstall, first-range and part-0 parallel download fallback,
/// and RCON PBUCON socket cleanup, HLL v1 EOF detection, WebRCON hardening, and Frostbite banList.list validation.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/rcon_adapter.dart' show setOf;

class _LockedTreeFs extends MemLibFs {
  final Set<String> lockedPaths = {};

  @override
  void deleteTree(String path) {
    final norm = path.replaceAll(r'\', '/');
    if (lockedPaths.any((p) => norm == p || norm.startsWith('$p/'))) {
      throw FileSystemException('Locked', path, const OSError('In use', 32));
    }
    super.deleteTree(path);
  }
}

class _EscapedRealPathFs extends MemLibFs {
  final Map<String, String> realOverrides = {};

  @override
  String realPath(String path) {
    final norm = path.replaceAll(r'\', '/');
    return realOverrides[norm] ?? super.realPath(path);
  }
}

class _FirstRangeBadNet implements DownloadTransport {
  _FirstRangeBadNet(this.payload, {required this.firstStatus, this.shortPart0 = false});
  final Uint8List payload;
  final int firstStatus;
  final bool shortPart0;
  final List<String?> requests = [];

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final range = headers['range'];
    requests.add(range);
    if (range == null) {
      return _slice(0, payload.length - 1, 200, null);
    }
    final m = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
    final from = int.parse(m.group(1)!), to = int.parse(m.group(2)!);
    if (from == 0 && firstStatus != 206) {
      return DownloadResponse(firstStatus, const {}, const Stream<List<int>>.empty());
    }
    if (from == 0 && shortPart0) {
      final r = _slice(0, to - 100, 206, 'bytes 0-$to/${payload.length}');
      return DownloadResponse(206, {...r.headers, 'content-length': '${to + 1}'}, r.body);
    }
    return _slice(from, to, 206, 'bytes $from-$to/${payload.length}');
  }

  DownloadResponse _slice(int from, int to, int status, String? contentRange) {
    final b = Uint8List.sublistView(payload, from, to + 1);
    return DownloadResponse(
      status,
      {'content-length': '${b.length}', if (contentRange != null) 'content-range': contentRange},
      Stream<List<int>>.fromIterable([
        for (var o = 0; o < b.length; o += 256 * 1024)
          Uint8List.sublistView(b, o, o + 256 * 1024 > b.length ? b.length : o + 256 * 1024),
      ]),
    );
  }
}

class _FakeUconSocket implements UconSocket {
  bool closed = false;

  @override
  String get address => '127.0.0.1';
  @override
  int get port => 41234;

  @override
  Future<void> send(List<int> b, Endpoint to) async {}

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async => null;

  @override
  void close() {
    closed = true;
  }
}

Uint8List _wsFrame(List<int> data, {int opcode = 0x01, bool fin = true}) {
  final out = BytesBuilder(copy: false)..addByte((fin ? 0x80 : 0) | opcode);
  if (data.length < 126) {
    out.addByte(data.length);
  } else {
    out
      ..addByte(126)
      ..addByte((data.length >> 8) & 0xFF)
      ..addByte(data.length & 0xFF);
  }
  out.add(data);
  return out.takeBytes();
}

Uint8List _pattern(int len) {
  final out = Uint8List(len);
  for (var i = 0; i < len; i++) {
    out[i] = (i * 97 + 13) & 0xFF;
  }
  return out;
}

class _EofAfterLoginNet extends FakeNetwork {
  _EofAfterLoginNet(super.clock, this.key);
  final Uint8List key;
  int conns = 0;

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    conns++;
    return _EofAfterLoginLink(key, conns == 1);
  }
}

class _EofAfterLoginLink implements TcpLink {
  _EofAfterLoginLink(this.key, this.firstConn) {
    _inbox.add(Uint8List.fromList(key));
  }
  final Uint8List key;
  final bool firstConn;
  final List<Uint8List> _inbox = [];
  bool closed = false;

  @override
  Future<void> write(List<int> b) async {
    if (firstConn) {
      // Reject v2 login with plain v1 "FAIL" so client falls back to v1 on a fresh TCP connection.
      _inbox.add(RconClient.hllXor(utf8.encode('FAIL'), key));
      return;
    }
    final cmd = utf8.decode(RconClient.hllXor(b, key), allowMalformed: true);
    if (cmd == 'login pw') {
      _inbox.add(RconClient.hllXor(utf8.encode('SUCCESS'), key));
    } else {
      // Simulate clean TCP EOF (0 bytes) on command after login.
      _inbox.add(Uint8List(0));
    }
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    if (_inbox.isEmpty) return null;
    final next = _inbox.removeAt(0);
    return next.length > max ? Uint8List.sublistView(next, 0, max) : next;
  }

  @override
  void close() {
    closed = true;
  }
}

void main() {
  group('Uninstall sibling .undo cleanup', () {
    test('removes owned leftover sibling .undo directory and preserves unrelated siblings', () async {
      final fs = MemLibFs()
        ..put('/games/Quake/$gameMarker', utf8.encode('quake3'))
        ..put('/games/Quake/pak0.pk3', [1, 2, 3])
        ..put('/games/Quake.undo/$undoOwnerMarker', const <int>[])
        ..put('/games/Quake.undo/c0/old.dll', [9])
        ..put('/games/Quake.undo2/keep.txt', [5])
        ..put('/games/Other.undo/c0/keep.dll', [6]);
      final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'q')..path = '/games/Quake/');
      expect(await Uninstaller(lib).uninstall('q'), isNull);
      expect(fs.dirExists('/games/Quake'), isFalse);
      expect(fs.dirExists('/games/Quake.undo'), isFalse);
      expect(fs.exists('/games/Quake.undo2/keep.txt'), isTrue);
      expect(fs.exists('/games/Other.undo/c0/keep.dll'), isTrue);
    });

    test('never deletes pre-existing unowned sibling .undo directory lacking ownership marker', () async {
      final fs = MemLibFs()
        ..put('/games/Quake/$gameMarker', utf8.encode('quake3'))
        ..put('/games/Quake/pak0.pk3', [1, 2, 3])
        ..put('/games/Quake.undo/user_notes.txt', utf8.encode('keep'));
      final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'q')..path = '/games/Quake');
      expect(await Uninstaller(lib).uninstall('q'), isNull);
      expect(fs.dirExists('/games/Quake'), isFalse);
      expect(fs.exists('/games/Quake.undo/user_notes.txt'), isTrue);
    });

    test('never deletes sibling .undo if realPath escapes the parent folder', () async {
      final fs = _EscapedRealPathFs()
        ..put('/games/Quake/$gameMarker', utf8.encode('quake3'))
        ..put('/games/Quake.undo/$undoOwnerMarker', const <int>[])
        ..put('/games/Quake.undo/c0/trap.dll', [1]);
      fs.realOverrides['/games/Quake.undo'] = '/elsewhere/victim';
      final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'q')..path = '/games/Quake');
      expect(await Uninstaller(lib).uninstall('q'), isNull);
      expect(fs.dirExists('/games/Quake'), isFalse);
      expect(fs.exists('/games/Quake.undo/c0/trap.dll'), isTrue);
    });

    test('still succeeds when leftover .undo directory is locked, and skips .undo for manual entries', () async {
      final fs = _LockedTreeFs()
        ..put('/games/Quake/$gameMarker', utf8.encode('quake3'))
        ..put('/games/Quake.undo/$undoOwnerMarker', const <int>[])
        ..put('/games/Quake.undo/c0/locked.dll', [1])
        ..put('/games/Manual/game.exe', [2])
        ..put('/games/Manual.undo/$undoOwnerMarker', const <int>[])
        ..put('/games/Manual.undo/c0/keep.dll', [3]);
      fs.lockedPaths.add('/games/Quake.undo');
      final lib = Library(fs, '/user')
        ..entries.add(LibraryEntry(id: 'q')..path = '/games/Quake')
        ..entries.add(LibraryEntry(id: 'm')
          ..path = '/games/Manual'
          ..manual = true);
      expect(await Uninstaller(lib).uninstall('q'), isNull);
      expect(fs.dirExists('/games/Quake'), isFalse);
      expect(fs.exists('/games/Quake.undo/c0/locked.dll'), isTrue);

      expect(await Uninstaller(lib).uninstall('m'), isNull);
      expect(fs.exists('/games/Manual.undo/c0/keep.dll'), isTrue);
    });
  });

  group('Parallel download first-range and part-0 fallback', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw_n1a_dl_'));
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    for (final status in [416, 403, 405]) {
      test('falls back to single stream when first range request gets HTTP $status', () async {
        final size = parallelDownloadMinBytes + 512;
        final payload = _pattern(size);
        final net = _FirstRangeBadNet(payload, firstStatus: status);
        final out = '${tmp.path}${Platform.pathSeparator}first_$status.bin';
        final asset = ReleaseAsset(url: 'https://cdn.test/a.bin', size: size, sha256: sha256Hex(payload), name: 'a.bin');
        final check = await fetchToFile(Downloader(net), asset, const IoLibFs(), out);
        expect(check, 'SHA-256');
        expect(sha256Hex(File(out).readAsBytesSync()), sha256Hex(payload));
        expect(net.requests.last, isNull);
      });
    }

    test('falls back to single stream when part 0 returns a short body', () async {
      final size = parallelDownloadMinBytes + 512;
      final payload = _pattern(size);
      final net = _FirstRangeBadNet(payload, firstStatus: 206, shortPart0: true);
      final out = '${tmp.path}${Platform.pathSeparator}short0.bin';
      final asset = ReleaseAsset(url: 'https://cdn.test/b.bin', size: size, sha256: sha256Hex(payload), name: 'b.bin');
      final check = await fetchToFile(Downloader(net), asset, const IoLibFs(), out);
      expect(check, 'SHA-256');
      expect(sha256Hex(File(out).readAsBytesSync()), sha256Hex(payload));
      expect(net.requests.last, isNull);
    });
  });

  group('RCON hardening regressions', () {
    test('PBUCON closes socket when connect fails', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      late _FakeUconSocket opened;
      final cl = RconClient(
        net,
        clock,
        '127.0.0.1',
        14567,
        'secret',
        setOf('PBUCON'),
        user: 'admin',
        openUcon: (_) async => opened = _FakeUconSocket(),
      );
      await expectLater(clock.run(cl.connect), throwsA(isA<RconError>()));
      expect(opened.closed, isTrue);
    });

    test('HLL v1 detects peer EOF on command and throws connection lost', () async {
      final clock = FakeClock();
      final key = Uint8List.fromList([0x11, 0x22, 0x33, 0x44]);
      final net = _EofAfterLoginNet(clock, key);
      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HLL'));
      await clock.run(cl.connect);
      expect(net.conns, 2);
      await expectLater(
        clock.run(() => cl.exec('get players')),
        throwsA(isA<RconError>().having((e) => e.message, 'message', rconLostMessage)),
      );
      cl.close();
    });

    test('WebRCON strips CR/LF from Host header and bounds oversized ping / frame floods', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final sentRaw = <String>[];
      var step = 0;
      net.tcpServer(
        '127.0.0.1',
        28016,
        FakeTcpServer(
          answer: (got) {
            step++;
            if (step == 1) {
              final text = latin1.decode(got);
              sentRaw.add(text);
              final m = RegExp(r'Sec-WebSocket-Key:\s*(\S+)', caseSensitive: false).firstMatch(text);
              final accept = m == null ? '' : RconClient.wsAcceptFor(m.group(1)!);
              return utf8.encode('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n');
            }
            // Send an oversized Ping (>125 bytes) followed by >2 MB of non-matching frames.
            final out = BytesBuilder(copy: false)..add(_wsFrame(List<int>.filled(200, 0x41), opcode: 0x09));
            final wrong = utf8.encode(jsonEncode({'Identifier': 99999, 'Message': 's' * 16000}));
            for (var i = 0; i < 140; i++) {
              out.add(_wsFrame(wrong));
            }
            return out.takeBytes();
          },
        ),
      );
      final cl = RconClient(net, clock, '127.0.0.1\r\nX-Injected: yes', 28016, 'pw', setOf('WEBRCON'));
      net.names['127.0.0.1\r\nX-Injected: yes'] = '127.0.0.1';
      await expectLater(
        clock.run(() => cl.exec('status')),
        throwsA(isA<RconError>().having((e) => e.message, 'message', 'Invalid answer from the server.')),
      );
      cl.close();
      expect(sentRaw, isNotEmpty);
      expect(sentRaw.first, isNot(contains('X-Injected:')));
    });

    test('Frostbite banList.list rejects non-empty 7th trailing line', () {
      const guid = 'EA_0123456789ABCDEF0123456789ABCDEF';
      final valid = ['guid', guid, 'perm', '0', '0', 'bad', ''].join('\n');
      expect(parseRconBans(valid, 'ID').map((b) => b.value).toList(), [guid]);

      final malformed = ['guid', guid, 'perm', '0', '0', 'bad', 'extra_token'].join('\n');
      expect(parseRconBans(malformed, 'ID').where((b) => b.value == guid), isEmpty);
    });
  });
}
