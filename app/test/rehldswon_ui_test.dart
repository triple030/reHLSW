// UI & controller tests for reHLDSWON A2S_RULES display, client filtering, and crossplay Join with submenu.
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

class _MemStore implements ProtectedStore {
  final Map<String, String> _m = {};
  @override
  String? read(String name) => _m[name];
  @override
  bool write(String name, String value) {
    _m[name] = value;
    return true;
  }
  @override
  void remove(String name) => _m.remove(name);
}

class _CapLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = [];
  final List<String> opened = [];
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }
  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return null;
  }
}

class _NoUi implements JoinUi {
  final List<(String, List<JoinEntry?>)> choices = [];
  (JoinEntry, bool)? Function(String game, List<JoinEntry?> rows)? onChoose;
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    choices.add((game, List<JoinEntry?>.of(rows)));
    return onChoose?.call(game, rows);
  }
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);
  @override
  void clipboard(String text) {}
}

void main() {
  const crossWon = RehldsWonInfo(
    engineVersion: '1.0 (v1.0.0)',
    protocols: [48, 46, 45, 43, 42, 41, 40, 39, 38, 36, 35, 31],
    clients: ['cs16', 'cs15', 'cs14', 'cs13', 'cs11', 'cs10', 'b71', 'b70', 'b61', 'b52'],
    baseVersion: 'Counter-Strike 1.3',
  );

  testWidgets('Server list, Version filter, and Server info show reHLDSWON clients and protocols', (t) async {
    const wonName = 'Half-Life (WON)';
    const rec = ServerRecord(
      name: 'Berlin Test | CS 1.5 | Crossplay',
      game: wonName,
      players: 2,
      max: 16,
      map: 'de_dust2',
      pingMs: 9,
      host: '192.168.0.101',
      port: 27115,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: crossWon,
    );
    const vanilla = ServerRecord(
      name: 'Vanilla CS 1.5',
      game: wonName,
      players: 4,
      max: 16,
      map: 'cs_italy',
      pingMs: 30,
      host: '185.107.96.202',
      port: 27015,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (P46)',
    );
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{wonName: <ServerRecord>[rec, vanilla]},
      answers: <String, ServerRecord>{'${rec.host}:${rec.port}': rec, '${vanilla.host}:${vanilla.port}': vanilla},
    )..moreRules = const <(String, String)>[
        ('sv_rehldswon', '1.0 (v1.0.0)'),
        ('sv_won_protocols', '48,46,45,43,42,41,40,39,38,36,35,31'),
        ('sv_won_clients', 'cs16,cs15,cs14,cs13,cs11,cs10,b71,b70,b61,b52'),
        ('sv_won_baseversion', 'Counter-Strike 1.3'),
        ('sv_won_downloadurl', 'http://192.168.0.101:27980/cstrike/'),
      ];
    final m = model(net: net);
    m.chooseGame(wonName);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));

    // Version filter dropdown offers Client: <label> entries, filters accurately, and never leaks (reHLDSWON)
    expect(m.versions, containsAll(<String>['Client: CS 1.6', 'Client: CS 1.5', 'Client: Beta 6.1', '1.1.1.0 (P46)']));
    expect(m.versions.any((v) => v.toLowerCase().contains('rehldswon')), isFalse);
    m.setFilters(version: 'Client: Beta 6.1');
    expect(m.view.map((r) => r.rec.host), <String>['192.168.0.101']);
    m.setFilters(version: '1.1.1.0 (P46)');
    expect(m.view.length, 2);
    m.setFilters(version: '');
    expect(m.view.length, 2);

    // Server list Version column always shows the announced version, appending (WON/Steam) only on crossplay, never reHLDSWON
    expect(listVersionFor(rec), '1.1.1.0 (WON/Steam)');
    expect(listVersionFor(rec).toLowerCase(), isNot(contains('rehldswon')));
    expect(listVersionFor(vanilla), '1.1.1.0');
    const wonOnly = ServerRecord(
      name: 'Berlin CS 1.3',
      game: wonName,
      players: 0,
      max: 16,
      map: 'de_dust',
      pingMs: 10,
      host: '192.168.0.101',
      port: 27098,
      folder: 'cstrike',
      proto: 45,
      version: '1.1.0.8 (reHLDSWON) (P45)',
      rehldsWon: RehldsWonInfo(engineVersion: '1.0', protocols: <int>[45]),
    );
    expect(listVersionFor(wonOnly), '1.1.0.8');
    expect(listVersionFor(wonOnly).toLowerCase(), isNot(contains('rehldswon')));
    const noEngineCross = ServerRecord(
      name: 'No Engine Crossplay',
      game: wonName,
      players: 0,
      max: 16,
      map: 'de_dust2',
      pingMs: 10,
      host: '192.168.0.101',
      port: 27099,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: RehldsWonInfo(protocols: [48, 46]),
    );
    expect(listVersionFor(noEngineCross), '1.1.1.0 (WON/Steam)');
    // Defensive guard: never show literal "P0 (WON/Steam)" for a proto=0 crossplay record
    const p0Cross = ServerRecord(
      name: 'P0 Crossplay Fallback',
      game: 'Counter-Strike 1.6',
      players: 0,
      max: 16,
      map: 'de_dust2',
      pingMs: 1,
      host: '127.0.0.1',
      port: 27101,
      folder: 'cstrike',
      proto: 0,
      version: 'P0 (reHLDSWON)',
      rehldsWon: RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46]),
    );
    expect(listVersionFor(p0Cross), 'WON/Steam');
    expect(listVersionFor(p0Cross.copyWith(version: 'P0')), 'WON/Steam');
    // Redundant Mode matching sv_won_baseversion is hidden while real gameplay modes stay visible
    expect(
      listModeFor(rec.copyWith(mode: 'Counter-Strike 1.3')),
      '',
    );
    expect(
      listModeFor(rec.copyWith(mode: 'GunGame')),
      'GunGame',
    );

    final ui = UiSettings(m.settings)
      ..setInfo(false)
      ..setRcon(false);
    await pumpApp(t, m, ui: ui);
    t.view.physicalSize = const Size(1280, 744);
    await t.pump();

    expect(find.text('1.1.1.0 (WON/Steam)'), findsOneWidget);
    expect(find.textContaining('reHLDSWON'), findsNothing);
    expect(find.text('Counter-Strike 1.3'), findsOneWidget);

    // Open Server info and confirm server engine Version + compressed Clients + AddOns (without reHLDSWON)
    final name = find.byWidgetPredicate((w) => w is ServerName && w.raw == rec.name);
    await t.tap(name, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Server info...'));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();

    final win = find.byKey(const ValueKey<String>('info-window'));
    expect(win, findsOneWidget);
    expect(find.descendant(of: win, matching: find.text('Clients:')), findsOneWidget);
    expect(find.descendant(of: win, matching: find.text('CS 1.0-1.6, Beta 7.0-7.1, 6.1, 5.2')), findsOneWidget);
    expect(find.descendant(of: win, matching: find.text('reHLDSWON 1.0, 1.1.1.0 (WON/Steam)')), findsOneWidget);
    expect(find.descendant(of: win, matching: find.text('FastDL-WON')), findsOneWidget);
  });

  test('LAN search runs reHLDSWON follow-up on GoldSrc rows and populates Game base version and server Version', () async {
    const lanRec = ServerRecord(
      name: 'Berlin Test | HLDM 1.1.1.0 | All Versions',
      game: 'Half-Life (Steam)',
      players: 4,
      max: 16,
      map: 'rapidcore',
      pingMs: 10,
      host: '192.168.0.101',
      port: 27118,
      folder: 'valve',
      proto: 48,
      mode: 'Half-Life (HL 1.1.1.0)',
      version: '1.1.2.x (P48)',
    );
    const rw = RehldsWonInfo(
      engineVersion: '1.0 (0f14294)',
      protocols: [48, 46, 45, 40],
      clients: ['steam', '1.1.1.0', '1.0.1.6'],
      baseVersion: 'Half-Life (HL 1.1.1.0)',
    );
    final net = FakeNet(
      lan: const <ServerRecord>[lanRec],
      answers: const <String, ServerRecord>{'192.168.0.101:27118': lanRec},
      rehldsWon: const <String, RehldsWonInfo>{'192.168.0.101:27118': rw},
    );
    final m = model(net: net);
    await m.searchLan();
    expect(m.lan.rows.length, 1);
    final row = m.lan.rows.single;
    expect(row.rec.rehldsWon, rw);
    expect(listVersionFor(row.rec), '1.1.2.x (WON/Steam)');
    expect(listVersionFor(row.rec).toLowerCase(), isNot(contains('rehldswon')));
    expect(listModeFor(row.rec), '');
    expect(m.gameCellOf(row), 'Half-Life (HL 1.1.1.0)');

    // LAN follow-up upgrades proto=0 / P0 rows using recovered protocol from rw.protocols
    const p0LanRec = ServerRecord(
      name: 'Local Crossplay P0',
      game: 'Counter-Strike 1.6',
      players: 2,
      max: 16,
      map: 'de_dust2',
      pingMs: 1,
      host: '127.0.0.1',
      port: 27101,
      folder: 'cstrike',
      proto: 0,
      version: 'P0',
    );
    final p0Net = FakeNet(
      lan: const <ServerRecord>[p0LanRec],
      answers: const <String, ServerRecord>{'127.0.0.1:27101': p0LanRec},
      rehldsWon: const <String, RehldsWonInfo>{'127.0.0.1:27101': crossWon},
    );
    final m2 = model(net: p0Net);
    await m2.searchLan();
    final row2 = m2.lan.rows.single;
    expect(row2.rec.proto, 48);
    expect(row2.rec.version, '1.1.2.x (reHLDSWON) (P48)');
    expect(listVersionFor(row2.rec), '1.1.2.x (WON/Steam)');
  });

  test('JoinController.compatibleClients lists local matching clients and connectWithEntry passes +setinfo _gd', () async {
    const wonName = 'Half-Life (WON)';
    final m = model();
    final launcher = _CapLauncher();
    const eSteam = JoinEntry(
      id: 'steam16',
      title: 'Counter-Strike 1.6',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'counterstrike16',
      launchOptions: '-game cstrike',
    );
    const eWon15 = JoinEntry(
      id: 'won15',
      title: 'Counter-Strike 1.5',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrike',
    );
    const eBeta61 = JoinEntry(
      id: 'beta61',
      title: 'CS Beta 6.1',
      exe: r'C:\Games\HL1016\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
      launchOptions: '-game cstrk61',
    );
    const eHlDup1 = JoinEntry(
      id: 'hl1110_a',
      title: 'Half-Life 1.1.1.0',
      note: 'WON 1.1.1.0',
      exe: r'C:\Games\HL_Clean\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    const eHlDup2 = JoinEntry(
      id: 'hl1110_b',
      title: 'Half-Life 1.1.1.0',
      note: 'WON 1.1.1.0',
      exe: r'C:\Games\HL_MultiMod\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
    );
    const eDod = JoinEntry(
      id: 'dod',
      title: 'Day of Defeat (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'dod_13',
    );
    const eBeta20 = JoinEntry(
      id: 'beta20',
      title: 'Counter-Strike Beta 2.0',
      note: 'WON 1.0.1.6',
      exe: r'C:\Games\CSBeta20\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
    );
    final jc = JoinController(
      model: m,
      ui: _NoUi(),
      launcher: launcher,
      store: _MemStore(),
      entries: const [eDod, eBeta20, eHlDup1, eHlDup2, eSteam, eWon15, eBeta61],
    );
    final row = ListRow(
      const ServerRecord(
        name: 'Berlin CS 1.5 Crossplay',
        game: wonName,
        players: 2,
        max: 16,
        map: 'de_dust2',
        pingMs: 10,
        host: '192.168.0.101',
        port: 27115,
        folder: 'cstrike',
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: crossWon,
      ),
      query: const Endpoint('192.168.0.101', 27115),
    );

    final compat = jc.compatibleClients(row);
    final labels = compat.map((x) => x.$2).toList();
    // Dedicated CS clients come first without redundant "Join with " prefix; DoD and Beta 2.0 are excluded;
    // duplicate Half-Life 1.1.1.0 installs are disambiguated by their folder name.
    expect(labels, containsAll(<String>['Counter-Strike 1.6', 'Counter-Strike 1.5', 'CS Beta 6.1', 'Half-Life 1.1.1.0 [HL_Clean]', 'Half-Life 1.1.1.0 [HL_MultiMod]']));
    expect(labels.any((l) => l.startsWith('Join with ')), isFalse);
    expect(labels.any((l) => l.contains('Day of Defeat')), isFalse);
    expect(labels.any((l) => l.contains('Beta 2.0')), isFalse);
    expect(labels.indexOf('Counter-Strike 1.6'), lessThan(labels.indexOf('Half-Life 1.1.1.0 [HL_Clean]')));

    final out = await jc.connectWithEntry(row, eBeta61);
    expect(out.kind, 'started');
    expect(launcher.started.single.args, <String>['-game', 'cstrk61', '+setinfo', '_gd', 'cstrk61', '+connect', '192.168.0.101:27115']);
    jc.dispose();
  });

  test('Join with Steam CS 1.6 on a CS 1.3 (cstrk13) server preserves manual launch options and never opens Steam join dialog', () async {
    const wonName = 'Half-Life (WON)';
    final m = model();
    final launcher = _CapLauncher();
    const eHlSteam = JoinEntry(
      id: 'hlsteam',
      title: 'Half-Life (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      steamAppId: 70,
      useSteam: true,
    );
    // Exe-less Steam CS 1.6 stub with manual launch options set by user
    const eCs16Stub = JoinEntry(
      id: 'cs16stub',
      title: 'Counter-Strike 1.6',
      exe: '',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      useSteam: true,
      launchOptions: '-noforcemaccel -console -w 1024',
    );
    final jc = JoinController(
      model: m,
      ui: _NoUi(),
      launcher: launcher,
      store: _MemStore(),
      entries: const [eHlSteam, eCs16Stub],
    );
    final cs13Row = ListRow(
      const ServerRecord(
        name: 'Berlin Test | CS 1.3 | Crossplay',
        game: wonName,
        players: 2,
        max: 16,
        map: 'de_dust',
        pingMs: 8,
        host: '192.168.0.101',
        port: 27113,
        folder: 'cstrk13',
        proto: 45,
        version: '1.1.2.7/Stdio (reHLDSWON)',
        rehldsWon: RehldsWonInfo(
          engineVersion: '1.0',
          protocols: [48, 46, 45],
          clients: ['cs16', 'cs13'],
        ),
      ),
      query: const Endpoint('192.168.0.101', 27113),
    );

    final out = await jc.connectWithEntry(cs13Row, eCs16Stub);
    expect(out.kind, 'started');
    expect(launcher.opened, isEmpty);
    expect(launcher.started.single.file, r'C:\Steam\steamapps\common\Half-Life\hl.exe');
    expect(
      launcher.started.single.args,
      <String>['-game', 'cstrike', '-noforcemaccel', '-console', '-w', '1024', '+setinfo', '_gd', 'cstrike', '+connect', '192.168.0.101:27113'],
    );
    jc.dispose();
  });

  test('Connect on WON crossplay server opens Choose a version with WON CS 1.5 and Steam CS 1.6 and launches Steam CS 1.6 via hl.exe', () async {
    const wonName = 'Half-Life (WON)';
    final m = model();
    final launcher = _CapLauncher();
    final ui = _NoUi();
    const eWon15 = JoinEntry(
      id: 'won15',
      title: 'Counter-Strike 1.5',
      exe: r'C:\Games\HL1110\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.1.1.0',
      launchOptions: '-game cstrike',
    );
    const eCs16Stub = JoinEntry(
      id: 'cs16stub',
      title: 'Counter-Strike 1.6',
      exe: '',
      gameKey: 'counterstrike16',
      steamAppId: 10,
      useSteam: true,
      launchOptions: '-noforcemaccel',
    );
    const eHlSteam = JoinEntry(
      id: 'hlsteam',
      title: 'Half-Life (Steam)',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'halflife_steam',
      steamAppId: 70,
      useSteam: true,
    );
    const eDod = JoinEntry(
      id: 'dod',
      title: 'Day of Defeat',
      exe: r'C:\Steam\steamapps\common\Half-Life\hl.exe',
      gameKey: 'dod_13',
      steamAppId: 30,
    );
    const eTfc = JoinEntry(
      id: 'tfc',
      title: 'Team Fortress Classic',
      exe: '',
      gameKey: 'tfc',
      steamAppId: 20,
    );
    const eCz = JoinEntry(
      id: 'cz',
      title: 'Condition Zero',
      exe: '',
      gameKey: 'cs_cz',
      steamAppId: 80,
    );

    // Pre-existing non-crossplay WON pick must not bypass the crossplay picker.
    m.settings.set('join.pick.$wonName', eWon15.id);

    final jc = JoinController(
      model: m,
      ui: ui,
      launcher: launcher,
      store: _MemStore(),
      entries: const [eDod, eTfc, eCz, eHlSteam, eWon15, eCs16Stub],
    );
    addTearDown(jc.dispose);

    final crossRow = ListRow(
      const ServerRecord(
        name: 'Berlin CS 1.5 Crossplay',
        game: wonName,
        players: 4,
        max: 20,
        map: 'de_dust2',
        pingMs: 12,
        host: '198.51.100.10',
        port: 27020,
        folder: 'cstrike',
        proto: 46,
        version: '1.1.1.0 (reHLDSWON) (P46)',
        rehldsWon: RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46]),
      ),
      query: const Endpoint('198.51.100.10', 27020),
    );

    ui.onChoose = (game, rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.id == eCs16Stub.id), false);
    final out = await jc.connect(crossRow, force: true);
    expect(out.kind, 'started');
    expect(ui.choices.length, 1);
    final offeredIds = ui.choices.single.$2.whereType<JoinEntry>().map((e) => e.id).toList();
    expect(offeredIds, <String>[eWon15.id, eCs16Stub.id, eHlSteam.id]);
    expect(launcher.opened, isEmpty);
    expect(launcher.started.single.file, r'C:\Steam\steamapps\common\Half-Life\hl.exe');
    expect(
      launcher.started.single.args,
      <String>['-noforcemaccel', '-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '198.51.100.10:27020'],
    );

    // Non-crossplay WON server still connects directly with WON CS 1.5 without prompting for Steam.
    final vanillaRow = ListRow(
      const ServerRecord(
        name: 'Vanilla CS 1.5',
        game: wonName,
        players: 4,
        max: 16,
        map: 'cs_italy',
        pingMs: 25,
        host: '198.51.100.10',
        port: 27015,
        folder: 'cstrike',
        proto: 46,
        version: '1.1.1.0 (P46)',
      ),
      query: const Endpoint('198.51.100.10', 27015),
    );
    ui.choices.clear();
    launcher.started.clear();
    final vanillaOut = await jc.connect(vanillaRow, force: true);
    expect(vanillaOut.kind, 'started');
    expect(ui.choices, isEmpty);
    expect(launcher.started.single.file, eWon15.exe);
    expect(launcher.started.single.args, <String>['-game', 'cstrike', '+connect', '198.51.100.10:27015']);
  });

  test('JoinController uses dirExists to resolve CS Beta local cstrike folder and ranks explicit -game over bare hl.exe', () async {
    const wonName = 'Half-Life (WON)';
    final m = model();
    final launcher = _CapLauncher();
    const bareBeta61 = JoinEntry(
      id: 'bare-b61',
      title: 'Half-Life (Steam)',
      exe: r'C:\Games\cs-beta-6.1\hl.exe',
      gameKey: 'halflife_steam',
      goldVersion: '1.0.1.6',
      launchOptions: '-console',
    );
    const explicitBeta61 = JoinEntry(
      id: 'cstrike-b61',
      title: 'Counter-Strike Beta 6.1',
      exe: r'C:\Games\cs-beta-6.1\hl.exe',
      gameKey: 'halflife_won',
      goldVersion: '1.0.1.6',
      launchOptions: '-game cstrike -console',
    );
    final jc = JoinController(
      model: m,
      ui: _NoUi(),
      launcher: launcher,
      store: _MemStore(),
      entries: const [bareBeta61, explicitBeta61],
      dirExists: (p) => p.toLowerCase() == r'c:\games\cs-beta-6.1\cstrike',
    );
    addTearDown(jc.dispose);

    final beta61Row = ListRow(
      const ServerRecord(
        name: 'CS Beta 6.1 Crossplay',
        game: wonName,
        players: 2,
        max: 16,
        map: 'cs_mansion',
        pingMs: 12,
        host: '192.168.0.101',
        port: 27114,
        folder: 'cstrk61',
        proto: 40,
        version: '1.0.1.6 (reHLDSWON) (P40)',
        rehldsWon: RehldsWonInfo(engineVersion: '1.0', protocols: [48, 40], clients: ['cs16', 'b61']),
      ),
      query: const Endpoint('192.168.0.101', 27114),
    );

    final compat = jc.compatibleClients(beta61Row);
    expect(compat.first.$1.id, explicitBeta61.id);

    // Even if bareBeta61 is launched directly via Join with, dirExists resolves cstrike\ on disk
    // and produces -game cstrike +setinfo _gd cstrike (never -game cstrk61).
    final outBare = await jc.connectWithEntry(beta61Row, bareBeta61);
    expect(outBare.kind, 'started');
    expect(
      launcher.started.single.args,
      <String>['-console', '-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '192.168.0.101:27114'],
    );
  });
}
