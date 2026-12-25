// 07 J10b to J10f, J1h, 08 G23d: the one planned start, piece by piece (the golden case start-plan holds the table).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

const String cssExe = r'D:\SteamLibrary\steamapps\common\Counter-Strike Source\hl2.exe';

void main() {
  final c = shippedCatalog();
  final t = JoinTemplates(c);

  OptionsDraft draft(LibraryEntry e, {Map<String, String>? settings}) {
    final lib = Library(MemLibFs(), '/user')..entries.add(e);
    return OptionsDraft(GameOptions(c, MemLibFs(), e), lib, settings: settings, launcherGame: isLauncherGame(c.byKey(e.gameKey)));
  }

  test('07 J1h: the Options example follows Join servers with: Source passworded joins route via steam run with +password before +connect', () {
    final e = LibraryEntry(id: 'a')
      ..gameKey = 'cs_source'
      ..exePath = cssExe
      ..steamAppId = 240
      ..launchOptions = '-console';
    final d = draft(e);
    expect(d.joinLauncher, 'steam', reason: 'a Steam copy joins by Steam while never set (08 G13c)');
    expect(d.example(t), 'Example: +password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015');
    d.joinLauncher = '';
    expect(d.example(t), 'Example: +password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015');
    // the saved entry shows the same as the window that opens on it
    expect(GameOptions(c, MemLibFs(), e).launchExample(t), 'Example: +password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015');
    // without a password, Steam copy still uses steam://connect
    final openPlan = planStart(d.planned.copyWith(useSteam: true, direct: false),
        def: c.byKey('cs_source'), join: const JoinTarget(['+connect', '192.168.1.10:27015'], ipv4: '192.168.1.10', port: 27015), windows: true);
    expect(openPlan.url, 'steam://connect/192.168.1.10:27015');
  });

  test('07 J1h: without a program the example uses Steam join arguments whatever the choice says (08 G13b)', () {
    final e = LibraryEntry(id: 'a')
      ..gameKey = 'cs_source'
      ..steamAppId = 240
      ..joinLauncher = '';
    final d = draft(e)..joinLauncher = '';
    expect(d.example(t), 'Example: +password <PASSWORD> -game <MOD> +connect 192.168.1.10:27015');
    final openPlan = planStart(d.planned,
        def: c.byKey('cs_source'), join: const JoinTarget(['+connect', '192.168.1.10:27015'], ipv4: '192.168.1.10', port: 27015), windows: true);
    expect(openPlan.url, 'steam://connect/192.168.1.10:27015');
  });

  test('07 J1h: the extra arguments and the connect arguments of the entry are in the example, as in the join', () async {
    final e = LibraryEntry(id: 'a')
      ..gameKey = 'quake3'
      ..exePath = r'C:\Games\Quake3\quake3.exe'
      ..joinExtra = '+set cl_allowDownload 1';
    final ex = draft(e).example(t);
    expect(ex, contains('+set cl_allowDownload 1'));
    final clock = FakeClock();
    final launcher = FakeLauncher();
    final flow = JoinFlow(
        catalog: c, clock: clock, ui: ScriptUi(), launcher: launcher, passwords: SavedPasswords(MemStore()), settings: {}, history: History(),
        log: JoinLog(), entries: [joinEntryOf(e)], quick: (r) async => null);
    await clock.run(() => flow.connect(const JoinRow(host: '192.168.1.10', port: 27015, game: 'Quake 3 Arena', locked: true), password: 'QApw7x', force: true, asked: true));
    final got = launcher.started.single.args.join(' ').replaceAll('QApw7x', '<PASSWORD>');
    expect('Example: $got', ex.replaceAll('+set fs_game <MOD> ', ''));

    final own = LibraryEntry(id: 'b')
      ..gameKey = 'quake3'
      ..exePath = r'C:\Games\Quake3\quake3.exe'
      ..connectArgs = '+connect <ADDRPORT>';
    expect(draft(own).example(t), 'Example: +set password <PASSWORD> +connect 192.168.1.10:27015');
  });

  test('07 J1h: anti-cheat launcher game (arma3) stays on Steam in direct mode and still shows the join arguments', () {
    final e = LibraryEntry(id: 'a')
      ..gameKey = 'arma3'
      ..exePath = r'D:\SteamLibrary\steamapps\common\Arma 3\arma3_x64.exe'
      ..steamAppId = 107410;
    final d = draft(e, settings: {'join.mode.arma3': 'direct'});
    expect(d.joinMode, 'direct');
    expect(planStart(d.planned, def: c.byKey('arma3'), join: const JoinTarget(['-connect=1.2.3.4']), launcherDirect: true, windows: true).kind, StartKind.steam);
    expect(d.example(t), 'Example: -noLauncher -useBE -connect=192.168.1.10 -port=27015 -password=<PASSWORD>');
  });

  test('08 G23d: the typed id is the Steam app of an entry without one; not digits: none', () {
    const e = JoinEntry(id: 'x', title: 'X', exe: r'C:\Games\X\x.exe', startSteam: true, launcherId: '12345');
    expect(planStart(e, windows: true).url, 'steam://rungameid/12345');
    expect(planStart(e.copyWith(launcherId: 'abc'), windows: true).kind, StartKind.program);
    expect(planStart(e.copyWith(launcherId: '0'), windows: true).kind, StartKind.program);
    // the entry's own app wins
    expect(steamAppOf(const JoinEntry(id: 'x', title: 'X', steamAppId: 240, launcherId: '12345'), null), 240);
  });

  test('07 J10d: -game goes when the app names the mod, stays for a mod without an app; a link over its limit drops the options', () {
    expect(steamOptions(10, '-game cstrike -console'), ['-console']);
    expect(steamOptions(730, '-novid -game csgo -high'), ['-novid', '-high']);
    expect(steamOptions(70, '-game ns -console'), ['-game', 'ns', '-console']);
    expect(steamOptions(70, '-game cstrike'), ['-game', 'cstrike'], reason: 'the Half-Life app starts Counter-Strike only with -game');
    expect(steamStartUrl(240, List.filled(400, '-abcd').join(' ')), 'steam://rungameid/240');
    expect(steamGameUrl(240, '-console +map de_dust'), 'steam://run/240//-console%20%2Bmap%20de_dust/');
  });

  test('07 J10i: launch options and extra arguments are read as a command line; quoting them again gives the line', () {
    expect(splitOptions('+set r_mode 4'), ['+set', 'r_mode', '4']);
    expect(splitOptions('  +set  name\t"Old Fox" '), ['+set', 'name', 'Old Fox']);
    expect(splitOptions(r'-cfg "C:\My Games\q3.cfg" -dir C:\Games\Q3'), ['-cfg', r'C:\My Games\q3.cfg', '-dir', r'C:\Games\Q3']);
    expect(splitOptions(r'+set name "Fox \"Old\"" +set clan ""'), ['+set', 'name', 'Fox "Old"', '+set', 'clan', '']);
    expect(splitOptions(r'"a\\" b'), [r'a\', 'b'], reason: 'two backslashes before a quote are one');
    expect(splitOptions('+name "Old Fox'), ['+name', 'Old Fox'], reason: 'a quote never closed takes the rest');
    expect(splitOptions(''), isEmpty);
    for (final line in <String>['+set r_mode 4', '+set name "Old Fox"', r'-cfg "C:\My Games\q3.cfg"', r'+set name "Fox \"Old\""']) {
      expect(quoteArgs(splitOptions(line)), line);
    }
    // the start: the program gets the arguments, the Steam link the same ones quoted again
    const e = JoinEntry(id: 'q', title: 'Q', exe: r'C:\Games\Quake3\quake3.exe', launchOptions: '+set name "Old Fox"');
    expect(planStart(e, windows: true).spec!.args, ['+set', 'name', 'Old Fox']);
    expect(planStart(e, join: const JoinTarget(['+connect', '192.0.2.7:27960']), windows: true).spec!.args,
        ['+set', 'name', 'Old Fox', '+connect', '192.0.2.7:27960']);
    expect(steamStartUrl(240, '-console +name "Old Fox"'), 'steam://run/240//-console%20%2Bname%20%22Old%20Fox%22/');
    expect(extraArgs('+set name "Old Fox" ""'), ['+set', 'name', 'Old Fox']);
    expect(modOfLaunch('-game "cstrike" -console'), 'cstrike');
  });

  test('08 G23e: the Parameters of Game Options name each parameter once, for every game of the catalog', () {
    var n = 0;
    for (final d in c.games) {
      final e = LibraryEntry(id: 'a')
        ..gameKey = d.key
        ..exePath = r'C:\Games\X\x.exe';
      final seen = <String>{};
      for (final p in GameOptions(c, MemLibFs(), e).params(t)) {
        expect(seen.add(p.values.join(' ')), isTrue, reason: '${d.key}: ${p.name} stands twice');
        n++;
      }
    }
    expect(n, greaterThan(100));
  });

  test('07 J10e: runPlan starts a program that needs administrator rights through the shell; a reason stays a reason', () async {
    final l = FakeLauncher()..onStart = (s) => s.shellLine == null ? 'elevation' : null;
    const e = JoinEntry(id: 'q', title: 'Q', exe: r'C:\Games\Quake3\quake3.exe', launchOptions: '+set r_mode 4');
    expect(await runPlan(l, planStart(e, windows: true), windows: true), isNull);
    expect(l.started.last.shellLine, '+set r_mode 4');
    expect(await runPlan(l, planStart(e, windows: false), windows: false), 'Administrator rights are needed.');
    expect(await runPlan(l, const StartPlan.none(incompleteText), windows: true), 'The install is not finished.');
  });

  test('07 J10f: the missing runtimes are asked before a join starts a program; Cancel starts nothing; not for a Steam link', () async {
    Future<(JoinOutcome, FakeLauncher, int)> join(JoinEntry e, bool go) async {
      final clock = FakeClock();
      final launcher = FakeLauncher();
      var asked = 0;
      final flow = JoinFlow(
          catalog: c, clock: clock, ui: ScriptUi(), launcher: launcher, passwords: SavedPasswords(MemStore()), settings: {}, history: History(),
          log: JoinLog(), entries: [e], quick: (r) async => null, resolve: (h, ms) async => '192.168.1.10')
        ..beforeStart = (e) async {
          asked++;
          return go;
        };
      final out = await clock.run(() => flow.connect(JoinRow(host: '192.168.1.10', port: 27015, game: c.byKey(e.gameKey)!.name), force: true, asked: true));
      return (out, launcher, asked);
    }

    const q3 = JoinEntry(id: 'q', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3', direct: true);
    var (out, l, asked) = await join(q3, false);
    expect((out.kind, l.started.length, asked), ('cancel', 0, 1));
    (out, l, asked) = await join(q3, true);
    expect((out.kind, l.started.length, asked), ('started', 1, 1));
    (out, l, asked) = await join(const JoinEntry(id: 's', title: 'CSS', gameKey: 'cs_source', steamAppId: 240, useSteam: true), false);
    expect((out.kind, l.opened.length, asked), ('steam', 1, 0));
  });

  test('07 J10d: no character of the launch options makes the Steam link fail; options over its limit are said, never silent', () {
    for (var c = 0x21; c < 0x7f; c++) {
      final ch = String.fromCharCode(c);
      if (ch == '"') continue;
      final plan = planStart(JoinEntry(id: 'x', title: 'X', steamAppId: 2200, startSteam: true, launchOptions: '-name a${ch}b'), windows: true);
      expect(plan.url, startsWith('steam://run/2200//-name%20a'), reason: 'character $ch');
      expect(plan.note, isEmpty, reason: 'character $ch');
    }
    expect(steamRunUrl(2200, const ['-basedir', r'C:\PROGRA~1\Q3']), 'steam://run/2200//-basedir%20C%3A%5CPROGRA%7E1%5CQ3/');
    // over the limit: Launch by rungameid, a join without them, both with the note
    final long = List.filled(400, '-abcd').join(' ');
    final launch = planStart(JoinEntry(id: 'x', title: 'X', steamAppId: 240, startSteam: true, launchOptions: long), windows: true);
    expect((launch.url, launch.note), ('steam://rungameid/240', optionsDroppedText));
    final join = planStart(JoinEntry(id: 'x', title: 'X', gameKey: 'arma3', steamAppId: 107410, useSteam: true, launchOptions: long),
        def: c.byKey('arma3'), join: const JoinTarget(['-connect=192.0.2.7']), windows: true);
    expect((join.url, join.note), ('steam://run/107410//-connect%3D192.0.2.7/', optionsDroppedText));
    // steam://connect never carries options: nothing was dropped that could have gone
    final connect = planStart(const JoinEntry(id: 'x', title: 'X', gameKey: 'cs_source', steamAppId: 240, useSteam: true, launchOptions: '-console'),
        def: c.byKey('cs_source'), join: const JoinTarget(['+connect', '192.0.2.7:27015'], ipv4: '192.0.2.7', port: 27015), windows: true);
    expect((connect.url, connect.note), ('steam://connect/192.0.2.7:27015', ''));
  });

  test('07 J10d: a join by a Steam link tells when the launch options stayed behind', () async {
    final clock = FakeClock();
    final launcher = FakeLauncher();
    final said = <String>[];
    final e = JoinEntry(id: 'a', title: 'Arma 3', gameKey: 'arma3', steamAppId: 107410, useSteam: true, launchOptions: List.filled(400, '-abcd').join(' '));
    final flow = JoinFlow(
        catalog: c, clock: clock, ui: ScriptUi(), launcher: launcher, passwords: SavedPasswords(MemStore()), settings: {'join.mode.arma3': 'direct'},
        history: History(), log: JoinLog(), entries: [e], quick: (r) async => null, resolve: (h, ms) async => '192.0.2.7')
      ..notice = said.add;
    final out = await clock.run(() => flow.connect(const JoinRow(host: '192.0.2.7', port: 2302, game: 'Arma 3'), force: true, asked: true));
    expect(out.kind, 'steam');
    expect(said, [optionsDroppedText]);
  });

  test('07 J10c: an entry with only a typed launcher id is a join entry (was: Game required)', () {
    final e = LibraryEntry(id: 'a')
      ..gameKey = 'cs_source'
      ..launcher = 'steam'
      ..launchIds = {'steam': '240'};
    final lib = Library(MemLibFs(), '/user')..entries.add(e);
    final j = libraryJoinEntries(lib).single;
    expect(planStart(j, def: c.byKey('cs_source'), join: const JoinTarget(['+connect', '192.0.2.7:27015'], ipv4: '192.0.2.7', port: 27015), windows: true).url,
        'steam://connect/192.0.2.7:27015');
    e.launchIds = {'steam': 'abc'};
    expect(libraryJoinEntries(lib), isEmpty);
  });

  test('07 J10i, 08 G23e: the Parameters, the mod of an entry and the Doom data swap read and write the options as a command line', () {
    const windowed = TemplateParam('Windowed', ['+set', 'r_fullscreen', '0'], '', '');
    const named = TemplateParam('Name', ['+set', 'name', 'Old Fox'], '', '');
    const line = r'+set name "Old Fox" -cfg "C:\My Games\q3.cfg"';
    expect(GameOptions.paramOn(named, line), isTrue, reason: 'a value in quotes counts');
    expect(GameOptions.paramOn(windowed, line), isFalse);
    // ticking and unticking another parameter keeps the quotes of the rest
    final on = GameOptions.setParam(windowed, line, true);
    expect(on, '$line +set r_fullscreen 0');
    expect(GameOptions.setParam(windowed, on, false), line);
    expect(GameOptions.setParam(named, line, false), r'-cfg "C:\My Games\q3.cfg"');
    final lib = Library(MemLibFs(), '/user');
    expect(lib.modOf(LibraryEntry(id: 'a')..launchOptions = '-game "cstrike" -console'), 'cstrike');
    expect(lib.modOf(LibraryEntry(id: 'a')..launchOptions = '+set name "x -game ns" -console'), '', reason: 'text inside quotes is no switch');
    expect(iwadFor('doom2', r'-iwad doom.wad -file "C:\My Wads\a.wad"', {'doom2.wad'}), r'-iwad doom2.wad -file "C:\My Wads\a.wad"');
  });

  test('07 J1h: an entry that cannot start yet shows the join arguments of its game', () {
    final unfinished = LibraryEntry(id: 'a')
      ..gameKey = 'quake3'
      ..exePath = r'C:\Games\Quake3\quake3.exe'
      ..incomplete = true;
    expect(GameOptions(c, MemLibFs(), unfinished).launchExample(t), 'Example: +set fs_game <MOD> +set password <PASSWORD> +connect 192.168.1.10:27015');
    final noProgram = LibraryEntry(id: 'b')..gameKey = 'quake3';
    expect(GameOptions(c, MemLibFs(), noProgram).launchExample(t), 'Example: +set fs_game <MOD> +set password <PASSWORD> +connect 192.168.1.10:27015');
    // a join argument with a blank shows in quotes, as the example of an entry that can start shows it
    unfinished.joinExtra = '+set name "Old Fox"';
    expect(GameOptions(c, MemLibFs(), unfinished).launchExample(t), 'Example: +set name "Old Fox" +set fs_game <MOD> +set password <PASSWORD> +connect 192.168.1.10:27015');
  });

  test('08 G23d: OK keeps an id of 1 to 10 digits and nothing else', () {
    final e = LibraryEntry(id: 'a')
      ..gameKey = 'quake3'
      ..exePath = r'C:\Games\Quake3\quake3.exe';
    for (final (typed, kept) in const [(' 2200 ', '2200'), ('abc', null), ('22 00', null), ('12345678901', null), ('0', null), ('', null), ('240', '240')]) {
      final d = draft(e)
        ..launcher = 'steam'
        ..launchId = typed;
      d.apply();
      expect(e.launchIds?['steam'], kept, reason: '"$typed"');
    }
  });

  test('07 J10b: a copy of a join entry keeps every part the start reads (the working folder too)', () {
    const e = JoinEntry(
        id: 'a', title: 'T', exe: r'C:\G\x.exe', launchOptions: '-a', goldVersion: '1.1.1.0', gameKey: 'quake3', workDir: r'C:\Work', connectArgs: '+c <ADDRPORT>',
        joinExtra: '+x', note: 'n', steamAppId: 7, useSteam: true, direct: true, startSteam: true, launcherId: '9', incomplete: true, also: ['doom2']);
    final c2 = e.copyWith(gameKey: 'doom2', launchOptions: '-b');
    expect((c2.id, c2.title, c2.exe, c2.goldVersion, c2.workDir, c2.connectArgs, c2.joinExtra, c2.note), ('a', 'T', r'C:\G\x.exe', '1.1.1.0', r'C:\Work', '+c <ADDRPORT>', '+x', 'n'));
    expect((c2.steamAppId, c2.useSteam, c2.direct, c2.startSteam, c2.launcherId, c2.incomplete), (7, true, true, true, '9', true));
    expect(c2.also, ['doom2']);
    expect((c2.gameKey, c2.launchOptions), ('doom2', '-b'));
    expect(planStart(e.copyWith(useSteam: false, startSteam: false).copyWith(launcherId: ''), windows: true).kind, StartKind.none, reason: 'incomplete stays');
  });

  test('08 G0f: one table of actions; each menu in the names and the order the owner laid out for it', () {
    // the row menu of the Games window (08 G0)
    expect(gameActs(), [
      'Launch', 'Find servers', 'Install Client...', '', 'Rename...', 'Duplicate', 'Open File Location', 'Add Desktop Shortcut', '',
      'Remove from library', '', 'Master servers...', 'Options...',
    ]);
    expect(gameActs(config: true, update: '2.0').sublist(0, 5), ['Launch', 'Configure...', 'Find servers', 'Install Client...', 'Update to 2.0']);
    // the game menu of the Servers window (05 L28, 13 S100k)
    List<String> shown({bool config = false, String? update, bool masters = true}) =>
        [for (final a in gameMenuActs(config: config, update: update, masters: masters)) gameMenuName(a)];
    expect(shown(), ['Launch', 'Choose version...', '', 'Game options...', 'Open game folder', 'Add desktop shortcut', '', 'Install client...', 'Master servers...']);
    expect(shown(config: true, update: '2.0', masters: false),
        ['Launch', 'Configure...', 'Choose version...', '', 'Game options...', 'Open game folder', 'Add desktop shortcut', '', 'Update to 2.0']);
    // one action, one constant: what both menus offer is the same action under each menu's name
    final both = gameMenuActs().toSet().intersection(gameActs().toSet())..remove('');
    expect(both, {GameAct.launch, GameAct.options, GameAct.shortcut, GameAct.install, GameAct.masters});
  });

}
