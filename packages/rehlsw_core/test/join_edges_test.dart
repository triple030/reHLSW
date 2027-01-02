// Join argument edges the goldens left open (mutation checks: these mutations survived).
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

final Catalog _cat = Catalog.build(DirCatalogFiles('../../data'));

Catalog _withDefault(String def) => Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - t.yml\n',
      'games/t.yml': 'games:\n  tgame:\n    title: T Game\n    query:\n      family: q3\n    join:\n      template: TT\n'
          'join-templates:\n  games:\n    TT:\n      name: TT\n      type: Parameter\n      file: t.exe\n      connect: [+connect, <CONNECTADDRPORT>]\n'
          '      default: "$def"\n',
    }));

void main() {
  test('08 G18: the template default parameters a new entry starts with: none when over 200 characters', () {
    final ok = _withDefault('+set r_mode 4');
    expect(JoinTemplates(ok).defaultOptions(ok.byKey('tgame')), '+set r_mode 4');
    final long = _withDefault('+set x ${'y' * 200}');
    expect(JoinTemplates(long).defaultOptions(long.byKey('tgame')), '');
  });

  test('07 J1: a switch and its value are two arguments in every template (Cube -x scripts are one by design)', () {
    final t = JoinTemplates(_cat);
    final glued = <String>[];
    for (final d in _cat.games) {
      for (final a in t.build(d, '1.2.3.4', 27015) ?? const <String>[]) {
        if (RegExp(r'^[-+][A-Za-z_]+ \S').hasMatch(a) && !a.startsWith('-x')) glued.add('${d.key}: "$a"');
      }
    }
    expect(glued, isEmpty);
  });

  test('07 J1, J2: OpenTTD joins an address and an invite code with -n and the value as two arguments', () {
    final t = JoinTemplates(_cat);
    final d = _cat.byKey('openttd');
    expect(t.build(d, '1.2.3.4', 3979), ['-n', '1.2.3.4:3979']);
    expect(t.buildInvite(d, '+abc123'), ['-n', '+abc123']);
  });

  test('07 J3: every Quake engine family (q3, q2, qw, d3) gets +set password before the arguments', () {
    for (final key in const ['quake3', 'quake2', 'quakeworld', 'doom3']) {
      final d = _cat.byKey(key)!;
      expect(withPassword(d, ['+connect', '1.2.3.4:27500'], 'pw'), ['+set', 'password', 'pw', '+connect', '1.2.3.4:27500'], reason: '$key (${d.family})');
    }
    final hl = _cat.byKey('halflife_won')!;
    expect(withPassword(hl, ['+connect', '1.2.3.4:27015'], 'pw'), ['+password', 'pw', '+connect', '1.2.3.4:27015']);
  });

  test('07 J3: a ; password is rejected cleanly instead of silently mutated or executing a second command', () {
    final d = _cat.byKey('quake3')!;
    expect(withPassword(d, ['+connect', 'a:1'], 'p;quit'), ['+connect', 'a:1']);
    expect(withPassword(d, ['+connect', 'a:1'], ';;'), ['+connect', 'a:1']);
    final cod4 = _cat.byKey('callofduty4')!;
    final t = JoinTemplates(_cat);
    expect(joinArgsFor(t, cod4, '1.2.3.4', 28960, password: 'p;quit'), ['+connect', '1.2.3.4:28960']);
    expect(joinArgsFor(t, cod4, '1.2.3.4', 28960, password: 'secret'), ['+set', 'password', 'secret', '+connect', '1.2.3.4:28960']);
  });

  test('07 J1: a password outside letters, digits, _ and - never reaches the game file arguments or a steam link', () {
    final hl = _cat.byKey('halflife_won')!;
    final q3 = _cat.byKey('quake3')!;
    for (final pw in const ['a;quit', 'a b', 'a"b', r'a\b', '']) {
      expect(gameJoinArgs(hl, '1.2.3.4', 27015, pw: pw).join(' '), isNot(contains('password')), reason: pw);
      expect(gameJoinArgs(q3, '1.2.3.4', 27960, pw: pw).join(' '), isNot(contains('password')), reason: pw);
      expect(steamUrlByTitle('Counter-Strike 2', '1.2.3.4', 27015, password: pw), 'steam://connect/1.2.3.4:27015', reason: pw);
    }
    // GoldSrc takes +password (J1: a live HLDS refuses _pw)
    expect(gameJoinArgs(hl, '1.2.3.4', 27015, pw: 'ok_pw-1').join(' '), '+password ok_pw-1 +connect 1.2.3.4:27015');
    expect(steamUrlByTitle('Counter-Strike 2', '1.2.3.4', 27015, password: 'ok_pw-1'), 'steam://connect/1.2.3.4:27015/ok_pw-1');
  });

  test('07 J15: a host name goes into a command line only up to 253 characters', () {
    final label = 'a' * 63;
    final ok = [label, label, label, 'a' * 61].join('.'); // 253
    final long = [label, label, label, 'a' * 62].join('.'); // 254
    expect(ok.length, 253);
    expect(safeJoinHost(ok), isTrue);
    expect(safeJoinHost(long), isFalse);
    expect(safeJoinAddress(ok, 27015), isTrue);
    expect(safeJoinAddress(ok, 0), isFalse);
    expect(safeJoinAddress(ok, 65536), isFalse);
  });

  test('JoinTemplates.keyFor and isBaseFolder cache per catalog generation and stay fast on 50k rows', () {
    final t = JoinTemplates(_cat);
    final ark = _cat.byKey('ark_evolved') ?? _cat.byKey('rust')!;
    final q3 = _cat.byKey('quake3')!;
    expect(t.keyFor(q3).$1, isNotEmpty);
    expect(t.isBaseFolder(q3, 'baseq3'), isTrue);
    expect(t.isBaseFolder(q3, 'cpma'), isFalse);
    if (ark.folders != null && ark.folders!.isNotEmpty) {
      expect(t.isBaseFolder(ark, ark.folders!.first), isTrue);
    }

    final sw = Stopwatch()..start();
    for (var i = 0; i < 50000; i++) {
      t.keyFor(ark);
      t.isBaseFolder(ark, 'ark_survival_evolved');
    }
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(500), reason: '50k cached keyFor/isBaseFolder calls must not freeze');

    // Reloading the catalog invalidates the template lookup cache.
    final cat = _withDefault('+set r_mode 4');
    final jt = JoinTemplates(cat);
    expect(jt.keyFor(cat.byKey('tgame')).$1, 'TT');
    cat.reload(Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - t.yml\n',
      'games/t.yml': 'games:\n  tgame:\n    title: T Game\n    query:\n      family: q3\n    join:\n      template: TT2\n'
          'join-templates:\n  games:\n    TT2:\n      name: TT2\n      type: Parameter\n      file: t2.exe\n      connect: [+connect, <CONNECTADDRPORT>]\n',
    })));
    expect(jt.keyFor(cat.byKey('tgame')).$1, 'TT2');
  });

  test('joinArgsFor honors custom connectArgs for IPv6 hosts', () {
    final t = JoinTemplates(_cat);
    final q3 = _cat.byKey('quake3')!;
    expect(
      joinArgsFor(t, q3, '2001:db8::1', 27960, connectArgs: '-connect <ADDRPORT> +set password <PASSWORD>', password: 'secret'),
      ['-connect', '[2001:db8::1]:27960', '+set', 'password', 'secret'],
    );
    expect(
      joinArgsFor(t, q3, '::1', 27960, connectArgs: '+connect <ADDRPORT>'),
      ['+connect', '[::1]:27960'],
    );
  });

  test('JoinFlow returns clear DNS error instead of spawning duplicate hl.exe on GoldSrc warm-join DNS failure', () async {
    final started = <LaunchSpec>[];
    final opened = <String>[];
    final launcher = _RecLauncher(started, opened);
    final store = _MemProtectedStore();
    final flow = JoinFlow(
      catalog: _cat,
      clock: FakeClock(),
      ui: _CancelJoinUi(),
      launcher: launcher,
      passwords: SavedPasswords(store),
      settings: {},
      history: History(),
      log: JoinLog(),
      entries: const [
        JoinEntry(
          id: 'hl-steam',
          title: 'Counter-Strike 1.6',
          exe: r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe',
          launchOptions: '-game cstrike',
          gameKey: 'counterstrike16',
          steamAppId: 10,
        ),
      ],
      runningProcesses: () => {'hl.exe'},
      resolve: (host, timeoutMs) async => null,
    );
    final out = await flow.connect(
      const JoinRow(host: 'unresolvable.example.invalid', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
      asked: true,
    );
    expect(out.kind, 'failed');
    expect(out.detail, 'Could not resolve server address for Steam connect.');
    expect(started, isEmpty, reason: 'must not spawn a second hl.exe when already running');
    expect(opened, isEmpty);
  });

  test('CoD4 and CoDWW accept validated mods/<segment> launch args and reject traversal or other games', () {
    final t = JoinTemplates(_cat);
    final cod4 = _cat.byKey('callofduty4')!;
    final codww = _cat.byKey('callofduty_waw')!;

    expect(t.modArgs(cod4, 'mods/pml220'), ['+set', 'fs_game', 'mods/pml220']);
    expect(
      t.build(cod4, '198.51.100.10', 28960, mod: 'Mods/pakproness_v14'),
      ['+set', 'fs_game', 'Mods/pakproness_v14', '+connect', '198.51.100.10:28960'],
    );
    expect(t.modArgs(cod4, 'mods/open_warfare_1.45'), ['+set', 'fs_game', 'mods/open_warfare_1.45']);
    final maxSeg = 'mods/${'a' * 48}';
    expect(t.modArgs(cod4, maxSeg), ['+set', 'fs_game', maxSeg]);
    expect(
      t.build(codww, '198.51.100.11', 28960, mod: 'Mods/custom_zm'),
      ['+set', 'fs_game', 'Mods/custom_zm', '+connect', '198.51.100.11:28960'],
    );

    const badMods = <String>[
      'mods/../evil',
      'mods/a..b',
      'mods/..',
      'mods/foo.',
      'mods/.hidden',
      'mods/a/b',
      '/mods/pml220',
      r'mods\pml220',
      'mods/pml220;quit',
      'mods/pml220 +quit',
      'mods/-bad',
      'mods/+bad',
      'mods/',
    ];
    for (final bad in [...badMods, 'mods/${'a' * 49}']) {
      expect(t.modArgs(cod4, bad), isEmpty, reason: 'cod4 modArgs must reject $bad');
      expect(t.build(cod4, '198.51.100.10', 28960, mod: bad), ['+connect', '198.51.100.10:28960'], reason: 'cod4 build must reject $bad');
      expect(t.modArgs(codww, bad), isEmpty, reason: 'codww modArgs must reject $bad');
    }

    for (final key in const ['halflife_steam', 'cs_source', 'quake3', 'callofduty2']) {
      final d = _cat.byKey(key)!;
      expect(t.modArgs(d, 'mods/pml220'), isEmpty, reason: '$key must not accept mods/ path');
      expect(t.build(d, '198.51.100.10', 27960, mod: 'mods/pml220'), isNot(contains('mods/pml220')), reason: '$key build');
    }

    expect(t.modNameFor(cod4, 'mods/pml220'), 'ProMod LIVE 2.20');
    expect(t.modNameFor(cod4, 'mods/promodlive211'), 'ProMod LIVE 2.11');
    expect(t.modNameFor(cod4, 'mods/promodlive216'), 'ProMod LIVE 2.16');
    expect(t.modNameFor(cod4, 'mods/promodlive217'), 'ProMod LIVE 2.17');
    expect(t.modNameFor(cod4, 'mods/promodlive220'), 'ProMod LIVE 2.20');
    expect(t.modNameFor(cod4, 'mods/fps_promod_288'), 'FPS ProMod 2.88');
    expect(t.modNameFor(cod4, 'mods/fps_promod_295'), 'FPS ProMod 2.95');
    expect(t.modNameFor(cod4, 'mods/mp_bots'), 'Bot Warfare');
    expect(t.modNameFor(cod4, 'mods/open_warfare_1_45'), 'OpenWarfare 1.45');
    expect(t.modNameFor(cod4, 'mods/promod'), 'ProMod');
    expect(t.modNameFor(cod4, 'Mods/pakproness_v14'), 'pakproness_v14');
    expect(t.modNameFor(cod4, 'mods/xi_mw2_old'), 'xi_mw2_old');
    expect(t.modNameFor(codww, 'Mods/custom_zm'), 'custom_zm');

    // Bare mod names without mods/ prefix must be rejected for CoD4 and CoDWW (crash FS_ValidateFsGame).
    for (final bare in const ['promod', 'pam4', 'pml220', 'modwarfare']) {
      expect(t.modArgs(cod4, bare), isEmpty, reason: 'cod4 must reject bare $bare');
      expect(t.build(cod4, '198.51.100.10', 28960, mod: bare), ['+connect', '198.51.100.10:28960']);
      expect(t.modArgs(codww, bare), isEmpty, reason: 'codww must reject bare $bare');
    }
    final cod4Entry = const JoinEntry(id: 'c4', title: 'Call of Duty 4', exe: r'C:\Games\CoD4\iw3mp.exe', gameKey: 'callofduty4', direct: true);
    expect(startExample(t, cod4, cod4Entry), '+set fs_game <MOD> +set password <PASSWORD> +connect 192.168.1.10:27015');
  });

  test('CoD intro default uses +set com_introPlayed 1 and migrates legacy +com_introPlayed 1 tokens safely', () {
    final t = JoinTemplates(_cat);
    for (final key in const ['callofduty2', 'callofduty4', 'callofduty_waw']) {
      expect(t.defaultOptions(_cat.byKey(key)), '+set com_introPlayed 1', reason: key);
    }
    final fs = MemLibFs();
    final lib = Library(fs, '/lib');
    final e1 = LibraryEntry(id: '11111111-1111-1111-1111-111111111111')
      ..gameKey = 'callofduty4'
      ..title = 'Call of Duty 4'
      ..launchOptions = '+com_introPlayed 1';
    final e2 = LibraryEntry(id: '22222222-2222-2222-2222-222222222222')
      ..gameKey = 'callofduty4'
      ..title = 'Call of Duty 4 Custom'
      ..launchOptions = '+com_introPlayed 1 +set cg_drawlagometer 1 +set r_fullscreen 0';
    final e3 = LibraryEntry(id: '33333333-3333-3333-3333-333333333333')
      ..gameKey = 'callofduty4'
      ..title = 'Call of Duty 4 Explicit 0'
      ..launchOptions = '+com_introPlayed 1 +set com_introPlayed 0 +set name "+com_introPlayed 1"';
    final e4 = LibraryEntry(id: '44444444-4444-4444-4444-444444444444')
      ..gameKey = 'callofduty4'
      ..title = 'Call of Duty 4 Bare 0'
      ..launchOptions = '+com_introPlayed 0 +com_introPlayed 10';
    final e5 = LibraryEntry(id: '55555555-5555-5555-5555-555555555555')
      ..gameKey = 'rtcw'
      ..title = 'Return to Castle Wolfenstein'
      ..launchOptions = '+com_introPlayed 1';
    lib.entries.addAll([e1, e2, e3, e4, e5]);
    lib.save();
    final reloaded = Library(fs, '/lib')..load();
    expect(reloaded.byId(e1.id)!.launchOptions, '+set com_introPlayed 1');
    expect(reloaded.byId(e2.id)!.launchOptions, '+set com_introPlayed 1 +set cg_drawlagometer 1 +set r_fullscreen 0');
    expect(reloaded.byId(e3.id)!.launchOptions, '+set com_introPlayed 0 +set name "+com_introPlayed 1"');
    expect(reloaded.byId(e4.id)!.launchOptions, '+com_introPlayed 0 +com_introPlayed 10');
    expect(reloaded.byId(e5.id)!.launchOptions, '+com_introPlayed 1', reason: 'non-CoD games untouched');
    // Idempotent on second migration.
    expect(Library.migrateCodIntroOption(reloaded.byId(e2.id)!.launchOptions), reloaded.byId(e2.id)!.launchOptions);
    // GameOptions.setParam also strips legacy bare +com_introPlayed 1 cleanly when toggling Skip intro video.
    const skipIntro = TemplateParam('Skip intro video', ['+set', 'com_introPlayed', '1'], '', '');
    expect(
      GameOptions.setParam(skipIntro, '+com_introPlayed 1 +set r_vsync 0', true),
      '+set r_vsync 0 +set com_introPlayed 1',
    );
  });

  test('reconciles persistent +set fs_game across launchSpec and Steam joins without lingering mods', () {
    final t = JoinTemplates(_cat);
    final cod4 = _cat.byKey('callofduty4')!;
    const entryWithMod = JoinEntry(
      id: 'c4m',
      title: 'Call of Duty 4',
      exe: r'C:\Games\CoD4\iw3mp.exe',
      gameKey: 'callofduty4',
      launchOptions: '+set com_introPlayed 1 +set fs_game mods/oldmod +set r_vsync 0',
      steamAppId: 7940,
      useSteam: true,
    );
    // Joining a vanilla server strips stale +set fs_game from launchOptions.
    final vanillaArgs = joinArgsFor(t, cod4, '198.51.100.10', 28960);
    final directVanilla = launchSpec(entryWithMod, vanillaArgs, windows: true);
    expect(directVanilla.args, ['+set', 'com_introPlayed', '1', '+set', 'r_vsync', '0', '+connect', '198.51.100.10:28960']);
    // Joining a modded server emits only the server's validated +set fs_game.
    final modArgs = joinArgsFor(t, cod4, '198.51.100.10', 28960, mod: 'mods/pml220');
    final directMod = launchSpec(entryWithMod, modArgs, windows: true);
    expect(directMod.args, ['+set', 'com_introPlayed', '1', '+set', 'r_vsync', '0', '+set', 'fs_game', 'mods/pml220', '+connect', '198.51.100.10:28960']);
    // Steam -applaunch join also strips stale +set fs_game.
    final steamPlan = planStart(
      entryWithMod,
      def: cod4,
      join: JoinTarget(modArgs, ipv4: '198.51.100.10', port: 28960, game: cod4.name),
      windows: true,
      steamClientExe: r'C:\Steam\steam.exe',
    );
    expect(steamPlan.canStart, isTrue);
    expect(steamPlan.steamArgs.where((a) => a.toLowerCase() == 'fs_game').length, 1);
    expect(steamPlan.steamArgs, contains('mods/pml220'));
    expect(steamPlan.steamArgs, isNot(contains('mods/oldmod')));
    // Plain launch (no server join) keeps user's +set fs_game intact.
    final plainLaunch = launchSpec(entryWithMod, null, windows: true);
    expect(plainLaunch.args, contains('mods/oldmod'));
  });

  test('enforces Stock CoD4 31-command and 1023-byte limits vs CoD4X 4096-byte budget', () {
    final cod4 = _cat.byKey('callofduty4')!;
    // 31 commands ok, 32 commands rejected.
    final ok31 = <String>[for (var i = 0; i < 31; i++) '+cmd$i'];
    expect(cod4CommandLineError(ok31), isNull);
    final tooMany32 = <String>[for (var i = 0; i < 32; i++) '+cmd$i'];
    expect(cod4CommandLineError(tooMany32), contains('31'));
    // 1024 bytes fails Stock 1.7, passes CoD4X (<= 4096 bytes), 4097 bytes fails CoD4X.
    final long1200 = <String>['+set', 'foo', 'a' * 1200, '+connect', '198.51.100.10:28960'];
    expect(cod4CommandLineError(long1200, isCod4x: false), contains('1023'));
    expect(cod4CommandLineError(long1200, isCod4x: true), isNull);
    final long4200 = <String>['+set', 'foo', 'a' * 4200, '+connect', '198.51.100.10:28960'];
    expect(cod4CommandLineError(long4200, isCod4x: true), contains('4096'));
    // planStart rejects over-budget Stock CoD4 command line instead of silently truncating +connect.
    final bloatedEntry = JoinEntry(
      id: 'c4big',
      title: 'Call of Duty 4',
      exe: r'C:\Games\CoD4\iw3mp.exe',
      gameKey: 'callofduty4',
      launchOptions: '+set filler ${'x' * 1020}',
      direct: true,
    );
    final plan = planStart(
      bloatedEntry,
      def: cod4,
      join: JoinTarget(const ['+connect', '198.51.100.10:28960'], ipv4: '198.51.100.10', port: 28960, game: cod4.name),
      windows: true,
    );
    expect(plan.canStart, isFalse);
    expect(plan.reason, contains('1023'));
  });

  test('GameOptions.setParam deduplicates 3-token +set dvars case-insensitively and CoD4 options have zero C-traps', () {
    final t = JoinTemplates(_cat);
    final cod4 = _cat.byKey('callofduty4')!;
    final params = GameOptions.paramsOf(t, cod4);
    final names = [for (final p in params) p.name];
    final joinedVals = [for (final p in params) p.values.join(' ').toLowerCase()].join('\n');
    expect(names, containsAll(<String>[
      'Skip intro video',
      'Skip splash screen (CoD4X)',
      'Enable console',
      'Show FPS (Simple)',
      'Show FPS (Ranges)',
      'Show FPS (Verbose)',
      'Show lagometer',
      'Windowed mode',
      'Fullscreen mode',
      'Disable V-Sync',
      'Raw mouse input (CoD4X)',
      'Lower priority when minimized',
      'External console (CoD4X)',
      'Disable server downloads',
      'Disable HTTP FastDL',
      'Run autoexec.cfg',
    ]));
    for (final trap in const ['allowdupe', '+safe', 'r_noborder', 'm_rawinput', 'com_maxfps', 'developer']) {
      expect(joinedVals, isNot(contains(trap)), reason: 'CoD4 options must never offer C-trap $trap');
    }
    final fps1 = params.firstWhere((p) => p.name == 'Show FPS (Simple)');
    final fps3 = params.firstWhere((p) => p.name == 'Show FPS (Verbose)');
    // Matches legacy lowercase +set cg_drawfps 1 and cleanly replaces it without duplicate +set pairs.
    expect(GameOptions.paramOn(fps1, '+set cg_drawfps 1'), isTrue);
    final switched = GameOptions.setParam(fps3, '+set cg_drawfps 1 +set r_vsync 0', true, all: params);
    expect(switched, '+set r_vsync 0 +set cg_drawFPS 3');
    expect(GameOptions.paramOn(fps1, switched), isFalse);
    expect(GameOptions.paramOn(fps3, switched), isTrue);
    final turnedOff = GameOptions.setParam(fps3, switched, false, all: params);
    expect(turnedOff, '+set r_vsync 0');
    // Manually entered conflicting dvars: last assignment wins in paramOn (matching engine behavior).
    final win = params.firstWhere((p) => p.name == 'Windowed mode');
    final full = params.firstWhere((p) => p.name == 'Fullscreen mode');
    expect(GameOptions.paramOn(win, '+set r_fullscreen 0 +set r_fullscreen 1'), isFalse);
    expect(GameOptions.paramOn(full, '+set r_fullscreen 0 +set r_fullscreen 1'), isTrue);
  });
}

class _RecLauncher implements ProcessLauncher {
  _RecLauncher(this.started, this.opened);
  final List<LaunchSpec> started;
  final List<String> opened;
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

class _MemProtectedStore implements ProtectedStore {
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

class _CancelJoinUi implements JoinUi {
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);
  @override
  void clipboard(String text) {}
}
