// Area 09 through the app: the LAN tab's search (ServersModel.searchLan) on CoreNet over a fake network and a fake LAN
// (broadcast fan out, pings). Rows of two families, their games, the computer remembered, a server that went away leaves.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const List<int> ff4 = [0xFF, 0xFF, 0xFF, 0xFF];
final List<int> infoReq = [...ff4, 0x54, ...latin1.encode('Source Engine Query'), 0];
List<int> a2sInfo(String name, String map) =>
    [...ff4, 0x49, 48, ...utf8.encode('$name\x00$map\x00cstrike\x00Counter-Strike\x00'), 10, 0, 2, 16, 0, 0x64, 0x6C, 0, 0];

/// Broadcast over the fake network: a send to a .255 address reaches every LAN host on that port.
class FanOut implements BulkUdp {
  FanOut(this.inner, this.hosts, this.lost);
  final BulkUdp inner;
  final List<String> hosts;

  /// Hosts whose packets of the search socket are lost (broadcast and direct).
  final Set<String> lost;
  @override
  Future<void> send(List<int> b, Endpoint to) async {
    if (to.host.endsWith('.255')) {
      for (final h in hosts) {
        if (!lost.contains(h)) await inner.send(b, Endpoint(h, to.port));
      }
    } else if (!lost.contains(to.host)) {
      await inner.send(b, to);
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => inner.receive(timeoutMs);
  @override
  void close() => inner.close();
}

class FakeLan implements LanSearchNet {
  FakeLan(this.net, this.hosts);
  final FakeNetwork net;
  final List<String> hosts;
  final Set<String> lost = {};
  @override
  List<(String, String)> networks() => const [('192.168.1.10', '255.255.255.0')];
  @override
  Future<bool> ping(String ip, int timeoutMs) async => hosts.contains(ip);
  @override
  Future<BulkUdp?> broadcastUdp() async => FanOut((await net.bulkUdp())!, hosts, lost);
}

void main() {
  test('09 N49, N50, N54, 05 L24: the LAN tab finds servers of two families with their games; a server gone leaves at the next search', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final cs = net.udpServer('192.168.1.30', 27015)..onPrefix(infoReq, [a2sInfo('LAN CS', 'de_dust2')]);
    net.udpServer('192.168.1.31', 27960)
      ..onPrefix([...ff4, ...latin1.encode('getstatus')], [
        [...ff4, ...latin1.encode('statusResponse\n\\sv_hostname\\LAN Q3\\mapname\\q3dm17\\sv_maxclients\\8\\protocol\\68\n')],
      ])
      ..onPrefix([...ff4, ...latin1.encode('getinfo')], [
        [...ff4, ...latin1.encode('infoResponse\n\\hostname\\LAN Q3\\mapname\\q3dm17\\clients\\0\\sv_maxclients\\8\\protocol\\68')],
      ]);
    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final m = ServersModel(
      catalog: catalog,
      net: CoreNet(env, lan: FakeLan(net, ['192.168.1.30', '192.168.1.31'])),
      settings: plat.Settings()..setBool('srv.hideDead', false),
      fs: plat.MemFs(),
      userDir: '/user',
    );
    await clock.run(m.searchLan);
    String gameOf(String host) => m.lan.rows.firstWhere((r) => r.rec.host == host).rec.game;
    expect({for (final r in m.lan.rows) '${r.rec.host}:${r.rec.port}'}, {'192.168.1.30:27015', '192.168.1.31:27960'});
    expect(gameOf('192.168.1.31'), catalog.byKey('quake3')!.name);
    expect(catalog.byName(gameOf('192.168.1.30'))?.family, 'goldsrc');
    expect(m.net.lanKnown.$1, contains('192.168.1.30'), reason: 'N50: the computer with a server is remembered');
    // the next search: the CS server is gone, also for the direct ask at the end: its row goes; Q3 stays
    cs.silence();
    await clock.run(m.searchLan);
    expect({for (final r in m.lan.rows) r.rec.host}, {'192.168.1.31'});
  });

  test('05 L24: a server the non-purge search missed but the direct ask at its end reaches stays (no flicker)', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('192.168.1.30', 27015).onPrefix(infoReq, [a2sInfo('LAN CS', 'de_dust2')]);
    final lan = FakeLan(net, ['192.168.1.30']);
    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final m = ServersModel(
      catalog: catalog,
      net: CoreNet(env, lan: lan),
      settings: plat.Settings()..setBool('srv.hideDead', false),
      fs: plat.MemFs(),
      userDir: '/user',
    );
    await clock.run(m.searchLan);
    expect({for (final r in m.lan.rows) r.rec.host}, {'192.168.1.30'});
    final row = m.lan.rows.single;
    lan.lost.add('192.168.1.30');
    await clock.run(() => m.searchLan(purge: false));
    expect(m.lan.rows, [same(row)], reason: 'one lost search answer keeps the row on background tab-switch scan');
  });

  test('LAN Refresh all purges rows immediately while keeping lanKnown intact for unicast rediscovery', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('192.168.1.30', 27015).onPrefix(infoReq, [a2sInfo('LAN CS', 'de_dust2')]);
    final lan = FakeLan(net, ['192.168.1.30']);
    final env = QueryEnv(catalog: catalog, net: net, clock: clock);
    final m = ServersModel(
      catalog: catalog,
      net: CoreNet(env, lan: lan),
      settings: plat.Settings()..setBool('srv.hideDead', false),
      fs: plat.MemFs(),
      userDir: '/user',
    );
    m.tab = ServersTab.lan;
    await clock.run(m.searchLan);
    expect(m.lan.rows.length, 1);
    final knownBefore = m.net.lanKnown;
    expect(knownBefore.$1, contains('192.168.1.30'));

    await clock.run(() async {
      final run = m.refreshAll();
      expect(m.lan.scanning, isTrue);
      expect(m.lan.rows, isEmpty, reason: 'Refresh all clears lan.rows immediately');
      expect(m.net.lanKnown, knownBefore, reason: 'known LAN hosts and servers remain intact in net');
      await run;
    });
    expect({for (final r in m.lan.rows) r.rec.host}, {'192.168.1.30'});
  });
}
