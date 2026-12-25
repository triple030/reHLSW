// 03 rule 23a: invite only OpenTTD servers have no address; each is its own row, keyed by its invite code.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

ServerRecord invite(String code, String name) =>
    ServerRecord(name: name, game: 'OpenTTD', players: 1, max: 8, map: '256x256', pingMs: 0, host: '', port: 0, invite: code);

void main() {
  test('three invite only servers and a direct one are four rows with four keys', () async {
    final ottd = catalog.byKey('openttd')!.name;
    final rows = [
      invite('+aB3', 'Invite A'),
      invite('+cD4', 'Invite B'),
      invite('+eF5', 'Invite C'),
      rec('Direct', '198.51.100.30', 3979, game: ottd),
    ];
    final m = model(net: FakeNet(internet: {ottd: rows}));
    m.chooseGame(ottd);
    await pumpEventQueue();
    expect([for (final r in m.view) r.rec.name]..sort(), ['Direct', 'Invite A', 'Invite B', 'Invite C']);
    expect({for (final r in m.view) r.key}.length, 4);
    // a second scan keeps each invite row with its own answer
    await m.refreshAll();
    await pumpEventQueue();
    expect([for (final r in m.view) r.rec.invite]..sort(), ['', '+aB3', '+cD4', '+eF5']);
  });
}
