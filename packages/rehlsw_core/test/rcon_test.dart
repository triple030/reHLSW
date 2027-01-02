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
    expect(cmds.where((x) => x.startsWith('rcon')).toList(), [
      'rcon 1 "pw" logaddress_add 192.168.1.10 40000\n',
      'rcon 1 "pw" log on\n',
      'rcon 1 "pw" mp_logmessages\n',
    ]);
    sock.q
      ..add((Uint8List.fromList([...ff, ...b('log L 11/24/2026 - 20:00:01: Started map "de_dust2" (CRC "1")\n'), 0]), const Endpoint('192.0.2.9', 27015)))
      ..add((Uint8List.fromList([...ff, ...b('RL 11/24/2026 - 20:00:02: "a<1><STEAM_0:0:1><CT>" killed "b<2><STEAM_0:0:2><TERRORIST>" with "ak47"\n')]), const Endpoint('192.0.2.9', 27015)))
      ..add((Uint8List.fromList([...ff, ...b('RL 11/24/2026 - 20:00:03: "x<3><STEAM_0:0:3><CT>" killed "a<1><STEAM_0:0:1><CT>" with "ak47"\n')]), const Endpoint('203.0.113.66', 27015)));
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(lines.length, 2);
    expect(log.dropped, 1);
    expect(log.lastDroppedHost, '203.0.113.66');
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

      // MatchStore enforces 512 KB cap before writing and prunes orphan match-*.csv files.
      final huge = GameMatch()..map = 'huge';
      for (var i = 0; i < 6000; i++) {
        huge.players.add(MatchPlayer()
          ..name = 'Player_${i}_${'x' * 50}'
          ..id = 'STEAM_0:1:$i'
          ..team = 'CT'
          ..kills = i);
      }
      expect(st.save(huge), '');
      fs.put('C:/d/matches/match-20200101-000000-orphan.csv', utf8.encode('old'));
      t = t.add(const Duration(seconds: 1));
      expect(st.save(GameMatch()..map = 'de_nuke'), isNotEmpty);
      expect(fs.exists('C:/d/matches/match-20200101-000000-orphan.csv'), isFalse);
    });
  });

  group('GoldSrc mp_logmessages probe-then-set', () {
    test('probes mp_logmessages on HL, sets 1 only when "0", never probes HL2, never resets on stop', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // HL server with mp_logmessages = 0
      final sOff = net.udpServer('192.0.2.10', 27015)
        ..on([...ff, ...b('challenge rcon\n')], [
          [...ff, ...b('challenge rcon 1\n')],
        ])
        ..on([...ff, ...b('rcon 1 "pw" mp_logmessages\n')], [
          [...ff, ...b('l"mp_logmessages" is "0"\n'), 0],
        ])
        ..onPrefix([...ff, ...b('rcon ')], [
          [...ff, ...b('lok\n'), 0],
        ]);
      final notes = <String>[];
      final logOff = RconLiveLog(RconClient(net, clock, '192.0.2.10', 27015, 'pw', setOf('HL')), _LogSock())..onNote = notes.add;
      await clock.run(() => logOff.start(serverIp: '192.0.2.10'));
      final cmdsOff = [for (final g in sOff.got) latin1.decode(g.sublist(4))].where((x) => x.startsWith('rcon')).toList();
      expect(cmdsOff, contains('rcon 1 "pw" mp_logmessages\n'));
      expect(cmdsOff, contains('rcon 1 "pw" mp_logmessages 1\n'));
      expect(notes, ['Chat logging was off on this server. Set mp_logmessages 1.']);
      await clock.run(logOff.stop);
      final afterStop = [for (final g in sOff.got) latin1.decode(g.sublist(4))];
      expect(afterStop.any((c) => c.contains('mp_logmessages 0')), isFalse);

      // HL server with mp_logmessages = 1: probe does NOT send mp_logmessages 1 or emit note
      final sOn = net.udpServer('192.0.2.11', 27015)
        ..on([...ff, ...b('challenge rcon\n')], [
          [...ff, ...b('challenge rcon 2\n')],
        ])
        ..on([...ff, ...b('rcon 2 "pw" mp_logmessages\n')], [
          [...ff, ...b('l"mp_logmessages" is "1"\n'), 0],
        ])
        ..onPrefix([...ff, ...b('rcon ')], [
          [...ff, ...b('lok\n'), 0],
        ]);
      final notesOn = <String>[];
      final logOn = RconLiveLog(RconClient(net, clock, '192.0.2.11', 27015, 'pw', setOf('HL')), _LogSock())..onNote = notesOn.add;
      await clock.run(() => logOn.start(serverIp: '192.0.2.11'));
      final cmdsOn = [for (final g in sOn.got) latin1.decode(g.sublist(4))].where((x) => x.startsWith('rcon')).toList();
      expect(cmdsOn, contains('rcon 2 "pw" mp_logmessages\n'));
      expect(cmdsOn.any((c) => c.contains('mp_logmessages 1')), isFalse);
      expect(notesOn, isEmpty);
      await clock.run(logOn.stop);

      // HL2 server: never probes mp_logmessages
      final hl2Cmds = <String>[];
      net.tcpServer(
        '192.0.2.12',
        27015,
        FakeTcpServer(
          answer: (pk) {
            final bd = ByteData.sublistView(pk);
            final id = bd.getInt32(4, Endian.little);
            final type = bd.getInt32(8, Endian.little);
            if (type == 3) return RconClient.sourcePacket(id, 2, '');
            hl2Cmds.add(utf8.decode(pk.sublist(12, pk.length - 2), allowMalformed: true));
            return RconClient.sourcePacket(id, 0, '');
          },
        ),
      );
      final logHl2 = RconLiveLog(RconClient(net, clock, '192.0.2.12', 27015, 'pw', setOf('HL2')), _LogSock());
      await clock.run(() => logHl2.start(serverIp: '192.0.2.12'));
      expect(hl2Cmds.any((c) => c.contains('mp_logmessages')), isFalse);
      await clock.run(logHl2.stop);
    });
  });

  group('CS2 RCON parsing', () {
    test('parses live CS2 bot status lines without adr column alongside human players', () {
      const status = '''
Server:  Running
-------- Status --------
hostname : Counter-Strike 2
version  : 1.42.0.2/14202 10305 secure  [G:1:1234567]
os/type  : Windows/dedicated
---------players--------
  id     time ping loss      state   rate adr name
   0      BOT    0    0     active      0 'Trapper'
   1    01:23   25    0     active 786432 192.168.1.5:27005 'PlayerOne'
65535 [NoChan]    0    0 challenging      0 'Ghost'
#end
''';
      final players = parseRconPlayers(status);
      expect(players.length, 2);
      expect(players[0].slot, '0');
      expect(players[0].name, 'Trapper');
      expect(players[0].id, 'BOT');
      expect(players[0].ping, '0');
      expect(players[0].address, '');

      expect(players[1].slot, '1');
      expect(players[1].name, 'PlayerOne');
      expect(players[1].id, '');
      expect(players[1].ping, '25');
      expect(players[1].address, '192.168.1.5:27005');
    });

    test('extracts CS2 version from status output and falls back when version command is unknown', () async {
      const cs2Status = '''
-------- Status --------
hostname : Counter-Strike 2
version  : 1.42.0.2/14202 10305 secure
os/type  : Windows/dedicated
''';
      expect(parseRconVersion("Unknown command 'version'!"), '');
      expect(parseRconVersion(cs2Status), '1.42.0.2/14202 10305 secure');

      // RconClient.version() falls back to `status` on Source/CS2 when `version` returns Unknown command.
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '127.0.0.1',
        27015,
        FakeTcpServer(
          answer: (pk) {
            if (pk.length < 12) return null;
            final bd = ByteData.sublistView(pk);
            final id = bd.getInt32(4, Endian.little);
            final type = bd.getInt32(8, Endian.little);
            if (type == 3) {
              return RconClient.sourcePacket(id, 2, '');
            }
            final cmd = utf8.decode(pk.sublist(12, pk.length - 2), allowMalformed: true);
            if (cmd == 'version') {
              return RconClient.sourcePacket(id, 0, "Unknown command 'version'!\n");
            }
            if (cmd == 'status') {
              return RconClient.sourcePacket(id, 0, cs2Status);
            }
            return RconClient.sourcePacket(id, 0, '');
          },
        ),
      );

      final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HL2'));
      final ver = await clock.run(() => cl.version());
      expect(ver, '1.42.0.2/14202 10305 secure');
      cl.close();
    });
  });

  group('live log loopback, Docker/VM NAT, primary LAN, and status IP', () {
    test('rconLogSenderAllowed: strict remote, local-host loopback/LAN IPs + exact /32 RFC1918 serverReportedIp only', () {
      // Native loopback without localIps: only loopback senders allowed.
      for (final target in const ['127.0.0.1', '127.0.0.2', '::1']) {
        for (final ok in const ['127.0.0.1', '127.0.0.2', '::1']) {
          expect(rconLogSenderAllowed(ok, target), isTrue, reason: '$ok -> $target');
        }
        for (final bad in const ['10.0.0.5', '172.18.0.4', '192.168.1.196', '169.254.10.20', '203.0.113.66']) {
          expect(rconLogSenderAllowed(bad, target), isFalse, reason: '$bad -> $target (no fallback)');
        }
      }

      // Loopback with Docker/VM localIps + exact /32 RFC1918 serverReportedIp only (no /24!).
      const hostIps = ['192.168.1.196', '172.26.16.1'];
      for (final ok in const [
        '127.0.0.1',
        '::1',
        '192.168.1.196',
        '::ffff:192.168.1.196',
        '172.26.16.1',
        '172.18.0.4',
      ]) {
        expect(
          rconLogSenderAllowed(ok, '127.0.0.1', localAddress: '192.168.1.196', localIps: hostIps, serverReportedIp: '172.18.0.4'),
          isTrue,
          reason: '$ok -> 127.0.0.1 (LAN fallback)',
        );
      }
      for (final bad in const [
        '172.18.0.1',
        '192.168.1.50',
        '10.0.0.5',
        '172.19.0.4',
        '172.26.16.99',
        '169.254.10.20',
        '203.0.113.66',
        '8.8.8.8',
        '0.0.0.0',
        '2001:db8::1',
      ]) {
        expect(
          rconLogSenderAllowed(bad, '127.0.0.1', localAddress: '192.168.1.196', localIps: hostIps, serverReportedIp: '172.18.0.4'),
          isFalse,
          reason: '$bad -> 127.0.0.1 (LAN fallback must reject)',
        );
      }

      // Host's own LAN IP target (in localIps): allows localIps + exact /32 RFC1918 serverReportedIp, rejects loopback and /24 neighbors.
      for (final ok in const ['192.168.1.196', '::ffff:192.168.1.196', '172.26.16.1', '172.18.0.4']) {
        expect(
          rconLogSenderAllowed(ok, '192.168.1.196', localIps: hostIps, serverReportedIp: '172.18.0.4'),
          isTrue,
          reason: '$ok -> own host LAN IP',
        );
      }
      for (final bad in const ['127.0.0.1', '::1', '172.18.0.1', '192.168.1.50', '203.0.113.66']) {
        expect(
          rconLogSenderAllowed(bad, '192.168.1.196', localIps: hostIps, serverReportedIp: '172.18.0.4'),
          isFalse,
          reason: '$bad -> own host LAN IP must reject',
        );
      }
      // Non-RFC1918 serverReportedIp (public or link-local) is never trusted even on local host targets.
      expect(rconLogSenderAllowed('203.0.113.5', '127.0.0.1', localIps: hostIps, serverReportedIp: '203.0.113.5'), isFalse);
      expect(rconLogSenderAllowed('169.254.10.20', '127.0.0.1', localIps: hostIps, serverReportedIp: '169.254.10.20'), isFalse);

      // Remote and non-local-host LAN targets accept exact serverIp only (with IPv4-mapped IPv6 normalization).
      expect(rconLogSenderAllowed('192.0.2.9', '192.0.2.9'), isTrue);
      expect(rconLogSenderAllowed('::ffff:192.0.2.9', '192.0.2.9'), isTrue);
      for (final bad in const ['127.0.0.1', '192.168.1.196', '172.18.0.4', '203.0.113.66']) {
        expect(
          rconLogSenderAllowed(bad, '192.0.2.9', localAddress: '192.168.1.196', localIps: hostIps, serverReportedIp: '172.18.0.4'),
          isFalse,
          reason: '$bad -> 192.0.2.9',
        );
        expect(rconLogSenderAllowed(bad, '192.168.1.50', localAddress: '192.168.1.196', localIps: hostIps), isFalse);
      }
      expect(rconLogSenderAllowed('192.168.1.50', '192.168.1.50'), isTrue);
    });

    test('RconLiveLog on 127.0.0.1 accepts host LAN/WSL/bridge packets and drops unrelated RFC1918 and public spoofed packets', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('127.0.0.1', 27104)
        ..on([...ff, ...b('challenge rcon\n')], [
          [...ff, ...b('challenge rcon 42\n')],
        ])
        ..onPrefix([...ff, ...b('rcon ')], [
          [...ff, ...b('lok\n'), 0],
        ]);
      final cl = RconClient(net, clock, '127.0.0.1', 27104, 'pw', setOf('HL'));
      final sock = _LogSock();
      final log = RconLiveLog(
        cl,
        sock,
        localIps: const ['192.168.1.196', '172.26.16.1'],
        serverReportedIp: '172.18.0.4',
      );
      final lines = <String>[];
      log.onLine = lines.add;
      await clock.run(() => log.start(serverIp: '127.0.0.1'));
      sock.q
        ..add((Uint8List.fromList([...ff, ...b('log L 12/29/2026 - 20:00:01: Server say "from-lan"\n'), 0]), const Endpoint('192.168.1.196', 50001)))
        ..add((Uint8List.fromList([...ff, ...b('log L 12/29/2026 - 20:00:02: Server say "from-wsl"\n'), 0]), const Endpoint('172.26.16.1', 50002)))
        ..add((Uint8List.fromList([...ff, ...b('log L 12/29/2026 - 20:00:03: Server say "from-loopback"\n'), 0]), const Endpoint('127.0.0.1', 50003)))
        ..add((Uint8List.fromList([...ff, ...b('log L 12/29/2026 - 20:00:04: Server say "from-bridge"\n'), 0]), const Endpoint('172.18.0.4', 50004)))
        ..add((Uint8List.fromList([...ff, ...b('log L 12/29/2026 - 20:00:05: Server say "other-lan-host"\n'), 0]), const Endpoint('192.168.1.99', 50005)))
        ..add((Uint8List.fromList([...ff, ...b('log L 12/29/2026 - 20:00:06: Server say "spoofed"\n'), 0]), const Endpoint('203.0.113.66', 50006)));
      for (var i = 0; i < 16; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(lines.length, 4);
      expect(lines[0], contains('from-lan'));
      expect(lines[1], contains('from-wsl'));
      expect(lines[2], contains('from-loopback'));
      expect(lines[3], contains('from-bridge'));
      expect(log.dropped, 2);
      await clock.run(log.stop);
    });

    test('selectOwnAddressFor switches 127.0.0.1 to primary LAN for Docker/VM serverReportedIp and skips VirtualBox Host-Only', () {
      const nets = [
        ('192.168.56.1', '255.255.255.0'),
        ('192.168.1.196', '255.255.255.0'),
      ];
      // Docker container reporting 172.18.0.4: switches from 127.0.0.1 to primary LAN IP.
      expect(
        selectOwnAddressFor('127.0.0.1', nets, serverReportedIp: '172.18.0.4', defaultRouteIp: '192.168.1.196'),
        '192.168.1.196',
      );
      // Without OS default route, heuristic still skips VirtualBox 192.168.56.x when another LAN exists.
      expect(
        selectOwnAddressFor('127.0.0.1', nets, serverReportedIp: '172.18.0.4'),
        '192.168.1.196',
      );
      // Native server reporting host LAN IP matches subnet directly.
      expect(
        selectOwnAddressFor('127.0.0.1', nets, serverReportedIp: '192.168.1.196'),
        '192.168.1.196',
      );
      // Native server bound to 127.0.0.1 or unknown reported IP stays 127.0.0.1.
      expect(selectOwnAddressFor('127.0.0.1', nets, serverReportedIp: '127.0.0.1'), '127.0.0.1');
      expect(selectOwnAddressFor('127.0.0.1', nets, serverReportedIp: '0.0.0.0'), '127.0.0.1');
      expect(selectOwnAddressFor('127.0.0.1', nets), '127.0.0.1');
      // Remote server picks primary LAN, not VirtualBox Host-Only; direct VirtualBox VM subnet still matches 192.168.56.1.
      expect(
        selectOwnAddressFor('203.0.113.5', nets, defaultRouteIp: '192.168.1.196'),
        '192.168.1.196',
      );
      expect(selectOwnAddressFor('203.0.113.5', nets), '192.168.1.196');
      expect(selectOwnAddressFor('192.168.56.101', nets), '192.168.56.1');
      // Fallback when only 192.168.56.1 exists still returns it.
      expect(
        selectOwnAddressFor('127.0.0.1', const [('192.168.56.1', '255.255.255.0')], serverReportedIp: '172.18.0.4'),
        '192.168.56.1',
      );
      // Longest-prefix subnet match wins over broader /16.
      expect(
        selectOwnAddressFor('10.20.30.40', const [('10.20.0.1', '255.255.0.0'), ('10.20.30.1', '255.255.255.0')]),
        '10.20.30.1',
      );
      // Multicast and reserved (>= 224) addresses are never selected or treated as container LAN targets.
      expect(selectOwnAddressFor('127.0.0.1', nets, serverReportedIp: '224.0.0.1'), '127.0.0.1');
      expect(selectOwnAddressFor('203.0.113.5', const [('224.0.0.1', '255.255.255.0')], defaultRouteIp: '239.255.0.1'), '');
    });

    test('ipForWinIfIndex, defaultRouteIfaceFromProcRoute, and routeIfaceFromProcRoute parse OS routing tables cleanly', () {
      // Synthetic MIB_IPADDRTABLE with 2 entries: ifIndex 6 = 192.168.56.1, ifIndex 14 = 192.168.1.196.
      final buf = ByteData(4 + 24 * 2);
      buf.setUint32(0, 2, Endian.little);
      // Row 0: 192.168.56.1, idx=6, mask=255.255.255.0, primary
      buf.setUint32(4, 0xC0A83801, Endian.big);
      buf.setUint32(8, 6, Endian.little);
      buf.setUint32(12, 0xFFFFFF00, Endian.big);
      buf.setUint16(26, 0x0001, Endian.little);
      // Row 1: 192.168.1.196, idx=14, mask=255.255.255.0, primary
      buf.setUint32(28, 0xC0A801C4, Endian.big);
      buf.setUint32(32, 14, Endian.little);
      buf.setUint32(36, 0xFFFFFF00, Endian.big);
      buf.setUint16(50, 0x0001, Endian.little);
      final bytes = buf.buffer.asUint8List();
      expect(ipForWinIfIndex(bytes, 14), '192.168.1.196');
      expect(ipForWinIfIndex(bytes, 6), '192.168.56.1');
      expect(ipForWinIfIndex(bytes, 99), isNull);

      const procRoute = '''
Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT
vboxnet0\t0038A8C0\t00000000\t0001\t0\t0\t0\t00FFFFFF\t0\t0\t0
wg0\t0000000A\t00000000\t0001\t0\t0\t50\t000000FF\t0\t0\t0
tun0\t0002010A\t00000000\t0001\t0\t0\t200\t00FFFFFF\t0\t0\t0
down0\t0002010A\t00000000\t0000\t0\t0\t1\tFFFFFFFF\t0\t0\t0
wlan0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0
eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0
''';
      expect(defaultRouteIfaceFromProcRoute(procRoute), 'eth0');
      expect(routeIfaceFromProcRoute(procRoute, '1.1.1.1'), 'eth0');
      expect(routeIfaceFromProcRoute(procRoute, '192.168.56.101'), 'vboxnet0');
      expect(routeIfaceFromProcRoute(procRoute, '10.1.2.55'), 'tun0');
      expect(routeIfaceFromProcRoute(procRoute, '10.9.9.9'), 'wg0');
    });

    test('parseRconStatusIp extracts tcp/ip and udp/ip and rejects malformed trailing suffixes', () {
      const goldsrcStatus = '''
hostname:  Half-Life Deathmatch
version :  43/1.0.1.6 1054 insecure
tcp/ip  :  172.18.0.4:27104
map     :  crossfire at: 0 x, 0 y, 0 z
players :  0 active (16 max)
''';
      const sourceStatus = '''
hostname: Counter-Strike: Source
version : 6630498/24 6630498 secure
udp/ip  : 172.18.0.5:27015  (public ip: 203.0.113.5)
map     : de_dust2 at: 0 x, 0 y, 0 z
''';
      expect(parseRconStatusIp(goldsrcStatus), '172.18.0.4');
      expect(parseRconStatusIp(sourceStatus), '172.18.0.5');
      expect(parseRconStatusIp('tcp/ip : 127.0.0.1:27015\n'), '127.0.0.1');
      expect(parseRconStatusIp('tcp/ip : 172.18.0.4\n'), '172.18.0.4');
      expect(parseRconStatusIp('tcp/ip : 172.18.0.4:27015.5\n'), '');
      expect(parseRconStatusIp('tcp/ip : 172.18.0.4.5\n'), '');
      expect(parseRconStatusIp('tcp/ip : 172.18.0.4:123456\n'), '');
      expect(parseRconStatusIp('tcp/ip : 999.999.999.999:27015\n'), '');
      expect(parseRconStatusIp('hostname: no ip line\n'), '');
    });

    test('openLogSocket rejects duplicate fixed UDP port with LogPortInUseException and releases on close', () async {
      final first = await openLogSocket('127.0.0.1');
      expect(first, isNotNull);
      final fixedPort = first!.port;
      try {
        await expectLater(
          openLogSocket('127.0.0.1', port: fixedPort),
          throwsA(isA<LogPortInUseException>().having((e) => e.port, 'port', fixedPort)),
        );
      } finally {
        first.close();
      }
      // Allow the OS event loop a brief moment to finish closing the underlying UDP descriptor.
      LogSocket? reopened;
      for (var attempt = 0; attempt < 20; attempt++) {
        try {
          reopened = await openLogSocket('127.0.0.1', port: fixedPort);
          break;
        } on LogPortInUseException {
          if (attempt == 19) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      }
      expect(reopened, isNotNull);
      expect(reopened!.port, fixedPort);
      reopened.close();
    });

    test('ownAddressFor keeps 127.0.0.1 for native loopback and resolves host LAN for Docker serverReportedIp', () async {
      expect(await ownAddressFor('127.0.0.1'), '127.0.0.1');
      expect(await ownAddressFor('127.0.0.1', serverReportedIp: '127.0.0.1'), '127.0.0.1');
      final resolved = await ownAddressFor('127.0.0.1', serverReportedIp: '172.18.0.4');
      expect(parseIPv4(resolved), isNotNull);
    });
  });
}
