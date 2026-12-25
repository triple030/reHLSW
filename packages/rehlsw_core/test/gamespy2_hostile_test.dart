// 03 rule 27h: a hostile GameSpy 2 master (endless or dripped answers, odd headers, every flag byte).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A master that sends [data] in chunks of [chunk] bytes as fast as they are read; logs the time of every read.
class _DripNet implements Network {
  _DripNet(this.data, this.chunk);
  final Uint8List data;
  final int chunk;
  final List<int> readAt = [];
  final Stopwatch sw = Stopwatch()..start();
  @override
  Future<String?> resolve(String host, int timeoutMs) async => '198.51.100.90';
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => _DripLink(this);
  @override
  Future<UdpLink?> udp(String host, int port) async => null;
  @override
  Future<BulkUdp?> bulkUdp() async => null;
  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async => null;
  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async => null;
}

class _DripLink implements TcpLink {
  _DripLink(this.n);
  final _DripNet n;
  var _o = 0;
  @override
  Future<void> write(List<int> b) async {}
  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    n.readAt.add(n.sw.elapsedMilliseconds);
    if (_o >= n.data.length) return Uint8List(0);
    final int e = min(_o + min(max, n.chunk), n.data.length);
    final r = Uint8List.sublistView(n.data, _o, e);
    _o = e;
    return r;
  }

  @override
  void close() {}
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));
  final v = 'qaRehls1'.codeUnits;

  test('a 2 MB answer dripped in 1460 byte chunks: each chunk decoded once, no long stall of the event loop', () async {
    final r = Random(7);
    final data = Uint8List.fromList(List.generate(gs2MaxBytes, (_) => r.nextInt(256)));
    data[0] = 0xEC; // header: 2 bytes, no key data
    data[1] = 0xEA;
    final net = _DripNet(data, 1460);
    final env = QueryEnv(catalog: cat, net: net, clock: SystemClock());
    final sw = Stopwatch()..start();
    final res = await gamespy2Query(env, 'hosthpc.com', 28910, 'halom', 'e4Rd9J', validate: v);
    sw.stop();
    var gap = 0;
    for (var i = 1; i < net.readAt.length; i++) {
      gap = max(gap, net.readAt[i] - net.readAt[i - 1]);
    }
    expect(net.readAt.length, greaterThan(1000));
    expect(gap, lessThan(100), reason: 'longest time between two reads');
    expect(sw.elapsedMilliseconds, lessThan(5000));
    expect(res.servers.length, lessThanOrEqualTo(gs2MaxServers));
  });

  test('an endless answer stops at the byte cap', () async {
    final data = Uint8List(gs2MaxBytes * 3);
    final net = _DripNet(data, 65536);
    final env = QueryEnv(catalog: cat, net: net, clock: SystemClock());
    await gamespy2Query(env, 'hosthpc.com', 28910, 'halom', 'e4Rd9J', validate: v);
    expect(net.readAt.length * 65536, lessThanOrEqualTo(gs2MaxBytes + 2 * 65536));
  });

  test('every flag byte at every distance from the end: no read past the buffer, public addresses only', () {
    for (var t = 0; t < 256; t++) {
      for (var tail = 0; tail < 24; tail++) {
        // your address, port 1234, no fields, no values, one server entry cut [tail] bytes after its flag
        final b = Uint8List.fromList([1, 2, 3, 4, 0x04, 0xD2, 0, 0, t, ...List.filled(tail, 10)]);
        final l = parseGs2List(b)!;
        for (final e in l) {
          expect(publicV4(e.host), isTrue);
        }
      }
    }
  });

  test('field tables longer than the packet and fields with values of every type', () {
    final r = Random(11);
    for (var i = 0; i < 20000; i++) {
      final b = Uint8List.fromList([1, 2, 3, 4, 0x04, 0xD2, r.nextInt(256), for (var k = 0; k < r.nextInt(300); k++) r.nextInt(256)]);
      expect(() => parseGs2List(b), returnsNormally);
    }
  });

  test('header lengths at the limits: key data beyond the answer gives null, never a range error', () {
    for (var h0 = 0; h0 < 256; h0++) {
      for (var len = 0; len < 300; len += 7) {
        final b = Uint8List(len);
        if (len > 0) b[0] = h0;
        for (var i = 1; i < len; i++) {
          b[i] = 0xEA ^ (i * 31 & 0xFF);
        }
        expect(() => enctypexDecode('e4Rd9J', v, b), returnsNormally);
      }
    }
    expect(enctypexDecode('', v, Uint8List(10)), isNull);
    expect(enctypexDecode('e4Rd9J', v.sublist(0, 7), Uint8List(10)), isNull);
  });

  test('the incremental decoder gives the same bytes as one decode of the whole answer (real fixture)', () {
    final b = File('test/fixtures/masters/gs2-halom.bin').readAsBytesSync();
    final vv = b.sublist(0, 8), raw = Uint8List.sublistView(b, 8);
    final whole = enctypexDecode('e4Rd9J', vv, raw)!;
    for (final step in [1, 3, 100, 1460]) {
      final d = EnctypeX('e4Rd9J', vv);
      final out = BytesBuilder();
      for (var o = 0; o < raw.length; o += step) {
        out.add(d.add(Uint8List.sublistView(raw, o, min(o + step, raw.length))));
      }
      expect(out.toBytes(), whole, reason: 'step $step');
    }
  });
}
