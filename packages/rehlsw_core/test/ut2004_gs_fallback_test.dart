// 06 S9a a UT2004 server whose native query (game port + 1) stays silent while its GameSpy port answers
// (game port + 10, as the list found it) still gets its details. Live: 3 of 10 sampled UT2004 servers ("Koen's UT2004",
// 188.245.97.193:7777, GameSpy on 7787) showed no details.
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

List<int> l1(String s) => s.codeUnits;

void main() {
  test('native silent, GameSpy on + 10: info, players and rules from GameSpy', () async {
    final r = Rig();
    final info = l1("\\hostname\\Koen's UT2004\\hostport\\7777\\maptitle\\Rankin\\mapname\\DM-Rankin\\gametype\\xDeathMatch"
        "\\numplayers\\1\\maxplayers\\16\\gamemode\\openplaying\\gamever\\3374\\password\\0\\final\\\\queryid\\11.1");
    final pl = l1('\\player_0\\Ben\\score_0\\12\\ping_0\\40\\team_0\\0\\final\\\\queryid\\12.1');
    r.fake.udpServer('203.0.113.50', 7787)
      ..onPrefix(l1('\\basic\\'), [info])
      ..onPrefix(l1('\\players\\'), [pl])
      ..onPrefix(l1('\\status\\'), [info, pl]);
    final d = Rig.catalog.byKey('ut2004')!;
    final l = await r.clock.run(() => r.q.live(d, '203.0.113.50', 7777, queryPort: 7787));
    expect(l.info?.name, "Koen's UT2004");
    expect((l.info!.map, l.info!.players, l.info!.max, l.info!.port), ('DM-Rankin', 1, 16, 7777));
    expect(l.players.single.name, 'Ben');
    expect(l.rule('gamever'), '3374');
  });
}
