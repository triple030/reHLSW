// 03 rule 23a: invite only OpenTTD servers are one row each (keyed by their invite code, they have no address).
// Fixture: the real coordinator listing cut to its first 28 servers (3 direct, 25 invite only); the
// coordinator listed 7 direct and 294 invite only servers and the list showed 7 rows.
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  test('every invite only server stays a row of the OpenTTD list', () async {
    final cat = Catalog.build(DirCatalogFiles('../../data'));
    final reply = File('test/fixtures/masters/openttd-listing.bin').readAsBytesSync();
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['coordinator.openttd.org'] = '198.51.100.70';
    net.tcpServer('198.51.100.70', 3976, FakeTcpServer(answer: (_) => reply));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final r = await clock.run(() => InternetLists(env).list(cat.byKey('openttd')!));
    final invites = [for (final f in r.rows) if (f.invite.isNotEmpty) f.invite];
    expect(invites.length, 25);
    expect(invites.toSet().length, 25);
  });

  // 04 F1b: an invite only row has no address; the per address rules (farm, same name) do not group them
  test('invite only rows are no farm', () {
    final rows = [
      for (var i = 0; i < 80; i++)
        ServerRecord(name: 'Company $i', game: 'OpenTTD', players: 0, max: 8, map: '256x256', pingMs: 0, host: '', port: 0, invite: '+c$i'),
      for (var i = 0; i < 25; i++) ServerRecord(name: 'Same', game: 'OpenTTD', players: 0, max: 8, map: '', pingMs: 0, host: '', port: 0, invite: '+s$i'),
    ];
    expect(judgeFakes([for (final f in rows) fakeItemOf(f)]).whereType<String>(), isEmpty);
  });
}
