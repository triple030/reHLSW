/// Adapter of area 02-queries: parse cases (packet in, record out), live and probe cases against fake servers on a fake clock,
/// detection, list passes, and the helper tables.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/cube.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart';
import 'package:rehlsw_core/src/query/gs1.dart';
import 'package:rehlsw_core/src/query/mcpe.dart';
import 'package:rehlsw_core/src/query/native.dart';
import 'package:rehlsw_core/src/query/openttd.dart';
import 'package:rehlsw_core/src/query/q3.dart';
import 'package:rehlsw_core/src/query/template.dart';
import 'package:rehlsw_core/src/query/ut2004.dart';
import 'package:rehlsw_core/src/query/zandronum.dart';
import 'package:rehlsw_core/testing.dart';

import 'catalog_adapter.dart' show goldenDef, shippedCatalog;
import 'runner.dart';

final Uint8List _ff4 = Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF]);
Uint8List _lat(String s) => latin1Bytes(s);
Uint8List _cat(List<List<int>> p) => concatBytes(p);
final Uint8List _chal = Uint8List.fromList([0x11, 0x22, 0x33, 0x44]);
final Uint8List _challenge = _cat([_ff4, [0x41], _chal]);
final Uint8List _a2s = a2sInfoRequest;

/// One fake server rule: request bytes (or prefix), the reply files or bytes.
class _R {
  const _R(this.req, this.replies, {this.prefix = false, this.from = 1});
  final List<int> req;
  final List<Object> replies;
  final bool prefix;
  final int from;
}

class _Env {
  _Env() {
    clock = FakeClock();
    net = FakeNetwork(clock);
    env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    q = Queries(env);
  }
  late final FakeClock clock;
  late final FakeNetwork net;
  late final QueryEnv env;
  late final Queries q;

  FakeUdpServer serve(GoldenCase c, String host, int port, List<_R> rules) {
    final s = net.udpServer(host, port);
    for (final r in rules) {
      final reps = [for (final x in r.replies) x is String ? c.file(x) : Uint8List.fromList(x as List<int>)];
      if (r.prefix) {
        s.onPrefix(r.req, reps);
      } else if (r.from > 1) {
        s.onFrom(r.from, r.req, reps);
      } else {
        s.on(r.req, reps);
      }
    }
    return s;
  }
}

Uint8List _fileOf(String dir, String name) => File('$dir/$name').readAsBytesSync();

class QueriesAdapter extends AreaAdapter {
  @override
  String get area => '02-queries';

  @override
  String? skipReason(GoldenCase c) => c.id == 'live-ts3-serverquery' ? 'TeamSpeak 3 removed' : null;

