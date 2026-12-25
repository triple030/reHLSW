// 09 N54: the game of a LAN answer. Recorded answers (tests/golden) go to their own game; a native
// answer that names its game (Neverwinter Nights EE) and a GameSpy 2 answer without a game name (Battlefront, F.E.A.R.)
// go by what they say, else by the port they came from, never to the first game of the family.
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final c = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));

  ServerRecord answer(String game, int port, {Map<String, String> raw = const {}, String folder = '', int proto = 0, int appId = 0, String gameKey = ''}) =>
      ServerRecord(
        name: 's',
        game: game,
        players: 0,
        max: 8,
        map: 'm',
        pingMs: 5,
        host: '192.168.1.20',
        port: port,
        folder: folder,
        proto: proto,
        appId: appId,
        gameKey: gameKey,
        raw: ciMap<String>()..addAll(raw),
      );

  String? owner(String family, ServerRecord f) => lanOwnerSure(c, lanFamily(c, family), f).$1?.key;

  test('a Neverwinter Nights answer goes to the edition it names', () {
    for (final k in ['neverwinter', 'neverwinter2', 'neverwinter_ee']) {
      final (d, sure) = lanOwnerSure(c, lanFamily(c, 'nwn'), answer('x', 5121, raw: {'game': k}));
      expect(d?.key, k);
      expect(sure, isTrue);
    }
  });

  test('a GameSpy 2 answer without a game name goes to the game of its port', () {
    expect(owner('gs3', answer('x', 3658)), 'battlefront');
    expect(owner('gs3', answer('x', 27888)), 'fear');
    expect(owner('gs3', answer('x', 5447)), 'stalker');
    expect(owner('gs3', answer('x', 16567)), 'battlefield2');
    expect(owner('gs3', answer('x', 2303)), 'armedassault');
  });

  test('a GameSpy answer of the Unreal Engine 2 games goes to UT2004, Killing Floor, Red Orchestra or UT2003 (live 2026-12-02)', () {
    // gamename ut2004 (UT2004 3369 and 3374), ut2 (UT2003 2225), probed on the game port + 10
    expect(owner('gs1', answer('x', 7777, gameKey: 'ut2004').copyWith(mode: 'xDeathMatch', queryPort: 7787)), 'ut2004');
    expect(owner('gs1', answer('x', 7707, gameKey: 'ut2004').copyWith(mode: 'KFGameType', queryPort: 7717)), 'killingfloor');
    expect(owner('gs1', answer('x', 7757, gameKey: 'ut2004').copyWith(mode: 'ROTeamGame', queryPort: 7767)), 'redorchestra');
    expect(owner('gs1', answer('x', 7777, gameKey: 'ut2').copyWith(mode: 'xDeathMatch', queryPort: 7787)), 'ut2003');
  });

  test('live answers of 60 games (2026-12-02): no other rule claims them, each goes to its own game on the LAN', () {
    final bad = <String>[];
    final guess = <String>{};
    final lines = File('${Directory.current.path}/test/fixtures/assign/live-2026-12-02.jsonl').readAsLinesSync();
    for (final l in lines) {
      final j = jsonDecode(l) as Map<String, Object?>;
      final d = c.byKey(j['game']! as String);
      if (d == null) continue;
      final f = answer(d.name, j['port']! as int,
          raw: {for (final x in (j['raw']! as Map).entries) '${x.key}': '${x.value}'},
          folder: j['folder']! as String,
          proto: j['proto']! as int,
          appId: j['appId']! as int,
          gameKey: j['gameKey']! as String);
      // Xash3D servers in GoldSrc mode answer as protocol 48: Half-Life (Steam) by rule, a Steam client joins them
      final xash48 = d.key == 'halflife_xash3d' && f.proto == 48;
      final ruled = c.byRules(f.raw);
      if (ruled != null && ruled.key != d.key && !(xash48 && ruled.key == 'halflife_steam')) bad.add('${d.key} ${f.port}: rule of ${ruled.key}');
      final fam = j['family']! as String;
      if (d.lanPorts.isEmpty || fam.isEmpty || xash48) continue;
      final (o, sure) = lanOwnerSure(c, lanFamily(c, fam), f);
      if (!sure && !d.lanPorts.contains(f.port)) {
        guess.add(d.key); // nothing in the answer names the game and it is not on a LAN port of it
        continue;
      }
      if (o?.key != d.key) bad.add('${d.key} ${f.port}: LAN owner ${o?.key}${sure ? '' : ' (guess)'}');
    }
    expect(lines.length, greaterThan(150));
    expect(bad, isEmpty, reason: bad.join('\n'));
    // games whose answers carry no name: on the LAN only their port tells them
    // Doom 3 (dhewm3 gamename baseDOOM-1) and Quake 3 (com_gamename Quake3Arena) are sure by rule (02 rule 80)
    expect(guess, <String>{'battlefront', 'bfvietnam', 'fear', 'halflife_won', 'quake2', 'openttd', 'sauerbraten', 'swat4', 'vietcong2'});
  });

  test('games without LAN ports get the query port most of their live servers use (2026-12-02), and are found', () {
    // live: Unreal 7777/7778 (16 of 80), Vietcong 5425/15425 (14 of 34), Vietcong 2 19967 (2 of 2), Painkiller 3455
    // (5 of 9), SWAT 4 10480/10481 (14 of 32); the old app had no LAN port for them either
    expect(c.byKey('unreal')!.lanPorts, contains(7778));
    expect(c.byKey('vietcong')!.lanPorts, contains(15425));
    expect(c.byKey('vietcong2')!.lanPorts, contains(19967));
    expect(c.byKey('painkiller')!.lanPorts, contains(3455));
    expect(c.byKey('swat4')!.lanPorts, contains(10481));
    expect(owner('gs1', answer('x', 7777, gameKey: 'unreal').copyWith(queryPort: 7778)), 'unreal');
    expect(owner('gs1', answer('x', 5425, gameKey: 'vietcong').copyWith(queryPort: 15425)), 'vietcong');
    expect(owner('gs3', answer('x', 5425, gameKey: 'vietcong2').copyWith(queryPort: 19967)), 'vietcong2');
    expect(owner('gs3', answer('x', 3455, gameKey: 'painkiller')), 'painkiller');
    expect(owner('gs3', answer('x', 10480, gameKey: 'swat4').copyWith(queryPort: 10481)), 'swat4');
  });

  test('every recorded answer of the golden cases goes to its own game, and no other game rule claims it', () {
    final bad = <String>[];
    var n = 0;
    for (final f in Directory('${Directory.current.path}/../../tests/golden').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('case.json')) continue;
      final j = jsonDecode(f.readAsStringSync());
      final input = j is Map ? j['input'] : null;
      final e = j is Map ? j['expected'] : null;
      if (input is! Map || e is! Map || e['raw'] is! Map || input['game'] is! String) continue;
      final d = c.byKey(input['game'] as String);
      if (d == null) continue;
      final rec = answer(d.name, (e['port'] as num?)?.toInt() ?? 0,
          raw: {for (final x in (e['raw'] as Map).entries) '${x.key}': '${x.value}'},
          folder: '${e['folder'] ?? ''}',
          proto: (e['proto'] as num?)?.toInt() ?? 0,
          appId: (e['appId'] as num?)?.toInt() ?? 0,
          gameKey: '${e['gameKey'] ?? ''}');
      n++;
      final ruled = c.byRules(rec.raw);
      if (ruled != null && ruled.key != d.key) bad.add('${f.parent.uri.pathSegments.lastWhere((s) => s.isNotEmpty)}: rule of ${ruled.key} claims ${d.key}');
      if (d.lanPorts.isNotEmpty && listKeeps(c, d, rec)) {
        final o = owner(d.family, rec);
        if (o != d.key) bad.add('${f.parent.path}: LAN owner $o, game ${d.key}');
      }
    }
    expect(n, greaterThan(20));
    expect(bad, isEmpty, reason: bad.join('\n'));
  });
}
