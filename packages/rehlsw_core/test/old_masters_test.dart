// Hand case `old-masters` (03 rules 1, 2, 24a, 27a to 27f; 01 rule 41; 02 rule 44): community masters of old games after
// GameSpy. Expected bytes come from a separate Python reader that the real masters answered
// (docs/reference/master-sources-2026-12-01.md); names and addresses here are stand-ins.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/legacy_text.dart' show RawText, legacyMaxBytes, rawText;
import 'package:rehlsw_core/src/query/ut2004.dart' show utInfoRequest;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);
List<String> _eps(Iterable<Endpoint> l) => [for (final e in l) '${e.host}:${e.port}'];

Uint8List _be32(int v) => Uint8List.fromList([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);
Uint8List _ent(String ip, int port) => Uint8List.fromList([...v4Bytes(ip)!, port >> 8, port & 0xFF]);

/// A whole AvP2 answer for the nonce 00 01 .. 0F: three servers and one bad line.
const String _avp2Answer = '3130300141796c204d6173746572205365727665722056657273696f6e20312e30025d000000a1b2c3d4e5f607187d3ab5b1092ebeb9'
    '2fd40eb9d99226b27c0cbcb0090abab139cb0bb8d99226b8600ab5b20337b3b038ef50e6838377e66e5ae0ec4365f8fb0bd70ebad99338b97f'
    '08aabd0b31beb930d5348b002132435465768798';

void main() {
  final cat = shippedCatalog();

  group('sources', () {
    test('a gsm part may follow other parts; the GameSpy names come from gs1, gsm and pws', () {
      expect(sourceParts('avp2m:master.example.org;gsm:avp2:K1;avp2ph:K2'), ['avp2m:master.example.org', 'gsm:avp2:K1;avp2ph:K2']);
      expect(sourceParts('gsm:a:K;b:K'), ['gsm:a:K;b:K']);
      expect(sourceParts('valve:appid=1; won2 ;'), ['valve:appid=1', 'won2']);
      expect(gameSpyNamesOf('pws:opflashr:K;gsm:opflash:K;opflashr:K'), ['opflashr', 'opflash', 'opflashr']);
      expect(gameSpyNamesOf('w3d:ren;gs1:ccrenegade:K'), ['ccrenegade']);
      expect(gameSpyNamesOf('w3d:ren'), isEmpty);
    });

    test('the new kinds are read; the shipped games use them and keep their GameSpy names', () {
      for (final k in ['pws', 'avp2m', 'w3d']) {
        expect(internetKinds, contains(k));
      }
      expect(gameSpyNames(cat.byKey('avp2')!), ['avp2', 'avp2ph']);
      expect(gameSpyNames(cat.byKey('opflashpoint')!), contains('opflashr'));
      expect(sourceParts(cat.byKey('renegade')!.onlineSource).first, 'w3d:ren');
      expect(cat.masterLists['powerserver'], isNotEmpty);
    });
  });

  group('GameSpy challenge (rule 24a)', () {
    test('the text up to the next backslash, punctuation too', () {
      expect(gsChallenge(r'\basic\\secure\IQXEFR'), 'IQXEFR');
      expect(gsChallenge(r'\basic\\secure\],?103'), '],?103');
      expect(gsChallenge(r'\basic\\secure\/6!`#Z\final\'), '/6!`#Z');
      expect(gsChallenge(r'\basic\\secure\' + 'A' * 65), isNull, reason: 'longer than 64');
      expect(gsChallenge(r'\basic\\secure\'), isNull);
    });

    test('enctype 2 and 3 XOR the key into the answer before the encoding', () {
      expect(gsValidate('IQXEFR', 'Z5Nfb0'), 'Yu4h5v0e');
      expect(gsValidate('],?103', 'Y3k7x1', xorKey: true), 'hJrgANZp');
    });
  });

  group('PowerServer (rules 27a, 27b)', () {
    test('the request, the enctype 3 answer, IPv6 skipped', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final body = concatBytes([
        [0xFF, 0xFF, 0xFF, 0xFF], _be32(12), _be32(18), _ent('198.51.100.20', 2303), _ent('198.51.100.21', 2316), List<int>.filled(18, 1),
      ]);
      final s = FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\],?103'), answer: (_) => body, closeAfterAnswer: true);
      net.tcpServer('127.0.0.1', 43121, s);
      final r = await clock.run(() => powerServerQuery(env, '127.0.0.1:43121', 'opflashr', 'Y3k7x1'));
      expect([for (final g in s.got) latin1Of(g)],
          [r'\gamename\opflashr\gamever\1.99\location\0\validate\hJrgANZp\enctype\3\final\\queryid\1.1\\list\cmp\gamename\opflashr\final\']);
      expect(r.answered, isTrue);
      expect(_eps(r.servers), ['198.51.100.20:2303', '198.51.100.21:2316']);
    });

    test('counts that do not fit are refused whole', () {
      final head = [0xFF, 0xFF, 0xFF, 0xFF];
      expect(parsePowerServerList(concatBytes([head, _be32(0), _be32(0)])), isEmpty);
      expect(parsePowerServerList(concatBytes([head, _be32(7), _be32(0), List<int>.filled(7, 1)])), isNull, reason: 'no multiple of 6');
      expect(parsePowerServerList(concatBytes([head, _be32(12), _be32(0), _ent('198.51.100.20', 2303)])), isNull, reason: 'longer than the answer');
      expect(parsePowerServerList(concatBytes([[0, 0, 0, 0], _be32(0), _be32(0)])), isNull);
      expect(parsePowerServerList(concatBytes([head, _be32(-6), _be32(0)])), isNull);
      expect(parsePowerServerList(Uint8List(70000)), isNull, reason: '64 KB at most');
      expect(parsePowerServerList(concatBytes([head, _be32(6), _be32(0), _ent('198.51.100.20', 0)])), isEmpty, reason: 'port 0');
    });
  });

  group('AvP2 master (rules 27c, 27d)', () {
    final nonce = [for (var i = 0; i < 16; i++) i];

    test('the request and the decoded list', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final s = FakeTcpServer(answer: (_) => _hex(_avp2Answer), closeAfterAnswer: true);
      net.tcpServer('127.0.0.1', 43122, s);
      final r = await clock.run(() => avp2Query(env, '127.0.0.1', 43122, nonce: nonce));
      expect([for (final g in s.got) hexOf(g)], [hexOf(avp2Request(nonce))]);
      expect(hexOf(avp2Request(nonce)).replaceAll(' ', '').toLowerCase(), startsWith('30303201000102'));
      expect(r.answered, isTrue);
      expect(_eps(r.servers), ['198.51.100.10:27888', '198.51.100.11:27889', '203.0.113.5:15110']);
    });

    test('a wrong nonce gives no list; broken framing is refused', () {
      final raw = _hex(_avp2Answer);
      expect(decodeAvp2(raw, [for (var i = 0; i < 16; i++) 0x55]), isNull, reason: 'the count does not decode');
      expect(decodeAvp2(raw, nonce.sublist(0, 8)), isNull);
      expect(decodeAvp2(Uint8List.sublistView(raw, 0, raw.length - 1), nonce), isNull, reason: 'body shorter than its length');
      final noBanner = Uint8List.fromList([for (final b in raw) b == 0x02 ? 0x03 : b]);
      expect(decodeAvp2(noBanner, nonce), isNull);
      final big = Uint8List.fromList([0x02, ...le32(70000), ...List<int>.filled(70000, 0)]);
      expect(decodeAvp2(big, nonce), isNull, reason: '64 KB at most');
      final long = Uint8List.fromList([...List<int>.filled(300, 0x41), ...raw.sublist(raw.indexOf(0x02))]);
      expect(decodeAvp2(long, nonce), isNull, reason: 'banner over 256 bytes');
    });

    test('the whole list of the shipped game: master, then the servers asked with GameSpy', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..names['master.avp2msp.com'] = '9.9.9.20';
      // the master answers whatever nonce came: the body is coded for the nonce of the request
      net.tcpServer('9.9.9.20', 28900, FakeTcpServer(answer: (got) {
        const text = '2\x019.9.9.21:27888\n9.9.9.22:27889\n\x02';
        final b = Uint8List.fromList([...List<int>.filled(8, 0x5A), ...latin1.encode(text), 0, ...List<int>.filled(8, 0xA5)]);
        for (final k in [avp2Key, got.sublist(4, 12), b.sublist(0, 8), got.sublist(12, 20), b.sublist(b.length - 8)]) {
          for (var i = 0; i < b.length - 17; i++) {
            b[8 + i] ^= k[i % k.length];
          }
        }
        return [...latin1.encode('100\x01Ayl Master Server Version 1.0\x02'), ...le32(b.length), ...b];
      }, closeAfterAnswer: true));
      net.udpServer('9.9.9.21', 27888).on(latin1.encode(r'\info\'), [latin1.encode(r'\hostname\Hunt\hostport\27888\mapname\dm_auriga\numplayers\1\maxplayers\16\final\')]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => internetList(env, cat.byKey('avp2')!));
      expect([for (final f in r.rows) '${f.host}:${f.port} ${f.name}'], ['9.9.9.21:27888 Hunt']);
      expect(r.sources.any((s) => s.name == 'master.avp2msp.com' && s.count == 2), isTrue, reason: 'both listed servers counted');
    });
  });

  group('W3D Hub (rules 27e, 27f)', () {
    const body = '[{"status":{"name":"Stand-in Marathon","map":"C&C_Islands.mix","maxplayers":60,"numplayers":18,"players":[]},'
        '"id":"a","game":"ren","channel":"release","address":"198.51.100.30","port":4848,"region":"Europe"},'
        '{"status":{"name":"Stand-in Co-op","map":"M07.mix","maxplayers":16,"players":[{"nick":"x"},{"nick":"y"}],"password":true},'
        '"id":"b","game":"ren","channel":"release","address":"198.51.100.31","port":7812,"region":"North America"},'
        '{"status":{"name":"Other game","map":"x.mix","maxplayers":40},"id":"c","game":"apb","address":"198.51.100.32","port":7040},'
        '{"status":{"name":"Private"},"id":"d","game":"ren","address":"10.0.0.5","port":4848},'
        '{"status":{"name":"Bad port"},"id":"e","game":"ren","address":"198.51.100.33","port":70000},'
        '{"id":"f","game":"ren","address":"198.51.100.34","port":21000}]';

    test('rows of the game as listed, unqueried', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..web[w3dUrl] = (u, h) => HttpAnswer(200, Uint8List.fromList(utf8.encode(body)));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final r = await clock.run(() => w3dMaster(env, cat.byKey('renegade')!, 'w3d:ren'));
      expect([for (final f in r.rows) '${f.host}:${f.port}|${f.name}|${f.map}|${f.players}/${f.max}|${f.password}'], [
        '198.51.100.30:4848|Stand-in Marathon|C&C_Islands|18/60|false',
        '198.51.100.31:7812|Stand-in Co-op|M07|2/16|true',
        '198.51.100.34:21000|||0/0|false',
      ]);
      expect(r.rows.every((ServerRecord f) => f.game == cat.byKey('renegade')!.name && f.pingMs == 0), isTrue);
      expect(net.sentTo, isEmpty, reason: 'no server is asked');
    });

    test('a bad game word, a failure and a deep body give no rows', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      expect((await clock.run(() => w3dMaster(env, cat.byKey('renegade')!, 'w3d:REN!'))).rows, isEmpty);
      expect((await clock.run(() => w3dMaster(env, cat.byKey('renegade')!, 'w3d:ren'))).note, 'The W3D Hub list could not be read.');
      expect(parseW3d('[${'[' * 20}${']' * 20}]', 'ren', 'R'), isEmpty);
      expect(parseW3d('{"game":"ren"}', 'ren', 'R'), isEmpty);
    });

    test('names and maps go through the one display cleaner (16 X10): direction, format and private use characters out', () {
      String ch(int c) => String.fromCharCode(c);
      final json = jsonEncode([
        {
          'game': 'ren',
          'address': '198.51.100.30',
          'port': 4848,
          'status': {'name': 'A${ch(0x202E)}B${ch(0x200B)}C${ch(0xE000)}D', 'map': 'M${ch(0x2066)}X.mix'},
        },
      ]);
      final rows = parseW3d(json, 'ren', 'R');
      expect([for (final f in rows) '${f.name}|${f.map}'], ['ABCD|MX']);
      // the OpenRA list (03 rule 31) the W3D reader was made after
      final ra = jsonEncode([
        {'mods': 'ra@release', 'address': '198.51.100.30:1234', 'name': 'A${ch(0x202E)}B${ch(0x200B)}C${ch(0xE000)}D', 'map': 'M${ch(0x2066)}X'},
      ]);
      expect([for (final f in parseOpenRa(ra, 'ra', 'Red Alert', 'openra')) '${f.name}|${f.map}'], ['ABCD|MX']);
    });
  });

  group('GameSpy name filter (01 rule 41, 02 rule 44)', () {
    ServerRecord row(String gameKey) =>
        ServerRecord(name: 'x', game: 'Unreal', players: 0, max: 8, map: '', pingMs: 1, host: '198.51.100.40', port: 7777, gameKey: gameKey);

    test('another game\'s GameSpy name is left out of the list', () {
      final unreal = cat.byKey('unreal')!;
      expect(listKeeps(cat, unreal, row('ut')), isFalse, reason: 'gs4u sends the UT99 list for unreal');
      expect(listKeeps(cat, unreal, row('unreal')), isTrue);
      expect(listKeeps(cat, unreal, row('')), isTrue);
      expect(listKeeps(cat, unreal, row('somethingnew')), isTrue, reason: 'a name no game has is not judged');
      expect(listKeeps(cat, cat.byKey('ut99')!, row('ut')), isTrue);
    });

    test('a name of another part of the same game is this game\'s (each part is asked with its own source)', () {
      final ofp = cat.byKey('opflashpoint')!;
      expect(gameSpyNamesOf(ofp.onlineSource), containsAll(['opflashr', 'opflash']));
      final pws = ofp.copyWith(onlineSource: 'pws:opflashr:Y3k7x1');
      expect(listKeeps(cat, pws, row('opflash')), isTrue, reason: 'opflash is a GameSpy name of Operation Flashpoint itself');
      expect(listKeeps(cat, pws, row('ut')), isFalse);
    });

    test('the probe takes the gamename of the status answer', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.udpServer('198.51.100.41', 7778)
        ..on(latin1.encode(r'\info\'), [latin1.encode(r'\hostname\UT Server\hostport\7777\mapname\DM-Deck16][\numplayers\0\maxplayers\16\final\\queryid\1.1')])
        ..on(latin1.encode(r'\status\'), [latin1.encode(r'\gamename\ut\gamever\469\hostname\UT Server\hostport\7777\final\\queryid\2.1')]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final asUt = await clock.run(() => Queries(env).probeServer(cat.byKey('ut99')!, '198.51.100.41', 7777));
      expect(asUt?.gameKey, 'ut');
      final asUnreal = await clock.run(() => Queries(env).probeServer(cat.byKey('unreal')!, '198.51.100.41', 7777));
      expect(asUnreal, isNull, reason: 'a UT99 server is no Unreal row');
    });
  });

  group('GameSpy master skipped for a name (03 rule 26a)', () {
    Future<FakeNetwork> scan(String key) async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..names['ms4u.gs4u.net'] = '9.9.9.30';
      net.tcpServer('9.9.9.30', 28900,
          FakeTcpServer(greeting: latin1Bytes(r'\basic\\secure\IQXEFR'), answer: (_) => latin1Bytes(r'\ip\9.9.9.31:7778\final\'), closeAfterAnswer: true));
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      await clock.run(() => internetList(env, cat.byKey(key)!));
      return net;
    }

    test('gs4u is not asked for unreal, its servers are not queried; ut still asks it', () async {
      expect(cat.masterLists['gamespy-skip'], contains('ms4u.gs4u.net/unreal'));
      final unreal = await scan('unreal');
      expect(unreal.sentTo.where((e) => e.host.startsWith('9.9.9.3')), isEmpty);
      final ut = await scan('ut99');
      expect(ut.sentTo.map((e) => '$e'), containsAll(['9.9.9.30:28900', '9.9.9.31:7778']));
    });
  });

  group('UT2004 second pass on game port + 10 (03 rule 30a)', () {
    Uint8List fs(String s) => concatBytes([[s.length + 1], latin1Bytes(s), [0]]);
    Uint8List pk(List<int> body) => concatBytes([le32(body.length), body]);
    Uint8List rec(String ip, int gp, int qp) =>
        concatBytes([v4Bytes(ip)!, le16(gp), le16(qp), fs('S'), fs('DM-Rankin'), fs('xDeathMatch'), [0, 16], le32(0)]);

    test('a server silent on the query port answers GameSpy on + 10; one row each, never asked twice', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..names['ut2004master.333networks.com'] = '9.9.9.40';
      var n = 0;
      net.tcpServer(
          '9.9.9.40',
          28902,
          FakeTcpServer(
            greeting: pk(fs('CHALLENGE')),
            answer: (_) => switch (++n) {
              1 => pk(fs('APPROVED')),
              2 => pk(fs('VERIFIED')),
              3 => concatBytes([pk(le32(3)), pk(rec('9.9.9.41', 7777, 7778)), pk(rec('9.9.9.42', 7777, 7778)), pk(rec('9.9.9.43', 7777, 7778))]),
              _ => null,
            },
          ));
      final native = concatBytes([
        [0x80, 0, 0, 0, 0],
        List<int>.filled(13, 0),
        fs('Native A'), fs('DM-Rankin'), fs('xDeathMatch'), le32(2), le32(16),
      ]);
      net.udpServer('9.9.9.41', 7778).on(utInfoRequest, [native]);
      net.udpServer('9.9.9.42', 7787)
          .on(latin1.encode(r'\info\'), [latin1.encode(r'\hostname\GameSpy B\hostport\7777\mapname\DM-Deck17\numplayers\1\maxplayers\8\final\')]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final listed = <String>[];
      final r = await clock.run(() => InternetLists(env).list(cat.byKey('ut2004')!, listed: (rows) {
            listed.addAll([for (final f in rows) '${f.host}:${f.port}/${f.queryPort}']);
          }));
      expect(listed, ['9.9.9.41:7777/7778', '9.9.9.42:7777/7778', '9.9.9.43:7777/7778'], reason: 'listed with the game port');
      expect([for (final f in r.rows) '${f.host}:${f.port}/${f.queryPort} ${f.name}'], ['9.9.9.41:7777/7778 Native A', '9.9.9.42:7777/7787 GameSpy B']);
      expect(net.sentTo.where((e) => e.host == '9.9.9.41' && e.port == 7787), isEmpty, reason: 'an answered server is not asked again');
      expect(net.sentTo.where((e) => e.host == '9.9.9.43' && e.port == 7787), isNotEmpty, reason: 'the silent one is asked on + 10');
    });

    test('an answer on + 10 keeps the listed game port; an own query port that answered is not asked again', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock)..names['ut2004master.333networks.com'] = '9.9.9.40';
      var n = 0;
      net.tcpServer(
          '9.9.9.40',
          28902,
          FakeTcpServer(
            greeting: pk(fs('CHALLENGE')),
            answer: (_) => switch (++n) {
              1 => pk(fs('APPROVED')),
              2 => pk(fs('VERIFIED')),
              3 => concatBytes([pk(le32(2)), pk(rec('9.9.9.44', 7777, 7790)), pk(rec('9.9.9.45', 7777, 7778))]),
              _ => null,
            },
          ));
      final native = concatBytes([
        [0x80, 0, 0, 0, 0],
        List<int>.filled(13, 0),
        fs('Native C'), fs('DM-Rankin'), fs('xDeathMatch'), le32(2), le32(16),
      ]);
      net.udpServer('9.9.9.44', 7790).on(utInfoRequest, [native]);
      // no hostport in the answer
      net.udpServer('9.9.9.45', 7787)
          .on(latin1.encode(r'\info\'), [latin1.encode(r'\hostname\GameSpy D\mapname\DM-Deck17\numplayers\1\maxplayers\8\final\')]);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final found = <String>[];
      final r = await clock.run(() => InternetLists(env).list(cat.byKey('ut2004')!, found: (f) => found.add('${f.host}:${f.port}/${f.queryPort}')));
      final d = [for (final f in r.rows) if (f.host == '9.9.9.45') '${f.host}:${f.port}/${f.queryPort}'];
      expect(d, ['9.9.9.45:7777/7787'], reason: 'the row keeps the game port of the list');
      expect(found, contains('9.9.9.45:7777/7787'));
      expect(net.sentTo.where((e) => e.host == '9.9.9.44' && e.port == 7787), isEmpty, reason: 'it answered on its own query port');
    });
  });

  group('parser bounds (audit 2026-12-01)', () {
    test('gamespyQuery skips overflowing and zero ports without throwing', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      net.tcpServer(
          '127.0.0.1',
          28900,
          FakeTcpServer(
            greeting: latin1Bytes(r'\basic\\secure\IQXEFR'),
            answer: (_) => latin1Bytes(r'\ip\198.51.100.1:99999999999999999999999999999\ip\198.51.100.2:0\ip\198.51.100.3:27015\final\'),
            closeAfterAnswer: true,
          ));
      final r = await clock.run(() => gamespyQuery(env, '127.0.0.1:28900', 'ut', 'Z5Nfb0'));
      expect(r.answered, isTrue);
      expect(_eps(r.servers), ['198.51.100.3:27015']);
    });

    test('ut2004Query strips bidi and control characters from master fields', () async {
      Uint8List pk(List<int> body) => concatBytes([le32(body.length), body]);
      Uint8List fs(String s) => concatBytes([[s.length + 1], latin1Bytes(s), [0]]);
      Uint8List fsUtf16(String s) {
        final cu = [...s.codeUnits, 0];
        final len = cu.length;
        // negative compact string: bit 7 set, bit 6 clear when len < 64
        final b = BytesBuilder()..addByte(0x80 | len);
        for (final u in cu) {
          b..addByte(u & 0xFF)..addByte((u >> 8) & 0xFF);
        }
        return b.takeBytes();
      }

      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      var n = 0;
      net.tcpServer(
          '127.0.0.1',
          28902,
          FakeTcpServer(
            greeting: pk(fs('CHALLENGE')),
            answer: (_) => switch (++n) {
              1 => pk(fs('APPROVED')),
              2 => pk(fs('VERIFIED')),
              3 => concatBytes([
                pk(le32(1)),
                pk(concatBytes([
                  v4Bytes('198.51.100.9')!, le16(7777), le16(7778),
                  fsUtf16('Bad\u202EName\x07'), fs('DM-Map'), fs('Group'), [1, 8],
                ])),
              ]),
              _ => null,
            },
          ));
      final r = await clock.run(() => ut2004Query(env, '127.0.0.1', 28902));
      expect(r.servers.single.name, 'BadName');
    });

    test('rawText bounds oversized high-byte strings to legacyMaxBytes', () {
      // 10000 bytes of valid 2-byte UTF-8 (5000 chars 'é' = C3 A9)
      final big = String.fromCharCodes([for (var i = 0; i < 5000; i++) ...const [0xC3, 0xA9]]);
      expect(rawText(big, RawText.latin1).length, lessThanOrEqualTo(legacyMaxBytes));
    });
  });
}