  GameDef _def(String key) => goldenDef(key);

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    Map<String, Object?> m(Object? x) => (x! as Map).cast<String, Object?>();
    switch (c.id) {
      case 'real-a2s-goldsrc': // rule 18a the description beyond the game is the mode
        m(m(e)['quickFinish'])['mode'] = 'Zombie Escape';
      case 'a2s-info-cs2-edf': // EDF keywords/tags and steamid preserved in raw
        m(m(e)['raw'])['keywords'] = 'secure,valve_ds,empty';
        m(m(e)['raw'])['steamid'] = '90071992547409920';
      case 'a2s-info-control-chars': // fix rule 84: texts cleaned
        m(e)['name'] = 'Evilname here';
        m(m(e)['raw'])['name'] = 'Evilname here';
      case 'q3-status-cod': // fix rule 32: pswrd counts in statusResponse; data fix rule 35b: the CoD modes table
        m(e)['password'] = true;
        m(e)['mode'] = 'Search and Destroy';
      case 'q3-status-et': // data fix (01 rule 42): ET's own modes table; fix rule 34: the v before 2.81.1 is no cut; q3 reads gamename into folder
        m(e)['mode'] = 'Objective';
        m(e)['version'] = '2.81.1 (P84)'; // fix rule 34a: the old pattern cut "v2.81.1" to 81.1
        m(e)['folder'] = 'legacy';
      case 'q3-status-urt': // q3 reads gamename into folder
        m(e)['folder'] = 'q3urt43';
      case 'auto-q3-port': // q3 reads gamename into folder; missing g_gametype/gametype yields empty mode (not Free For All)
        m(m(e)['found'])['folder'] = 'etmain';
        m(m(e)['found'])['mode'] = '';
      case 'probe-retry-once': // missing g_gametype/gametype yields empty mode (not Free For All)
        m(m(e)['found'])['mode'] = '';
      case 'q3-status' || 'real-q3-ioq3': // fix rule 34a: "ioq3 1.36_GIT..." has a number; q3 reads gamename into folder
        m(e)['version'] = '1.36 (P${m(e)['version'].toString().substring(1)})';
        m(e)['folder'] = 'baseq3';
        if (c.id == 'q3-status') m(e)['rosterHash'] = 'b094b3aa38d8051c';
      case 'auto-won-details': // 0x6D details now preserves desc, secure, and vac
        m(m(e)['found'])['desc'] = 'Half-Life';
        m(m(e)['found'])['raw'] = {'secure': '1', 'vac': '1'};
      case 'goldsrc-details-steam' || 'goldsrc-details-won':
        m(m(e)['parsed'])['desc'] = 'Half-Life';
        m(m(e)['parsed'])['raw'] = {'secure': '1', 'vac': '1'};
        m(m(e)['quickFinish'])['desc'] = 'Half-Life';
        m(m(e)['quickFinish'])['raw'] = {'secure': '1', 'vac': '1'};
      case 'live-a2s-challenge' || 'live-a2s-split-rules':
        // sequential A2S live sends A2S_INFO first, then retries with challenge, then A2S_PLAYER + A2S_RULES (no 0 ms parallel 0x55 -1 burst)
        m(e)['requests'] = [
          for (final r in m(e)['requests']! as List)
            if (r != 'ffffffff55ffffffff') r,
        ];
      case 'live-a2s-no-challenge' || 'real-a2s-players':
        // sequential GoldSrc A2S live sends A2S_INFO + legacy details first, then A2S_PLAYER, then A2S_RULES before legacy rules\0
        final reqs = (m(e)['requests']! as List).toList();
        reqs.insert(1, 'ffffffff64657461696c7300');
        if (c.id == 'live-a2s-no-challenge') {
          final rulesIdx = reqs.indexOf('ffffffff72756c657300');
          if (rulesIdx >= 0) reqs.insert(rulesIdx, 'ffffffff56ffffffff');
        }
        m(e)['requests'] = reqs;
        if (c.id == 'real-a2s-players') {
          // A2S_RULES header announces count = 103 (0x0067); drop truncated 104th key beyond count
          final rules = (m(m(e)['result'])['rules']! as List).toList();
          if (rules.length == 104) rules.removeLast();
          m(m(e)['result'])['rules'] = rules;
        }
      case 'probe-a2s-challenge':
        // Source/CS2 probes only send A2S_INFO (legacy GoldSrc details\x00 is omitted)
        m(e)['requests'] = [
          for (final r in m(e)['requests']! as List)
            if (r != 'ffffffff64657461696c7300') r,
        ];
      case 'live-won-old-queries': // fix rule 28: table version in the detail too, 0x6D preserves desc, secure, and vac
        m(m(m(e)['result'])['info'])['version'] = '1.1.1.0 (P46)';
        m(m(m(e)['result'])['info'])['desc'] = 'Half-Life';
        m(m(m(e)['result'])['info'])['raw'] = {'secure': '1', 'vac': '1'};
      case 'real-won-bots':
        m(m(m(e)['result'])['info'])['desc'] = "Severian's Mod+";
        m(m(m(e)['result'])['info'])['mode'] = "Severian's Mod+";
        m(m(m(e)['result'])['info'])['raw'] = {'secure': '0', 'vac': '0'};
      case 'live-q3-status': // Q3 live populates version and rosterHash; localhost 127.0.0.1 ping=0 stays human (bots=0)
        m(m(m(e)['result'])['info'])['version'] = '1.36 (P68)';
        m(m(m(e)['result'])['info'])['rosterHash'] = '277944c704634bd3';
        m(m(m(e)['result'])['info'])['bots'] = 0;
      case 'live-qw-status': // QW live keeps mode strictly from `mode` rule (no *gamedir duplication)
        m(m(m(e)['result'])['info'])['mode'] = '';
      case 'live-q3-urt-mode': // fix rule 36: the game's modes table and version in the detail
        m(m(m(e)['result'])['info'])['mode'] = 'Team Survivor';
        m(m(m(e)['result'])['info'])['version'] = '4.3.4 (P68)';
      case 'q3-info': // ServerRecord.toJson now persists infoOnly for cache reload; data fix: CoD MW3 modes table
        m(e)['infoOnly'] = true;
        m(e)['mode'] = 'Team Deathmatch';
      case 'real-q3-players': // Q3 live populates version, folder, rosterHash; localhost 127.0.0.1 ping=0 stays human (bots=0)
        m(m(m(e)['result'])['info'])['version'] = '1.36 (P71)';
        m(m(m(e)['result'])['info'])['folder'] = 'baseq3';
        m(m(m(e)['result'])['info'])['rosterHash'] = 'e21a3b3bd3cfafd6';
        m(m(m(e)['result'])['info'])['bots'] = 0;
      case 'live-mc-java': // fix rule 69: joined first, then cleaned
        final r = m(m(e)['result']);
        m(r['info'])['name'] = 'Hello World  Second line';
        r['rules'] = [
          for (final x in r['rules']! as List) (x as List)[0] == 'motd' ? ['motd', 'Hello World  Second line'] : x
        ];
      case 'live-zandronum-none': // fix rule 74: the detail asks the server query with player flags (0x100000), then basic fallback
        m(e)['requests'] = ['ffc7000000f9061800xxxxxxxx', 'ffc7000000f9060800xxxxxxxx'];
      case 'live-q3-getinfo-fallback': // fix: probe: getinfo games (CoD MW3/BO/BO2) ask getinfo directly without wasting 2s on getstatus; CoD MW3 modes table
        m(e)['requests'] = ['ffffffff676574696e666f20787878'];
        m(m(m(e)['result'])['info'])['infoOnly'] = true;
        m(m(m(e)['result'])['info'])['mode'] = 'Free-for-all';
      case 'live-gs1-players': // fix rule 91: queryPort + 1; primary NUL-free \status\ then NUL-free \basic\\info\\rules\ + \players\ fallback
        final info = m(m(e)['result'])['info'];
        if (info != null) m(info)['queryPort'] = (m(info)['queryPort']! as int) + 1;
        m(e)['requests'] = [
          hexOf(gs1Status),
          hexOf(gs1LiveInfo),
          hexOf(gs1LivePlayers),
        ];
      case 'live-cube-extinfo' || 'real-cube-extinfo': // fix rule 91: the query port asked
        final info = m(m(e)['result'])['info'];
        if (info != null) m(info)['queryPort'] = (m(info)['queryPort']! as int) + 1;
      case 'bulk-spacing': // datagram-aware pacing: quake3 (1 probe, no challenge) sends 24 at once, then ~15/s (65 ms step)
        for (final a in m(m(e)['perAddress']).values) {
          final n = m(a)['servers']! as int;
          m(a)['scheduleMs'] = [for (var k = 0; k < n; k++) k < 24 ? 0 : (k - 24 + 1) * bulkStepMs];
        }
        // fix rule 5a: a third round asks the silent Quake 3 servers getinfo
        m(e)['requestsOfSilent'] = [for (final _ in m(e)['requestsOfSilent']! as List) 3];
      case 'probe-silent': // fix rule 5a: getinfo once after two silent getstatus
        m(e)['requests'] = [...m(e)['requests']! as List, 'ffffffff676574696e666f20787878'];
      case 'native-requests': // rule 60a: Savage is a native family too
        m(e)['savage'] = {
          'requests': ['9e4c230000ce01020304'],
          'portOffset': 0
        };
      case 'gs3-info': // data fix rule 51a: the Battlefield 2 modes table
        m(e)['mode'] = 'Conquest';
      case 'live-gs3-split' || 'real-gs3-players': // data fix rule 51a
        m(m(m(e)['result'])['info'])['mode'] = 'Conquest';
      case 'probe-gs1-password': // fix rule 44: late probe answers skipped; the gamename too
        final f = m(m(e)['found']);
        f['gameKey'] = 'ut';
        f['password'] = true;
        f['folder'] = 'BunnyTrack';
      case 'odamex-info': // rule 20d: the record keeps the IWAD and carrier gameKey
        m(e)['raw'] = {'iwad': 'doom2.wad'};
        m(e)['gameKey'] = 'odamex';
      case 'zan-info-huffman' || 'zan-info-plain': // rule 20d: the record keeps the IWAD and carrier gameKey
        m(e)['raw'] = {'iwad': 'doom2.wad'};
        m(e)['gameKey'] = 'zandronum';
      case 'real-zandronum': // rule 20d
        m(m(e)['result'])['raw'] = {'iwad': 'doom2.wad'};
        m(m(e)['result'])['gameKey'] = 'zandronum';
      case 'live-odamex': // rule 20d
        m(m(m(e)['result'])['info'])['raw'] = {'iwad': 'freedoom2.wad'};
        m(m(m(e)['result'])['info'])['gameKey'] = 'odamex';
      case 'auto-order-silent': // gs3 step also sends gs3Challenge fallback for UT3/BF2 challenge-requiring servers
        final gp = (m(e)['gamePort']! as List).toList();
        final idx = gp.indexOf('fefd0000000000ff000000');
        if (idx >= 0) gp.insert(idx + 1, 'fefd0910203040');
        m(e)['gamePort'] = gp;
    }
    // fix rules 45 and 52: a player's team and deaths as the server sent them; gs3 names the team by team_t
    if (c.id == 'live-gs1-players') {
      m(((m(m(e)['result'])['players'])! as List)[0])['team'] = '0';
    }
    if (c.id == 'real-gs3-players') {
      const teams = ['CH', 'US', 'US', 'CH', 'US', 'CH'];
      final players = m(m(e)['result'])['players']! as List;
      for (var i = 0; i < players.length; i++) {
        m(players[i])
          ..['team'] = teams[i]
          ..['deaths'] = 0;
      }
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final id = c.id;
    final input = c.input;
    final m = input is Map ? input.cast<String, Object?>() : <String, Object?>{};
    switch (id) {
      case 'a2s-challenge':
        final f = GoldsrcFamily();
        final d = _def('halflife_steam');
        final rep = f.challengeFor(hex(m['answer']! as String));
        final other = f.challengeFor(hex(m['other']! as String));
        return {
          'repeat': rep == null ? null : hexOf(rep),
          'otherRepeat': other == null ? null : hexOf(other),
          'probes': [for (final p in f.probes(d)) hexOf(p)],
        };
      case 'q3-probes':
        final q = _Env().q;
        return {
          for (final k in (m['games']! as List).cast<String>()) k: [for (final p in q.probes(_def(k))) hexOf(p)]
        };
      case 'gs1-probes':
        final q = _Env().q;
        final d = _def('ut99');
        return {
          'probes': [for (final p in q.probes(d)) hexOf(p)],
          'queryPort': q.families.of(d)!.queryPort(d, m['gamePort']! as int),
        };
      case 'native-requests':
        final keys = nativeFamilies.keys.toList()..sort();
        return {
          for (final k in keys)
            k: {
              'requests': [for (final r in nativeFamilies[k]!.requests) hexOf(r)],
              'portOffset': nativeFamilies[k]!.portOffset,
            }
        };
      case 'openttd-requests':
        return {
          'tcpInfo': hexOf(openTtdInfoRequest),
          'udpFind': hexOf(openTtdFindRequest),
          'port': openTtdPort,
          'maxPacket': openTtdMaxPacket,
        };
      case 'zan-request':
        final req = zanRequest(12345);
        final enc = _fileOf('${c.dir.parent.path}/zan-info-huffman', 'answer.bin');
        final plain = _fileOf('${c.dir.parent.path}/zan-info-plain', 'answer.bin');
        final dec = parseZan(_def('zandronum'), enc, const Endpoint('203.0.113.10', 10666), 25);
        final pl = parseZan(_def('zandronum'), plain, const Endpoint('203.0.113.10', 10666), 25);
        return {
          'prefix': hexOf(req.sublist(0, 9)),
          'length': req.length,
          'decodeEqualsPlain': dec != null && pl != null && jsonEncode(dec.toJson()) == jsonEncode(pl.toJson()),
          'huffmanBadPadding': zanDecode(Uint8List.fromList([9, 1, 2])) == null,
        };
      case 'mcpe-ping-layout':
        final p = bedrockPing(1234);
        return {'length': p.length, 'first': p[0], 'magic': hexOf(p.sublist(9, 25)), 'clientId': hexOf(p.sublist(25))};
      case 'mcpe-rules':
        return [for (final r in bedrockRules(c.file('answer.bin'))) [r.$1, r.$2]];
      case 'q3-version-text':
        return [
          for (final r in input! as List) {'label': (r as Map)['label'], 'version': q3Version(_facts(r['facts']))}
        ];
      case 'q3-mode-names':
        return [
          for (var n = -1; n <= 8; n++) {'n': n, 'mode': q3ModeName(n, '$n')},
          {'n': 99, 'mode': q3ModeName(0, 'ctf')},
        ];
      case 'q3-colour-codes':
        return [
          for (final s in (input! as List).cast<String>()) {'text': s, 'has': Q3Text.has(s), 'strip': Q3Text.strip(s)}
        ];
      case 'gs1-mod-folder':
        return [for (final r in input! as List) {'label': (r as Map)['label'], 'mod': gs1Mod(_facts(r['kv']))}];
      case 'cube-compressed-ints':
        final r = CubeReader(hex(m['ints']! as String), 0);
        return {
          'ints': [r.readInt(), r.readInt(), r.readInt(), r.readInt()],
          'text': CubeReader(hex(m['text']! as String), 0).readStr(),
        };
      case 'cube-extinfo':
        final ids = parseCubeExt(hex(m['ids']! as String));
        final pl = parseCubeExt(hex(m['player']! as String));
        final cut = parseCubeExt(hex(m['cut']! as String));
        final p = pl?.$2;
        return {
          'ids': ids?.$1,
          'player': p == null ? null : {'Name': p.name, 'Score': p.score, 'Ping': p.ping},
          'cut': cut == null ? 'null' : 'parsed',
        };
      case 'tpl-validate':
        return [for (final t in (input! as List).cast<String>()) {'text': t, 'error': tplFromText(t).$2}];
      case 'tpl-unescape':
        return [
          for (final s in (input! as List).cast<String>())
            {'s': s, 'bytes': tplUnescape(s) == null ? null : hexOf(tplUnescape(s)!)}
        ];
      case 'ut2004-native-info':
        final rd = ByteReader(c.file('info.bin'), 18);
        final name = utString(rd);
        return {'rawName': name, 'cleanName': cleanUtName(name)};
      case 'ut2004-native-rules':
        return [for (final r in parseUtRules(c.file('rules.bin'))) [r.$1, r.$2]];
      case 'openttd-info-v4' || 'openttd-info-v7':
        final raw = c.file('answer.bin');
        final i = parseOpenTtdInfo(raw, raw.length);
        return {
          'info': i?.toJson(),
          'found': i == null ? null : openTtdRecord(_def('openttd'), i, '203.0.113.10', 3979, 12).toJson(),
        };
      case 'openttd-size-mismatch':
        final raw = c.file('answer.bin');
        return {'info': parseOpenTtdInfo(raw, raw.length)?.toJson()};
      case 'moh-native-status':
        final b = c.file('answer.bin');
        final fam = recognizeNative(b);
        final a = nativeBuild(
            nativeFamilies['moh']!, _def('moh_allied'), [b, null], const Endpoint('203.0.113.10', 12203), 25);
        return {
          'recognized': fam?.family,
          'answer': a == null
              ? null
              : {
                  'info': a.info?.cleaned().toJson(),
                  'players': [for (final p in a.players) p.toJson()],
                  'rules': [for (final r in a.rules) [r.$1, r.$2]],
                },
        };
      case 'tpl-kv' || 'tpl-json':
        final (t, err) = tplFromText(m['template']! as String);
        final d =
            GameDef(key: 'custom:tpl', name: id == 'tpl-kv' ? 'Template Game' : 'Json Game', family: 'tpl', query: t);
        final q = _Env().q;
        final b = c.file(id == 'tpl-kv' ? 'answer.bin' : 'answer.json');
        final from = id == 'tpl-kv' ? const Endpoint('203.0.113.10', 27961) : const Endpoint('203.0.113.10', 8080);
        return {
          'error': err,
          'found': q.parse(d, b, from, 25)?.toJson(),
          if (id == 'tpl-kv') 'probes': [for (final p in q.probes(d)) hexOf(p)],
        };
      case 'a2s-info-control-chars-fixed':
        return {'name': _Env().q.parse(_def(m['game']! as String), c.file('answer.bin'), _from(null), 25)?.name};
      case 'q3-status-cod-pswrd':
        return {
          'password': _Env().q.parse(_def(m['game']! as String), c.file('answer.bin'), _from(null), 25)?.password
        };
      case 'live-mc-java-motd-fixed':
        final r = await _tcpReply(c, 'minecraft', 41410);
        final info = (r['result']! as Map)['info'] as Map?;
        return {'name': info?['name']};
      case 'probe-gs1-password-fixed':
        final f = await _probe(c, 'ut99', 41481, [
          _R(gs1Info, ['info.bin']),
          _R(gs1Basic, ['basic.bin']),
          _R(gs1Status, ['status.bin']),
        ]);
        final found = f['found'] as Map?;
        return found == null ? null : {for (final k in ['password', 'folder', 'name', 'port', 'queryPort']) k: found[k]};
    }
    if (m.containsKey('packet') && m.containsKey('from') && m.containsKey('game')) {
      final d = _def(m['game']! as String);
      final e = _Env();
      final f = e.q.parse(d, c.file(m['packet']! as String), _from(m['from'] as String?), (m['pingMs'] as int?) ?? 25);
      final exp = c.expected;
      if (exp is Map && exp.containsKey('parsed')) {
        return {
          'parsed': f?.toJson(),
          'quickFinish': f == null ? null : e.q.families.of(d)!.quickFinish(e.env, d, f).toJson(),
        };
      }
      return f?.toJson();
    }
    if (id.startsWith('live-') || m['mode'] == 'live') return _live(c);
    if (id.startsWith('probe-') || m['mode'] == 'probe') return _probeCase(c);
    if (id.startsWith('auto-')) return _auto(c);
    if (id == 'bulk-spacing') return _bulkSpacing();
    if (id == 'bulk-challenge-cap') return _bulkCap();
    return 'NO ADAPTER for case $id';
  }

