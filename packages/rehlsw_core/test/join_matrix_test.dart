// 07 J1 to J16 over the whole catalog: every game joined five ways (plain, password, query port, mod folder, old
// protocol) with one installed program, and once without any install. JOIN_MATRIX=FILE writes the table.
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

class _Run {
  _Run(Catalog c, List<JoinEntry> entries, {bool steam = true}) {
    flow = JoinFlow(
      catalog: c,
      clock: clock,
      ui: ui,
      launcher: launcher,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.arma3': 'direct', 'join.mode.battlefield1942': 'direct'},
      history: History(),
      log: JoinLog(),
      entries: entries,
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.20',
      steamInstalled: (_) => steam,
    );
    ui.answer = (t, b) => b.contains('Steam') ? 'Steam' : 'Cancel';
  }

  final clock = FakeClock();
  final ui = ScriptUi();
  final launcher = FakeLauncher();
  late final JoinFlow flow;

  Future<String> join(JoinRow r, {String? pw}) async {
    final out = await clock.run(() => flow.connect(r, password: pw, force: true, asked: true));
    if (launcher.started.isNotEmpty) {
      final s = launcher.started.last;
      final note = ui.asked.where((a) => a.startsWith('note: ')).map((a) => ' [$a]').join();
      return '${out.kind}: ${s.args.join(' ')}$note';
    }
    if (launcher.opened.isNotEmpty) return '${out.kind}: ${launcher.opened.last}';
    return '${out.kind}${out.detail.isEmpty ? '' : ' ${out.detail}'}${ui.asked.isEmpty ? '' : ' [${ui.asked.last}]'}';
  }
}

const String host = '198.51.100.7';
const int port = 27960, qport = 27961;
const String pw = 'sekret1';

Future<String> joinsOfOne(Catalog c, GameDef d, String password) {
  final entry = JoinEntry(id: 'e-${d.key}', title: d.name, exe: 'C:/Games/${d.key}/game.exe', gameKey: d.key);
  return _Run(c, [entry]).join(JoinRow(host: host, port: port, game: d.name, locked: true), pw: password);
}

Future<Map<String, String>> joinsOf(Catalog c, GameDef d) async {
  final entry = JoinEntry(id: 'e-${d.key}', title: d.name, exe: 'C:/Games/${d.key}/game.exe', gameKey: d.key);
  Future<String> one(JoinRow r, {String? pw, List<JoinEntry>? entries}) => _Run(c, entries ?? [entry]).join(r, pw: pw);
  final mod = c.games.isEmpty ? '' : 'somemod';
  return {
    'plain': await one(JoinRow(host: host, port: port, game: d.name)),
    'password': await one(JoinRow(host: host, port: port, game: d.name, locked: true), pw: pw),
    'qport': await one(JoinRow(host: host, port: port, qport: qport, game: d.name)),
    'mod': await one(JoinRow(host: host, port: port, game: d.name, folder: mod)),
    'proto': await one(JoinRow(host: host, port: port, game: d.name, proto: 46, version: '1.0')),
    'none': await one(JoinRow(host: host, port: port, qport: qport, game: d.name), entries: const []),
  };
}

