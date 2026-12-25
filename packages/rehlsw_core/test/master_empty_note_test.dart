/// Tests distinguishing an empty master answer from no master answer (03-masters rule 3).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

Catalog _testCatalog() => Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - _masters.yml\n',
      'games/_masters.yml': 'master-lists:\n  gamespy:\n    - 198.51.100.10\n  ut2k4:\n    - 198.51.100.20\n',
    }));

Uint8List _utStr(String s) => concatBytes([[s.length + 1], latin1Bytes(s), [0]]);
Uint8List _utPk(List<int> body) => concatBytes([le32(body.length), body]);
Uint8List _utRec(String ip, int gp, int qp, String name, String map, String grp) =>
    concatBytes([v4Bytes(ip)!, le16(gp), le16(qp), _utStr(name), _utStr(map), _utStr(grp), [2, 16], le32(0)]);

FakeTcpServer _utMaster(List<int> Function() listPayload) {
  var step = 0;
  return FakeTcpServer(
    greeting: _utPk(_utStr('CHALLENGE')),
    answer: (_) => switch (++step) {
      1 => _utPk(_utStr('APPROVED')),
      2 => _utPk(_utStr('VERIFIED')),
      3 => listPayload(),
      _ => null,
    },
  );
}

void main() {
  final cat = _testCatalog();
  final gsGame = GameDef(key: 'armedassault', name: 'Armed Assault', family: 'gs1', onlineSource: 'gs1:armedass:peprUy');
  final gsmGame = GameDef(key: 'avp2', name: 'Aliens versus Predator 2', family: 'gs1', onlineSource: 'gsm:avp2:Df3M6Z;avp2demo:Df3M6Z');
  final roGame = GameDef(key: 'redorchestra', name: 'Red Orchestra', family: 'gs1', onlineSource: 'ut2k4:ROTeamGame');

  group('GameSpy empty vs no answer (03 rule 3)', () {
    test('master answers cleanly with \\final\\ and 0 servers -> No servers listed', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => latin1Bytes(r'\final\'), closeAfterAnswer: true),
      );
      net.web['https://master.333networks.com/json/armedass'] = (_, _) => HttpAnswer(404, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No servers listed for Armed Assault.');
    });

    test('333networks JSON answers HTTP 200 [] while GameSpy master is silent -> No servers listed', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.web['https://master.333networks.com/json/armedass'] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('[]')));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No servers listed for Armed Assault.');
    });

    test('333networks JSON answers HTTP 200 [[],{"total":0}] while GameSpy master is silent -> No servers listed', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.web['https://master.333networks.com/json/armedass'] =
          (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('[[],{"total":0,"players":0}]')));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No servers listed for Armed Assault.');
    });

    test('gsm: one pair gets empty \\final\\ while others fail -> No servers listed', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(
          greeting: latin1Bytes(r'\basic\\secure\ABCDEF'),
          answer: (got) => latin1Of(got).contains(r'\gamename\avp2\') ? latin1Bytes(r'\final\') : null,
          closeAfterAnswer: true,
        ),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsmGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No servers listed for Aliens versus Predator 2.');
    });

    test('master silent and 333networks fails -> No master server answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.web['https://master.333networks.com/json/armedass'] = (_, _) => HttpAnswer(503, Uint8List(0));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No master server answered.');
    });

    test('master drops after greeting without \\final\\ -> No master server answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => null, closeAfterAnswer: true),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No master server answered.');
    });

    test('master returns \\error\\...\\final\\ -> treated as not answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => latin1Bytes(r'\error\Unknown game\final\'), closeAfterAnswer: true),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final q = await clock.run(() => gamespyQuery(env, '198.51.100.10:28900', 'armedass', 'peprUy'));
      expect(q.servers, isEmpty);
      expect(q.answered, isFalse);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.note, 'No master server answered.');
    });

    test('all sources switched off -> No master server answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => latin1Bytes(r'\final\'), closeAfterAnswer: true),
      );
      net.web['https://master.333networks.com/json/armedass'] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('[]')));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame, off: {'198.51.100.10', 'master.333networks.com'}));
      expect(r.rows, isEmpty);
      expect(r.note, 'No master server answered.');
    });

    test('master lists a server that does not answer -> listed servers but none answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => latin1Bytes(r'\ip\93.184.216.50:2303\final\'), closeAfterAnswer: true),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, gsGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'The master servers listed servers but none answered.');
    });
  });

  group('UT2004 empty vs no answer (03 rule 3)', () {
    test('master answers cleanly with 0 servers -> No servers listed', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer('198.51.100.20', 28902, _utMaster(() => _utPk(le32(0))));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, roGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No servers listed for Red Orchestra.');
    });

    test('master answers with only other groups -> No servers listed', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.20',
        28902,
        _utMaster(() => concatBytes([_utPk(le32(1)), _utPk(_utRec('198.51.100.60', 7777, 7778, 'DM', 'DM-Rankin', 'xDeathMatch'))])),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, roGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No servers listed for Red Orchestra.');
    });

    test('master silent -> No UT2004 master server answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, roGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No UT2004 master server answered.');
    });

    test('master fails handshake -> No UT2004 master server answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer('198.51.100.20', 28902, FakeTcpServer(greeting: _utPk(_utStr('CHALLENGE')), answer: (_) => null));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, roGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'No UT2004 master server answered.');
    });

    test('master switched off -> No UT2004 master server answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer('198.51.100.20', 28902, _utMaster(() => _utPk(le32(0))));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, roGame, off: {'198.51.100.20'}));
      expect(r.rows, isEmpty);
      expect(r.note, 'No UT2004 master server answered.');
    });

    test('master lists matching server that does not answer -> listed servers but none answered', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.20',
        28902,
        _utMaster(() => concatBytes([_utPk(le32(1)), _utPk(_utRec('93.184.216.61', 7757, 7758, 'RO Server', 'RO-Danzig', 'ROTeamGame'))])),
      );
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, roGame));
      expect(r.rows, isEmpty);
      expect(r.note, 'The master servers listed servers but none answered.');
    });
  });

  group('backwards-compatible list helpers', () {
    test('gamespyList, ut2004List, and json333 keep their list return types', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.tcpServer(
        '198.51.100.10',
        28900,
        FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\ABCDEF'), answer: (_) => latin1Bytes(r'\final\'), closeAfterAnswer: true),
      );
      net.tcpServer('198.51.100.20', 28902, _utMaster(() => _utPk(le32(0))));
      net.web['https://master.333networks.com/json/armedass'] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode('[]')));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      expect(await clock.run(() => gamespyList(env, '198.51.100.10:28900', 'armedass', 'peprUy')), isEmpty);
      expect(await clock.run(() => ut2004List(env, '198.51.100.20', 28902)), isEmpty);
      expect(await clock.run(() => json333(env, gsGame, 'armedass', const MasterRun(collect: true))), isEmpty);
    });
  });
}
