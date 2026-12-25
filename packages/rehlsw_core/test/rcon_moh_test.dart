// 12 R12a without a live server: MoHAA rcon has 02 after FF FF FF FF; answers have 01 before print
// (the live test names the rule too, but it is skipped without a server).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/rcon_adapter.dart' show b, ff, setOf;

void main() {
  test('12 R12a: MoHAA sends 02 before rcon and reads the answer after 01 print', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 12203)
      ..onPrefix([...ff, 0x02, ...b('rcon pw status')], [
        [...ff, 0x01, ...b('print\nmap: dm/mohdm1\n')]
      ]);
    final cl = RconClient(net, clock, '127.0.0.1', 12203, 'pw', setOf('MoHAA'));
    late String out;
    await clock.run(() async => out = await cl.exec('status'));
    expect(out, contains('map: dm/mohdm1'));
    expect(s.got.single.sublist(0, 5), [...ff, 0x02]);
  });

  test('12 R12a: without the 02 a MoHAA server stays silent; Quake 3 never sends it', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27960)
      ..onPrefix([...ff, ...b('rcon pw status')], [
        [...ff, ...b('print\nmap: q3dm17\n')]
      ]);
    final cl = RconClient(net, clock, '127.0.0.1', 27960, 'pw', setOf('Q3'));
    late String out;
    await clock.run(() async => out = await cl.exec('status'));
    expect(out, contains('q3dm17'));
    expect(s.got.single[4], isNot(0x02));
  });
}