void main() {
  final c = shippedCatalog();

  // J1/J3: a template that names the password form wins over the family rule (old app: +password broke every Unreal
  // engine game whose name has no "unreal": the first plain argument is the URL).
  test('the password goes in the form of the game template', () async {
    Future<String> pwJoin(String key, {String password = pw}) async {
      final d = c.byKey(key)!;
      return (await joinsOfOne(c, d, password)).replaceAll(host, 'H');
    }

    expect(await pwJoin('killingfloor'), 'started: H:27960?password=sekret1');
    expect(await pwJoin('redorchestra'), 'started: H:27960?password=sekret1');
    expect(await pwJoin('swat4'), 'started: H:27960?password=sekret1');
    expect(await pwJoin('tribesvengeance'), 'started: H:27960?JoinPassword=sekret1');
    expect(await pwJoin('halo'), 'started: -password sekret1 -connect H:27960');
    expect(await pwJoin('avp2'), 'started: +gsa_pw sekret1 +gsa 1 +gsa_ip H +gsa_port 27960');
    expect(await pwJoin('arma2'), 'started: -password=sekret1 -connect=H -port=27960');
    expect(await pwJoin('tribes2'), 'started: -password sekret1 -connect IP:H:27960');
    expect(await pwJoin('stalker'), 'started: -start client(H/port=27960/psw=sekret1/name=Player)');
    expect(await pwJoin('openttd'), 'started: -p sekret1 -n H:27960');
    expect(await pwJoin('projectigi2'), 'started: passwordsekret1 ipH port27960');
    // unchanged: GoldSrc +password (the server reads the password cvar), Quake engines +set password, UT ?password=
    expect(await pwJoin('halflife_won'), 'started: +password sekret1 +connect H:27960');
    expect(await pwJoin('quake3'), 'started: +set password sekret1 +connect H:27960');
    expect(await pwJoin('ut2004'), 'started: H:27960?password=sekret1');
    // a password with a blank cannot go into a URL: left out (the game asks), never a broken URL
    expect(await pwJoin('killingfloor', password: 'two words'), 'started: H:27960');
  });

  // Unreal Engine 2 without "unreal" in its name, Doom clients added by hand, hostile passwords
  test('Republic Commando, Odamex and Zandronum entries take the password in their engine form', () async {
    Future<String> pwJoin(String key, {String? password = pw}) async {
      final d = c.byKey(key)!;
      final e = JoinEntry(id: 'e', title: d.name, exe: 'C:/Games/$key/game.exe', gameKey: key);
      return (await _Run(c, [e]).join(JoinRow(host: host, port: port, game: d.name, locked: password != null), pw: password)).replaceAll(host, 'H');
    }

    expect(await pwJoin('republiccommando'), 'started: H:27960?password=sekret1');
    // odamex cl_main.cpp: -connect ADDRESS PASSWORD; no password: no empty argument
    expect(await pwJoin('odamex'), 'started: -connect H:27960 sekret1');
    expect(await pwJoin('odamex', password: null), 'started: -connect H:27960');
    expect(await pwJoin('zandronum'), 'started: +cl_password sekret1 +cl_joinpassword sekret1 -connect H:27960');
    // Sauerbraten main.cpp: -x runs the rest of the argument as a script; client.cpp: connect NAME PORT PASSWORD
    expect(await pwJoin('sauerbraten'), 'started: -xconnect H 27960 sekret1');
    expect(await pwJoin('sauerbraten', password: null), 'started: -xconnect H 27960');
  });

  // ioq3 common.c Com_ParseCommandLine splits at every + outside quotes; ReHLDS cmd.cpp ends a command at an argument
  // starting with + or -; a blank-free argument goes unquoted: such a password would start a second command
  test('a password never starts a second command', () async {
    Future<String> pwJoin(String key, String password) async {
      final d = c.byKey(key)!;
      return (await joinsOfOne(c, d, password)).replaceAll(host, 'H');
    }

    for (final key in ['quake3', 'halflife_won', 'counterstrike2', 'battlefront2', 'wolfenstein_et']) {
      // `-x` breaks only the GoldSrc and Source parsers; Quake 3 reads it as a value
      for (final bad in ['a+quit', '+quit', r'a\b', if (!key.startsWith('quake') && !key.startsWith('wolf')) '-x']) {
        final r = await pwJoin(key, bad);
        expect(r.contains('quit') || r.contains(bad), isFalse, reason: '$key $bad: $r');
      }
    }
    // Steam starts the game with the join arguments (steam://run): the same rule
    final none = await _Run(c, const []).join(JoinRow(host: host, port: port, game: c.byKey('arma3')!.name, locked: true), pw: 'a+quit');
    expect(none, startsWith('steam: steam://run/107410//'));
    expect(none.contains('quit'), isFalse, reason: none);
    // a join that is only the address: the family form goes after it, never in front (it would be read as the address)
    expect(await pwJoin('vietcong', pw), 'started: H:27960 +password sekret1', reason: 'vietcong');
    // nightfire now uses +connect <ADDRPORT>; battlefront2 has no CLI join args (manual connect)
    expect(await pwJoin('nightfire', pw), 'started: +password sekret1 +connect H:27960', reason: 'nightfire');
    expect(await pwJoin('battlefront2', pw), contains('No automatic join is known'), reason: 'battlefront2');
    // ordinary punctuation still goes
    expect(await pwJoin('halflife_won', 'p@ss.w!rd'), 'started: +password p@ss.w!rd +connect H:27960');
  });

  // Odamex reads the password after the address (cl_main.cpp -connect), Zandronum the cvars cl_password, cl_joinpassword
  test('a client with its own connect arguments puts the password where they name it', () async {
    Future<String> doom(String connect, String? password) async {
      final e = JoinEntry(id: 'o', title: 'Doom II', exe: 'C:/Games/Doom/odamex.exe', gameKey: 'doom2', connectArgs: connect);
      final r = JoinRow(host: host, port: 10666, game: 'Doom II', locked: password != null);
      return (await _Run(c, [e]).join(r, pw: password)).replaceAll(host, 'H');
    }

    expect(await doom('-connect <ADDRPORT> <PASSWORD>', pw), 'started: -connect H:10666 sekret1');
    expect(await doom('-connect <ADDRPORT> <PASSWORD>', null), 'started: -connect H:10666');
    const zan = '-connect <ADDRPORT> +cl_password <PASSWORD> +cl_joinpassword <PASSWORD>';
    expect(await doom(zan, pw), 'started: -connect H:10666 +cl_password sekret1 +cl_joinpassword sekret1');
    expect(await doom(zan, null), 'started: -connect H:10666');
    expect(await doom(zan, 'a b'), 'started: -connect H:10666');
  });

  // J1 (CJ17): the example of the Options window is what the join passes, for every game
  test('the Options example shows exactly the join of every game', () async {
    final t = JoinTemplates(c);
    final bad = <String>[];
    for (final d in c.games) {
      final x = startExample(t, d, JoinEntry(id: 'e', title: d.name, exe: 'C:/G/game.exe', gameKey: d.key, direct: true));
      final hasMod = x.contains('<MOD>');
      final sampleMod = (d.key == 'callofduty4' || d.key == 'callofduty_waw') ? 'mods/QAmod7x' : 'QAmod7x';
      final e = JoinEntry(id: 'e', title: d.name, exe: 'C:/G/game.exe', gameKey: d.key);
      final r = JoinRow(host: '192.168.1.10', port: 27015, game: d.name, locked: true, folder: hasMod ? sampleMod : '');
      final run = _Run(c, [e]);
      await run.clock.run(() => run.flow.connect(r, password: 'QApw7x', force: true, asked: true));
      if (run.launcher.started.isEmpty) continue;
      final joined = [for (final a in run.launcher.started.single.args) a.replaceAll('QApw7x', '<PASSWORD>').replaceAll(sampleMod, '<MOD>')]
          .map((a) => a.contains(' ') ? '"$a"' : a)
          .join(' ');
      if (joined != x) bad.add('${d.key}: example "$x" join "$joined"');
    }
    expect(bad, isEmpty);
    String example(String key) => startExample(t, c.byKey(key)!, JoinEntry(id: 'e', title: key, exe: 'C:/G/game.exe', gameKey: key, direct: true));
    expect(example('halflife_won'), '+password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015');
    expect(example('killingfloor'), '192.168.1.10:27015?password=<PASSWORD>');
  });

  test('a game with no join known starts after the note with the address to type in (J9)', () async {
    final mc = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - nojoin.yml\n',
      'games/nojoin.yml': 'games:\n  nojoin:\n    title: Manual Game\n    query:\n      family: mc\n',
    }));
    final r = await joinsOf(mc, mc.byKey('nojoin')!);
    expect(r['plain'], 'started:  [note: No automatic join is known for Manual Game. / Start the game and connect manually: / $host:$port]');
  });

  test('every game: the join reaches the server port, the password once, never the query port as the game port', () async {
    final out = StringBuffer('game\tkey\tfamily\ttemplate\tsteam\tcase\tresult\n');
    final bad = <String>[];
    final t = JoinTemplates(c);
    for (final d in c.games) {
      final j = await joinsOf(c, d);
      for (final kv in j.entries) {
        out.writeln('${d.name}\t${d.key}\t${d.family}\t${t.keyFor(d).$1}\t${d.steamApp}\t${kv.key}\t${kv.value}');
      }
      final plain = j['plain']!;
      if (plain.startsWith('started')) {
        if (!plain.contains(host)) bad.add('${d.key} plain: no address: $plain');
        if (plain.contains('$qport')) bad.add('${d.key} plain: query port: $plain');
      }
      final q = j['qport']!;
      final joinsQueryPort = d.connectPort == 'query' || d.joinArgs.any((a) => a.contains('<QADDRPORT>') || a.contains('<QPORT>'));
      if (!joinsQueryPort && q.startsWith('started') && q.contains('$host:$qport')) bad.add('${d.key} qport: joins the query port: $q');
      final p = j['password']!;
      // Games whose default CLI join has no password switch (manual-join Minecraft, OpenRA, GZDoom -join, or password-mode: none) never inject bogus +password
      const noCliPassword = {'minecraft', 'minecraft_be', 'openra_ra', 'openra_cnc', 'openra_d2k', 'doom', 'doom2'};
      if (noCliPassword.contains(d.key) || d.passwordMode == 'none') {
        if (p.contains('+password') || p.contains(pw)) bad.add('${d.key} password: unexpected CLI password: $p');
      } else {
        // Zandronum takes it twice: cl_password (connect) and cl_joinpassword (play)
        if (p.startsWith('started') && pw.allMatches(p).length != (d.key == 'zandronum' ? 2 : 1)) bad.add('${d.key} password: ${pw.allMatches(p).length} times: $p');
      }
    }
    final f = Platform.environment['JOIN_MATRIX'];
    if (f != null && f.isNotEmpty) File(f).writeAsStringSync(out.toString());
    expect(bad, isEmpty);
  });

  test('Steam GoldSrc hl.exe and HL mods (incl. CS 1.6, CZ, TFC) join via hl.exe by default and honor explicit useSteam', () async {
    const steamCz = JoinEntry(id: 'hl-steam', title: 'Condition Zero (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_steam', launchOptions: '-game czero', direct: true);
    final got = await _Run(c, const [steamCz]).join(const JoinRow(host: host, port: 1343, game: 'Half-Life (Steam)', folder: 'czero', proto: 48));
    expect(got, 'started: -game czero +connect $host:1343');
    const steamCs = JoinEntry(id: 'cs-steam', title: 'Counter-Strike (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_steam', launchOptions: '-game cstrike -console', direct: true);
    final gotCs = await _Run(c, const [steamCs]).join(const JoinRow(host: host, port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48));
    expect(gotCs, 'started: -console -game cstrike +connect $host:27015');
    const steamHlBase = JoinEntry(id: 'hl-base', title: 'Half-Life (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_steam', direct: true);
    final gotTfc = await _Run(c, const [steamHlBase]).join(const JoinRow(host: host, port: 27015, game: 'Team Fortress Classic', folder: 'tfc', proto: 48));
    expect(gotTfc, 'started: -game tfc +connect $host:27015');
    const steamCsExplicit = JoinEntry(id: 'cs-steam-opt', title: 'Counter-Strike (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'counterstrike16', steamAppId: 10, launchOptions: '-game cstrike', useSteam: true);
    final gotCsSteam = await _Run(c, const [steamCsExplicit]).join(const JoinRow(host: host, port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48));
    expect(gotCsSteam, 'steam: steam://connect/$host:27015');
    const wonHl = JoinEntry(id: 'hl-won', title: 'Half-Life (WON)', exe: r'C:\Sierra\Half-Life\hl.exe', gameKey: 'halflife_won');
    final gotWon = await _Run(c, const [wonHl]).join(const JoinRow(host: host, port: 27015, game: 'Half-Life (WON)', folder: 'cstrike', proto: 46));
    expect(gotWon, startsWith('started:'));
    // 08 G13a: "Game executable" chosen in the options: the Steam copy's program starts
    const direct = JoinEntry(id: 'hl-steam', title: 'Half-Life (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_steam', steamAppId: 70, direct: true);
    final gotDirect = await _Run(c, const [direct]).join(const JoinRow(host: host, port: 27015, game: 'Half-Life (Steam)', folder: 'valve', proto: 48));
    expect(gotDirect, startsWith('started:'));
  });

  test('08 G13c a Steam copy that joins by Steam opens the Steam link; Sven Co-op with svencoop.exe joins directly by default', () async {
    const css = JoinEntry(id: 'css', title: 'Counter-Strike: Source', exe: r'C:\Steam\steamapps\common\Counter-Strike Source\hl2.exe', gameKey: 'cs_source', steamAppId: 240, useSteam: true);
    final gotCss = await _Run(c, const [css]).join(const JoinRow(host: host, port: 27015, game: 'Counter-Strike: Source'));
    expect(gotCss, 'steam: steam://connect/$host:27015');
    const cssExe = JoinEntry(id: 'css', title: 'Counter-Strike: Source', exe: r'C:\Steam\steamapps\common\Counter-Strike Source\hl2.exe', gameKey: 'cs_source', direct: true);
    final gotCssExe = await _Run(c, const [cssExe]).join(const JoinRow(host: host, port: 27015, game: 'Counter-Strike: Source'));
    expect(gotCssExe, startsWith('started:'));
    // Sven Co-op joins directly via svencoop.exe by default (steam://connect hangs on passworded servers)
    const sven = JoinEntry(id: 'sven', title: 'Sven Co-op', exe: r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe', gameKey: 'svencoop', direct: true);
    final gotSven = await _Run(c, const [sven]).join(const JoinRow(host: host, port: 27015, game: 'Sven Co-op', proto: 48));
    expect(gotSven, 'started: +connect $host:27015');
  });

  test('two entries pointing to the same exe skip the 1-item Choose a version dialog and start directly', () async {
    const a = JoinEntry(id: 'ezq', title: 'QuakeWorld (ezQuake)', exe: r'C:\Games\QuakeWorld\ezquake.exe', gameKey: 'quakeworld');
    const b = JoinEntry(id: 'nq', title: 'QuakeWorld (nQuake)', exe: r'C:\Games\QuakeWorld\ezquake.exe', gameKey: 'quakeworld');
    final got = await _Run(c, const [a, b]).join(const JoinRow(host: host, port: 27500, game: 'QuakeWorld'));
    expect(got, 'started: +connect $host:27500');
  });

  group('07 J13f: a chosen version that does not speak the server', () {
    // the WON server runs 1.1.1.0 (46); the Steam copy speaks 48, the old WON install 46
    const steamHl = JoinEntry(id: 'hl-steam', title: 'Half-Life (Steam)', exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe', gameKey: 'halflife_won');
    const won = JoinEntry(id: 'hl-won', title: 'Half-Life 1.1.1.0', exe: r'C:\Sierra\Half-Life\hl.exe', gameKey: 'halflife_won', goldVersion: '1.1.1.0');
    const row = JoinRow(host: host, port: 27015, game: 'Half-Life (WON)', proto: 46);
    Future<JoinOutcome> chose(_Run r, String id) => r.clock.run(() => r.flow.connect(row, force: true, asked: true, chosen: id));

    test('the question names both versions and offers Start anyway, Choose other version, Cancel', () async {
      final r = _Run(c, const [steamHl]);
      final out = await chose(r, 'hl-steam');
      expect(out.kind, 'cancel');
      expect(r.launcher.started, isEmpty);
      expect(r.ui.asked.single, startsWith('ask: Version not supported: This version ('));
      expect(r.ui.asked.single, contains('does not support ${c.goldVersion(46)} servers.'));
      expect(r.ui.asked.single, endsWith('(Start anyway, Choose other version, Cancel)'));
      expect(r.ui.asked.where((a) => a.startsWith('note:')), isEmpty, reason: 'no Choose executable... note, no loop');
    });

    test('Start anyway starts it; Remember my choice starts it next time without asking, the plain join too', () async {
      final r = _Run(c, const [steamHl]);
      r.ui.remember = (t, b) => ('Start anyway', true);
      final out = await chose(r, 'hl-steam');
      expect(out.kind, isNot('cancel'));
      expect(r.flow.settings[JoinFlow.anywayKey('Half-Life (WON)', 46)], 'hl-steam');
      r.ui.asked.clear();
      r.ui.remember = (t, b) => fail('asked again');
      expect((await chose(r, 'hl-steam')).kind, out.kind);
      expect((await r.clock.run(() => r.flow.connect(row, force: true, asked: true))).kind, out.kind);
      expect(r.ui.asked, isEmpty);
    });

    test('Start anyway without the tick asks again next time', () async {
      final r = _Run(c, const [steamHl]);
      r.ui.remember = (t, b) => ('Start anyway', false);
      await chose(r, 'hl-steam');
      await chose(r, 'hl-steam');
      expect(r.ui.asked.where((a) => a.startsWith('ask: Version not supported')).length, 2);
      expect(r.flow.settings.keys.where((k) => k.startsWith('join.anyway.')), isEmpty);
    });

    test('Choose other version: the list of the game, a version that speaks the server starts at once', () async {
      final r = _Run(c, const [steamHl, won]);
      r.ui.remember = (t, b) => ('Choose other version', false);
      r.ui.pick = (rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == 'hl-won'), false);
      final out = await chose(r, 'hl-steam');
      expect(out.kind, 'started');
      expect(r.launcher.started.single.file, won.exe);
      expect(r.ui.asked.where((a) => a.startsWith('choose:')).length, 1);
    });

    test('a chosen version that speaks the server starts without a question', () async {
      final r = _Run(c, const [steamHl, won]);
      expect((await chose(r, 'hl-won')).kind, 'started');
      expect(r.ui.asked, isEmpty);
    });
  });
}
