/// Hand cases of 12-rcon paths the golden data does not reach: errors of each protocol, the answer bounds, remembered passwords,
/// the console, the live log, match restarts and renames, saved matches; one run over real sockets on 127.0.0.1 (never a real server).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/rcon_adapter.dart' show b, ff, setOf;

class _Store implements ProtectedStore {
  final Map<String, String> m = {};
  bool fail = false;
  @override
  String? read(String name) => m[name];
  @override
  bool write(String name, String value) {
    if (fail) return false;
    m[name] = value;
    return true;
  }

  @override
  void remove(String name) => m.remove(name);
}

class _LogSock implements LogSocket {
  final List<(Uint8List, Endpoint)> q = [];
  bool closed = false;
  @override
  String get address => '192.168.1.10';
  @override
  int get port => 40000;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await Future<void>.delayed(Duration.zero);
    return q.isEmpty ? null : q.removeAt(0);
  }

  @override
  void close() => closed = true;
}

/// A fake PunkBuster UCON socket: [onSend] answers through [reply], the packets come in 1 ms later.
class _UconSock implements UconSocket {
  _UconSock(this.clock, this.onSend) : q = ItemQueue<(Uint8List, Endpoint)>(clock);
  final FakeClock clock;
  final void Function(Uint8List b, _UconSock s) onSend;
  final ItemQueue<(Uint8List, Endpoint)> q;
  final List<Uint8List> sent = [];
  final List<int> times = [];
  @override
  String get address => '192.168.1.10';
  @override
  int get port => 40000;
  void reply(Uint8List b, String from) => unawaited(clock.delay(1).then((_) => q.add((b, Endpoint(from, 15567)))));
  @override
  Future<void> send(List<int> b, Endpoint to) async {
    sent.add(Uint8List.fromList(b));
    times.add(clock.nowMs());
    onSend(Uint8List.fromList(b), this);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) => q.take(timeoutMs);
  @override
  void close() => q.closed = true;
}

Future<String> errOf(FakeClock clock, Future<Object?> Function() f) async {
  try {
    await clock.run(f);
    return 'no error';
  } on RconError catch (e) {
    return e.message;
  }
}

