import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

class _RecordingBulkUdp implements BulkUdp {
  _RecordingBulkUdp(this.clock);
  final FakeClock clock;
  final List<Endpoint> sentTo = [];

  @override
  Future<void> send(List<int> data, Endpoint to) async {
    sentTo.add(to);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await clock.delay(timeoutMs);
    return null;
  }

  @override
  void close() {}
}

class _FakeLanNet implements LanSearchNet {
  _FakeLanNet(this.udp);
  final _RecordingBulkUdp udp;

  @override
  List<(String, String)> networks() => const [('192.168.1.50', '255.255.255.0')];

  @override
  Future<bool> ping(String ip, int timeoutMs) async => ip == '192.168.1.51';

  @override
  Future<BulkUdp?> broadcastUdp() async => udp;
}

void main() {
  test('GoldSrc LAN search never sends queries to client ports 27000..27009 (including 27005)', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final udp = _RecordingBulkUdp(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final search = LanSearch(env, _FakeLanNet(udp), listenMs: 50);

    final hlSteam = cat.byKey('halflife_steam')!;
    final hlWon = cat.byKey('halflife_won')!;
    // Also inject a synthetic game with port 27005 in lanPorts to verify the explicit guard.
    final withClientPort = GameDef(
      key: 'test_client_port',
      name: 'Test Client Port',
      family: 'goldsrc',
      lanPorts: const [27005, 27015],
    );

    await clock.run(() => search.search([hlSteam, hlWon, withClientPort]));

    final ports = {for (final ep in udp.sentTo) ep.port};
    expect(ports, contains(27015));
    expect(ports, contains(27200));
    for (var p = a2sClientPortFrom; p <= a2sClientPortTo; p++) {
      expect(ports, isNot(contains(p)), reason: 'Port $p is a GoldSrc/Source clientport and must not be scanned');
    }
  });

  test('deepScan drops off-LAN and unsolicited datagrams without reflecting challenges', () async {
    final cat = shippedCatalog();
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final sentTo = <Endpoint>[];
    final ff = [0xFF, 0xFF, 0xFF, 0xFF];
    final incoming = <(Uint8List, Endpoint)>[
      // Off-LAN spoofed challenge packet (must NOT trigger a reflected challenge reply!)
      (Uint8List.fromList([...ff, 0x41, 1, 2, 3, 4]), const Endpoint('198.51.100.9', 27015)),
      // Off-LAN spoofed Q3 statusResponse (must be ignored!)
      (
        Uint8List.fromList([...ff, ...latin1.encode('statusResponse\n\\sv_hostname\\Spoofed\\mapname\\q3dm17\\protocol\\68\\sv_maxclients\\16\n')]),
        const Endpoint('198.51.100.9', 27960),
      ),
      // Unsolicited LAN host not in hosts list (must be ignored!)
      (
        Uint8List.fromList([...ff, ...latin1.encode('statusResponse\n\\sv_hostname\\OtherLan\\mapname\\q3dm17\\protocol\\68\\sv_maxclients\\16\n')]),
        const Endpoint('192.168.1.99', 27960),
      ),
      // Legitimate host in hosts list on own network
      (
        Uint8List.fromList([...ff, ...latin1.encode('statusResponse\n\\sv_hostname\\ValidLan\\mapname\\q3dm6\\protocol\\68\\sv_maxclients\\16\n')]),
        const Endpoint('192.168.1.10', 27960),
      ),
    ];
    final udp = _ScriptedBulkUdp(clock, incoming, sentTo);
    final customNet = _InjectedBulkNet(net, udp);
    final env = QueryEnv(catalog: cat, net: customNet, clock: clock);
    final reps = [cat.byKey('halflife_steam')!, cat.byKey('quake3')!];

    final found = await clock.run(() => deepScan(env, reps, const ['192.168.1.10'], const [27960], listenMs: 50));
    expect(sentTo.any((ep) => ep.host == '198.51.100.9'), isFalse);
    expect(sentTo.any((ep) => ep.host == '192.168.1.99'), isFalse);
    expect(found.length, 1);
    expect(found.single.$2.map((r) => '${r.host}:${r.port}'), ['192.168.1.10:27960']);
  });
}

class _ScriptedBulkUdp implements BulkUdp {
  _ScriptedBulkUdp(this.clock, this.incoming, this.sentTo);
  final FakeClock clock;
  final List<(Uint8List, Endpoint)> incoming;
  final List<Endpoint> sentTo;
  var _idx = 0;

  @override
  Future<void> send(List<int> data, Endpoint to) async {
    sentTo.add(to);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    if (_idx < incoming.length) {
      return incoming[_idx++];
    }
    await clock.delay(timeoutMs);
    return null;
  }

  @override
  void close() {}
}

class _InjectedBulkNet implements Network {
  _InjectedBulkNet(this.inner, this.udpSocket);
  final FakeNetwork inner;
  final BulkUdp udpSocket;

  @override
  Future<BulkUdp?> bulkUdp() async => udpSocket;

  @override
  Future<UdpLink?> udp(String host, int port) => inner.udp(host, port);

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) => inner.tcp(host, port, timeoutMs);

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) =>
      inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers);

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) =>
      inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs);

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);
}