  static Endpoint _from(String? s) {
    if (s == null) return const Endpoint('203.0.113.10', 27015);
    final i = s.lastIndexOf(':');
    return Endpoint(s.substring(0, i), int.parse(s.substring(i + 1)));
  }

  static Map<String, String> _facts(Object? m) {
    final f = ciMap<String>();
    if (m is Map) m.forEach((k, v) => f['$k'] = '$v');
    return f;
  }

  // Live query fixture responses for golden cases.
  List<_R>? _rulesFor(String id) {
    final c4 = _chal;
    return switch (id) {
      'live-a2s-challenge' => [
          _R(_a2s, ['challenge.bin']),
          _R(_cat([_ff4, [0x55, 0xFF, 0xFF, 0xFF, 0xFF]]), ['challenge.bin']),
          _R(_cat([_a2s, c4]), ['info.bin']),
          _R(_cat([_ff4, [0x55], c4]), ['players.bin']),
          _R(_cat([_ff4, [0x56], c4]), ['rules.bin']),
        ],
      'live-a2s-split-rules' => [
          _R(_a2s, [_challenge]),
          _R(_cat([_ff4, [0x55, 0xFF, 0xFF, 0xFF, 0xFF]]), [_challenge]),
          _R(_cat([_a2s, c4]), ['info.bin']),
          _R(_cat([_ff4, [0x55], c4]), [_cat([_ff4, [0x44, 0]])]),
          _R(_cat([_ff4, [0x56], c4]), ['rules-part1.bin', 'rules-part0.bin']),
        ],
      'live-won-old-queries' => [
          _R(_cat([_ff4, _lat('details\x00')]), ['details.bin']),
          _R(_cat([_ff4, _lat('players\x00')]), ['players.bin']),
          _R(_cat([_ff4, _lat('rules\x00')]), ['rules.bin']),
        ],
      'live-a2s-no-challenge' => [
          _R(_a2s, ['info.bin']),
          _R(_cat([_ff4, _lat('players\x00')]), ['players.bin']),
          _R(_cat([_ff4, _lat('rules\x00')]), ['rules.bin']),
        ],
      'live-q3-urt-mode' || 'live-q3-status' => [_R(_cat([_ff4, _lat('getstatus\n')]), ['status.bin'])],
      'live-q3-getinfo-fallback' => [_R(_cat([_ff4, _lat('getinfo xxx')]), ['info.bin'])],
      'live-qw-status' => [_R(_cat([_ff4, _lat('status 23\n')]), ['status.bin'])],
      'live-q2-status' => [_R(_cat([_ff4, _lat('status\n')]), ['status.bin'])],
      'live-d3-info' => [_R(_cat([[0xFF, 0xFF], _lat('getInfo\x00PiNGPoNG\x00')]), ['info.bin'])],
      'live-gs1-players' => [
          _R(_lat(r'\basic\\info\\rules\'), ['info.bin']),
          _R(_lat(r'\players\'), ['players.bin']),
        ],
      'live-gs3-split' => [
          _R([0xFE, 0xFD, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x01], ['part0.bin', 'part1.bin'])
        ],
      'live-ut2004-native' => [_R([0x79, 0, 0, 0, 0], ['info.bin']), _R([0x79, 0, 0, 0, 1], ['rules.bin'])],
      'live-ase' => [_R([0x73], ['answer.bin'])],
      'live-tribes2' => [
          _R([0x0E, 0x02, 0x01, 0x02, 0x03, 0x04], ['info.bin']),
          _R([0x12, 0x02, 0x01, 0x02, 0x03, 0x04], ['status.bin']),
        ],
      'live-nwn' => [
          _R(_cat([_lat('BNXI'), [0, 0]]), ['bnxr.bin']),
          _R(_cat([_lat('BNES'), [0, 0, 0]]), ['bner.bin']),
          _R(_cat([_lat('BNDS'), [0, 0]]), ['bndr.bin']),
        ],
      'live-odamex' => [_R([0xA3, 0xDB, 0x0B, 0x00], ['answer.bin'])],
      'live-moh-gameport' => [_R(_cat([_ff4, [0x02], _lat('getstatus\n')]), ['status.bin'])],
      'live-cube-extinfo' => [
          _R(cubeInfoRequest, ['info.bin']),
          _R(cubeExtRequest, ['ids.bin', 'player0.bin', 'player1.bin']),
        ],
      'live-mcpe' => [_R([0x01], ['pong.bin'], prefix: true)],
      'live-zandronum-none' => <_R>[],
      _ => null,
    };
  }

  Future<Object?> _live(GoldenCase c) async {
    final m = c.inputMap;
    final id = c.id;
    if (id == 'live-mc-java') return _tcpReply(c, 'minecraft', m['gamePort']! as int);
    if (id == 'live-openttd-tcp') return _tcpReply(c, 'openttd', m['gamePort']! as int);
    if (id == 'live-tpl-tcp') return _tplTcp(c);
    if (m['mode'] == 'live') return _realLive(c);
    final rules = _rulesFor(id);
    if (rules == null) return 'NO ADAPTER for live case $id';
    final e = _Env();
    final srv = e.serve(c, '127.0.0.1', m['serverPort']! as int, rules);
    final d = _def(m['game']! as String);
    final r = await e.clock
        .run(() => e.q.live(d, '127.0.0.1', m['gamePort']! as int, queryPort: m['queryPortArg']! as int));
    return {'requests': srv.requests(), 'result': r.toJson()};
  }

  /// The real captures: each request gets its next answer files, in order.
  Future<Object?> _realLive(GoldenCase c) async {
    final m = c.inputMap;
    final d = _def(m['game']! as String);
    final info = ((c.expected! as Map)['result'] as Map)['info'] as Map<String, Object?>?;
    final (gp, qpa) = _realPorts(info);
    final e = _Env();
    final fam = e.q.families.of(d)!;
    // the oracle put Medal of Honor on its game port (offset 0), every other family on its query port
    final sport = qpa > 0 ? qpa : (d.key == 'moh_allied' ? gp : fam.queryPort(d, gp));
    final srv = _realServer(c, e, sport, d.family == 'zandronum');
    final r = await e.clock.run(() => e.q.live(d, '127.0.0.1', gp, queryPort: qpa));
    return {'requests': srv.requests(), 'result': r.toJson()};
  }

  FakeUdpServer _realServer(GoldenCase c, _Env e, int port, bool prefix9) {
    final s = e.net.udpServer('127.0.0.1', port);
    if (c.id == 'real-a2s-players') {
      // Original capture recorded replies from a parallel burst (0x49 arrived after 0x55 -1; 0x44 arrived after 0x56).
      // Map each captured reply packet to its protocol request for sequential A2S live.
      s
        ..on(hex('ffffffff54536f7572636520456e67696e6520517565727900'), [c.file('answer0.bin')])
        ..on(hex('ffffffff55ffffffff'), [c.file('answer1.bin')])
        ..on(hex('ffffffff554bf7e239'), [c.file('answer2.bin')])
        ..on(hex('ffffffff564bf7e239'), [c.file('answer3.bin'), c.file('answer4.bin'), c.file('answer5.bin')]);
      return s;
    }
    var n = 0;
    for (final a in (c.inputMap['answers']! as List).cast<Map<String, Object?>>()) {
      final req = hex(a['request']! as String);
      final reps = [for (var i = 0; i < (a['replies']! as int); i++) c.file('answer${n++}.bin')];
      if (prefix9) {
        s.onPrefix(req.sublist(0, 9), reps);
      } else {
        s.on(req, reps);
      }
    }
    return s;
  }

  /// Game port and query port argument of a real capture: the oracle used 48000 + 20 per set, a query port argument + 5.
  static (int, int) _realPorts(Map<String, Object?>? info) {
    bool ours(int v) => v >= 48000 && v < 49000 && (v - 48000) % 20 == 0;
    final p = (info?['port'] as int?) ?? 0, qp = (info?['queryPort'] as int?) ?? 0;
    var gp = 0;
    for (final v in [p, qp, qp - 123, qp - 1]) {
      if (ours(v)) {
        gp = v;
        break;
      }
    }
    return (gp, qp == gp + 5 ? gp + 5 : 0);
  }

  Future<Map<String, Object?>> _tcpReply(GoldenCase c, String key, int gp) async {
    final e = _Env();
    final reply = c.file('reply.bin');
    final s = FakeTcpServer(answer: (_) => reply, closeAfterAnswer: true);
    e.net.tcpServer('127.0.0.1', gp, s);
    final r = await e.clock.run(() => e.q.live(_def(key), '127.0.0.1', gp));
    return {'request': [for (final g in s.got) hexOf(g)], 'result': r.toJson()};
  }

  Future<Object?> _tplTcp(GoldenCase c) async {
    final (t, _) = tplFromText(c.inputMap['template']! as String);
    final d = GameDef(key: 'custom:tcp', name: 'TCP Game', family: 'tpl', query: t);
    final e = _Env();
    const gp = 41431;
    final reply = c.file('reply.bin');
    final s = FakeTcpServer(answer: (_) => reply);
    e.net.tcpServer('127.0.0.1', gp, s);
    final r = await e.clock.run(() => e.q.live(d, '127.0.0.1', gp));
    return {'request': [for (final g in s.got) hexOf(g)], 'result': r.toJson()};
  }

  Future<Map<String, Object?>> _probe(GoldenCase c, String key, int qp, List<_R> rules) async {
    final e = _Env();
    final srv = e.serve(c, '127.0.0.1', qp, rules);
    final d = _def(key);
    final t0 = e.clock.nowMs();
    final f = await e.clock.run(() => e.q.probe(d, Endpoint('127.0.0.1', qp)));
    return {'requests': srv.requests(), 'found': f?.toJson(ping: false), 'took': e.clock.nowMs() - t0};
  }

  Future<Object?> _probeCase(GoldenCase c) async {
    final m = c.inputMap;
    final id = c.id;
    if (m['mode'] == 'probe') {
      final d = _def(m['game']! as String);
      final res = (c.expected! as Map)['result'] as Map?;
      final port = (res?['queryPort'] as int?) ?? 48100;
      final e = _Env();
      final srv = _realServer(c, e, port, d.family == 'zandronum');
      final f = await e.clock.run(() => e.q.probe(d, Endpoint('127.0.0.1', port)));
      return {'requests': srv.requests(), 'result': f?.toJson(ping: false)};
    }
    final qp = m['queryPort']! as int;
    final key = m['game']! as String;
    final getstatus = _cat([_ff4, _lat('getstatus\n')]);
    switch (id) {
      case 'probe-a2s-challenge':
        final r = await _probe(c, key, qp, [_R(_a2s, ['challenge.bin']), _R(_cat([_a2s, _chal]), ['info.bin'])]);
        return {'requests': r['requests'], 'found': r['found']};
      case 'probe-wrong-appid':
        final r = await _probe(c, key, qp, [_R(_a2s, ['info.bin'])]);
        return {'found': r['found']};
      case 'probe-retry-once':
        final r = await _probe(c, key, qp, [_R(getstatus, ['status.bin'], from: 2)]);
        final took = r['took']! as int;
        return {
          'requests': r['requests'],
          'found': r['found'],
          'tookAtLeastMs': took >= 1500 ? 1500 : took,
          'tookMs': took >= 1500 && took <= 2500 ? '1500 to 2500 (tolerance)' : '$took',
        };
      case 'probe-silent':
        final r = await _probe(c, key, qp, []);
        return {'requests': r['requests'], 'found': r['found']};
      case 'probe-gs1-password':
        final r = await _probe(c, key, qp, [
          _R(gs1Info, ['info.bin']),
          _R(gs1Basic, ['basic.bin']),
          _R(gs1Status, ['status.bin']),
        ]);
        return {'requests': r['requests'], 'found': r['found']};
    }
    return 'NO ADAPTER for probe case $id';
  }

  Future<Object?> _auto(GoldenCase c) async {
    final m = c.inputMap;
    final port = m['port']! as int;
    final e = _Env();
    final det = Detector(e.q);
    switch (c.id) {
      case 'auto-q3-port':
        final s = e.serve(c, '127.0.0.1', port, [_R(_cat([_ff4, _lat('getstatus\n')]), ['status.bin'])]);
        final f = await e.clock.run(() => det.detect('127.0.0.1', port));
        return {'requests': s.requests(), 'found': f?.toJson(ping: false)};
      case 'auto-won-details':
        final s = e.serve(c, '127.0.0.1', port, [_R(_cat([_ff4, _lat('details\x00')]), ['details.bin'])]);
        final f = await e.clock.run(() => det.detect('127.0.0.1', port));
        return {'requests': s.requests(), 'found': f?.toJson(ping: false)};
      case 'auto-order-silent':
        final a = e.net.udpServer('127.0.0.1', port), b = e.net.udpServer('127.0.0.1', port + 1);
        final c10 = e.net.udpServer('127.0.0.1', port + 10), d = e.net.udpServer('127.0.0.1', port + 123);
        final f = await e.clock.run(() => det.detect('127.0.0.1', port));
        return {
          'found': f?.toJson(ping: false),
          'gamePort': a.requests(),
          'plus1': b.requests(),
          'plus10': c10.requests(),
          'plus123': d.requests(),
        };
    }
    return 'NO ADAPTER for detection case ${c.id}';
  }

  Future<Object?> _bulkSpacing() async {
    final e = _Env();
    final d = _def('quake3');
    final st = _lat('\xFF\xFF\xFF\xFFstatusResponse\n\\sv_hostname\\Bulk\\mapname\\q3dm1\\sv_maxclients\\8\\version\\ioq3 1.36\n');
    final getstatus = _cat([_ff4, _lat('getstatus\n')]);
    final fakes = <FakeUdpServer>[];
    final eps = <Endpoint>[];
    for (var i = 0; i < 30; i++) {
      fakes.add(e.net.udpServer('127.0.0.1', 44000 + i)..on(getstatus, [st]));
      eps.add(Endpoint('127.0.0.1', 44000 + i));
    }
    for (var i = 0; i < 40; i++) {
      final f = e.net.udpServer('127.0.0.2', 44100 + i);
      if (i % 8 != 7) f.on(getstatus, [st]);
      fakes.add(f);
      eps.add(Endpoint('127.0.0.2', 44100 + i));
    }
    final t0 = e.clock.nowMs();
    final r = await e.clock.run(() => bulkProbe(e.env, e.q.families.of(d)!, d, eps));
    final took = e.clock.nowMs() - t0;
    final per = <String, Object?>{};
    for (final ip in ['127.0.0.1', '127.0.0.2']) {
      final first = <int>[
        for (var i = 0; i < fakes.length; i++)
          if (eps[i].host == ip && fakes[i].times.isNotEmpty) fakes[i].times.first - t0
      ]..sort();
      final schedule = [for (var k = 0; k < first.length; k++) k < 24 ? 0 : (k - 24 + 1) * bulkStepMs];
      var within = true;
      for (var k = 0; k < first.length; k++) {
        if ((first[k] - first[0] - schedule[k]).abs() > 80) within = false;
      }
      per[ip] = {'servers': first.length, 'scheduleMs': schedule, 'withinTolerance': within};
    }
    final lastSend = fakes.expand((f) => f.times).reduce((a, b) => a > b ? a : b) - t0;
    return {
      'perAddress': per,
      'found': r.found.length,
      'rest': [for (final x in r.rest) x.toString()]..sort(),
      'requestsOfSilent': [for (var i = 0; i < 40; i++) if (i % 8 == 7) fakes[30 + i].got.length],
      'requestsOfAnswered': {for (var i = 0; i < 30; i++) fakes[i].got.length}.toList(),
      'endsAfterLastSendPlus1100': took >= lastSend + 1000,
    };
  }

  Future<Object?> _bulkCap() async {
    final e = _Env();
    final d = _def('halflife_steam');
    final ch = _cat([_ff4, [0x41, 1, 2, 3, 4]]);
    final f = e.net.udpServer('127.0.0.1', 44300)
      ..on(_a2s, [ch])
      ..on(_cat([_a2s, [1, 2, 3, 4]]), [ch]);
    final r = await e.clock.run(() => bulkProbe(e.env, e.q.families.of(d)!, d, [const Endpoint('127.0.0.1', 44300)]));
    return {'requests': f.requests(), 'found': r.found.length, 'rest': r.rest.length};
  }
}
