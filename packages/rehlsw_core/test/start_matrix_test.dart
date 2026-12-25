// 07 J10b over the shipped data: every catalog game and every client manifest, Launch and a join, through the one
// planned start the app uses (planStart; the join through JoinFlow): a well formed start (program, arguments, working
// folder, no unreplaced <TOKEN>, no empty and no doubled argument), and the Options example equal to what a join passes.
// START_MATRIX=FILE writes the table of the kinds of install (docs/qa/2026-12-07/launch-matrix.md).
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog, shippedData;
import 'golden/runner.dart' show repoRoot;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

const String host = '192.168.1.10';
const int port = 27015;
const String pw = 'QApw7x';

/// One join through the flow; what the launcher got.
class Joined {
  Joined(this.outcome, this.launcher, this.asked);
  final JoinOutcome outcome;
  final FakeLauncher launcher;
  final List<String> asked;
  LaunchSpec? get spec => launcher.started.isEmpty ? null : launcher.started.last;
  String get url => launcher.opened.isEmpty ? '' : launcher.opened.last;
  String get line => spec != null ? '${spec!.file} ${quoteArgs(spec!.args)}'.trim() : (url.isNotEmpty ? url : outcome.toString());
}

Future<Joined> joinOf(Catalog c, List<JoinEntry> entries, JoinRow r, {String? password, Map<String, String>? settings, bool steam = true}) async {
  final clock = FakeClock();
  final ui = ScriptUi()..answer = (t, b) => b.contains('Steam') ? 'Steam' : 'Cancel';
  final launcher = FakeLauncher();
  final flow = JoinFlow(
    catalog: c,
    clock: clock,
    ui: ui,
    launcher: launcher,
    passwords: SavedPasswords(MemStore()),
    settings: settings ?? <String, String>{
      'join.mode.arma3': 'direct',
      'join.mode.battlefield1942': 'direct',
      'join.mode.palworld': 'direct',
    },
    history: History(),
    log: JoinLog(),
    entries: entries,
    quick: (r) async => null,
    resolve: (h, ms) async => host,
    steamInstalled: (_) => steam,
  );
  final out = await clock.run(() => flow.connect(r, password: password, force: true, asked: true));
  return Joined(out, launcher, ui.asked);
}

/// The shipped client files.
class _Shipped implements ManifestSource {
  final String dir = '${repoRoot().path}/data/gamedownloader';
  @override
  List<String> shippedNames() => [for (final f in Directory(dir).listSync().whereType<File>()) f.uri.pathSegments.last];
  @override
  String? shipped(String name) => File('$dir/$name').readAsStringSync();
  @override
  String? own(String name) => null;
}

final RegExp _token = RegExp(r'<[A-Za-z0-9_]+>');

/// The faults of a program start: '' when it is well formed.
String faults(LaunchSpec s, String exe, String dir) {
  final bad = <String>[];
  if (s.file != exe) bad.add('program ${s.file}');
  if (s.workDir != dir) bad.add('folder ${s.workDir}');
  if (s.args.any((a) => a.isEmpty)) bad.add('empty argument');
  if (s.args.any(_token.hasMatch)) bad.add('token left: ${s.args.where(_token.hasMatch).join(' ')}');
  // doubled: the same switch with the same value twice (a switch alone, or with the argument after it)
  final seen = <String>{};
  for (var i = 0; i < s.args.length; i++) {
    final a = s.args[i];
    if (!a.startsWith('-') && !a.startsWith('+')) continue;
    final next = i + 1 < s.args.length && (a == '--game-args' || (!s.args[i + 1].startsWith('-') && !s.args[i + 1].startsWith('+')))
        ? s.args[i + 1]
        : '';
    // +set NAME VALUE: the name tells the settings apart
    final third = a == '+set' && i + 2 < s.args.length ? s.args[i + 2] : '';
    if (!seen.add('$a $next $third')) bad.add('doubled: $a $next'.trim());
  }
  return bad.join('; ');
}

