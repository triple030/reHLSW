// 03 rule 10b: the sample of a community list is asked with the A2S query, whatever the game's family. Warfork (Quake 3
// family, valve:appid=671610): the community masters answered \appid\671610 with 4729 Valve servers;
// the sample asked them with getstatus, none answered, and all 4729 were asked; the list did not end within 15 minutes.
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'uncovered_paths_test.dart' as up;

List<int> page(List<Endpoint> eps) {
  final b = BytesBuilder()..add([...up.ff4, 0x66, 0x0A]);
  for (final e in eps) {
    b.add([...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
  }
  b.add([0, 0, 0, 0, 0, 0]);
  return b.takeBytes();
}

void main() {
  final cat = Catalog.build(DirCatalogFiles('../../data'));

  test('Warfork without the Web API: the community list of Counter-Strike servers is dropped after the A2S sample', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['ms.example.org'] = '198.51.100.1';
    final listed = [for (var i = 1; i <= 80; i++) Endpoint('9.9.2.$i', 27015)];
    net.udpServer('198.51.100.1', 27011).onPrefix([0x31, 0xFF], [page(listed)]);
    for (final e in listed) {
      net.udpServer(e.host, e.port).onPrefix([...up.ff4, 0x54], [up.a2sInfo('CS ${e.host}', 'de_dust2', 1, 16)]);
    }
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final wf = cat.byKey('warfork')!.copyWith(onlineSource: 'valve:appid=671610');
    final ctx = MasterContext(env, slotEntries: (slot, l) => slot == 'valve' ? ['ms.example.org/27010+27011'] : l);
    final r = await clock.run(() => valveMaster(ctx, wf, wf.onlineSource));
    expect(r.rows, isEmpty);
    expect(r.note, 'No servers listed for Warfork without a Steam Web API key. Add a free key in Settings > Master Servers > Steam (all games).');
    final asked = {for (final e in net.sentTo) if (e.host.startsWith('9.9.2.')) e};
    expect(asked.length, lessThanOrEqualTo(steamSampleSize));
  });
}
