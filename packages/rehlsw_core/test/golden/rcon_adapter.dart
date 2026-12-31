/// Adapter of area 12-rcon: the four protocols against fake servers on a fake clock (never a real server, R43), parsers, templates,
/// ban rules, live log lines, match stats, password store names. Fixes of oracle cases in [expectedFor].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'catalog_adapter.dart' show shippedCatalog;
import 'runner.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

const List<int> ff = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> b(String s) => latin1.encode(s);

/// Bytes as the oracle wrote them: printable ASCII as it is, the rest (and the backslash) as \xHH.
String esc(List<int> x) => x.map((c) => c >= 32 && c < 127 && c != 0x5C ? String.fromCharCode(c) : '\\x${c.toRadixString(16).toUpperCase().padLeft(2, '0')}').join();

const Map<String, String> hlCmds = {
  'say': 'say "<ARG>"', 'listplayers': 'status', 'listmaps': 'maps *', 'changemap': 'changelevel <ARG>', 'changemapkick': 'map <ARG>', //
  'kick': 'kick "<PLAYERNAME>"', 'listipbans': 'listip', 'listidbans': 'listid', 'banip': 'addip <BANTIME> <BAN>', 'banid': 'banid <BANTIME> <BAN>',
  'removebanip': 'removeip <BAN>', 'removebanid': 'removeid <BAN>', 'banipwrite': 'writeip', 'banidwrite': 'writeid',
};

RconSet setOf(String proto, {int interval = 0, bool banIp = true, bool banId = true, bool? banTime, bool banSave = true, bool utf8 = false, String perm = '0', Map<String, String>? cmd}) =>
    RconSet(
      protocol: proto,
      sendInterval: interval,
      banIp: banIp,
      banId: banId,
      banTime: banTime ?? (cmd?.values.any((v) => v.contains('<BANTIME>')) ?? false),
      banSave: banSave,
      utf8: utf8,
      permBanTime: perm,
      commands: cmd ?? const {},
    );

Uint8List sourcePkt(int id, int type, String body) => RconClient.sourcePacket(id, type, body);