void main() {
  group('protocol errors', () {
    test('GoldSrc: a bad challenge is asked once more, then refused; a silent WON server; an unknown host (12 R6)', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = net.udpServer('127.0.0.1', 27015)
        ..on([...ff, ...b('challenge rcon\n')], [
          [...ff, ...b('challenge rcon 5\n')]
        ])
        ..onPrefix([...ff, ...b('rcon ')], [
          [...ff, ...b('lBad challenge.\n'), 0]
        ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HL'));
      expect(await errOf(clock, () => cl.exec('status')), 'The server did not accept the challenge.');
      expect(s.got.length, 4, reason: 'two challenges, two commands');
      final silent = RconClient(net, clock, '127.0.0.1', 27016, 'pw', setOf('HL'));
      expect(await errOf(clock, () => silent.exec('status')), 'No answer from the server (wrong port, firewall, or the server is down).');
      final unknown = RconClient(net, clock, 'nowhere.example', 27015, 'pw', setOf('HL'));
      expect(await errOf(clock, () => unknown.exec('status')), 'Host not found.');
    });

    test('GoldSrc: rcon_password not set is named', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27015)
        ..on([...ff, ...b('challenge rcon\n')], [
          [...ff, ...b('challenge rcon 5\n')]
        ])
        ..onPrefix([...ff, ...b('rcon ')], [
          [...ff, ...b('lrcon is not enabled\n'), 0]
        ]);
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HL')).exec('status')),
          'Rcon is not enabled on the server (no rcon_password set).');
    });

    test('UDP answers: 64 packets at most, an answer that only complains about the password fails the connect', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27960).onPrefix(ff, [
        for (var i = 0; i < 80; i++) [...ff, ...b('print\nline $i\n')]
      ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27960, 'pw', setOf('Q3'));
      final t = await clock.run(() => cl.exec('cvarlist'));
      expect('\n'.allMatches(t).length, 64);
      net.udpServer('127.0.0.1', 27961).onPrefix(ff, [
        [...ff, ...b('print\nThe password is incorrect.\n')]
      ]);
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 27961, 'pw', setOf('Q3')).connect()), 'Wrong Rcon password.');
      net.udpServer('127.0.0.1', 27962).onPrefix(ff, [
        [...ff, ...b('print\nNo rconpassword set on the server.\n')]
      ]);
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 27962, 'pw', setOf('Q3')).exec('status')),
          'Rcon is not enabled on the server (no rconpassword set).');
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 27667, 'pw', setOf('D3')).exec('status')), 'No answer from the server.');
    });

    test('Source: refused connection, silent login, lost connection, control characters out of a command', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 1, 'pw', setOf('HL2')).exec('status')),
          'The server does not accept a rcon connection on this port.');
      net.tcpServer('127.0.0.1', 2, FakeTcpServer(answer: (_) => null));
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 2, 'pw', setOf('HL2')).exec('status')), 'The server did not answer the login.');
      final got = <Uint8List>[];
      net.tcpServer(
          '127.0.0.1',
          3,
          FakeTcpServer(
              closeAfterAnswer: true,
              answer: (pk) {
                got.add(pk);
                final id = ByteData.sublistView(pk).getInt32(4, Endian.little);
                return ByteData.sublistView(pk).getInt32(8, Endian.little) == 3 ? RconClient.sourcePacket(id, 2, '') : null;
              }));
      final cl = RconClient(net, clock, '127.0.0.1', 3, 'pw', setOf('HL2'));
      expect(await errOf(clock, () => cl.exec('stat\u0007us\ttab')), 'The connection to the server was lost.');
      expect(utf8.decode(got[1].sublist(12, got[1].length - 2)), 'status\ttab');
    });

    // R14b: the lines of a real Battlefield 2 1.5 server (admin/default.py), the banner's last line break comes after the seed
    FakeTcpServer bf2Server(String pw, {String seed = 'syXeKVrzgECiwVRR', List<int>? greeting, List<int>? Function(String line)? more}) {
      return FakeTcpServer(
          greeting: greeting ?? latin1.encode('### Battlefield 2 default RCON/admin ready.\n### Digest seed: $seed\n\n'),
          answer: (pk) {
            if (pk.isEmpty || pk.first != 2 || pk.last != 10) return null;
            final line = latin1.decode(pk.sublist(1, pk.length - 1));
            if (line.startsWith('login ')) {
              final ok = line.substring(6) == hexOf(md5(latin1.encode(seed + pw)));
              return latin1.encode(ok ? 'Authentication successful, rcon ready.\n\x04' : 'Authentication failed.\n\x04');
            }
            final m = more?.call(line);
            if (m != null) return m;
            if (line == 'exec mapList.list') return latin1.encode('0: "strike_at_karkand" gpm_cq 32\n1: "gulf_of_oman" gpm_cq 32\n\x04');
            if (line == 'users') return latin1.encode('active rcon users:\ntcp: 172.17.0.1:48448\n\x04');
            if (line.startsWith('exec ')) return latin1.encode('\n\x04');
            return latin1.encode("unknown command: '$line'\n\x04");
          });
    }

    test('Battlefield 2: digest login, exec for console commands, map change by index, never the password', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final srv = bf2Server('secretpw');
      net.tcpServer('127.0.0.1', 4711, srv);
      final c = RconClient(net, clock, '127.0.0.1', 4711, 'secretpw', setOf('BF2', cmd: {'listplayers': 'admin.listPlayers', 'listmaps': 'mapList.list', 'changemap': r'admin.nextLevel <ARG>\nadmin.runNextLevel'}));
      expect(await clock.run(c.connect), '');
      expect(await clock.run(() => c.exec('users')), 'active rcon users:\ntcp: 172.17.0.1:48448\n');
      expect(await clock.run(c.maps), ['strike_at_karkand', 'gulf_of_oman']);
      await clock.run(() => c.changeLevel('Gulf_of_Oman'));
      expect(await errOf(clock, () => c.changeLevel('dalian_plant')), 'Map dalian_plant is not in the map list of the server.');
      final lines = [for (final p in srv.got) latin1.decode(p.sublist(1, p.length - 1))];
      expect(lines.skip(1), ['exec admin.listPlayers', 'users', 'exec mapList.list', 'exec mapList.list', 'exec admin.nextLevel 1', 'exec admin.runNextLevel', 'exec mapList.list']);
      expect(lines.first, 'login ${hexOf(md5(latin1.encode('syXeKVrzgECiwVRRsecretpw')))}');
      expect(srv.got.any((p) => latin1.decode(p).contains('secretpw')), isFalse);
      expect(RconClient.bf2Line('game.sayAll "hi"'), 'exec game.sayAll "hi"');
      expect(RconClient.bf2Line('exec admin.listPlayers'), 'exec admin.listPlayers');
      c.close();
    });

    test('Battlefield 2: a bad password, a banner without seed, an answer without end, a silent server', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final set = setOf('BF2');
      net.tcpServer('127.0.0.1', 1, bf2Server('right'));
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 1, 'wrong', set).exec('users')), 'Wrong Rcon password.');
      net.tcpServer('127.0.0.1', 2, bf2Server('pw', greeting: latin1.encode('${'x' * 5000}\n### Digest seed: abc\n')));
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 2, 'pw', set).exec('users')), 'Invalid answer from the server.');
      net.tcpServer('127.0.0.1', 3, bf2Server('pw', more: (l) => l == 'users' ? List.filled(rconMaxAnswer + 10, 0x41) : null));
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 3, 'pw', set).exec('users')), 'Invalid answer from the server.');
      net.tcpServer('127.0.0.1', 4, FakeTcpServer(answer: (_) => null));
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 4, 'pw', set).exec('users')), 'The server did not answer the login.');
      net.tcpServer('127.0.0.1', 5, bf2Server('pw', greeting: latin1.encode('### Digest seed: bad seed!\n')));
      expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 5, 'pw', set).exec('users')), 'The server did not answer the login.');
    });

    // R14c: packets of a real PunkBuster server v1.458 (Battlefield Vietnam 1.21), user rehlswc, password testpw, client id 01020304
    const pbChallenge = '04030201aad5098f83';
    const pbSentEmpty = 'ffffffff50425f550403020100000000000000000000000000000000000000003137322e31372e302e363a34303030303b7265686c7377633b00';
    const pbSentVer = 'ffffffff50425f5504030201aad5098f4ea7092c05b6df54b1fb609eccd94e1e3137322e31372e302e363a34303030303b7265686c7377633bf31cffc96642702ebc9c';
    const pbAnswers = [
      '04030201aad5098fd33cf3ec2a3d5609eec9e68eb4717cca295a793756209b89eb2bcb66a2fe95cd9c235fd004a1e1b3e12cf3df13bbb5beb6e553f46f',
      '04030201aad5098fd33cf3ec2a3d563ea0f7e7b489253bca6c6170365726cbe9f26ac866a7fc83ddce3524d507a2e5a38246ad8a79ffeac185ee40cb0325d761',
    ];
    Uint8List hx(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

    test('PunkBuster UCON: the packets of a real server, its answer read, the password never sent', () async {
      expect(hexOf(pbKeystream(latin1.encode('testpw')).sublist(0, 16)), '837ea0ba101d064bce9ca5c1fa515eb8');
      final clock = FakeClock();
      final sock = _UconSock(clock, (b, s) {
        final h = hexOf(b);
        if (h == pbSentEmpty) s.reply(hx(pbChallenge), '172.17.0.4');
        if (h == pbSentVer) {
          s.reply(hx(pbAnswers[0]), '10.9.9.9'); // a stranger: dropped
          for (final a in pbAnswers) {
            s.reply(hx(a), '172.17.0.4');
          }
        }
      });
      final c = PbUcon(sock, clock, const Endpoint('172.17.0.4', 15567), 'rehlswc', 'testpw', self: '172.17.0.6:40000', clientId: 0x01020304);
      final out = await clock.run(() => c.exec('pb_sv_ver'));
      expect([for (final p in sock.sent) hexOf(p)], [pbSentEmpty, pbSentVer]);
      expect(out, 'PBSV: PB UCON "rehlswc"@172.17.0.6:40000 [pb_sv_ver]\nPBSV: PunkBuster Server (v1.458 | A1334 C1.757) Enabled');
      expect(sock.sent.any((p) => latin1.decode(p).contains('testpw')), isFalse);
    });

    test('PunkBuster UCON: a stranger who keeps sending never holds the answer open (R14c quiet gap)', () async {
      final clock = FakeClock();
      var flood = false;
      void stranger(_UconSock s) {
        if (!flood) return;
        s.reply(hx(pbAnswers[0]), '10.9.9.9');
        unawaited(clock.delay(200).then((_) => stranger(s)));
      }

      final sock = _UconSock(clock, (b, s) {
        final h = hexOf(b);
        if (h == pbSentEmpty) s.reply(hx(pbChallenge), '172.17.0.4');
        if (h == pbSentVer) {
          for (final a in pbAnswers) {
            s.reply(hx(a), '172.17.0.4');
          }
          flood = true;
          stranger(s);
        }
      });
      final c = PbUcon(sock, clock, const Endpoint('172.17.0.4', 15567), 'rehlswc', 'testpw', self: '172.17.0.6:40000', clientId: 0x01020304);
      final t0 = clock.nowMs();
      final out = await clock.run(() => c.exec('pb_sv_ver'), limitMs: 120000);
      flood = false;
      expect(out.split('\n').length, 2);
      expect(clock.nowMs() - t0, lessThan(PbUcon.firstMs + PbUcon.quietMs + 100));
    });

    test('PunkBuster UCON: a wrong password, no answer (5 tries a second apart), bad fields', () async {
      final clock = FakeClock();
      final wrong = _UconSock(clock, (b, s) => s.reply(hx(pbChallenge), '172.17.0.4'));
      expect(await errOf(clock, () => PbUcon(wrong, clock, const Endpoint('172.17.0.4', 15567), 'rehlswc', 'wrongpw', clientId: 0x01020304).exec('pb_sv_ver')), 'Wrong Rcon password.');
      final silent = _UconSock(clock, (b, s) {});
      expect(await errOf(clock, () => PbUcon(silent, clock, const Endpoint('172.17.0.4', 15567), 'u', 'pw').exec('pb_sv_ver')),
          'No answer from PunkBuster (UCON off, unknown user, no free session, or the server cannot reach this address).');
      expect(silent.sent.length, 5);
      expect([for (var i = 1; i < 5; i++) silent.times[i] - silent.times[i - 1]], [1000, 1000, 1000, 1000]);
      expect(latin1.decode(silent.sent.first.sublist(32)), '192.168.1.10:40000;u;\x00');
      expect(() => PbUcon(silent, clock, const Endpoint('h', 1), '', 'pw'), throwsA(isA<RconError>()));
      expect(() => PbUcon(silent, clock, const Endpoint('h', 1), 'a;b', 'pw'), throwsA(isA<RconError>()));
      expect(() => PbUcon(silent, clock, const Endpoint('h', 1), 'u', 'a' * 65), throwsA(isA<RconError>()));
      expect(() => PbUcon(silent, clock, const Endpoint('h', 1), 'u', 'a"b'), throwsA(isA<RconError>()));
    });

    test('a command template with several commands and a password that never shows', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final s = net.udpServer('127.0.0.1', 27960)
        ..onPrefix(ff, [
          [...ff, ...b('print\nok\n')]
        ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27960, 'pw', setOf('Q3'));
      final traffic = <String>[];
      cl.traffic = (d, t) => traffic.add('$d$t');
      await clock.run(() => cl.exec(r'a\n\nb\n'));
      expect(s.got.length, 2);
      expect(traffic, ['> a', '< ok\n', '> b', '< ok\n']);
    });
  });

  test('real sockets on 127.0.0.1: a GoldSrc server answers through IoNetwork', () async {
    final srv = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((e) {
      final d = srv.receive();
      if (d == null) return;
      final t = latin1.decode(d.data.sublist(4));
      final a = t.startsWith('challenge') ? 'challenge rcon 99\n' : (t == 'rcon 99 "pw" status\n' ? 'lhostname: local\n' : 'lBad rcon_password.\n');
      srv.send([...ff, ...b(a), 0], d.address, d.port);
    });
    try {
      final clock = SystemClock();
      final cl = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'pw', setOf('HL'));
      expect(await cl.connect(), 'hostname: local\n');
      final bad = RconClient(IoNetwork(clock), clock, '127.0.0.1', srv.port, 'other', setOf('HL'));
      await expectLater(bad.connect(), throwsA(isA<RconError>().having((e) => e.message, 'm', 'Wrong Rcon password.')));
    } finally {
      srv.close();
    }
  });

  group('passwords', () {
    test('only with Remember, unticking removes, never shown', () {
      final st = _Store();
      final p = RconPasswords(st);
      p.connected('CS.Example.NET', 27015, 'secret', remember: false);
      expect(st.m, isEmpty);
      p.connected('CS.Example.NET', 27015, 'secret', remember: true);
      expect(st.m, {'rconpw.cs.example.net_27015': 'secret'});
      expect(p.get('cs.example.net', 27015), 'secret');
      p.connected('cs.example.net', 27015, 'secret', remember: false);
      expect(st.m, isEmpty);
      expect(RconConsole.shown('rcon secret kick x', 'secret'), 'rcon **** kick x');
    });

    test('the old plain file is moved in once, deleted only when every entry was stored', () {
      final fs = MemLibFs()..put('C:/d/rcon-passwords.json', utf8.encode(jsonEncode({'192.0.2.5:27015': 'a', 'bad': 'x', 'h:99999': 'y'})));
      final st = _Store()..fail = true;
      RconPasswords(st, fs: fs, oldFile: 'C:/d/rcon-passwords.json').get('x', 1);
      expect(fs.exists('C:/d/rcon-passwords.json'), isTrue, reason: 'kept while the store fails');
      st.fail = false;
      final p = RconPasswords(st, fs: fs, oldFile: 'C:/d/rcon-passwords.json');
      expect(p.get('192.0.2.5', 27015), 'a');
      expect(fs.exists('C:/d/rcon-passwords.json'), isFalse);
      expect(st.m.keys, ['rconpw.192.0.2.5_27015']);
    });
  });

  group('extra port', () {
    test('Battlefield 1942, Vietnam and 2 talk rcon on a port of their own; the others on the game port (R15a)', () {
      final cat = shippedCatalog();
      RconSet of(String game) => rconSetFor(cat, cat.byName(game))!.$1;
      for (final g in ['Battlefield 1942', 'Battlefield Vietnam', 'Battlefield 2']) {
        expect(of(g).extraPort, isTrue, reason: g);
      }
      for (final g in ['Quake 3 Arena', 'Half-Life (Steam)']) {
        expect(of(g).extraPort, isFalse, reason: g);
      }
      expect(rconDefaultExtraPort, 4711);
    });

    test('the port is a number from 1 to 65535 (R15a)', () {
      for (final ok in ['4711', '1', '65535', ' 4712 ']) {
        expect(rconPortError(ok), isNull, reason: ok);
      }
      for (final bad in ['', '0', '65536', 'x', '47 11', '-1', '99999999999999999999']) {
        expect(rconPortError(bad), 'Rcon port: a number from 1 to 65535.', reason: bad);
      }
      expect(rconPortOf(' 4712 '), 4712);
      expect(rconPortOf('0'), isNull);
    });

    test('status and version follow the connect only where the protocol knows them (R16)', () {
      for (final p in ['HL', 'HL2', 'Q3', 'D3', 'MoHAA']) {
        expect(RconSet(protocol: p).knowsStatus, isTrue, reason: p);
      }
      for (final p in ['BF', 'BF2', 'PBUCON', 'BF3']) {
        expect(RconSet(protocol: p).knowsStatus, isFalse, reason: p);
      }
    });

    test('port and user kept on every connect, Remember or not, under the game address (R42)', () {
      final st = _Store();
      final p = RconPasswords(st);
      expect(p.port('BF.Example.NET', 14567), isNull);
      expect(p.user('bf.example.net', 14567), isNull);
      p.connected('BF.Example.NET', 14567, 'secret', remember: false, rconPort: 4712, user: 'admin');
      expect(st.m, {'rconport.bf.example.net_14567': '4712', 'rconuser.bf.example.net_14567': 'admin'});
      expect(p.port('bf.example.net', 14567), 4712);
      expect(p.user('bf.example.net', 14567), 'admin');
      expect([rconPortStoreName('H', 1), rconUserStoreName('H', 1)], ['rconport.h_1', 'rconuser.h_1']);
      // a Quake 3 connect keeps neither
      p.connected('q3.example.net', 27960, 'pw', remember: false);
      expect(st.m.keys.where((k) => k.contains('q3.example.net')), isEmpty);
      // a broken stored port is no port
      st.m['rconport.x_1'] = '99999';
      expect(p.port('x', 1), isNull);
    });
  });

  test('console: 3000 lines, history up and down without the password', () {
    final c = RconConsole();
    for (var i = 0; i < 3100; i++) {
      c.add('line $i');
    }
    expect([c.lines.length, c.lines.first], [3000, 'line 100']);
    c
      ..typed('status', 'pw')
      ..typed('rcon pw say hi', 'pw')
      ..typed('maps *', 'pw');
    expect(c.lines[c.lines.length - 2], '> rcon **** say hi');
    expect(c.lines.last, '> maps *');
    expect([c.up(), c.up(), c.up()], ['maps *', 'status', 'status']);
    expect([c.down(), c.down()], ['maps *', '']);
    expect([banMinutes('30'), banMinutes('0'), banMinutes('-1'), banMinutes('x')], [30, 0, null, null]);
  });

  test('live log: logaddress_add and log on, only the server\'s packets, Stop ends the match and removes the address', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('192.0.2.9', 27015)
      ..on([...ff, ...b('challenge rcon\n')], [
        [...ff, ...b('challenge rcon 1\n')]
      ])
      ..onPrefix([...ff, ...b('rcon ')], [
        [...ff, ...b('lok\n'), 0]
      ]);
    final cl = RconClient(net, clock, '192.0.2.9', 27015, 'pw', setOf('HL'));
    final sock = _LogSock();
    final log = RconLiveLog(cl, sock);
    final lines = <String>[];
    log.onLine = lines.add;
    GameMatch? saved;
    log.matches.onFinished = (m) => saved = m;
    await clock.run(() => log.start(serverIp: '192.0.2.9'));
    final cmds = [for (final g in s.got) latin1.decode(g.sublist(4))];
    expect(cmds.where((x) => x.startsWith('rcon')).toList(), ['rcon 1 "pw" logaddress_add 192.168.1.10 40000\n', 'rcon 1 "pw" log on\n']);
    sock.q
      ..add((Uint8List.fromList([...ff, ...b('log L 11/24/2026 - 20:00:01: Started map "de_dust2" (CRC "1")\n'), 0]), const Endpoint('192.0.2.9', 27015)))
      ..add((Uint8List.fromList([...ff, ...b('RL 11/24/2026 - 20:00:02: "a<1><STEAM_0:0:1><CT>" killed "b<2><STEAM_0:0:2><TERRORIST>" with "ak47"\n')]), const Endpoint('192.0.2.9', 27015)))
      ..add((Uint8List.fromList([...ff, ...b('RL 11/24/2026 - 20:00:03: "x<3><STEAM_0:0:3><CT>" killed "a<1><STEAM_0:0:1><CT>" with "ak47"\n')]), const Endpoint('203.0.113.66', 27015)));
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(lines.length, 2);
    expect(log.dropped, 1);
    await clock.run(log.stop);
    expect(saved?.players.map((p) => '${p.name} ${p.kills}/${p.deaths}').toList(), ['a 1/0', 'b 0/1']);
    expect(sock.closed, isTrue);
    expect(latin1.decode(s.got.last.sublist(4)), 'rcon 1 "pw" logaddress_del 192.168.1.10 40000\n');
    final q3 = RconLiveLog(RconClient(net, clock, '192.0.2.9', 1, 'pw', setOf('Q3')), _LogSock());
    expect(() => q3.start(serverIp: '192.0.2.9'), throwsA(isA<RconError>()));
  });

  group('matches', () {
    String l(String time, String body) => 'L 11/24/2026 - $time: $body';
    test('Game_Commencing starts the scores again, the players stay; a rename keeps the counters, a missed rename is found by the user id (12 R31)', () {
      final m = MatchLog();
      for (final x in [
        l('20:00:00', 'Started map "de_dust2" (CRC "1")'),
        l('20:00:01', '"Ann<5><STEAM_ID_LAN><CT>" killed "Ben<6><STEAM_ID_LAN><TERRORIST>" with "ak47"'),
        l('20:00:02', 'World triggered "Game_Commencing"'),
        l('20:00:03', '"Ann<5><STEAM_ID_LAN><CT>" killed "Ben<6><STEAM_ID_LAN><TERRORIST>" with "ak47"'),
        l('20:00:04', '"Ann<5><STEAM_ID_LAN><CT>" changed name to "Anna"'),
        l('20:00:05', '"Anna<5><STEAM_ID_LAN><CT>" killed "Ben<6><STEAM_ID_LAN><TERRORIST>" with "ak47"'),
        l('20:00:06', '"Annie<5><STEAM_ID_LAN><CT>" killed "Ben<6><STEAM_ID_LAN><TERRORIST>" with "ak47"'),
        l('20:00:07', 'World triggered "Round_Win" (winner "Red")'),
        l('20:00:08', 'Team "Blue" current score "7" with "2" players'),
      ]) {
        m.feed(x);
      }
      final c = m.current!;
      expect(c.players.map((p) => '${p.name} ${p.kills}').toList(), ['Annie 3', 'Ben 0']);
      expect(c.rounds, 1);
      expect(MatchesFormat.score(c), 'Red 1 : 7 Blue');
      c.teams.add(MatchTeam('Green', 2));
      expect(MatchesFormat.score(c), 'Red 1, Blue 7, Green 2');
      expect(c.start, '2026-11-24 20:00:02');
      m.stop();
      expect(m.finished.single.toEnd, isFalse);
    });

    test('bounds: 256 players, 16 teams, long lines skipped, counters capped (12 R36)', () {
      final m = MatchLog()..feed(l('20:00:00', 'Started map "x" (CRC "1")'));
      for (var i = 0; i < 300; i++) {
        m.feed(l('20:00:01', '"p$i<$i><STEAM_0:0:$i><T$i>" committed suicide with "world"'));
      }
      expect(m.current!.players.length, matchMaxPlayers);
      expect(m.current!.teams.length, lessThanOrEqualTo(matchMaxTeams));
      final before = m.skipped;
      m.feed(l('20:00:02', 'x' * 3000));
      expect(m.skipped, before + 1);
      expect(m.secondsOf(m.current!.players.first), 0);
    });

    test('saved matches: newest first, 200 files, read back clamped, CSV with a byte order mark', () {
      final fs = MemLibFs();
      var t = DateTime(2026, 11, 24, 20);
      final st = MatchStore(fs, 'C:/d/matches', now: () => t);
      for (var i = 0; i < 205; i++) {
        t = t.add(const Duration(seconds: 1));
        final g = GameMatch()
          ..map = i == 0 ? '../../evil map' : 'de_dust$i'
          ..rounds = i;
        expect(st.save(g), isNotEmpty);
      }
      final all = st.load();
      expect(all.length, 200);
      expect(all.first.map, 'de_dust204');
      expect(MatchStore.safe('../../evil map'), 'evilmap');
      fs.put('C:/d/matches/match-29990101-000000-x.json', utf8.encode(jsonEncode({'Map': 'm' * 500, 'Rounds': -5, 'Players': [for (var i = 0; i < 300; i++) {'Name': 'n', 'Kills': 1 << 40}]})));
      final top = st.load().first;
      expect([top.map.length, top.rounds, top.players.length, top.players.first.kills], [matchMaxName, 0, matchMaxPlayers, matchMaxCount]);
      final csv = fs.read(st.exportCsv(all.first), max: 10000)!;
      expect(csv.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      expect(MatchesFormat.summary(GameMatch()
        ..map = 'x'
        ..start = '2026-11-24 20:00:00', 61, true), 'x   20:00   1:01   Rounds 0   (partial log)');
      expect(MatchesFormat.state('Q3', true, true), contains('no live stats'));
    });
  });
}
