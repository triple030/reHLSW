/// Neon Loop 2A regression tests: SA-MP single UDP socket reuse in Queries.live,
/// TrackMania GbxSession near-1MB pipelined frame handling, and parseSoldatLive entry bound.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

class _CountingUdpNet extends FakeNetwork {
  _CountingUdpNet(super.clock);
  int udpOpens = 0;

  @override
  Future<UdpLink?> udp(String host, int port) {
    udpOpens++;
    return super.udp(host, port);
  }
}

/// Mock TCP link that delivers a byte stream in fixed-size chunks (even larger than [max]),
/// reproducing a 64KB TCP read containing the tail of a near-1MB frame plus a pipelined next frame.
class _CoalescingChunkTcpLink implements TcpLink {
  _CoalescingChunkTcpLink(this._stream, {this.ignoreMax = false});
  static const int _chunkSize = 65536;
  final Uint8List _stream;
  final bool ignoreMax;
  int _pos = 0;
  bool closed = false;

  @override
  Future<void> write(List<int> b) async {}

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    if (_pos >= _stream.length) return Uint8List(0);
    final limit = ignoreMax ? _chunkSize : (max < _chunkSize ? max : _chunkSize);
    final end = (_pos + limit) > _stream.length ? _stream.length : (_pos + limit);
    final slice = Uint8List.sublistView(_stream, _pos, end);
    _pos = end;
    return slice;
  }

  @override
  void close() {
    closed = true;
  }
}

Uint8List _sampStr32(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList([
    b.length & 0xFF,
    (b.length >> 8) & 0xFF,
    (b.length >> 16) & 0xFF,
    (b.length >> 24) & 0xFF,
    ...b,
  ]);
}

Uint8List _sampStr8(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList([b.length & 0xFF, ...b]);
}

void main() {
  final cat = shippedCatalog();

  test('SampFamily.live reuses Queries._live UDP socket instead of opening a second one', () async {
    final clock = FakeClock();
    final net = _CountingUdpNet(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final d = cat.byKey('samp')!;
    const ip = '198.51.100.71';
    const port = 7777;

    final infoPkt = BytesBuilder()
      ..add(sampPacket(ip, port, 0x69))
      ..addByte(0)
      ..add([1, 0])
      ..add([50, 0])
      ..add(_sampStr32('Single Socket RP'))
      ..add(_sampStr32('Freeroam'))
      ..add(_sampStr32('EN'));
    final rulesPkt = BytesBuilder()
      ..add(sampPacket(ip, port, 0x72))
      ..add([2, 0])
      ..add(_sampStr8('version'))
      ..add(_sampStr8('open.mp 1.4'))
      ..add(_sampStr8('mapname'))
      ..add(_sampStr8('Las Venturas'));
    final plPkt = BytesBuilder()
      ..add(sampPacket(ip, port, 0x64))
      ..add([1, 0])
      ..addByte(0)
      ..add(_sampStr8('Niko'))
      ..add([10, 0, 0, 0])
      ..add([15, 0, 0, 0]);

    net.udpServer(ip, port)
      ..on(sampPacket(ip, port, 0x69), [infoPkt.takeBytes()])
      ..on(sampPacket(ip, port, 0x72), [rulesPkt.takeBytes()])
      ..on(sampPacket(ip, port, 0x64), [plPkt.takeBytes()]);

    final live = await clock.run(() => Queries(env).live(d, ip, port));
    expect(net.udpOpens, 1);
    expect(live.info?.name, 'Single Socket RP');
    expect(live.info?.version, 'open.mp 1.4');
    expect(live.info?.map, 'Las Venturas');
    expect(live.players, hasLength(1));
    expect(live.players.first.name, 'Niko');
  });

  group('TrackMania GbxSession near-1MB pipelined frame handling', () {
    Uint8List buildPipelinedStream() {
      // Build a valid XML-RPC response just below trackmaniaMaxFrame (1 MiB).
      const prefix = '<?xml version="1.0" encoding="utf-8"?><methodResponse><params><param><value><string>';
      const suffix = '</string></value></param></params></methodResponse>';
      final padLen = trackmaniaMaxFrame - prefix.length - suffix.length - 8;
      final bigXml = '$prefix${'A' * padLen}$suffix';
      expect(bigXml.length, lessThanOrEqualTo(trackmaniaMaxFrame));
      expect(bigXml.length, greaterThan(trackmaniaMaxFrame - 64));

      final bigFrame = gbxFramePacket(trackmaniaHandleBase | 1, bigXml);
      final nextXml = gbxEncodeResponse('pipelined-second-reply');
      final nextFrame = gbxFramePacket(trackmaniaHandleBase | 2, nextXml);

      final all = BytesBuilder(copy: false)
        ..add(gbxHandshakeBytes())
        ..add(bigFrame)
        ..add(nextFrame);
      return all.takeBytes();
    }

    test('decodes near-1MB frame pipelined with second frame when read honors max', () async {
      final clock = FakeClock();
      final link = _CoalescingChunkTcpLink(buildPipelinedStream(), ignoreMax: false);
      final gbx = GbxSession(link, clock);

      expect(await gbx.readHandshake(3000), isTrue);
      final r1 = await gbx.call('GetServerOptions');
      expect(r1, isNotNull);
      expect(r1!.isFault, isFalse);
      expect((r1.value as String).length, greaterThan(trackmaniaMaxFrame - 200));

      final r2 = await gbx.call('GetServerName');
      expect(r2, isNotNull);
      expect(r2!.value, 'pipelined-second-reply');
    });

    test('decodes near-1MB frame pipelined in a 64KB chunk even when read ignores max', () async {
      final clock = FakeClock();
      final link = _CoalescingChunkTcpLink(buildPipelinedStream(), ignoreMax: true);
      final gbx = GbxSession(link, clock);

      expect(await gbx.readHandshake(3000), isTrue);
      final r1 = await gbx.call('GetServerOptions');
      expect(r1, isNotNull);
      expect(r1!.isFault, isFalse);
      expect((r1.value as String).length, greaterThan(trackmaniaMaxFrame - 200));

      final r2 = await gbx.call('GetServerName');
      expect(r2, isNotNull);
      expect(r2!.value, 'pipelined-second-reply');
    });
  });

  test('parseSoldatLive bounds iteration to soldatEntries', () {
    final soldat = cat.byKey('soldat')!;
    final target = <String, Object?>{
      'IP': '51.75.44.99',
      'Port': 23073,
      'Name': 'Boundary Server',
      'CurrentMap': 'ctf_Ash',
      'GameStyle': 'CTF',
      'NumPlayers': 4,
      'NumBots': 0,
      'MaxPlayers': 12,
      'Private': false,
      'Version': '1.7.1',
    };

    // Target placed at the last allowed index (soldatEntries - 1) is found.
    final within = <Object?>[
      for (var i = 0; i < soldatEntries - 1; i++) <String, Object?>{},
      target,
    ];
    final hit = parseSoldatLive(jsonEncode({'Servers': within}), soldat, '51.75.44.99', '51.75.44.99', 23073);
    expect(hit, isNotNull);
    expect(hit!.info?.name, 'Boundary Server');

    // Target placed past the bound (index soldatEntries) is skipped.
    final beyond = <Object?>[
      for (var i = 0; i < soldatEntries; i++) <String, Object?>{},
      target,
    ];
    final miss = parseSoldatLive(jsonEncode({'Servers': beyond}), soldat, '51.75.44.99', '51.75.44.99', 23073);
    expect(miss, isNull);
  });
}