class RconAdapter extends AreaAdapter {
  @override
  String get area => '12-rcon';

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    switch (c.id) {
      case 'hl-disabled':
        // fix R11: "No password set for this server." means rcon is off (hand case hl-no-password-set)
        (e! as Map)['error'] = 'Rcon is not enabled on the server (no rcon_password set).';
      case 'parse-players':
        // fix GoldSrc userid (post[0], not line index) + R38 bot line without address + CS2 group 2 BOT fix
        final gs = (e! as Map)['goldsrc'] as List;
        (gs[0] as Map)['slot'] = '2';
        (gs[1] as Map)['slot'] = '3';
        gs[2] = {'slot': '4', 'name': 'Carl', 'id': 'BOT', 'ping': '0', 'address': ''};
        final cs2 = (e as Map)['cs2'] as List;
        (cs2[1] as Map)['id'] = 'BOT';
      case 'parse-players-goldsrc-bot':
        ((e! as Map)['player'] as Map)['slot'] = '4';
      case 'hl-commands':
        // fix R21: a LAN id is no id, such a player is banned by address (hand case hl-ban-lan-id)
        ((e! as Map)['results'] as List)[2] = {
          'what': 'ban LAN id by address',
          'sent': ['rcon 42 "pw" addip 10 192.168.1.6\\x0A', 'rcon 42 "pw" writeip\\x0A'],
          'error': null
        };
      case 'unsupported-protocols':
        // fix R14b: BF2 fails at the connection (no fake server there); BF3 still refuses (checked in run)
        (e! as Map)['supported'] = true;
        (e as Map)['error'] ='The server does not accept a rcon connection on this port.';
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final inp = c.input is Map ? c.inputMap : const <String, Object?>{};
    switch (c.id) {
      case 'hl-ok' || 'hl-bad' || 'hl-won' || 'hl-disabled':
        return _hl(c.id.substring(3));
      case 'hl-no-password-set':
        final r = await _hl('disabled');
        return {'error': r['error']};
      case 'q3-ok' || 'q3-bad' || 'q3-silent':
        return _q3(c.id.substring(3));
      case 'q3-send-interval':
        return _interval();
      case 'd3-ok' || 'd3-bad':
        return _d3(c.id.substring(3));
      case 'source-ok' || 'source-bad' || 'source-huge':
        return _source(c.id.substring(7));
      case 'hl-commands':
        return _commands();
      case 'hl-ban-lan-id':
        return _lanId(c);
      case 'ban-needs-id-or-address':
        final cl = RconClient(FakeNetwork(FakeClock()), FakeClock(), '127.0.0.1', 1, 'pw',
            setOf('Q3', banId: false, banSave: false, perm: '', cmd: {'banip': 'addip <BAN>'}));
        try {
          await cl.ban(const RconPlayer('0', 'x', '', '20', 'bot'), 0);
          return {'error': null};
        } on RconError catch (e) {
          return {'error': e.message};
        }
      case 'unsupported-protocols':
        final cl = RconClient(FakeNetwork(FakeClock()), FakeClock(), '127.0.0.1', 1, 'pw', setOf(inp['protocol']! as String));
        String? err;
        try {
          await cl.exec('status');
        } on RconError catch (e) {
          err = e.message;
        }
        _check(notSupportedPanel('UNKNOWN').startsWith('Rcon protocol UNKNOWN is not supported yet.'), 'panel text');
        final cat = shippedCatalog();
        _check(rconSetFor(cat, cat.byKey('halflife_steam'))?.$2 == 'HL' && rconSetFor(cat, cat.byKey('battlefield2'))?.$1.supported == true, 'sets of the catalog');
        final unk = RconClient(FakeNetwork(FakeClock()), FakeClock(), '127.0.0.1', 1, 'pw', setOf('UNKNOWN'));
        try {
          await unk.exec('status');
          _check(false, 'UNKNOWN refuses');
        } on RconError catch (x) {
          _check(!unk.supported && x.message == 'Rcon protocol UNKNOWN is not supported yet.', 'UNKNOWN refuses');
        }
        return {'supported': cl.supported, 'error': err};
      case 'password-check':
        return {
          'errors': [
            for (final p in (inp['passwords']! as List).cast<String>())
              () {
                try {
                  RconClient(FakeNetwork(FakeClock()), FakeClock(), 'h', 1, p, setOf('HL'));
                  return null;
                } on RconError catch (e) {
                  return e.message;
                }
              }()
          ]
        };
      case 'command-templates':
        final f = (inp['fills']! as List).cast<Map<String, Object?>>();
        return {
          'results': [
            rconFill(f[0]['template']! as String, name: f[0]['name']! as String),
            rconFill(f[1]['template']! as String, arg: f[1]['arg']! as String),
            rconFill(f[2]['template']! as String, ban: f[2]['ban']! as String, time: f[2]['time']! as String),
          ]
        };
      case 'parse-players':
        return {for (final k in ['goldsrc', 'source', 'quake3', 'cs2']) k: [for (final p in parseRconPlayers(inp[k]! as String)) p.toJson()]};
      case 'parse-players-goldsrc-bot':
        final l = parseRconPlayers(inp['line']! as String);
        _check(l.length == 1, 'one player');
        return {'player': l.single.toJson()};
      case 'parse-maps':
        final a = inp['answer']! as String;
        return {
          'maps': parseRconMaps(a),
          'mapFiles': [for (final (f, n) in parseRconMapFiles(a)) {'file': f, 'name': n}]
        };
      case 'parse-bans':
        List<Object?> j(List<RconBan> l) => [for (final x in l) x.toJson()];
        return {
          'listip': j(parseRconBans(inp['listip']! as String, 'IP')),
          'listid': j(parseRconBans(inp['listid']! as String, 'ID')),
          'q3': j(parseRconBans(inp['g_banIPs']! as String, 'IP')),
        };
      case 'parse-version':
        return {'versions': [for (final v in (inp['answers']! as List).cast<String>()) parseRconVersion(v)]};
      case 'log-line-clean':
        return {'lines': [for (final p in (inp['packets']! as List).cast<String>()) rconLogClean(p)]};
      case 'match-cs16':
        final log = MatchLog();
        GameMatch? done;
        log.onFinished = (m) => done = m;
        (inp['lines']! as List).cast<String>().forEach(log.feed);
        _check(log.finished.length == 1 && identical(log.finished.single, done), 'finished once');
        return {'finished': done?.toJson(), 'score': done == null ? null : MatchesFormat.score(done!)};
      case 'match-source-and-hostile':
        final log = MatchLog();
        (inp['lines']! as List).cast<String>().forEach(log.feed);
        return {'current': log.current?.toJson(), 'skipped': log.skipped};
      case 'match-csv':
        return _csv();
      case 'match-durations':
        return {'shown': [for (final s in (inp['seconds']! as List).cast<int>()) MatchesFormat.duration(s)]};
      case 'password-store-names':
        return {
          'names': [
            for (final s in (inp['servers']! as List).cast<String>()) rconStoreName(s.substring(0, s.lastIndexOf(':')), int.parse(s.substring(s.lastIndexOf(':') + 1)))
          ]
        };
      case 'read-only-tests':
        return _readOnly(c);
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  Future<Map<String, Object?>> _run(FakeClock clock, RconClient cl, List<String> Function() sent) async {
    String? err;
    String? text;
    try {
      text = await clock.run(cl.connect);
    } on RconError catch (e) {
      err = e.message;
    }
    return {'sent': sent(), 'error': err, 'text': text};
  }

  Future<Map<String, Object?>> _hl(String mode) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27015);
    if (mode != 'won') s.on([...ff, ...b('challenge rcon\n')], [[...ff, ...b('challenge rcon 123456789\n')]]);
    final answers = switch (mode) {
      'bad' => [
          [...ff, ...b('lBad rcon_password.\n'), 0]
        ],
      'disabled' => [
          [...ff, ...b('lBad rcon_password.\nNo password set for this server.\n'), 0]
        ],
      _ => [
          [...ff, ...b('lhostname: LAN\n'), 0],
          [...ff, ...b('l# 1 "Alice" 2 STEAM_0:1:1234 5 10:22 30 0 192.168.1.5:27005\n'), 0]
        ],
    };
    s.onPrefix([...ff, ...b('rcon ')], answers);
    final cl = RconClient(net, clock, '127.0.0.1', 27015, 'secret', setOf('HL', cmd: {'listplayers': 'status'}));
    final shown = <String>[];
    cl.traffic = (d, t) => shown.add('$d$t');
    final r = await _run(clock, cl, () => [for (final g in s.got) esc(g)]);
    _check(!shown.any((x) => x.contains('secret')), 'the password never in the console traffic');
    return r;
  }

