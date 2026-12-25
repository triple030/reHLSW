// 07 J10d, J10c through the join flow: a join by Steam carries the launch options where the link can, and the
// "Steam app ID" of the options is the Steam app of an entry without one.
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

  test('07 J10d: steam://connect carries no launch options', () async {
    final d = c.byKey('cs_source')!;
    final e = JoinEntry(id: 's', title: d.name, gameKey: d.key, steamAppId: 240, launchOptions: '-console', useSteam: true);
    final (out, l) = await join(e, JoinRow(host: '198.51.100.7', port: 27015, game: d.name));
    expect(out.kind, 'steam');
    expect(l.opened.single, 'steam://connect/198.51.100.7:27015');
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
    expect(joinArgsFor(t, c.byKey('projectzomboid')!, '198.51.100.7', 16261, password: 'pw1'), ['+connect', '198.51.100.7:16261']);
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
    expect(t.keyFor(c.byKey('arma2')).$1, 'ARMA2OA');
    for (final k in const ['callofduty_waw', 'callofduty_bo', 'callofduty_bo2', 'callofduty_mw3', 'callofduty_mw2', 'crysis', 'doom', 'doom2', 'quake2', 'renegade']) {
      expect(c.byKey(k)!.steamApp, 0, reason: '$k should have steamApp removed');
    }
  });

  test('Arma 3 launcher mode resolves saved password and prompts on locked servers, passing -password=<pw>', () async {
    final arma3 = c.byKey('arma3')!;
    const lockedRow = JoinRow(host: '198.51.100.7', port: 2302, game: 'Arma 3', locked: true);

    // 1. Saved password is used without prompting and redacted in JoinLog.
    final store = MemStore();
    final savedPasswords = SavedPasswords(store)..answered('198.51.100.7', 2302, 's3cretPw', true);
    final clock1 = FakeClock();
    final ui1 = ScriptUi();
    final launcher1 = FakeLauncher();
    final log1 = JoinLog();
    final flow1 = JoinFlow(
      catalog: c,
      clock: clock1,
      ui: ui1,
      launcher: launcher1,
      passwords: savedPasswords,
      settings: <String, String>{'join.mode.arma3': 'launcher'},
      history: History(),
      log: log1,
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
      findSteamExe: () => r'C:\Steam\steam.exe',
    );
    final out1 = await clock1.run(() => flow1.connect(lockedRow, force: true, asked: true));
    expect(out1.kind, 'launcher');
    expect(launcher1.started.single.file, r'C:\Steam\steam.exe');
    expect(launcher1.started.single.args, ['-applaunch', '${arma3.steamApp}', '-connect=198.51.100.7', '-port=2302', '-password=s3cretPw']);
    expect(log1.lines.join('\n'), isNot(contains('s3cretPw')));

    // 2. Without saved password, prompts ui.password and passes typed password; Cancel aborts.
    final clock2 = FakeClock();
    final ui2 = ScriptUi()..pw = (_) => const PasswordReply('typedPw9', false);
    final launcher2 = FakeLauncher();
    final log2 = JoinLog();
    final flow2 = JoinFlow(
      catalog: c,
      clock: clock2,
      ui: ui2,
      launcher: launcher2,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.arma3': 'launcher'},
      history: History(),
      log: log2,
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
    );
    final out2 = await clock2.run(() => flow2.connect(lockedRow, force: true, asked: true));
    expect(out2.kind, 'launcher');
    expect(launcher2.opened.single, 'steam://run/107410//-connect%3D198.51.100.7%20-port%3D2302%20-password%3DtypedPw9/');
    expect(log2.lines.join('\n'), isNot(contains('typedPw9')));

    // 3. Cancelling password dialog aborts Arma 3 launcher join.
    final clock3 = FakeClock();
    final ui3 = ScriptUi()..pw = (_) => null;
    final launcher3 = FakeLauncher();
    final flow3 = JoinFlow(
      catalog: c,
      clock: clock3,
      ui: ui3,
      launcher: launcher3,
      passwords: SavedPasswords(MemStore()),
      settings: <String, String>{'join.mode.arma3': 'launcher'},
      history: History(),
      log: JoinLog(),
      quick: (r) async => null,
      resolve: (h, ms) async => '198.51.100.7',
    );
    final out3 = await clock3.run(() => flow3.connect(lockedRow, force: true, asked: true));
    expect(out3.kind, 'cancel');
    expect(launcher3.opened, isEmpty);
    expect(launcher3.started, isEmpty);
  });

  test('anti-cheat Steam game never falls through to bare executable when both steamClientExe and steamRunUrl are unavailable', () {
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
    expect(plan.reason, steamNotOpenText);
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
}
