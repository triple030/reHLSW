/// Rcon audit: a hostile server's answers and player names against the client (fakes only, never a real server).
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/rcon_adapter.dart' show b, ff, setOf;

class _LogSock implements LogSocket {
  bool closed = false;
  int reads = 0;
  @override
  String get address => '192.168.1.10';
  @override
  int get port => 40000;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    reads++;
    await Future<void>.delayed(Duration.zero);
    return null;
  }

  @override
  void close() => closed = true;
}

int _ms(void Function() f) {
  final w = Stopwatch()..start();
  f();
  return w.elapsedMilliseconds;
}

void main() {
  test('16 X5a audit S-01: map answers of one long run stay linear (12 R39)', () {
    // each of these would take seconds to minutes if the patterns walked the rest of the text from every position
    expect(_ms(() => parseRconMapFiles('a' * 300000)), lessThan(1500));
    expect(_ms(() => parseRconMaps('a.' * 150000)), lessThan(1500));
    expect(_ms(() => parseRconMaps('\n' * 300000)), lessThan(1500));
    expect(_ms(() => parseRconMaps(' ' * 300000)), lessThan(1500));
    expect(_ms(() => bf2MapIndex('\n' * 300000, 'x')), lessThan(1500));
  });

  test('16 X5a audit S-01: the map readers still read what they read before (12 R39, R14b)', () {
    expect(parseRconMaps('de_dust2.bsp\ncs_office.bsp.bz2 x.map\nMap:0 \'berlin\' Mod:bf1942\n  3: "strike_at_karkand" gpm_cq 64\n'),
        ['de_dust2', 'cs_office', 'x', 'berlin', 'strike_at_karkand']);
    expect(parseRconMapFiles('maps/de_dust2.bsp  mp_carentan.d3dbsp\nDE_DUST2.BSP'), [('de_dust2.bsp', 'de_dust2'), ('mp_carentan.d3dbsp', 'mp_carentan')]);
    expect(bf2MapIndex('0: "a" x 16\n 12: "Strike_At_Karkand" gpm_cq 64\n', 'strike_at_karkand'), 12);
  });

  test('16 X60a audit S-02 (12 R3): a player name never ends a command and starts another', () {
    // exec splits a command at the two characters backslash n: a name holding them ran a second command as the admin
    final cmd = rconFill('kick "<PLAYERNAME>"', name: r'x\nrcon_password evil');
    expect(cmd.contains(r'\n'), isFalse, reason: cmd);
    expect(rconFill('say <ARG>', arg: r'a\\nquit').contains(r'\n'), isFalse);
    expect(rconFill('kick "<PLAYERNAME>"', name: r'pla\yer'), r'kick "pla\yer"', reason: 'other backslashes stay');
  });

  test('16 X60a audit S-03 (16 X42): a command with letters outside Latin-1 is sent, and no error names the password', () async {
    for (final proto in const ['HL', 'Q3', 'D3']) {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27015)
        ..on([...ff, ...b('challenge rcon\n')], [
          [...ff, ...b('challenge rcon 5\n')]
        ])
        ..onPrefix([...ff, ...b('rcon ')], [
          [...ff, ...b('lok\n'), 0]
        ])
        ..onPrefix(ff, [
          [...ff, ...b('print\nok\n')]
        ])
        ..onPrefix([0xFF, 0xFF, ...b('rcon')], [
          [0xFF, 0xFF, ...b('print\x00ok\x00')]
        ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'sEcReTpw', setOf(proto));
      Object? err;
      try {
        await clock.run(() => cl.exec('say ${String.fromCharCodes(const [0x43f, 0x440, 0x4e2d])}'));
      } on Object catch (e) {
        err = e;
      }
      expect('$err'.contains('sEcReTpw'), isFalse, reason: '$proto: $err');
      expect(err == null || err is RconError, isTrue, reason: '$proto: $err');
    }
  });

  test('12 R30 audit S-04: a live log whose first command fails ends its reader and closes its socket', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock); // no server: the command gets no answer
    final sock = _LogSock();
    final log = RconLiveLog(RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HL')), sock);
    Object? err;
    try {
      await clock.run(() => log.start(serverIp: '127.0.0.1'));
    } on Object catch (e) {
      err = e;
    }
    expect(err, isA<RconError>());
    expect(sock.closed, isTrue);
    final before = sock.reads;
    await pumpEventQueue(times: 50);
    expect(sock.reads - before, lessThan(3), reason: 'the reader loop ended');
  });

  test('16 X60b audit S-19 (16 X10): console lines of a server carry no escape sequence, direction mark or other hidden character (12 R24)', () {
    final c = RconConsole();
    final esc = String.fromCharCode(0x1B), rlo = String.fromCharCode(0x202E), bs = String.fromCharCode(8), soh = String.fromCharCode(1);
    c.add('a$esc[31mb${rlo}c${bs}d${soh}e\tf\nnext ^1red');
    expect(c.lines, ['a[31mbcde    f', 'next ^1red']);
    c.add('x' * 5000);
    expect(c.lines.last.length, 2000);
  });
}
