// 16 X100: the network of a check run reaches the own computer only.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// Stands in for the real network at its lowest seam: counts every call that would leave.
class CountingNet implements Network, PinnedHttp {
  final List<String> calls = <String>[];
  final List<Endpoint> sent = <Endpoint>[];
  final List<(Uint8List, Endpoint)> incoming = <(Uint8List, Endpoint)>[];

  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    calls.add('resolve $host');
    return host;
  }

  @override
  Future<UdpLink?> udp(String host, int port) async {
    calls.add('udp $host:$port');
    return null;
  }

  @override
  Future<BulkUdp?> bulkUdp() async => _Bulk(this);

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    calls.add('tcp $host:$port');
    return null;
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    calls.add('get $url');
    return null;
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    calls.add('http $host:$port$path');
    return null;
  }

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    calls.add('pinned $url');
    return null;
  }

  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async {
    calls.add('pin $url');
    return null;
  }
}

class _Bulk implements BulkUdp {
  _Bulk(this.net);
  final CountingNet net;
  @override
  Future<void> send(List<int> b, Endpoint to) async => net.sent.add(to);
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async => net.incoming.isEmpty ? null : net.incoming.removeAt(0);
  @override
  void close() {}
}

void main() {
  test('16 X100: nothing leaves for another address: no lookup, no packet, no connection, no request', () async {
    final real = CountingNet();
    final net = LoopbackNetwork(real);
    for (final host in const ['hl2master.steampowered.com', '192.168.1.20', '10.0.0.5', '255.255.255.255', '224.0.0.251', '8.8.8.8', '0.0.0.0', '']) {
      expect(await net.resolve(host, 1000), isNull, reason: host);
      expect(await net.udp(host, 27015), isNull, reason: host);
      expect(await net.tcp(host, 27015, 1000), isNull, reason: host);
      expect(await net.httpGet(host, 80, '/', maxBytes: 10, timeoutMs: 1000), isNull, reason: host);
    }
    for (final url in const ['https://api.steampowered.com/x', 'http://192.168.1.20:8080/list', 'https://github.com/a/b/releases', 'not a url', 'https://127.0.0.1.example.org/']) {
      expect(await net.getUrl(url, maxBytes: 10, timeoutMs: 1000), isNull, reason: url);
      expect(await net.getPinned(url, 'ab' * 32, maxBytes: 10, timeoutMs: 1000), isNull, reason: url);
      expect(await net.badCertPin(url, timeoutMs: 1000), isNull, reason: url);
    }
    final bulk = (await net.bulkUdp())!;
    await bulk.send(const [1, 2, 3], const Endpoint('192.168.1.255', 27015));
    await bulk.send(const [1, 2, 3], const Endpoint('203.0.113.9', 27960));
    expect(real.calls, isEmpty);
    expect(real.sent, isEmpty);
    expect(net.refused, greaterThan(40));
  });

  test('16 X100: the loopback goes through (the fake servers of the check tools), answers of other senders are dropped', () async {
    final real = CountingNet();
    final net = LoopbackNetwork(real);
    expect(await net.resolve('127.0.0.1', 1000), '127.0.0.1');
    expect(await net.resolve('localhost', 1000), '127.0.0.1');
    await net.udp('127.0.0.1', 27960);
    await net.tcp('127.0.0.5', 27960, 1000);
    await net.httpGet('localhost', 18080, '/v1/x', maxBytes: 10, timeoutMs: 1000);
    await net.getUrl('https://127.0.0.1:18443/v1/news', maxBytes: 10, timeoutMs: 1000);
    await net.getPinned('https://[::1]:18443/v1/news', 'ab' * 32, maxBytes: 10, timeoutMs: 1000);
    expect(real.calls, hasLength(6));
    final bulk = (await net.bulkUdp())!;
    await bulk.send(const [1], const Endpoint('127.0.0.1', 27961));
    expect(real.sent, [const Endpoint('127.0.0.1', 27961)]);
    real.incoming
      ..add((Uint8List(1), const Endpoint('192.168.1.77', 27015)))
      ..add((Uint8List(2), const Endpoint('127.0.0.1', 27961)));
    final got = await bulk.receive(1000);
    expect(got!.$2.host, '127.0.0.1');
    expect(net.refused, 0);
  });
}