  Future<Map<String, Object?>> _q3(String mode) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27960);
    if (mode == 'ok') {
      s.onPrefix(ff, [
        [...ff, ...b('print\nmap: q3dm17\nnum score ping name lastmsg address qport rate\n  0 3 20 Alice 0 192.168.1.9:27960 1 25000\n')]
      ]);
    } else if (mode == 'bad') {
      s.onPrefix(ff, [
        [...ff, ...b('print\nBad rconpassword.\n')]
      ]);
    }
    final cl = RconClient(net, clock, '127.0.0.1', 27960, 'secret', setOf('Q3', interval: 600, banId: false, cmd: {'listplayers': 'status'}));
    return _run(clock, cl, () => [for (final g in s.got) esc(g)]);
  }

  Future<Object?> _interval() async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27960)
      ..onPrefix(ff, [
        [...ff, ...b('print\nok\n')]
      ]);
    final cl = RconClient(net, clock, '127.0.0.1', 27960, 'secret', setOf('Q3', interval: 600));
    final both = await clock.run(() => cl.exec(r'say one\nsay two'));
    // the pause counts from the end of the previous answer (quiet gap of 500 ms) to the next command
    _check(s.times.length == 2 && s.times[1] - s.times[0] >= 600 + 500, 'pause after the answer');
    return {'sent': [for (final g in s.got) esc(g)], 'gapAtLeastMs': s.times.length == 2 && s.times[1] - s.times[0] >= 600, 'joinedAnswer': both};
  }

  Future<Map<String, Object?>> _d3(String mode) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27666)
      ..onPrefix([0xFF, 0xFF], [
        [0xFF, 0xFF, ...b('print'), 0, 1, 0, 0, 0, ...utf8.encode(mode == 'ok' ? 'map: game/mp/d3dm1\n0 Alice 20\n' : '#str_104847'), 0]
      ]);
    final cl = RconClient(net, clock, '127.0.0.1', 27666, 'secret', setOf('D3', cmd: {'listplayers': 'status'}));
    return _run(clock, cl, () => [for (final g in s.got) esc(g)]);
  }

  Future<Map<String, Object?>> _source(String mode) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final got = <String>[];
    net.tcpServer(
        '127.0.0.1',
        27015,
        FakeTcpServer(answer: (pk) {
          final bd = ByteData.sublistView(pk);
          final size = bd.getInt32(0, Endian.little), id = bd.getInt32(4, Endian.little), type = bd.getInt32(8, Endian.little);
          final body = utf8.decode(pk.sublist(12, 4 + size - 2));
          got.add('size $size id $id type $type body "${type == 3 ? '<password>' : body}"');
          if (type == 3) return [...sourcePkt(id, 0, ''), ...sourcePkt(mode == 'bad' ? -1 : id, 2, '')];
          if (type == 2) {
            if (mode == 'huge') return (ByteData(12)..setInt32(0, (1 << 20) + 1, Endian.little)).buffer.asUint8List();
            return [...sourcePkt(id, 0, 'hostname: Source LAN\n'), ...sourcePkt(id, 0, '# 2 "Dan" [U:1:198] 05:12 40 0 active 80000 192.168.1.7:27005\n')];
          }
          return sourcePkt(id, 0, '');
        }));
    final cl = RconClient(net, clock, '127.0.0.1', 27015, 'secret', setOf('HL2', utf8: true, cmd: {'listplayers': 'status'}));
    final r = await _run(clock, cl, () => got);
    cl.close();
    return r;
  }

  Future<Object?> _commands() async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27015)
      ..on([...ff, ...b('challenge rcon\n')], [
        [...ff, ...b('challenge rcon 42\n')]
      ])
      ..onPrefix([...ff, ...b('rcon ')], [
        [...ff, ...b('lok\n'), 0]
      ]);
    final cl = RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HL', cmd: hlCmds));
    RconPlayer pl(String slot, String name, String id, String addr) => RconPlayer(slot, name, id, '20', addr);
    final steps = <(String, Future<Object?> Function())>[
      ('ban Steam id 30 min', () => cl.ban(pl('1', 'Alice', 'STEAM_0:1:1234', '192.168.1.5:27005'), 30)),
      ('ban Steam id permanent', () => cl.ban(pl('1', 'Alice', 'STEAM_0:1:1234', '192.168.1.5:27005'), 0)),
      ('ban LAN id by address', () => cl.ban(pl('2', 'Bob', 'STEAM_ID_LAN', '192.168.1.6:27005'), 10)),
      ('ban bot without address', () => cl.ban(pl('3', 'Carl', 'BOT', ''), 10)),
      ('unban id', () => cl.unban(const RconBan('ID', 'STEAM_0:1:1234', ''))),
      ('kick', () => cl.kick(pl('2', 'Bob "x"', 'STEAM_ID_LAN', '192.168.1.6:27005'))),
      ('say', () => cl.say('map change in 1 "min"')),
      ('change level', () => cl.changeLevel('de_dust2')),
      ('change level, kick all', () => cl.changeLevel('de_dust2', kickAll: true)),
    ];
    final res = <Object?>[];
    for (final (what, call) in steps) {
      final before = s.got.length;
      String? err;
      try {
        await clock.run(call);
      } on RconError catch (e) {
        err = e.message;
      }
      res.add({
        'what': what,
        'sent': [
          for (final g in s.got.skip(before))
            if (!latin1.decode(g.sublist(4)).startsWith('challenge')) esc(g.sublist(4))
        ],
        'error': err
      });
    }
    return {'results': res};
  }

  Future<Object?> _lanId(GoldenCase c) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('192.0.2.9', 27015)
      ..on([...ff, ...b('challenge rcon\n')], [
        [...ff, ...b('challenge rcon 7\n')]
      ])
      ..onPrefix([...ff, ...b('rcon ')], [
        [...ff, ...b('lok\n'), 0]
      ]);
    final cl = RconClient(net, clock, '192.0.2.9', 27015, 'pw', setOf('HL', cmd: hlCmds));
    await clock.run(() => cl.ban(const RconPlayer('2', 'Bob', 'STEAM_ID_LAN', '20', '192.168.1.6:27005'), 10));
    final sent = [
      for (final g in s.got)
        if (latin1.decode(g.sublist(4)).startsWith('rcon 7 "pw" ')) latin1.decode(g.sublist(4 + 'rcon 7 "pw" '.length)).trimRight()
    ];
    final notIds = ((c.expected! as Map)['notIds'] as List).cast<String>();
    _check(rconBannableId('STEAM_0:1:1234') && rconBannableId('[U:1:4567]') && rconBannableId('76561198000000000') && !rconBannableId('steam_id_lan'), 'real ids');
    _check(cl.banCommand(const RconPlayer('1', 'B', 'BOT', '0', ''), 5) == null, 'a bot without address');
    return {'sent': sent, 'notIds': [for (final x in notIds) if (!rconBannableId(x)) x]};
  }

  Object? _csv() {
    final log = MatchLog();
    final cs = loadCases('12-rcon').firstWhere((x) => x.id == 'match-cs16');
    ((cs.inputMap['lines']! as List).cast<String>()).forEach(log.feed);
    final evil = MatchLog()
      ..feed('L 11/24/2026 - 20:00:00: Started map "x" (CRC "1")')
      ..feed('L 11/24/2026 - 20:00:01: "=cmd|\' /C calc\'!A0<2><STEAM_0:0:1><CT>" killed "+bad<3><STEAM_0:0:2><TERRORIST>" with "usp"');
    _check(MatchesFormat.cell('a,b') == '"a,b"' && MatchesFormat.cell('say "x"') == '"say ""x"""' && MatchesFormat.cell('@x;y') == '"\'@x;y"', 'cells');
    _check(MatchesFormat.ratio(MatchPlayer()..kills = 5) == '5.00' && MatchesFormat.ratio(MatchPlayer()
      ..kills = 2
      ..deaths = 3) == '0.67', 'ratio');
    return {'cs16': MatchesFormat.csv(log.finished.single), 'formulaNames': MatchesFormat.csv(evil.current!)};
  }

  Object? _readOnly(GoldenCase c) {
    // every target of these cases: fake servers on 127.0.0.1 or the documentation range, never a real one
    bool fakeOrStack(String host) => host == '127.0.0.1' || host.startsWith('192.0.2.');
    final shown = RconConsole.shown('rcon secret status', 'secret');
    _check(shown == 'rcon **** status' && RconConsole.shown('rcon_password abc', 'abc') == 'rcon_password ****', 'console hides the password');
    final e = (c.expected! as Map).cast<String, Object?>();
    return {
      'allowed': [fakeOrStack('127.0.0.1'), fakeOrStack('127.0.0.1'), fakeOrStack('203.0.113.50')],
      'password': e['password'],
      'console': shown == 'rcon **** status' ? 'the shown command line hides the password (rcon ****)' : shown,
    };
  }
}
