// A row listed by its query port (GameSpy and UT2004 masters) takes the game port of its first answer (the UT2004
// details window must not show :7778 and "The server did not answer").
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

ServerRecord rec(int port, {int qport = 0, String name = '', int ping = 0}) =>
    ServerRecord(name: name, game: 'Unreal Tournament 2004', players: 0, max: 16, map: 'DM-Rankin', pingMs: ping, host: '203.0.113.9', port: port, queryPort: qport);

void main() {
  test('pending row on the query port: the answer brings the game port', () {
    final r = ListRow(rec(7778), query: const Endpoint('203.0.113.9', 7778), asked: false)..pending = true;
    expect(r.key, '203.0.113.9:7778');
    r.answer(rec(7777, qport: 7778, name: 'Hall of Shame', ping: 38));
    expect((r.address, r.key, r.rec.queryPort, r.pending), ('203.0.113.9:7777', '203.0.113.9:7777', 7778, false));
  });

  test('a row kept from before with the query port as its address is put right by its next answer', () {
    final r = ListRow(rec(7778, name: 'Hall of Shame', ping: 38), query: const Endpoint('203.0.113.9', 7778));
    r.answer(rec(7777, qport: 7778, name: 'Hall of Shame', ping: 40));
    expect(r.address, '203.0.113.9:7777');
  });

  test('an answered row keeps its address, whatever a later answer says', () {
    final r = ListRow(rec(7777, qport: 7778, name: 'Hall of Shame', ping: 38), query: const Endpoint('203.0.113.9', 7778));
    r.answer(rec(9999, qport: 7778, name: 'Hall of Shame', ping: 40));
    expect(r.address, '203.0.113.9:7777');
    // a pending row whose answer names another port without any tie to the listed one keeps its address too
    final p = ListRow(rec(27015), query: const Endpoint('203.0.113.9', 27015), asked: false)..pending = true;
    p.answer(rec(27015, name: 'x', ping: 5));
    expect(p.address, '203.0.113.9:27015');
  });
}