String folderOf(String exe) => exe.substring(0, exe.lastIndexOf(r'\'));

/// Launch options kept by [launchSpec] after deduplicating `-game <mod>` when the join arguments already pass `-game`.
List<String> keptLaunchOptions(String launchOptions, List<String> joinArgs) {
  final lo = splitOptions(launchOptions);
  if (joinArgs.contains('-game')) {
    for (var i = lo.length - 2; i >= 0; i--) {
      if (lo[i] == '-game') {
        lo.removeRange(i, i + 2);
        break;
      }
    }
  }
  return lo;
}

void main() {
  final c = shippedCatalog();
  final t = JoinTemplates(c);
  final clients = loadManifests(_Shipped(), 'windows');

  test('07 J10b: every catalog game: Launch and a join of a program give a well formed start', () async {
    final bad = <String>[];
    var n = 0;
    for (final d in c.games) {
      final exe = 'C:\\Games\\${d.key}\\game.exe';
      final e = JoinEntry(id: 'e-${d.key}', title: d.name, exe: exe, gameKey: d.key, launchOptions: t.defaultOptions(d), direct: true);
      // Launch
      final lp = planStart(e, def: d, windows: true);
      if (lp.kind != StartKind.program) {
        bad.add('${d.key}: Launch is ${lp.line}');
      } else {
        final f = faults(lp.spec!, exe, folderOf(exe));
        if (f.isNotEmpty) bad.add('${d.key}: Launch $f');
      }
      // a join, with and without a password
      for (final password in ['', pw]) {
        final j = await joinOf(c, [e], JoinRow(host: host, port: port, game: d.name, locked: password.isNotEmpty), password: password);
        final s = j.spec;
        if (s == null) {
          // a game that joins by its own link (07 J6), or a note of its own (MTA 0.5): nothing else may stay silent
          if (j.url.isEmpty && j.outcome.kind != 'note') bad.add('${d.key}: a join gave ${j.outcome}');
          continue;
        }
        n++;
        final f = faults(s, exe, folderOf(exe));
        if (f.isNotEmpty) bad.add('${d.key}: join ${password.isEmpty ? '' : '(password) '}$f | ${quoteArgs(s.args)}');
        // 07 J10: launch options first, then the join arguments
        final lo = e.launchOptions.split(' ').where((x) => x.isNotEmpty).toList();
        final keptLo = s.args.contains('-game') && lo.contains('-game') ? lo.length - 2 : lo.length;
        if (s.args.length < keptLo) bad.add('${d.key}: launch options lost');
        // 07 J1h: the Options example is what this join passed after the launch options
        if (password.isNotEmpty) {
          final ex = startExample(t, d, e);
          final got = s.args.skip(keptLo).map((x) => x.contains(' ') ? '"$x"' : x).join(' ').replaceAll(pw, '<PASSWORD>');
          final want = ex.replaceAll('<MOD>', t.defaultMod(d));
          // the example names a mod folder where the template has one; the join of a row without a folder leaves it out
          if (!ex.contains('<MOD>') && got != want) bad.add('${d.key}: example "$ex" but the join passed "$got"');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    expect(n, greaterThan(200));
  });

  test('07 J10b: every client manifest: the installed client launches and joins every game it serves', () async {
    final bad = <String>[];
    var n = 0;
    for (final m in clients) {
      if (m.steamApp > 0 || m.exe.isEmpty || m.games.isEmpty) continue;
      // installed for the first game of the client file; it serves the others too (07 J13d)
      final game = m.games.first;
      if (c.byKey(game) == null) bad.add('$game: no such game');
      final dir = 'C:\\Games\\$game';
      final fs = MemLibFs();
      final g = LibraryEntry(id: 'm-$game-${m.name}')
        ..title = m.name
        ..gameKey = game
        ..clientName = m.name
        ..path = dir
        ..exePath = '$dir\\${m.exe.replaceAll('/', r'\')}'
        ..workingDirectory = m.startInInstall ? dir : '';
      afterInstall(fs, g, m);
      final e = joinEntryOf(g, clients: clients);
      final wantDir = m.startInInstall ? dir : folderOf(g.exePath);
      final lp = planStart(e, def: c.byKey(game), windows: true);
      if (lp.kind != StartKind.program) {
        bad.add('$game/${m.name}: Launch is ${lp.line}');
      } else {
        final f = faults(lp.spec!, g.exePath, wantDir);
        if (f.isNotEmpty) bad.add('$game/${m.name}: Launch $f');
      }
      for (final key in servedGames(game, m.name, clients)) {
        final d = c.byKey(key);
        if (d == null) continue;
        for (final password in ['', pw]) {
          final j = await joinOf(c, [e], JoinRow(host: host, port: port, game: d.name, locked: password.isNotEmpty), password: password);
          final s = j.spec;
          if (s == null) {
            if (j.url.isEmpty && j.outcome.kind != 'note') bad.add('$game/${m.name} for $key: a join gave ${j.outcome}');
            continue;
          }
          n++;
          final f = faults(s, g.exePath, wantDir);
          if (f.isNotEmpty) bad.add('$game/${m.name} for $key: join $f | ${quoteArgs(s.args)}');
          if (password.isNotEmpty && key == game) {
            final ex = startExample(t, d, e);
            if (!ex.contains('<MOD>')) {
              final lo = keptLaunchOptions(e.launchOptions, splitOptions(ex));
              final prefixOk = s.args.length >= lo.length && [for (var i = 0; i < lo.length; i++) s.args[i] == lo[i]].every((x) => x);
              if (!prefixOk) {
                bad.add('$game/${m.name}: option prefix "${quoteArgs(lo)}" lost in "${quoteArgs(s.args)}"');
              } else {
                final got = s.args.skip(lo.length).map((x) => x.contains(' ') ? '"$x"' : x).join(' ').replaceAll(pw, '<PASSWORD>');
                if (got != ex) bad.add('$game/${m.name}: example "$ex" but the join passed "$got"');
              }
            }
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    expect(n, greaterThan(20));
  });

  test('07 J10b: the kinds of install, as a table (START_MATRIX=FILE)', () async {
    final rows = <List<String>>[];
    Future<void> kind(String name, Catalog cat, JoinEntry e, GameDef d,
        {String folder = '', List<JoinEntry>? all, Map<String, String>? settings, bool launcherDirect = false}) async {
      final tt = JoinTemplates(cat);
      final launch = planStart(e, def: d, windows: true);
      final entries = all ?? [e];
      final plain = await joinOf(cat, entries, JoinRow(host: host, port: port, game: d.name, folder: folder), settings: settings);
      final locked = await joinOf(cat, entries, JoinRow(host: host, port: port, game: d.name, folder: folder, locked: true), password: pw, settings: settings);
      rows.add([
        name,
        launch.line,
        launch.spec?.workDir ?? '',
        plain.line,
        locked.line.replaceAll(pw, '<PASSWORD>'),
        [...plain.asked, ...locked.asked].toSet().join(' / '),
        'Example: ${startExample(tt, d, e, launcherDirect: launcherDirect)}',
      ]);
    }

    final css = c.byKey('cs_source')!;
    const cssExe = r'D:\SteamLibrary\steamapps\common\Counter-Strike Source\hl2.exe';
    await kind('Steam copy, never set (G13a, G13c)', c,
        const JoinEntry(id: 's', title: 'Counter-Strike: Source', exe: cssExe, gameKey: 'cs_source', launchOptions: '-console', steamAppId: 240, useSteam: true, startSteam: true), css);
    await kind('Steam copy, Game executable for both (G13a)', c,
        const JoinEntry(id: 's', title: 'Counter-Strike: Source', exe: cssExe, gameKey: 'cs_source', launchOptions: '-console', steamAppId: 240, direct: true), css);
    await kind('Steam find without a program (G13b)', c,
        const JoinEntry(id: 's', title: 'Counter-Strike: Source', gameKey: 'cs_source', launchOptions: '-console', steamAppId: 240, useSteam: true, startSteam: true), css);
    final a3 = c.byKey('arma3')!;
    await kind('Steam game Steam starts with arguments (J5, J10d)', c,
        const JoinEntry(id: 'a', title: 'Arma 3', gameKey: 'arma3', launchOptions: '-nosplash', steamAppId: 107410, useSteam: true, startSteam: true), a3);
    // a game with a launcher in front (07 J5): the three choices of When joining a server
    const a3Exe = r'D:\SteamLibrary\steamapps\common\Arma 3\arma3_x64.exe';
    const a3Copy = JoinEntry(id: 'a', title: 'Arma 3', exe: a3Exe, gameKey: 'arma3', launchOptions: '-nosplash', steamAppId: 107410, useSteam: true, startSteam: true);
    await kind('launcher game, Start the game directly (join.mode)', c, a3Copy, a3, settings: {'join.mode.arma3': 'direct'}, launcherDirect: true);
    await kind('launcher game, Open the launcher only (join.mode)', c, a3Copy, a3, settings: {'join.mode.arma3': 'launcher'});
    await kind('launcher game, Ask each time', c, a3Copy, a3, settings: {});
    final q3 = c.byKey('quake3')!;
    await kind('program file added by hand', c,
        JoinEntry(id: 'q', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3', launchOptions: t.defaultOptions(q3), direct: true), q3);
    for (final (key, name) in const [('redeclipse', 'Red Eclipse'), ('doom', 'Odamex')]) {
      final m = clients.where((x) => x.games.contains(key) && x.name.contains(name)).first;
      final dir = 'C:\\Games\\$key';
      final g = LibraryEntry(id: 'm-$key')
        ..title = m.name
        ..gameKey = key
        ..clientName = m.name
        ..path = dir
        ..exePath = '$dir\\${m.exe.replaceAll('/', r'\')}'
        ..workingDirectory = m.startInInstall ? dir : '';
      afterInstall(MemLibFs(), g, m);
      await kind('shipped client ${m.name}${m.startInInstall ? ' (start-in: install, G34b)' : ''}', c, joinEntryOf(g, clients: clients), c.byKey(key)!);
      if (key == 'doom') {
        await kind('the same client for Doom II (J13d)', c, joinEntryOf(g, clients: clients), c.byKey('doom2')!);
      }
    }
    final won = c.byKey('halflife_won')!;
    const hl = r'C:\Sierra\Half-Life\hl.exe';
    final base = JoinEntry(id: 'h', title: 'Half-Life', exe: hl, gameKey: 'halflife_won', launchOptions: t.defaultOptions(won), direct: true);
    final cs = JoinEntry(id: 'hc', title: 'Counter-Strike', exe: hl, gameKey: 'halflife_won', launchOptions: '-game cstrike ${t.defaultOptions(won)}', direct: true);
    await kind('mod under its parent (hl.exe -game cstrike)', c, cs, won, folder: 'cstrike', all: [base, cs]);
    final ut = c.byKey('ut99')!;
    final v436 = JoinEntry(id: 'u1', title: 'Unreal Tournament', note: '436', exe: r'C:\Games\UT436\System\UnrealTournament.exe', gameKey: 'ut99', direct: true);
    final v469 = JoinEntry(id: 'u2', title: 'Unreal Tournament', note: '469', exe: r'C:\Games\UT469\System\UnrealTournament.exe', gameKey: 'ut99', direct: true);
    await kind('two versions, one chosen (join.pick)', c, v469, ut, all: [v436, v469], settings: {'join.pick.${ut.name}': 'u2'});
    await kind('two versions, none chosen', c, v436, ut, all: [v436, v469], settings: {});
    // an own game of Add a game: its join template in games_user.yml (08 G56, G60)
    const tpl = OwnTemplate(name: 'Hut Shooter', file: 'hut.exe', connect: ['+connect', '<CONNECTADDRPORT>'], password: ['+set', 'password', '<PASSWORD>']);
    const hut = GameDef(key: 'hutshooter', name: 'Hut Shooter', family: 'q3', lanPorts: [29070], templateKey: 'own_hutshooter');
    final user = upsertNestedBlock(upsertGameText('', hut).text!, const ['join-templates', 'games'], 'own_hutshooter', emitOwnTemplate('own_hutshooter', tpl)).text!;
    final own = Catalog.build(MapCatalogFiles(shippedData(), {'games_user.yml': user}));
    await kind('own game of Add a game (own template)', own,
        const JoinEntry(id: 'o', title: 'Hut Shooter', exe: r'C:\Games\Hut\hut.exe', gameKey: 'hutshooter', launchOptions: '-windowed', direct: true), own.byKey('hutshooter')!);
    // not installed
    final none = await joinOf(c, const [], JoinRow(host: host, port: port, game: q3.name));
    final noneSteam = await joinOf(c, const [], JoinRow(host: host, port: port, game: css.name), steam: false);
    rows.add(['not installed (no Steam game)', 'greyed: no entry', '', none.line, '', 'Game required: Choose executable..., Install client... or the download page, Cancel', '']);
    rows.add(['not installed (Steam game)', 'greyed: no entry', '', noneSteam.line, '', noneSteam.asked.join(' / '), '']);

    // every row is a real start or a stated reason
    for (final r in rows) {
      expect(r[1], isNotEmpty, reason: r[0]);
      expect(r[3], isNotEmpty, reason: r[0]);
      expect(r.join(' '), isNot(contains(pw)), reason: r[0]);
    }
    expect(rows.firstWhere((r) => r[0].startsWith('own game'))[4], contains('+set password <PASSWORD> +connect 192.168.1.10:27015'));
    final out = Platform.environment['START_MATRIX'];
    if (out != null && out.isNotEmpty) {
      String cell(String s) => s.isEmpty ? '' : '`${s.replaceAll('|', r'\|')}`';
      final sb = StringBuffer()
        ..writeln('| install | Launch | working folder | join | join with a password | questions | Options example |')
        ..writeln('|---|---|---|---|---|---|---|');
      for (final r in rows) {
        sb.writeln('| ${r[0]} | ${cell(r[1])} | ${cell(r[2])} | ${cell(r[3])} | ${cell(r[4])} | ${r[5]} | ${cell(r[6])} |');
      }
      File(out).writeAsStringSync(sb.toString());
    }
  });
}
