// 07 J10d, J10c through the join flow: a join by Steam carries the launch options where the link can, and the
// "Steam app ID" of the options is the Steam app of an entry without one.
import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

void main() {
  final c = shippedCatalog();

  Future<(JoinOutcome, FakeLauncher)> join(
    JoinEntry e,
    JoinRow r, {
    FakeLauncher? launcherOverride,
  }) async {
    final clock = FakeClock();
    final launcher = launcherOverride ?? FakeLauncher();
    final flow = JoinFlow(
      catalog: c,
      clock: clock,
      ui: ScriptUi(),
      launcher: launcher,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.arma3': 'direct'},
      history: History(),
      log: JoinLog(),
      entries: [e],
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.20',
      steamInstalled: (_) => true,
    );
    final out = await clock.run(() => flow.connect(r, force: true, asked: true));
    return (out, launcher);
  }

  test('07 J10d: a join by steam://run passes the launch options before the join arguments', () async {
    final d = c.byKey('arma3')!;
    final e = JoinEntry(id: 'b', title: d.name, gameKey: d.key, steamAppId: d.steamApp, launchOptions: '-nosplash', useSteam: true);
    final (out, l) = await join(e, JoinRow(host: '198.51.100.7', port: 2302, game: d.name));
    expect(out.kind, 'steam');
    expect(l.opened.single, startsWith('steam://run/${d.steamApp}//-nosplash%20'));
  });

  test('07 J10d: cold Source Steam join with launch options uses steam://run while empty options stay on steam://connect', () async {
    final d = c.byKey('cs_source')!;
    final withOpts = JoinEntry(id: 's', title: d.name, gameKey: d.key, steamAppId: 240, launchOptions: '-console', useSteam: true);
    final (out1, l1) = await join(withOpts, JoinRow(host: '198.51.100.7', port: 27015, game: d.name));
    expect(out1.kind, 'steam');
    expect(l1.opened.single, 'steam://run/240//-console%20%2Bconnect%20198.51.100.7%3A27015/');

    final noOpts = JoinEntry(id: 's2', title: d.name, gameKey: d.key, steamAppId: 240, useSteam: true);
    final (out2, l2) = await join(noOpts, JoinRow(host: '198.51.100.7', port: 27015, game: d.name));
    expect(out2.kind, 'steam');
    expect(l2.opened.single, 'steam://connect/198.51.100.7:27015');
  });

  test('renamed GoldSrc mod folders stay intact on non-reHLDSWON joins while base Half-Life still receives -game <serverFolder>', () async {
    final d = c.byKey('halflife_steam')!;
    const dodBeta = JoinEntry(
      id: 'dod-beta',
      title: 'Day of Defeat Beta 1.3b',
      exe: r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      launchOptions: '-game dod_beta13b -console',
      direct: true,
    );
    final (outDod, lDod) = await join(
      dodBeta,
      JoinRow(host: '198.51.100.8', port: 27015, game: d.name, folder: 'dod'),
    );
    expect(outDod.kind, 'started');
    expect(lDod.started.single.args, <String>['-game', 'dod_beta13b', '-console', '+connect', '198.51.100.8:27015']);

    const sven48 = JoinEntry(
      id: 'sven-48',
      title: 'Sven Co-op 4.8',
      exe: r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      launchOptions: '-game svencoop_48',
      direct: true,
    );
    final (outSven, lSven) = await join(
      sven48,
      JoinRow(host: '198.51.100.9', port: 27015, game: d.name, folder: 'svencoop'),
    );
    expect(outSven.kind, 'started');
    expect(lSven.started.single.args, <String>['-game', 'svencoop_48', '+connect', '198.51.100.9:27015']);

    // Base Half-Life (no -game or -game valve) still receives -game <serverFolder>.
    const baseHl = JoinEntry(
      id: 'base-hl',
      title: 'Half-Life (Steam)',
      exe: r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      launchOptions: '-console',
      direct: true,
    );
    final (outBase, lBase) = await join(
      baseHl,
      JoinRow(host: '198.51.100.10', port: 27015, game: d.name, folder: 'dod'),
    );
    expect(outBase.kind, 'started');
    expect(lBase.started.single.args, <String>['-console', '-game', 'dod', '+connect', '198.51.100.10:27015']);

    const valveHl = JoinEntry(
      id: 'valve-hl',
      title: 'Half-Life (Steam)',
      exe: r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      launchOptions: '-game valve -console',
      direct: true,
    );
    final (outValve, lValve) = await join(
      valveHl,
      JoinRow(host: '198.51.100.11', port: 27015, game: d.name, folder: 'dod'),
    );
    expect(outValve.kind, 'started');
    expect(lValve.started.single.args, <String>['-console', '-game', 'dod', '+connect', '198.51.100.11:27015']);
  });

  test('steam.exe -applaunch launches Steam run joins without 1500-char URL cap and falls back to steam://run', () async {
    final arma3 = c.byKey('arma3')!;
    final manyMods = '-mod=${List.generate(40, (i) => 'C:\\Steam\\steamapps\\workshop\\content\\107410\\${100000000 + i}').join(';')}';
    expect(manyMods.length, greaterThan(1800));
    const entry = JoinEntry(
      id: 'a3',
      title: 'Arma 3',
      exe: r'C:\Steam\steamapps\common\Arma 3\arma3_x64.exe',
      gameKey: 'arma3',
      steamAppId: 107410,
      launchOptions: '-nosplash',
      useSteam: true,
    );
    final plan = planStart(
      entry,
      def: arma3,
      join: JoinTarget(['-noLauncher', '-useBE', '-connect=198.51.100.7', '-port=2302', manyMods, '-password=pw1']),
      launcherDirect: true,
      windows: true,
      steamClientExe: r'C:\Steam\steam.exe',
    );
    expect(plan.kind, StartKind.steam);
    expect(plan.note, isEmpty);
    expect(plan.spec, isNotNull);
    expect(plan.spec!.file, r'C:\Steam\steam.exe');
    expect(plan.spec!.workDir, r'C:\Steam');
    expect(plan.spec!.args.take(3).toList(), ['-applaunch', '107410', '-nosplash']);
    expect(plan.spec!.args, contains(manyMods));

    final launcher = FakeLauncher();
    expect(await runPlan(launcher, plan, windows: true), isNull);
    expect(launcher.started, hasLength(1));
    expect(launcher.opened, isEmpty);

    // Without steam.exe found, falls back to steam://run URL.
    final fallback = planStart(
      entry,
      def: arma3,
      join: const JoinTarget(['-noLauncher', '-useBE', '-connect=198.51.100.7', '-port=2302']),
      launcherDirect: true,
      windows: true,
    );
    expect(fallback.kind, StartKind.steam);
    expect(fallback.spec, isNull);
    expect(fallback.url, startsWith('steam://run/107410//'));
  });

  test('anti-cheat Steam installs always route via Steam and never start bare game binaries directly', () {
    for (final (key, exe) in const [
      ('arma3', r'D:\SteamLibrary\steamapps\common\Arma 3\arma3_x64.exe'),
      ('rust', r'D:\SteamLibrary\steamapps\common\Rust\RustClient.exe'),
      ('dayz', r'D:\SteamLibrary\steamapps\common\DayZ\DayZ_x64.exe'),
      ('7daystodie', r'D:\SteamLibrary\steamapps\common\7 Days To Die\7DaysToDie.exe'),
      ('ark_evolved', r'D:\SteamLibrary\steamapps\common\ARK\ShooterGame\Binaries\Win64\ShooterGame.exe'),
      ('arma2', r'D:\SteamLibrary\steamapps\common\Arma 2 Operation Arrowhead\arma2oa.exe'),
    ]) {
      final d = c.byKey(key)!;
      expect(d.antiCheat, isTrue, reason: key);
      final e = JoinEntry(id: key, title: d.name, exe: exe, gameKey: key, steamAppId: d.steamApp, direct: true);
      final plan = planStart(
        e,
        def: d,
        join: JoinTarget(gameJoinArgs(d, '198.51.100.7', 27015, qport: 27016)),
        launcherDirect: true,
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(plan.kind, StartKind.steam, reason: '$key must not launch bare exe');
      expect(plan.spec?.file, r'C:\Steam\steam.exe', reason: key);
      expect(plan.spec?.args.take(2).toList(), ['-applaunch', '${d.steamApp}'], reason: key);
    }
  });

  test('Source/GoldSrc Steam joins with password route via -applaunch / steam://run with +password before +connect', () async {
    final css = c.byKey('cs_source')!;
    const entry = JoinEntry(id: 'css', title: 'Counter-Strike: Source', gameKey: 'cs_source', steamAppId: 240, useSteam: true);

    final withPw = planStart(
      entry,
      def: css,
      join: const JoinTarget(['+password', 'sekret', '+connect', '198.51.100.7:27015'], ipv4: '198.51.100.7', port: 27015, password: 'sekret'),
      windows: true,
      steamClientExe: r'C:\Steam\steam.exe',
    );
    expect(withPw.kind, StartKind.steam);
    expect(withPw.spec?.file, r'C:\Steam\steam.exe');
    expect(withPw.spec?.args, ['-applaunch', '240', '+password', 'sekret', '+connect', '198.51.100.7:27015']);

    final noPw = planStart(
      entry,
      def: css,
      join: const JoinTarget(['+connect', '198.51.100.7:27015'], ipv4: '198.51.100.7', port: 27015),
      windows: true,
      steamClientExe: r'C:\Steam\steam.exe',
    );
    expect(noPw.kind, StartKind.steam);
    expect(noPw.spec, isNull);
    expect(noPw.url, 'steam://connect/198.51.100.7:27015');
  });

  test('JoinFlow _steamOrExe uses joinArgsFor templates, resolves hostnames to IPv4, and uses -applaunch', () async {
    Future<FakeLauncher> runNoEntry(String key, JoinRow row, {String pw = '', String? steamExe}) async {
      final clock = FakeClock();
      final ui = ScriptUi()..answer = (t, b) => b.contains('Steam') ? 'Steam' : 'Cancel';
      final launcher = FakeLauncher();
      final flow = JoinFlow(
        catalog: c,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        quick: (r) async => null,
        resolve: (h, ms) async => '203.0.113.42',
        steamInstalled: (_) => true,
        findSteamExe: steamExe == null ? null : () => steamExe,
      );
      await clock.run(() => flow.connect(row, password: pw, force: true, asked: true));
      return launcher;
    }

    // arma2 uses ARMA2OA template (-password=... -connect=IP -port=PORT) instead of bypassing templates
    final a2 = await runNoEntry('arma2', const JoinRow(host: 'arma.example.org', port: 2302, qport: 2303, game: 'Arma 2', locked: true),
        pw: 'secret1', steamExe: r'C:\Steam\steam.exe');
    expect(a2.started.single.file, r'C:\Steam\steam.exe');
    expect(a2.started.single.args, ['-applaunch', '33930', '-password=secret1', '-connect=203.0.113.42', '-port=2302']);

    // barotrauma resolves hostname to IPv4 and never prepends +password
    final baro = await runNoEntry('barotrauma', const JoinRow(host: 'sub.example.org', port: 27015, game: 'Barotrauma', locked: true),
        pw: 'secret1', steamExe: r'C:\Steam\steam.exe');
    expect(baro.started.single.args, ['-applaunch', '602960', '-connect', '203.0.113.42:27015', '203.0.113.42:27015']);

    // killingfloor2 resolves hostname to IPv4 and uses UE3 URL ?password=
    final kf2 = await runNoEntry('killingfloor2', const JoinRow(host: 'kf.example.org', port: 7777, qport: 27015, game: 'Killing Floor 2', locked: true),
        pw: 'secret1', steamExe: r'C:\Steam\steam.exe');
    expect(kf2.started.single.args, ['-applaunch', '232090', '203.0.113.42:7777?password=secret1']);

    // ark_evolved uses <QADDRPORT> (query port when known) and no password
    final ark = await runNoEntry('ark_evolved', const JoinRow(host: 'ark.example.org', port: 7777, qport: 27015, game: 'ARK: Survival Evolved', locked: true),
        pw: 'secret1', steamExe: r'C:\Steam\steam.exe');
    expect(ark.started.single.args, ['-applaunch', '346110', '+connect', '203.0.113.42:27015']);
  });

  test('TrackMania with local TmForever.exe launches directly with /serverpassword= instead of losing password to tmtp://', () async {
    const tmEntry = JoinEntry(
      id: 'tm',
      title: 'TrackMania Nations Forever',
      exe: r'C:\Steam\steamapps\common\TrackMania Nations Forever\TmForever.exe',
      gameKey: 'trackmania_nf',
      steamAppId: 11020,
      useSteam: true,
    );
    final clock = FakeClock();
    final launcher = FakeLauncher();
    final flow = JoinFlow(
      catalog: c,
      clock: clock,
      ui: ScriptUi(),
      launcher: launcher,
      passwords: SavedPasswords(MemStore()),
      settings: const <String, String>{},
      history: History(),
      log: JoinLog(),
      entries: const [tmEntry],
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
    );
    final out = await clock.run(
      () => flow.connect(const JoinRow(host: '198.51.100.7', port: 2350, game: 'TrackMania Nations Forever', locked: true), password: 'race1', force: true, asked: true),
    );
    expect(out.kind, 'started');
    expect(launcher.opened, isEmpty);
    expect(launcher.started.single.file, tmEntry.exe);
    expect(launcher.started.single.args, ['/serverpassword=race1', '/join=198.51.100.7:2350']);
  });

  test('per-game password-mode, join args, and catalog cleanup match verified join specs', () {
    final t = JoinTemplates(c);
    expect(joinArgsFor(t, c.byKey('7daystodie')!, '198.51.100.7', 26900, password: 'pw1'), ['-SessionInvite=STM198.51.100.7:26900']);
    expect(joinArgsFor(t, c.byKey('ark_evolved')!, '198.51.100.7', 7777, qport: 27015, password: 'pw1'), ['+connect', '198.51.100.7:27015']);
    expect(joinArgsFor(t, c.byKey('dayz')!, '198.51.100.7', 2302, password: 'pw1'), ['-nolauncher', '-connect=198.51.100.7', '-port=2302', '-password=pw1']);
    expect(joinArgsFor(t, c.byKey('projectzomboid')!, '198.51.100.7', 16261, password: 'pw1'), ['+connect', '198.51.100.7:16261', '+password', 'pw1']);
    expect(joinArgsFor(t, c.byKey('rust')!, '198.51.100.7', 28015, password: 'pw1'), ['+connect', '198.51.100.7:28015']);
    expect(joinArgsFor(t, c.byKey('unturned')!, '198.51.100.7', 27015, password: 'pw1'), ['+connect', '198.51.100.7:27015']);
    expect(joinArgsFor(t, c.byKey('valheim')!, '198.51.100.7', 2456, password: 'pw1'), ['+connect', '198.51.100.7:2456']);
    expect(joinArgsFor(t, c.byKey('spaceengineers')!, '198.51.100.7', 27016, password: 'pw1'), ['+connect', '198.51.100.7:27016']);
    expect(joinArgsFor(t, c.byKey('redorchestra2')!, '198.51.100.7', 7777, password: 'pw1'), ['198.51.100.7:7777?password=pw1']);
    expect(joinArgsFor(t, c.byKey('mordhau')!, '198.51.100.7', 7777, password: 'pw1'), ['198.51.100.7:7777?ServerPassword=pw1']);
    expect(joinArgsFor(t, c.byKey('killingfloor2')!, '198.51.100.7', 7777, password: 'pw1'), ['198.51.100.7:7777?password=pw1']);
    expect(joinArgsFor(t, c.byKey('natselection2')!, '198.51.100.7', 27015, password: 'pw1'), ['+connect', '198.51.100.7:27015', 'pw1']);
    expect(joinArgsFor(t, c.byKey('flatout2')!, '198.51.100.7', 23756, password: 'pw1'), ['-join', '198.51.100.7:23756']);
    expect(joinArgsFor(t, c.byKey('kingpin')!, '198.51.100.7', 31510, password: 'pw1'), ['+set', 'password', 'pw1', '+connect', '198.51.100.7:31510']);
    expect(joinArgsFor(t, c.byKey('neverwinter_ee')!, '198.51.100.7', 5121, password: 'pw1'), ['+connect', '198.51.100.7:5121', '+password', 'pw1']);
    expect(joinArgsFor(t, c.byKey('doom3')!, '198.51.100.7', 27666, password: 'pw1'), ['+set', 'password', 'pw1', '+connect', '198.51.100.7:27666']);

    // Catalog metadata updates
    expect(c.byKey('rust')!.lanPorts, contains(28017));
    expect(c.byKey('valheim')!.lanPorts, contains(2456));
    expect(c.byKey('mordhau')!.queryPorts, ['+19238']);
    expect(c.byKey('fistfulfrags')!.folders, ['fof']);
    expect(c.byKey('zombiepanic')!.folders, ['zps']);
    expect(c.byKey('fortressforever')!.folders, containsAll(['fortressforever', 'FortressForever']));
    expect(c.byKey('doom3')!.steamApp, 9050);
    expect(t.exeFor(c.byKey('redorchestra2')).$1, 'ROGame.exe');
    expect(c.byKey('projectzomboid')!.steamExe, 'ProjectZomboid64.exe');
    expect(c.byKey('projectzomboid')!.passwordMode, 'plusAfter');
    expect(t.keyFor(c.byKey('arma2')).$1, 'ARMA2OA');
    for (final k in const ['callofduty_waw', 'callofduty_bo', 'callofduty_bo2', 'callofduty_mw3', 'callofduty_mw2', 'crysis', 'doom', 'doom2', 'quake2', 'renegade']) {
      expect(c.byKey(k)!.steamApp, 0, reason: '$k should have steamApp removed');
    }
  });

  test('Project Zomboid password handling, direct EXE launch, and Steam-closed fallback', () async {
    final pz = c.byKey('projectzomboid')!;
    final t = JoinTemplates(c);

    // Password with spaces passes cleanly; semicolon or leading -/+ is omitted so PZ prompts instead of pre-filling wrong text.
    expect(
      joinArgsFor(t, pz, '198.51.100.7', 16261, password: 'hello world'),
      ['+connect', '198.51.100.7:16261', '+password', 'hello world'],
    );
    expect(joinArgsFor(t, pz, '198.51.100.7', 16261, password: 'abc;def'), ['+connect', '198.51.100.7:16261']);
    expect(
      joinArgsFor(t, pz, '198.51.100.7', 16261, password: 'abc;def', connectArgs: '+connect <ADDRPORT> +password <PASSWORD>'),
      ['+connect', '198.51.100.7:16261'],
    );
    expect(joinArgsFor(t, pz, '198.51.100.7', 16261, password: '-secret'), ['+connect', '198.51.100.7:16261']);
    expect(joinArgsFor(t, pz, '198.51.100.7', 16261, password: '+inject'), ['+connect', '198.51.100.7:16261']);

    const directPz = JoinEntry(
      id: 'pz-direct',
      title: 'Project Zomboid',
      gameKey: 'projectzomboid',
      exe: r'C:\Steam\steamapps\common\ProjectZomboid\ProjectZomboid64.exe',
      steamAppId: 108600,
      useSteam: false,
      direct: true,
    );

    // When Steam is running, direct ProjectZomboid64.exe launches directly with working dir = install folder.
    final launcherOpen = FakeLauncher();
    final flowOpen = JoinFlow(
      catalog: c,
      clock: FakeClock(),
      ui: ScriptUi(),
      launcher: launcherOpen,
      passwords: SavedPasswords(MemStore()),
      settings: {},
      history: History(),
      log: JoinLog(),
      entries: const [directPz],
      findSteamExe: () => r'C:\Steam\steam.exe',
      runningProcesses: () => const {'explorer.exe', 'steam.exe'},
    );
    final resDirect = await flowOpen.connect(
      const JoinRow(host: '198.51.100.7', port: 16261, game: 'Project Zomboid', locked: true),
      password: 'hello world',
      force: true,
      asked: true,
    );
    expect(resDirect.kind, 'started');
    expect(launcherOpen.started.single.file, directPz.exe);
    expect(launcherOpen.started.single.workDir, r'C:\Steam\steamapps\common\ProjectZomboid');
    expect(launcherOpen.started.single.args, ['+connect', '198.51.100.7:16261', '+password', 'hello world']);

    // When Steam is closed, fall back to steam.exe -applaunch 108600 so Steam starts for Steamworks init.
    final launcherClosed = FakeLauncher();
    final flowClosed = JoinFlow(
      catalog: c,
      clock: FakeClock(),
      ui: ScriptUi(),
      launcher: launcherClosed,
      passwords: SavedPasswords(MemStore()),
      settings: {},
      history: History(),
      log: JoinLog(),
      entries: const [directPz],
      findSteamExe: () => r'C:\Steam\steam.exe',
      runningProcesses: () => const {'explorer.exe'},
    );
    final resSteam = await flowClosed.connect(
      const JoinRow(host: '198.51.100.7', port: 16261, game: 'Project Zomboid', locked: true),
      password: 'hello world',
      force: true,
      asked: true,
    );
    expect(resSteam.kind, 'steam');
    expect(launcherClosed.started.single.file, r'C:\Steam\steam.exe');
    expect(launcherClosed.started.single.args, ['-applaunch', '108600', '+connect', '198.51.100.7:16261', '+password', 'hello world']);
  });

  test('Arma 3 launcher mode keeps -password out of launcher handoff, guards non-standard qport, and masks passwords in JoinOutcome.detail', () async {
    final arma3 = c.byKey('arma3')!;
    const lockedRow = JoinRow(host: '198.51.100.7', port: 2302, qport: 2303, game: 'Arma 3', locked: true);

    // 1. Launcher mode never prompts for password and never passes -password= to Arma 3 Launcher.
    final clock1 = FakeClock();
    final ui1 = ScriptUi();
    final launcher1 = FakeLauncher();
    final log1 = JoinLog();
    final flow1 = JoinFlow(
      catalog: c,
      clock: clock1,
      ui: ui1,
      launcher: launcher1,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.arma3': 'launcher'},
      history: History(),
      log: log1,
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      findSteamExe: () => r'C:\Steam\steam.exe',
    );
    final out1 = await clock1.run(() => flow1.connect(lockedRow, force: true, asked: true));
    expect(out1.kind, 'launcher');
    expect(ui1.asked, isEmpty);
    expect(launcher1.started.single.file, r'C:\Steam\steam.exe');
    expect(launcher1.started.single.args, ['-applaunch', '${arma3.steamApp}', '-connect=198.51.100.7', '-port=2302']);
    expect(launcher1.started.single.args.join(' '), isNot(contains('-password')));

    // 2. Non-standard query port opens Arma 3 Launcher WITHOUT -connect/-port, copies address, and emits notice.
    final clock2 = FakeClock();
    final ui2 = ScriptUi();
    final launcher2 = FakeLauncher();
    final notices2 = <String>[];
    final flow2 = JoinFlow(
      catalog: c,
      clock: clock2,
      ui: ui2,
      launcher: launcher2,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.arma3': 'launcher'},
      history: History(),
      log: JoinLog(),
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      findSteamExe: () => r'C:\Steam\steam.exe',
    )..notice = notices2.add;
    const weirdQportRow = JoinRow(host: '198.51.100.7', port: 2302, qport: 2317, game: 'Arma 3');
    final out2 = await clock2.run(() => flow2.connect(weirdQportRow, force: true, asked: true));
    expect(out2.kind, 'launcher');
    expect(launcher2.started.single.args, ['-applaunch', '${arma3.steamApp}']);
    expect(ui2.clip, '198.51.100.7:2302');
    expect(notices2.single, contains('2317'));

    // 3. Direct join masks raw password in JoinOutcome.detail (both -applaunch and steam://run).
    final clock3 = FakeClock();
    final ui3 = ScriptUi()..pw = (_) => const PasswordReply('s3cretPw', false);
    final launcher3 = FakeLauncher();
    final log3 = JoinLog();
    final flow3 = JoinFlow(
      catalog: c,
      clock: clock3,
      ui: ui3,
      launcher: launcher3,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{},
      history: History(),
      log: log3,
      entries: const [
        JoinEntry(
          id: 'a3-1',
          title: 'Arma 3',
          exe: r'C:\Steam\steamapps\common\Arma 3\arma3_x64.exe',
          gameKey: 'arma3',
          steamAppId: 107410,
          direct: true,
        ),
      ],
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      findSteamExe: () => r'C:\Steam\steam.exe',
      armaJoin: (r, {required isDayz}) async => const Arma3JoinDecision.direct(),
    );
    final out3 = await clock3.run(() => flow3.connect(lockedRow, force: true, asked: true));
    expect(out3.kind, 'steam');
    expect(launcher3.started.single.args, contains('-password=s3cretPw'));
    expect(out3.detail, isNot(contains('s3cretPw')));
    expect(out3.detail, contains('****'));
    expect(log3.lines.join('\n'), isNot(contains('s3cretPw')));

    // Also verify _steamOrExe (no library entry) masks password in JoinOutcome.detail.
    final clock4 = FakeClock();
    final ui4 = ScriptUi()
      ..pw = ((_) => const PasswordReply('s3cretPw2', false))
      ..answer = ((t, b) => 'Steam');
    final launcher4 = FakeLauncher();
    final flow4 = JoinFlow(
      catalog: c,
      clock: clock4,
      ui: ui4,
      launcher: launcher4,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{},
      history: History(),
      log: JoinLog(),
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      steamInstalled: (_) => true,
      armaJoin: (r, {required isDayz}) async => const Arma3JoinDecision.direct(),
    );
    final out4 = await clock4.run(() => flow4.connect(lockedRow, force: true, asked: true));
    expect(out4.kind, 'steam');
    expect(out4.detail, isNot(contains('s3cretPw2')));
    expect(out4.detail, contains('****'));

    // Password containing `~` (percent-encoded as %7E in steam://run URLs) is redacted everywhere.
    final clock5 = FakeClock();
    final ui5 = ScriptUi()
      ..pw = ((_) => const PasswordReply('ab~cd', false))
      ..answer = ((t, b) => 'Steam');
    final launcher5 = FakeLauncher();
    final log5 = JoinLog();
    final flow5 = JoinFlow(
      catalog: c,
      clock: clock5,
      ui: ui5,
      launcher: launcher5,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{},
      history: History(),
      log: log5,
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      steamInstalled: (_) => true,
      armaJoin: (r, {required isDayz}) async => const Arma3JoinDecision.direct(),
    );
    final out5 = await clock5.run(() => flow5.connect(lockedRow, force: true, asked: true));
    expect(out5.kind, 'steam');
    expect(launcher5.opened.single, contains('ab%7Ecd'));
    expect(out5.detail, isNot(contains('ab~cd')));
    expect(out5.detail, isNot(contains('ab%7Ecd')));
    expect(out5.detail, contains('****'));
    expect(log5.lines.join('\n'), isNot(contains('ab~cd')));
    expect(log5.lines.join('\n'), isNot(contains('ab%7Ecd')));

    // _steamOrExe returns steamModsTooLongText (not 'Not a valid address.') when -mod= exceeds steam://run limit.
    final clock6 = FakeClock();
    final ui6 = ScriptUi()..answer = ((t, b) => 'Steam');
    final hugeMods = '-mod=${List.generate(50, (i) => 'C:\\Steam\\steamapps\\workshop\\content\\107410\\${200000000 + i}').join(';')}';
    final flow6 = JoinFlow(
      catalog: c,
      clock: clock6,
      ui: ui6,
      launcher: FakeLauncher(),
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{},
      history: History(),
      log: JoinLog(),
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      steamInstalled: (_) => true,
      armaJoin: (r, {required isDayz}) async => Arma3JoinDecision.direct(hugeMods),
    );
    final out6 = await clock6.run(() => flow6.connect(const JoinRow(host: '198.51.100.7', port: 2302, game: 'Arma 3'), force: true, asked: true));
    expect(out6.kind, 'failed');
    expect(out6.detail, steamModsTooLongText);

    // Manual Retry presses are not silently cancelled after attempt 20.
    final clock7 = FakeClock();
    final launcher7 = FakeLauncher();
    var retryCount = 0;
    final flow7 = JoinFlow(
      catalog: c,
      clock: clock7,
      ui: ScriptUi(),
      launcher: launcher7,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{},
      history: History(),
      log: JoinLog(),
      entries: const [
        JoinEntry(
          id: 'a3-retry',
          title: 'Arma 3',
          exe: r'C:\Steam\steamapps\common\Arma 3\arma3_x64.exe',
          gameKey: 'arma3',
          steamAppId: 107410,
          direct: true,
        ),
      ],
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      findSteamExe: () => r'C:\Steam\steam.exe',
      armaJoin: (r, {required isDayz}) async {
        retryCount++;
        return retryCount <= 25 ? const Arma3JoinDecision.retry() : const Arma3JoinDecision.direct();
      },
    );
    final out7 = await clock7.run(() => flow7.connect(const JoinRow(host: '198.51.100.7', port: 2302, game: 'Arma 3'), force: true, asked: true));
    expect(retryCount, 26);
    expect(out7.kind, 'steam');
  });

  test('anti-cheat Steam game returns dedicated error when -mod= exceeds steam://run 1500-char limit and never falls through to bare executable', () {
    final arma3 = c.byKey('arma3')!;
    final hugeMods = '-mod=${List.generate(50, (i) => 'C:\\Steam\\steamapps\\workshop\\content\\107410\\${200000000 + i}').join(';')}';
    expect(hugeMods.length, greaterThan(1800));
    const entry = JoinEntry(
      id: 'a3-huge',
      title: 'Arma 3',
      exe: r'D:\SteamLibrary\steamapps\common\Arma 3\arma3_x64.exe',
      gameKey: 'arma3',
      steamAppId: 107410,
      direct: true,
    );
    final plan = planStart(
      entry,
      def: arma3,
      join: JoinTarget(['-noLauncher', '-useBE', '-connect=198.51.100.7', '-port=2302', hugeMods]),
      launcherDirect: true,
      windows: true,
      steamClientExe: null,
    );
    expect(plan.kind, StartKind.none, reason: 'must never fall through to bare arma3_x64.exe');
    expect(plan.canStart, isFalse);
    expect(plan.reason, steamModsTooLongText);

    // Non-mod Steam URL failure still returns generic steamNotOpenText.
    final nonModTooLong = planStart(
      entry,
      def: arma3,
      join: JoinTarget(['-noLauncher', '+extra', 'x' * 2000]),
      launcherDirect: true,
      windows: true,
      steamClientExe: null,
    );
    expect(nonModTooLong.kind, StartKind.none);
    expect(nonModTooLong.reason, steamNotOpenText);
  });

  test('manual -mod= in launchOptions is replaced rather than duplicated when server join args include -mod=', () {
    final arma3 = c.byKey('arma3')!;
    const entry = JoinEntry(
      id: 'a3-manual-mod',
      title: 'Arma 3',
      exe: r'C:\Steam\steamapps\common\Arma 3\arma3_x64.exe',
      gameKey: 'arma3',
      steamAppId: 107410,
      launchOptions: '-nosplash -mod=@OldManualMod -skipIntro',
      direct: true,
    );
    final plan = planStart(
      entry,
      def: arma3,
      join: const JoinTarget(['-noLauncher', '-useBE', '-connect=198.51.100.7', '-port=2302', r'-mod=C:\WS\450814997']),
      launcherDirect: true,
      windows: true,
      steamClientExe: r'C:\Steam\steam.exe',
    );
    expect(plan.spec, isNotNull);
    final modArgs = plan.spec!.args.where((a) => a.toLowerCase().startsWith('-mod=')).toList();
    expect(modArgs, [r'-mod=C:\WS\450814997']);
    expect(plan.spec!.args, contains('-nosplash'));
    expect(plan.spec!.args, contains('-skipIntro'));

    final directSpec = launchSpec(
      entry,
      const ['-noLauncher', '-connect=198.51.100.7', '-port=2302', r'-mod=C:\WS\450814997'],
      windows: true,
    );
    expect(directSpec.args.where((a) => a.toLowerCase().startsWith('-mod=')).toList(), [r'-mod=C:\WS\450814997']);
  });

  test('Source game under steamapps joins protocol-17 server without Half-Life protocol mismatch', () async {
    final gmod = c.byKey('garrysmod')!;
    const entry = JoinEntry(
      id: 'gmod-1',
      title: "Garry's Mod",
      exe: r'C:\Program Files (x86)\Steam\steamapps\common\GarrysMod\hl2.exe',
      gameKey: 'garrysmod',
      steamAppId: 4000,
      useSteam: true,
    );
    final clock = FakeClock();
    final launcher = FakeLauncher();
    final ui = ScriptUi();
    final flow = JoinFlow(
      catalog: c,
      entries: const [entry],
      windows: true,
      clock: clock,
      ui: ui,
      launcher: launcher,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{},
      history: History(),
      log: JoinLog(),
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.12',
    );
    final out = await clock.run(
      () => flow.connect(
        JoinRow(host: '198.51.100.12', port: 27015, game: gmod.name, proto: 17, max: 32),
        force: true,
      ),
    );
    expect(out.kind, 'steam');
    expect(launcher.opened.single, 'steam://connect/198.51.100.12:27015');
  });

  test('Steam game without join args falls back to steam://rungameid when steam binary is unavailable', () {
    final squad = c.byKey('squad')!;
    const entry = JoinEntry(
      id: 'squad-1',
      title: 'Squad',
      gameKey: 'squad',
      steamAppId: 393380,
      useSteam: true,
    );
    final plan = planStart(
      entry,
      def: squad,
      join: const JoinTarget([]),
      windows: false,
      steamClientExe: null,
    );
    expect(plan.kind, StartKind.steam);
    expect(plan.url, 'steam://rungameid/393380');
  });

  group('Steam GoldSrc cold-start, warm-start IPC handoff, and explicit Steam launcher', () {
    const cs16Win = JoinEntry(
      id: 'cs16-win',
      title: 'Counter-Strike 1.6',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      launchOptions: '-game cstrike -console',
      direct: true,
    );
    const cs16Linux = JoinEntry(
      id: 'cs16-lin',
      title: 'Counter-Strike 1.6',
      exe: '/home/user/.steam/steam/steamapps/common/Half-Life/hl_linux',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      launchOptions: '-game cstrike',
      direct: true,
    );
    const wonHl = JoinEntry(
      id: 'won-hl',
      title: 'Half-Life 1.1.1.0',
      exe: r'C:\Sierra\Half-Life\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrike',
      direct: true,
    );
    const xashHl = JoinEntry(
      id: 'xash-hl',
      title: 'Half-Life (Xash3D)',
      exe: r'C:\Games\Xash3D\xash3d.exe',
      gameKey: 'halflife_xash3d',
      launchOptions: '-game cstrike',
      direct: true,
    );
    const standaloneCs = JoinEntry(
      id: 'standalone-cs',
      title: 'Counter-Strike 1.6',
      exe: r'C:\Games\CS16\hl.exe',
      gameKey: 'counterstrike16',
      launchOptions: '-game cstrike',
      direct: true,
    );

    Future<(JoinOutcome, FakeLauncher, JoinLog)> runFlow(
      JoinEntry entry,
      JoinRow row, {
      Set<String> Function()? runningProcesses,
      String? password,
      bool windows = true,
    }) async {
      final clock = FakeClock();
      final launcher = FakeLauncher();
      final log = JoinLog();
      final flow = JoinFlow(
        catalog: c,
        clock: clock,
        ui: ScriptUi(),
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: log,
        entries: [entry],
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.77',
        runningProcesses: runningProcesses,
        windows: windows,
      );
      final out = await clock.run(
        () => flow.connect(row, password: password, force: true, asked: true),
      );
      return (out, launcher, log);
    }

    test('cold start launches hl.exe directly when not already running', () async {
      final (out, launcher, _) = await runFlow(
        cs16Win,
        const JoinRow(host: '198.51.100.7', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
        runningProcesses: () => const {'steam', 'hl2', 'rehlsw'},
      );
      expect(out.kind, 'started');
      expect(launcher.opened, isEmpty);
      expect(launcher.started.single.file, cs16Win.exe);
      expect(launcher.started.single.args, <String>['-console', '-game', 'cstrike', '+connect', '198.51.100.7:27015']);
    });

    test('warm start routes via steam://connect when hl.exe or hl_linux is already running (with and without password)', () async {
      for (final procs in const <Set<String>>[{'hl'}, {'hl.exe'}, {'HL.EXE'}]) {
        final (out, launcher, log) = await runFlow(
          cs16Win,
          const JoinRow(host: 'cs.example.org', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
          runningProcesses: () => procs,
        );
        expect(out.kind, 'steam', reason: 'procs=$procs');
        expect(out.exe, cs16Win.exe);
        expect(launcher.started, isEmpty);
        expect(launcher.opened.single, 'steam://connect/198.51.100.77:27015');
        expect(log.lines.join('\n'), contains('Join (Steam, already running):'));
      }

      // Passworded warm start includes /<password> and redacts it in the log.
      final (pwOut, pwLauncher, pwLog) = await runFlow(
        cs16Win,
        const JoinRow(host: '198.51.100.7', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48, locked: true),
        runningProcesses: () => const {'hl'},
        password: 'clan_pass1',
      );
      expect(pwOut.kind, 'steam');
      expect(pwLauncher.started, isEmpty);
      expect(pwLauncher.opened.single, 'steam://connect/198.51.100.7:27015/clan_pass1');
      expect(pwLog.lines.join('\n'), contains('Join (Steam, already running):'));
      expect(pwLog.lines.join('\n'), isNot(contains('clan_pass1')));

      // Linux hl_linux warm start (case-insensitive).
      final (linOut, linLauncher, linLog) = await runFlow(
        cs16Linux,
        const JoinRow(host: '198.51.100.8', port: 27016, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
        runningProcesses: () => const {'HL_LINUX'},
        windows: false,
      );
      expect(linOut.kind, 'steam');
      expect(linOut.exe, cs16Linux.exe);
      expect(linLauncher.started, isEmpty);
      expect(linLauncher.opened.single, 'steam://connect/198.51.100.8:27016');
      expect(linLog.lines.join('\n'), contains('Join (Steam, already running):'));
    });

    test('non-Steam WON, Xash3D, and standalone GoldSrc stay direct even when hl.exe is already running', () async {
      final (wonOut, wonLauncher, _) = await runFlow(
        wonHl,
        const JoinRow(host: '198.51.100.9', port: 27015, game: 'Half-Life (WON)', folder: 'cstrike', proto: 46),
        runningProcesses: () => const {'hl', 'hl.exe'},
      );
      expect(wonOut.kind, 'started');
      expect(wonLauncher.opened, isEmpty);
      expect(wonLauncher.started.single.file, wonHl.exe);

      final (xashOut, xashLauncher, _) = await runFlow(
        xashHl,
        const JoinRow(host: '198.51.100.9', port: 27015, game: 'Half-Life (Xash3D)', folder: 'cstrike', proto: 48),
        runningProcesses: () => const {'xash3d', 'xash3d.exe', 'hl', 'hl.exe'},
      );
      expect(xashOut.kind, 'started');
      expect(xashLauncher.opened, isEmpty);
      expect(xashLauncher.started.single.file, xashHl.exe);

      final (standaloneOut, standaloneLauncher, _) = await runFlow(
        standaloneCs,
        const JoinRow(host: '198.51.100.9', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
        runningProcesses: () => const {'hl', 'hl.exe'},
      );
      expect(standaloneOut.kind, 'started');
      expect(standaloneLauncher.opened, isEmpty);
      expect(standaloneLauncher.started.single.file, standaloneCs.exe);
    });

    test('explicit joinLauncher == steam is preserved through OptionsDraft, joinsUsingSteam, joinsBySteam, and JoinFlow', () async {
      final fs = MemLibFs()..put(cs16Win.exe, [1]);
      final entry = LibraryEntry(id: '00000000-0000-0000-0000-000000000010')
        ..title = 'Counter-Strike 1.6'
        ..gameKey = 'counterstrike16'
        ..exePath = cs16Win.exe
        ..steamAppId = 10
        ..launcher = 'steam'
        ..useSteam = true;
      final lib = Library(fs, '/user')..entries.add(entry);

      // Default (unset joinLauncher): OptionsDraft shows Game executable, joinsUsingSteam/joinsBySteam are false.
      final draftDefault = OptionsDraft(GameOptions(c, fs, entry), lib);
      expect(draftDefault.joinLauncher, '');
      expect(joinsUsingSteam(entry), isFalse);
      expect(joinsBySteam(joinEntryOf(entry), def: c.byKey('counterstrike16')), isFalse);

      // User explicitly picks Steam in Game Options and saves.
      draftDefault
        ..joinLauncher = 'steam'
        ..apply();
      expect(entry.joinLauncher, 'steam');
      expect(joinsUsingSteam(entry), isTrue);
      expect(joinsBySteam(joinEntryOf(entry), def: c.byKey('counterstrike16')), isTrue);

      // Reopening Game Options preserves the explicit Steam selection.
      final reopened = OptionsDraft(GameOptions(c, fs, entry), lib);
      expect(reopened.joinLauncher, 'steam');
      expect(joinsBySteam(reopened.planned, def: c.byKey('counterstrike16')), isTrue);

      // JoinFlow honors explicit Steam even on cold start (hl.exe not running).
      final (out, launcher, _) = await runFlow(
        joinEntryOf(entry),
        const JoinRow(host: '198.51.100.15', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
        runningProcesses: () => const <String>{},
      );
      expect(out.kind, 'steam');
      expect(launcher.started, isEmpty);
      expect(launcher.opened.single, 'steam://connect/198.51.100.15:27015');
    });
  });

  group('Steam -applaunch cold join, Source warm start, exact -game stripping, and Install in Steam', () {
    test('L4D2 cold join uses -applaunch, warm join uses steam://connect, empty options use steam://connect, missing steam.exe uses steam://run', () async {
      final l4d2 = c.byKey('left4dead2')!;
      const l4d2Opts = JoinEntry(
        id: 'l4d2',
        title: 'Left 4 Dead 2',
        exe: r'C:\Steam\steamapps\common\Left 4 Dead 2\left4dead2.exe',
        gameKey: 'left4dead2',
        steamAppId: 550,
        launchOptions: '-game left4dead2 -console -novid',
        useSteam: true,
        startSteam: true,
      );
      const l4d2Empty = JoinEntry(
        id: 'l4d2-empty',
        title: 'Left 4 Dead 2',
        exe: r'C:\Steam\steamapps\common\Left 4 Dead 2\left4dead2.exe',
        gameKey: 'left4dead2',
        steamAppId: 550,
        useSteam: true,
        startSteam: true,
      );
      const row = JoinRow(host: '198.51.100.55', port: 27015, game: 'Left 4 Dead 2', folder: 'left4dead2');

      // 1. Cold join with options and steam.exe -> steam.exe -applaunch 550 -console -novid +connect ...
      final coldPlan = planStart(
        l4d2Opts,
        def: l4d2,
        join: const JoinTarget(['-game', 'left4dead2', '+connect', '198.51.100.55:27015'], ipv4: '198.51.100.55', port: 27015, folder: 'left4dead2'),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(coldPlan.kind, StartKind.steam);
      expect(coldPlan.spec?.file, r'C:\Steam\steam.exe');
      expect(coldPlan.spec?.args, ['-applaunch', '550', '-console', '-novid', '+connect', '198.51.100.55:27015']);
      expect(coldPlan.joinArgs, ['+connect', '198.51.100.55:27015']);

      // 2. Warm join via JoinFlow (isSteamAppRunning == true) -> steam://connect, never -applaunch.
      final clockWarm = FakeClock();
      final launcherWarm = FakeLauncher();
      final logWarm = JoinLog();
      final flowWarm = JoinFlow(
        catalog: c,
        clock: clockWarm,
        ui: ScriptUi(),
        launcher: launcherWarm,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: logWarm,
        entries: const [l4d2Opts],
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.55',
        findSteamExe: () => r'C:\Steam\steam.exe',
        isSteamAppRunning: (app, e, d) => app == 550,
      );
      final warmOut = await clockWarm.run(() => flowWarm.connect(row, force: true, asked: true));
      expect(warmOut.kind, 'steam');
      expect(launcherWarm.started, isEmpty);
      expect(launcherWarm.opened.single, 'steam://connect/198.51.100.55:27015');
      expect(logWarm.lines.join('\n'), contains('Join (Steam, already running):'));

      // Warm join via unique process fallback with Linux 15-char comm truncation (`left4dead2_linu`).
      final clockWarmLin = FakeClock();
      final launcherWarmLin = FakeLauncher();
      final flowWarmLin = JoinFlow(
        catalog: c,
        clock: clockWarmLin,
        ui: ScriptUi(),
        launcher: launcherWarmLin,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: [l4d2Opts.copyWith(exe: '/home/u/.steam/steam/steamapps/common/Left 4 Dead 2/left4dead2_linux')],
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.55',
        findSteamExe: () => '/usr/bin/steam',
        runningProcesses: () => const {'left4dead2_linu'},
        windows: false,
      );
      final warmLinOut = await clockWarmLin.run(() => flowWarmLin.connect(row, force: true, asked: true));
      expect(warmLinOut.kind, 'steam');
      expect(launcherWarmLin.started, isEmpty);
      expect(launcherWarmLin.opened.single, 'steam://connect/198.51.100.55:27015');

      // 3. Empty options cold join -> steam://connect.
      final emptyPlan = planStart(
        l4d2Empty,
        def: l4d2,
        join: const JoinTarget(['+connect', '198.51.100.55:27015'], ipv4: '198.51.100.55', port: 27015),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(emptyPlan.kind, StartKind.steam);
      expect(emptyPlan.spec, isNull);
      expect(emptyPlan.url, 'steam://connect/198.51.100.55:27015');

      // 4. Missing steam.exe fallback -> steam://run/550//...
      final fallbackPlan = planStart(
        l4d2Opts,
        def: l4d2,
        join: const JoinTarget(['+connect', '198.51.100.55:27015'], ipv4: '198.51.100.55', port: 27015),
        windows: true,
      );
      expect(fallbackPlan.kind, StartKind.steam);
      expect(fallbackPlan.spec, isNull);
      expect(fallbackPlan.url, 'steam://run/550//-console%20-novid%20%2Bconnect%20198.51.100.55%3A27015/');

      // 5. Play without server: -applaunch with steamClientExe, steam://run without steamClientExe, rungameid when empty.
      final playAppLaunch = planStart(l4d2Opts, def: l4d2, windows: true, steamClientExe: r'C:\Steam\steam.exe');
      expect(playAppLaunch.kind, StartKind.steam);
      expect(playAppLaunch.spec?.file, r'C:\Steam\steam.exe');
      expect(playAppLaunch.spec?.args, ['-applaunch', '550', '-console', '-novid']);

      final playUrl = planStart(l4d2Opts, def: l4d2, windows: true);
      expect(playUrl.spec, isNull);
      expect(playUrl.url, 'steam://run/550//-console%20-novid/');

      final playEmpty = planStart(l4d2Empty, def: l4d2, windows: true, steamClientExe: r'C:\Steam\steam.exe');
      expect(playEmpty.spec, isNull);
      expect(playEmpty.url, 'steam://rungameid/550');

      // 6. Oversized URI fallback on a VAC Steam game never falls through to launching bare executable directly.
      final oversized = planStart(
        l4d2Opts,
        def: l4d2,
        join: JoinTarget(['+connect', '198.51.100.55:27015', '+extra', 'x' * 2000]),
        windows: true,
      );
      expect(oversized.kind, StartKind.none);
      expect(oversized.spec, isNull);
      expect(oversized.reason, steamNotOpenText);
    });

    test('ownBaseModBySteamApp strips exact base mod only and preserves mods on HL 70, CS:S 240 cspromod, and Source SDK Base', () {
      expect(ownBaseModBySteamApp.length, 33);
      // Standalone apps strip their own base mod (case-insensitive, all pairs).
      expect(steamOptions(440, '-game TF -novid -GAME tf -console'), ['-novid', '-console']);
      expect(steamOptions(240, '-game cstrike -console'), ['-console']);
      expect(steamOptions(730, '-novid -game csgo -high'), ['-novid', '-high']);
      expect(steamOptions(4465480, '-game csgo -console'), ['-console']);
      expect(steamOptions(4000, '-game garrysmod -console'), ['-console']);
      expect(steamOptions(10, '-game cstrike -console'), ['-console']);
      expect(steamOptions(550, '-game left4dead2 -console -novid'), ['-console', '-novid']);
      expect(steamOptions(70, '-game valve -console'), ['-console']);

      // Base host apps MUST keep non-base -game <mod>.
      expect(steamOptions(70, '-game ns -console'), ['-game', 'ns', '-console']);
      expect(steamOptions(70, '-game cstrike -console'), ['-game', 'cstrike', '-console']);
      expect(steamOptions(240, '-game cspromod -console'), ['-game', 'cspromod', '-console']);
      expect(steamOptions(243750, '-game hidden -console'), ['-game', 'hidden', '-console']);
      expect(steamOptions(218, '-game zps -console'), ['-game', 'zps', '-console']);
      expect(steamOptions(215, '-game insurgency -console'), ['-game', 'insurgency', '-console']);
      expect(steamOptions(220, '-game synergy -console'), ['-game', 'synergy', '-console']);

      // withGoldSrcMod avoids redundant -game <ownBaseMod> when useSteam is true, keeps it for direct hl.exe or HL 70 mods.
      final cs16 = c.byKey('counterstrike16')!;
      const csSteam = JoinEntry(
        id: 'cs-s',
        title: 'Counter-Strike 1.6',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'counterstrike16',
        steamAppId: 10,
        useSteam: true,
      );
      expect(withGoldSrcMod(cs16, csSteam, ['+connect', '1.2.3.4:27015'], mod: 'cstrike'), ['+connect', '1.2.3.4:27015']);
      expect(
        withGoldSrcMod(cs16, csSteam.copyWith(useSteam: false, direct: true), ['+connect', '1.2.3.4:27015'], mod: 'cstrike'),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );
      final hl = c.byKey('halflife_steam')!;
      const hlSteam = JoinEntry(
        id: 'hl-s',
        title: 'Half-Life (Steam)',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        steamAppId: 70,
        useSteam: true,
      );
      expect(withGoldSrcMod(hl, hlSteam, ['+connect', '1.2.3.4:27015'], mod: 'ns'), ['-game', 'ns', '+connect', '1.2.3.4:27015']);
    });

    test('Unturned, Space Engineers, Quake Live, and V Rising keep their exact routing even with launch options', () {
      // Unturned (password-mode: none) stays on steam://connect.
      final unturned = c.byKey('unturned')!;
      final unturnedPlan = planStart(
        JoinEntry(id: 'u', title: unturned.name, gameKey: unturned.key, steamAppId: unturned.steamApp, launchOptions: '-nographics', useSteam: true),
        def: unturned,
        join: const JoinTarget(['+connect', '198.51.100.7:27015'], ipv4: '198.51.100.7', port: 27015),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(unturnedPlan.spec, isNull);
      expect(unturnedPlan.url, 'steam://connect/198.51.100.7:27015');

      // Space Engineers (password-mode: none) stays on steam://connect.
      final se = c.byKey('spaceengineers')!;
      final sePlan = planStart(
        JoinEntry(id: 'se', title: se.name, gameKey: se.key, steamAppId: se.steamApp, launchOptions: '-skipintro', useSteam: true),
        def: se,
        join: const JoinTarget(['+connect', '198.51.100.7:27016'], ipv4: '198.51.100.7', port: 27016),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(sePlan.spec, isNull);
      expect(sePlan.url, 'steam://connect/198.51.100.7:27016');

      // Quake Live (steamNoConnect) always uses run() even when warmRunning is true.
      final ql = c.byKey('quakelive')!;
      final qlPlan = planStart(
        JoinEntry(id: 'ql', title: ql.name, gameKey: ql.key, steamAppId: ql.steamApp, launchOptions: '+set r_fullscreen 0', useSteam: true),
        def: ql,
        join: const JoinTarget(['+connect', '198.51.100.7:27960'], ipv4: '198.51.100.7', port: 27960),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
        warmRunning: true,
      );
      expect(qlPlan.spec?.file, r'C:\Steam\steam.exe');
      expect(qlPlan.spec?.args, ['-applaunch', '${ql.steamApp}', '+set', 'r_fullscreen', '0', '+connect', '198.51.100.7:27960']);

      // V Rising keeps StunBase64URL connect token path.
      final vr = c.byKey('vrising')!;
      final vrPlan = planStart(
        JoinEntry(id: 'vr', title: vr.name, gameKey: vr.key, steamAppId: vr.steamApp, launchOptions: '-console', useSteam: true),
        def: vr,
        join: const JoinTarget([], ipv4: '198.51.100.7', port: 9876, gamePort: 9876, queryPort: 9877),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(vrPlan.spec, isNull);
      expect(vrPlan.url, startsWith('steam://run/1604030//connect='));
    });

    test('Open in Steam (steam://store) vs Install in Steam (delisted) vs Steam Store (https) in Path A, Path B, and precedence', () async {
      expect(steamUrlRx.hasMatch('steam://store/550'), isTrue);
      expect(steamUrlRx.hasMatch('steam://install/550'), isTrue);
      expect(steamUrlRx.hasMatch('steam://install/4465480'), isTrue);
      expect(steamUrlRx.hasMatch('steam://install/13210'), isTrue);
      expect(steamUrlRx.hasMatch('steam://store/abc'), isFalse);
      expect(steamUrlRx.hasMatch('steam://install/abc'), isFalse);

      // Path A (_steamOrExe): Steam client present on active store game -> Open in Steam -> steam://store/550, no History.
      final clock1 = FakeClock();
      final ui1 = ScriptUi()..answer = (t, b) => b.contains('Open in Steam') ? 'Open in Steam' : 'Cancel';
      final launcher1 = FakeLauncher();
      final history1 = History();
      final flow1 = JoinFlow(
        catalog: c,
        clock: clock1,
        ui: ui1,
        launcher: launcher1,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: history1,
        log: JoinLog(),
        quick: (r) async => null,
        steamInstalled: (_) => false,
        hasSteamClient: () => true,
      );
      final out1 = await clock1.run(
        () => flow1.connect(const JoinRow(host: '198.51.100.55', port: 27015, game: 'Left 4 Dead 2'), force: true, asked: true),
      );
      expect(out1.kind, 'steam');
      expect(out1.detail, 'steam_store');
      expect(launcher1.opened.single, 'steam://store/550');
      expect(history1.all, isEmpty);

      // Path A (_steamOrExe): Steam client absent -> Steam Store -> https://store.steampowered.com/app/550/, no History.
      final clock2 = FakeClock();
      final ui2 = ScriptUi()..answer = (t, b) => b.contains('Steam Store') ? 'Steam Store' : 'Cancel';
      final launcher2 = FakeLauncher();
      final history2 = History();
      final flow2 = JoinFlow(
        catalog: c,
        clock: clock2,
        ui: ui2,
        launcher: launcher2,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: history2,
        log: JoinLog(),
        quick: (r) async => null,
        steamInstalled: (_) => false,
        hasSteamClient: () => false,
      );
      final out2 = await clock2.run(
        () => flow2.connect(const JoinRow(host: '198.51.100.55', port: 27015, game: 'Left 4 Dead 2'), force: true, asked: true),
      );
      expect(out2.kind, 'steam');
      expect(out2.detail, 'store');
      expect(launcher2.opened.single, 'https://store.steampowered.com/app/550/');
      expect(history2.all, isEmpty);

      // Path A (_steamOrExe): delisted Steam app with Steam client present keeps Install in Steam (steam://install/<app>).
      final csgoLegacy = c.byKey('counterstrike_go');
      if (csgoLegacy != null) {
        final clockDel = FakeClock();
        final uiDel = ScriptUi()..answer = (t, b) => b.contains('Install in Steam') ? 'Install in Steam' : 'Cancel';
        final launcherDel = FakeLauncher();
        final historyDel = History();
        final flowDel = JoinFlow(
          catalog: c,
          clock: clockDel,
          ui: uiDel,
          launcher: launcherDel,
          passwords: SavedPasswords(MemStore()),
          settings: const <String, String>{},
          history: historyDel,
          log: JoinLog(),
          quick: (r) async => null,
          steamInstalled: (_) => false,
          hasSteamClient: () => true,
        );
        final outDel = await clockDel.run(
          () => flowDel.connect(JoinRow(host: '198.51.100.56', port: 27015, game: csgoLegacy.name), force: true, asked: true),
        );
        expect(outDel.kind, 'steam');
        expect(outDel.detail, 'install');
        expect(launcherDel.opened.single, 'steam://install/4465480');
        expect(historyDel.all, isEmpty);
      }

      // Path B (gameRequired / getGameLink): active Steam game uses Open in Steam (steam://store) when Steam is present.
      final cod4 = c.byKey('callofduty4')!;
      final cod4Steam = gameRequired(cod4.name, cod4, hasSteam: true);
      expect((cod4Steam.second, cod4Steam.secondUrl), ('Open in Steam', 'steam://store/${cod4.steamApp}'));
      final cod4NoSteam = gameRequired(cod4.name, cod4, hasSteam: false);
      expect((cod4NoSteam.second, cod4NoSteam.secondUrl), ('Steam Store', 'https://store.steampowered.com/app/${cod4.steamApp}/'));

      // Delisted AppIDs (4465480 CS:GO Legacy, 13210 UT3, 24960 BC2, 13200 Unreal II, 2780 Arma 1) keep steam://install/<app>.
      for (final appId in const [4465480, 13210, 13200, 24960, 2780]) {
        final delisted = GameDef(key: 'delisted_$appId', name: 'Delisted $appId', family: 'ut', steamApp: appId);
        expect(getGameLink(delisted, hasSteam: true), ('Install in Steam', 'steam://install/$appId'), reason: 'appId=$appId');
      }
      // Rune Classic (210950) is still on the global Steam Store and uses Open in Steam (steam://store/210950).
      const runeClassic = GameDef(key: 'rune', name: 'Rune Classic', family: 'ut', steamApp: 210950);
      expect(getGameLink(runeClassic, hasSteam: true), ('Open in Steam', 'steam://store/210950'));

      // Precedence: d.download beats d.steamApp even when hasSteam is true.
      for (final key in const ['ut99', 'ut2004', 'unreal']) {
        final d = c.byKey(key);
        if (d != null && (d.download?.isNotEmpty ?? false)) {
          final r = gameRequired(d.name, d, hasSteam: true);
          expect(r.second, 'Download Client', reason: key);
          expect(r.secondUrl, d.download, reason: key);
        }
      }

      // Precedence: gamedownloader manifest beats d.steamApp even when hasSteam is true.
      final doom3 = c.byKey('doom3')!;
      final fakeManifest = ClientManifest()
        ..name = 'dhewm3'
        ..games = const ['doom3']
        ..items.add(ClientItem(name: 'dhewm3', spec: 'github:dhewm/dhewm3/dhewm3.zip', required: true));
      final doom3Req = gameRequired(doom3.name, doom3, clients: [fakeManifest], hasSteam: true);
      expect(doom3Req.second, GameRequired.installClientLabel);
      expect(doom3Req.secondUrl, isNull);
    });

    test('H1: CS:S with -game cspromod joining vanilla CS:S strips wrong -game and syncs steamArgs with spec', () {
      final css = c.byKey('cs_source')!;
      const cssModEntry = JoinEntry(
        id: 'css-mod',
        title: 'Counter-Strike: Source',
        exe: r'C:\Steam\steamapps\common\Counter-Strike Source\cstrike_win64.exe',
        gameKey: 'cs_source',
        steamAppId: 240,
        launchOptions: '-game cspromod -console',
        useSteam: true,
      );
      final plan = planStart(
        cssModEntry,
        def: css,
        join: const JoinTarget(
          ['-game', 'cstrike', '+connect', '198.51.100.24:27015'],
          ipv4: '198.51.100.24',
          port: 27015,
          folder: 'cstrike',
        ),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(plan.kind, StartKind.steam);
      expect(plan.spec?.file, r'C:\Steam\steam.exe');
      expect(plan.spec?.args, ['-applaunch', '240', '-console', '+connect', '198.51.100.24:27015']);
      expect(plan.steamArgs, ['-console', '+connect', '198.51.100.24:27015']);
      expect(plan.joinArgs, ['+connect', '198.51.100.24:27015']);

      // Repeated -game pairs and dangling trailing -game are all stripped cleanly.
      final repeatedPlan = planStart(
        cssModEntry.copyWith(launchOptions: '-GAME cspromod -novid -game other -game'),
        def: css,
        join: const JoinTarget(
          ['-GAME', 'cstrike', '+connect', '198.51.100.24:27015'],
          ipv4: '198.51.100.24',
          port: 27015,
          folder: 'cstrike',
        ),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(repeatedPlan.spec?.args, ['-applaunch', '240', '-novid', '+connect', '198.51.100.24:27015']);
      expect(repeatedPlan.steamArgs, ['-novid', '+connect', '198.51.100.24:27015']);

      // withGoldSrcMod checks -game case-insensitively.
      final cs16 = c.byKey('counterstrike16')!;
      const csDirect = JoinEntry(
        id: 'cs-d',
        title: 'Counter-Strike 1.6',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'counterstrike16',
        steamAppId: 10,
        direct: true,
      );
      expect(
        withGoldSrcMod(cs16, csDirect, ['-GAME', 'cstrike', '+connect', '198.51.100.24:27015'], mod: 'cstrike'),
        ['-GAME', 'cstrike', '+connect', '198.51.100.24:27015'],
      );
    });

    test('H2: running CS 1.6 or WON hl.exe does not trigger false warm-start for other GoldSrc AppIDs, and isSteamAppRunning runs once', () async {
      const dodEntry = JoinEntry(
        id: 'dod-s',
        title: 'Day of Defeat',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'dod_13',
        steamAppId: 30,
        launchOptions: '-game dod -console',
        useSteam: true,
      );
      const dodRow = JoinRow(host: '198.51.100.30', port: 27015, game: 'Day of Defeat', folder: 'dod');

      var calls = 0;
      final clock1 = FakeClock();
      final launcher1 = FakeLauncher();
      final flow1 = JoinFlow(
        catalog: c,
        clock: clock1,
        ui: ScriptUi(),
        launcher: launcher1,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: [dodEntry],
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.30',
        findSteamExe: () => r'C:\Steam\steam.exe',
        runningProcesses: () => const {'hl'},
        isSteamAppRunning: (app, e, d) {
          calls++;
          return app == 10; // CS 1.6 running, DoD 30 is NOT running.
        },
      );
      final out1 = await clock1.run(() => flow1.connect(dodRow, force: true, asked: true));
      expect(out1.kind, 'steam');
      expect(calls, 1, reason: 'isSteamAppRunning must be cached within _go() and called at most once');
      expect(launcher1.opened, isEmpty, reason: 'must not warm-connect DoD when only CS 1.6 is running');
      expect(launcher1.started.single.file, r'C:\Steam\steam.exe');
      expect(launcher1.started.single.args, ['-applaunch', '30', '-console', '+connect', '198.51.100.30:27015']);

      // Running WON hl.exe (isSteamAppRunning returns false for 10) must not warm-connect Steam CS 1.6.
      const csDirectEntry = JoinEntry(
        id: 'cs-direct',
        title: 'Counter-Strike 1.6',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'counterstrike16',
        steamAppId: 10,
        launchOptions: '-game cstrike',
        direct: true,
      );
      const csRow = JoinRow(host: '198.51.100.10', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike');
      final clock2 = FakeClock();
      final launcher2 = FakeLauncher();
      final flow2 = JoinFlow(
        catalog: c,
        clock: clock2,
        ui: ScriptUi(),
        launcher: launcher2,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [csDirectEntry],
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.10',
        runningProcesses: () => const {'hl'},
        isSteamAppRunning: (_, _, _) => false,
      );
      final out2 = await clock2.run(() => flow2.connect(csRow, force: true, asked: true));
      expect(out2.kind, 'started');
      expect(launcher2.opened, isEmpty);
      expect(launcher2.started.single.file, r'C:\Steam\steamapps\common\Half-Life\hl.exe');
    });

    test('M3: cold Steam join with empty launchOptions preserves non-base -game <mod> via -applaunch', () {
      final hl = c.byKey('halflife_steam')!;
      const hlEmpty = JoinEntry(
        id: 'hl-empty',
        title: 'Half-Life (Steam)',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        steamAppId: 70,
        useSteam: true,
      );
      final nsPlan = planStart(
        hlEmpty,
        def: hl,
        join: const JoinTarget(
          ['-game', 'ns', '+connect', '198.51.100.70:27015'],
          ipv4: '198.51.100.70',
          port: 27015,
          folder: 'ns',
        ),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(nsPlan.kind, StartKind.steam);
      expect(nsPlan.spec?.file, r'C:\Steam\steam.exe');
      expect(nsPlan.spec?.args, ['-applaunch', '70', '-game', 'ns', '+connect', '198.51.100.70:27015']);
      expect(nsPlan.steamArgs, ['-game', 'ns', '+connect', '198.51.100.70:27015']);

      // Base valve on HL 70 with empty options still uses steam://connect.
      final valvePlan = planStart(
        hlEmpty,
        def: hl,
        join: const JoinTarget(
          ['-game', 'valve', '+connect', '198.51.100.70:27015'],
          ipv4: '198.51.100.70',
          port: 27015,
          folder: 'valve',
        ),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(valvePlan.spec, isNull);
      expect(valvePlan.url, 'steam://connect/198.51.100.70:27015');
    });

    test('M4: warm join with non-plain password stays on steam://connect and emits user-facing note', () async {
      final l4d2 = c.byKey('left4dead2')!;
      const l4d2Entry = JoinEntry(
        id: 'l4d2',
        title: 'Left 4 Dead 2',
        exe: r'C:\Steam\steamapps\common\Left 4 Dead 2\left4dead2.exe',
        gameKey: 'left4dead2',
        steamAppId: 550,
        useSteam: true,
      );
      final plan = planStart(
        l4d2Entry,
        def: l4d2,
        join: const JoinTarget(
          ['+password', 'a!b c', '+connect', '198.51.100.55:27015'],
          ipv4: '198.51.100.55',
          port: 27015,
          password: 'a!b c',
          locked: true,
        ),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
        warmRunning: true,
      );
      expect(plan.spec, isNull);
      expect(plan.url, 'steam://connect/198.51.100.55:27015');
      expect(plan.note, warmPasswordNotSentText);

      // End-to-end through JoinFlow._go() also fires notice for GoldSrc warm start with non-plain password.
      const csEntry = JoinEntry(
        id: 'cs-warm',
        title: 'Counter-Strike 1.6',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'counterstrike16',
        steamAppId: 10,
        direct: true,
      );
      final clock = FakeClock();
      final launcher = FakeLauncher();
      final notices = <String>[];
      final flow = JoinFlow(
        catalog: c,
        clock: clock,
        ui: ScriptUi(),
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [csEntry],
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.10',
        isSteamAppRunning: (app, e, d) => app == 10,
      )..notice = notices.add;
      final out = await clock.run(
        () => flow.connect(
          const JoinRow(host: '198.51.100.10', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', locked: true),
          password: 'a!b c',
          force: true,
          asked: true,
        ),
      );
      expect(out.kind, 'steam');
      expect(launcher.opened.single, 'steam://connect/198.51.100.10:27015');
      expect(notices, [warmPasswordNotSentText]);
    });

    test('M9 & LOW15: multi-root SteamLibrary.installedSteps() detects apps in second root and SteamInstalled.invalidate refreshes immediately', () {
      final fs = MemLibFs()
        ..mkdirs('/home/u/.steam/steam/steamapps')
        ..mkdirs('/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps');
      fs.put(
        '/home/u/.steam/steam/steamapps/appmanifest_240.acf',
        utf8.encode('"AppState"\n{\n  "appid" "240"\n  "name" "Counter-Strike: Source"\n  "StateFlags" "4"\n  "installdir" "Counter-Strike Source"\n}\n'),
      );
      fs.put(
        '/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/appmanifest_550.acf',
        utf8.encode('"AppState"\n{\n  "appid" "550"\n  "name" "Left 4 Dead 2"\n  "StateFlags" "4"\n  "installdir" "Left 4 Dead 2"\n}\n'),
      );
      final steam = SteamLibrary(fs, home: '/home/u', windows: false);
      final ids = {for (final a in steam.installed()) a.id};
      expect(ids, containsAll(<int>[240, 550]));

      const now = 1000;
      final installed = SteamInstalled(steam, nowMs: () => now, everyMs: 60000);
      expect(installed(440), isFalse);
      fs.put(
        '/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/appmanifest_440.acf',
        utf8.encode('"AppState"\n{\n  "appid" "440"\n  "name" "Team Fortress 2"\n  "StateFlags" "4"\n  "installdir" "Team Fortress 2"\n}\n'),
      );
      expect(installed(440), isFalse, reason: 'cached within 60 s window');
      installed.invalidate(440);
      expect(installed(440), isTrue, reason: 'invalidate forces immediate re-read');
    });

    test('M12: urlQuery stripped password form (e.g. KF2 abc&123 -> abc123) is redacted by JoinLog and masked()', () {
      final log = JoinLog()..hide('abc&123');
      expect(log.redact('kf2.exe 198.51.100.8:7777?password=abc123'), isNot(contains('abc123')));
      expect(log.redact('kf2.exe 198.51.100.8:7777?password=abc123'), contains('?password=****'));
      expect(masked(['198.51.100.8:7777?password=abc123'], 'abc&123'), ['198.51.100.8:7777?password=****']);
    });

    test('LOW17: Path A _steamOrExe strips own base -game and respects isSteamAppRunning for warm start', () async {
      // Cold Path A with password strips own base -game left4dead2.
      final clock1 = FakeClock();
      final launcher1 = FakeLauncher();
      final ui1 = ScriptUi()..answer = (t, b) => b.contains('Steam') ? 'Steam' : 'Cancel';
      final flow1 = JoinFlow(
        catalog: c,
        clock: clock1,
        ui: ui1,
        launcher: launcher1,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.55',
        steamInstalled: (app) => app == 550,
        findSteamExe: () => r'C:\Steam\steam.exe',
        isSteamAppRunning: (_, _, _) => false,
      );
      final out1 = await clock1.run(
        () => flow1.connect(
          const JoinRow(host: '198.51.100.55', port: 27015, game: 'Left 4 Dead 2', folder: 'left4dead2', locked: true),
          password: 'pw1',
          force: true,
          asked: true,
        ),
      );
      expect(out1.kind, 'steam');
      expect(launcher1.started.single.args, isNot(contains('-game')));
      expect(launcher1.started.single.args, ['-applaunch', '550', '+password', 'pw1', '+connect', '198.51.100.55:27015']);

      // Warm Path A with non-plain password opens steam://connect and emits notice.
      final clock2 = FakeClock();
      final launcher2 = FakeLauncher();
      final notices = <String>[];
      final ui2 = ScriptUi()..answer = (t, b) => b.contains('Steam') ? 'Steam' : 'Cancel';
      final flow2 = JoinFlow(
        catalog: c,
        clock: clock2,
        ui: ui2,
        launcher: launcher2,
        passwords: SavedPasswords(MemStore()),
        settings: const <String, String>{},
        history: History(),
        log: JoinLog(),
        quick: (r) async => null,
        resolve: (h, ms) async => '198.51.100.55',
        steamInstalled: (app) => app == 550,
        findSteamExe: () => r'C:\Steam\steam.exe',
        isSteamAppRunning: (app, _, _) => app == 550,
      )..notice = notices.add;
      final out2 = await clock2.run(
        () => flow2.connect(
          const JoinRow(host: '198.51.100.55', port: 27015, game: 'Left 4 Dead 2', folder: 'left4dead2', locked: true),
          password: 'a!b c',
          force: true,
          asked: true,
        ),
      );
      expect(out2.kind, 'steam');
      expect(launcher2.started, isEmpty);
      expect(launcher2.opened.single, 'steam://connect/198.51.100.55:27015');
      expect(notices, [warmPasswordNotSentText]);
    });

    test('P0 Steam AppID routing, CS Beta DoD guard, Sven HL exclusion, and join.pick mod compatibility', () async {
      final hlSteamDef = c.byKey('halflife_steam')!;
      final svenDef = c.byKey('svencoop')!;
      final dodDef = c.byKey('dod_13')!;

      // 1. goldSrcApps excludes svencoop; steamAppOf routes HL1 Steam hl.exe mods strictly within goldSrcEngineApps else 70.
      expect(goldSrcApps.containsKey('svencoop'), isFalse);
      expect(ownBaseModBySteamApp[225840], 'svencoop');

      const hlSven48 = JoinEntry(
        id: 'hl-sven48',
        title: 'Sven Co-op',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        launchOptions: '-game svencoop -console',
        useSteam: true,
        startSteam: true,
      );
      const hlSven40b = JoinEntry(
        id: 'hl-sven40b',
        title: 'Sven Co-op',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        launchOptions: '-game svencoop40b -console',
        useSteam: true,
        startSteam: true,
      );
      const hlDodBeta = JoinEntry(
        id: 'hl-dod-beta',
        title: 'Day of Defeat',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        launchOptions: '-game dod_beta13b -console',
        useSteam: true,
        startSteam: true,
      );
      const svenStandalone = JoinEntry(
        id: 'sven-5',
        title: 'Sven Co-op',
        exe: r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe',
        gameKey: 'svencoop',
        steamAppId: 225840,
        useSteam: true,
        startSteam: true,
      );

      expect(steamAppOf(hlSven48, svenDef, folder: 'svencoop', chosen: true), 70);
      expect(steamAppOf(hlSven40b, svenDef, folder: 'svencoop', chosen: true), 70);
      expect(
        steamAppOf(
          const JoinEntry(
            id: 'hl-legacy-225840',
            title: 'Sven Co-op',
            exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
            gameKey: 'halflife_steam',
            steamAppId: 225840,
            launchOptions: '-game svencoop',
            useSteam: true,
          ),
          svenDef,
          folder: 'svencoop',
          chosen: true,
        ),
        70,
        reason: 'hl.exe with legacy steamAppId 225840 must still route to HL app 70',
      );
      expect(steamAppOf(hlDodBeta, dodDef, folder: 'dod', chosen: true), 70);
      expect(steamAppOf(svenStandalone, svenDef, folder: 'svencoop', chosen: true), 225840);

      // Launching HL1 Steam Sven Co-op mod via Steam uses AppID 70 with -game svencoop preserved.
      final launchSven48 = planStart(hlSven48, def: hlSteamDef, windows: true);
      expect(launchSven48.kind, StartKind.steam);
      expect(launchSven48.steamApp, 70);
      expect(launchSven48.url, startsWith('steam://run/70//-game%20svencoop'));

      // Joining a dod server with renamed local mod dod_beta13b via Steam keeps AppID 70 and -game dod_beta13b.
      final joinDodBeta = planStart(
        hlDodBeta,
        def: dodDef,
        join: const JoinTarget(['-game', 'dod', '+connect', '198.51.100.7:27015'], ipv4: '198.51.100.7', port: 27015, folder: 'dod'),
        windows: true,
      );
      expect(joinDodBeta.steamApp, 70);
      expect(joinDodBeta.url, contains('dod_beta13b'));

      // 2. isHalfLifeClientEntry excludes explicit gameKey == 'svencoop' even if title mentions Half-Life.
      expect(
        isHalfLifeClientEntry(
          const JoinEntry(
            id: 'sven-renamed',
            title: 'Half-Life Sven Co-op',
            exe: r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe',
            gameKey: 'svencoop',
          ),
        ),
        isFalse,
      );

      // 3. csBetaGameDirForEntry never misclassifies Day of Defeat Beta 3.1 as cstrk31.
      expect(
        csBetaGameDirForEntry(
          const JoinEntry(
            id: 'dod-b31',
            title: 'Day of Defeat',
            note: 'Beta 3.1 (WON 1.1.1.0)',
            exe: r'C:\Games\HL1110\hl.exe',
            gameKey: 'halflife_won',
            launchOptions: '-game dodbeta31',
          ),
        ),
        '',
      );
      expect(
        csBetaGameDirForEntry(
          const JoinEntry(
            id: 'cs-b31',
            title: 'Counter-Strike Beta 3.1',
            exe: r'C:\Games\HL1016\hl.exe',
            gameKey: 'halflife_won',
          ),
        ),
        'cstrk31',
      );

      // 4. join.pick.$game remembered mod entry is validated against server folder compatibility.
      const baseHl = JoinEntry(
        id: 'hl-base',
        title: 'Half-Life',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        direct: true,
      );
      const dodEntry = JoinEntry(
        id: 'hl-dod',
        title: 'Day of Defeat',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        launchOptions: '-game dod',
        direct: true,
      );
      const sven40bDirect = JoinEntry(
        id: 'hl-sven40b-direct',
        title: 'Sven Co-op',
        exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
        gameKey: 'halflife_steam',
        launchOptions: '-game svencoop40b',
        direct: true,
      );
      final clock = FakeClock();
      final launcher = FakeLauncher();
      final flow = JoinFlow(
        catalog: c,
        clock: clock,
        ui: ScriptUi(),
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{'join.pick.${hlSteamDef.name}': sven40bDirect.id},
        history: History(),
        log: JoinLog(),
        entries: const [baseHl, dodEntry, sven40bDirect],
        quick: (r) async => null,
      );

      // Remembered svencoop40b fits a svencoop server.
      final outSven = await clock.run(
        () => flow.connect(
          JoinRow(host: '198.51.100.1', port: 27015, game: hlSteamDef.name, folder: 'svencoop', proto: 48),
          force: true,
          asked: true,
        ),
      );
      expect(outSven.kind, 'started');
      expect(outSven.entryId, sven40bDirect.id);
      expect(launcher.started.last.args, contains('svencoop40b'));

      // Remembered svencoop40b must NOT hijack a dod server -> preferredEntry picks dodEntry.
      final outDod = await clock.run(
        () => flow.connect(
          JoinRow(host: '198.51.100.2', port: 27015, game: hlSteamDef.name, folder: 'dod', proto: 48),
          force: true,
          asked: true,
        ),
      );
      expect(outDod.kind, 'started');
      expect(outDod.entryId, dodEntry.id);
      expect(launcher.started.last.args, contains('dod'));

      // Remembered svencoop40b must NOT hijack a plain valve server -> preferredEntry picks baseHl.
      final outValve = await clock.run(
        () => flow.connect(
          JoinRow(host: '198.51.100.3', port: 27015, game: hlSteamDef.name, folder: 'valve', proto: 48),
          force: true,
          asked: true,
        ),
      );
      expect(outValve.kind, 'started');
      expect(outValve.entryId, baseHl.id);
      expect(launcher.started.last.args, isNot(contains('-game')));

      // cstrike_beta* folders still resolve their CS Beta gamedir while non-CS beta folders do not.
      expect(
        csBetaGameDirForEntry(
          const JoinEntry(
            id: 'cs-b71',
            title: 'Counter-Strike Beta 7.1',
            exe: r'C:\Games\HL\hl.exe',
            gameKey: 'halflife_won',
            launchOptions: '-game cstrike_beta71',
          ),
        ),
        'cstrk71',
      );
      expect(
        csBetaGameDirForEntry(
          const JoinEntry(
            id: 'dod-b13',
            title: 'Day of Defeat Beta 1.3',
            exe: r'C:\Games\HL\hl.exe',
            gameKey: 'halflife_won',
            launchOptions: '-game dod_beta13b',
          ),
        ),
        '',
      );
    });
  });
}
