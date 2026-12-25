import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/runner.dart' show repoRoot;

class _FakeLauncher implements ProcessLauncher {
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

class _NoUi implements JoinUi {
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

void main() {
  final cat = shippedCatalog();
  final jt = JoinTemplates(cat);
  final xashDef = cat.byKey('halflife_xash3d')!;
  final steamDef = cat.byKey('halflife_steam')!;

  group('XASH3D join template and arguments', () {
    test('resolves XASH3D template with defaults and valve_hl.yml leaves connect empty', () {
      expect(xashDef.templateKey, 'XASH3D');
      expect(jt.keyFor(xashDef), ('XASH3D', ''));
      expect(jt.defaultOptions(xashDef), '-nointro -console');
      expect(jt.exeFor(xashDef), ('xash3d.exe', ''));
      expect(jt.isBaseFolder(xashDef, 'valve'), isTrue);
      expect(jt.isBaseFolder(xashDef, 'cstrike'), isFalse);

      final text = File('${repoRoot().path}/data/gamedownloader/valve_hl.yml').readAsStringSync();
      for (final os in const ['windows', 'linux']) {
        final m = parseManifests(text, 'valve_hl.yml', os).single;
        expect(m.connect, isEmpty, reason: os);
        expect(m.options, '-nointro -console', reason: os);
      }
    });

    test('builds -game cstrike +connect for a cstrike P49 server', () {
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'cstrike', proto: 49),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'cstrike'),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );
    });

    test('omits -game valve for base valve servers', () {
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'valve', proto: 49),
        ['+connect', '1.2.3.4:27015'],
      );
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'VALVE', proto: 49),
        ['+connect', '1.2.3.4:27015'],
      );
    });

    test('passes +password secret on locked servers', () {
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'cstrike', password: 'secret', proto: 49),
        ['-game', 'cstrike', '+password', 'secret', '+connect', '1.2.3.4:27015'],
      );
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'valve', password: 'secret', proto: 49),
        ['+password', 'secret', '+connect', '1.2.3.4:27015'],
      );
    });

    test('appends gs for P48 GoldSrc servers on Xash3D, never on P49 or unknown proto', () {
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'cstrike', proto: 48),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'valve', password: 'secret', proto: 48),
        ['+password', 'secret', '+connect', '1.2.3.4:27015', 'gs'],
      );
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'valve', proto: 49),
        ['+connect', '1.2.3.4:27015'],
      );
      expect(
        joinArgsFor(jt, xashDef, '1.2.3.4', 27015, mod: 'valve', proto: 0),
        ['+connect', '1.2.3.4:27015'],
      );
      expect(
        joinArgsFor(jt, steamDef, '1.2.3.4', 27015, mod: 'cstrike', proto: 48),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );
    });

    test('JoinFlow passes gs only when launching Xash3D against a P48 server', () async {
      final xashEntry = JoinEntry(
        id: 'x1',
        title: 'Half-Life (Xash3D)',
        exe: 'C:/Games/Xash3D/xash3d.exe',
        launchOptions: '-nointro -console',
        gameKey: 'halflife_xash3d',
      );
      final steamEntry = JoinEntry(
        id: 's1',
        title: 'Half-Life (Steam)',
        exe: 'C:/Steam/steamapps/common/Half-Life/hl.exe',
        launchOptions: '-console',
        gameKey: 'halflife_steam',
      );

      Future<List<String>> runJoin(JoinRow row, List<JoinEntry> entries, {String chosen = ''}) async {
        final launcher = _FakeLauncher();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: _NoUi(),
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: {},
          history: History(),
          log: JoinLog(),
          entries: entries,
        );
        final out = await flow.connect(row, password: row.locked ? 'secret' : '', asked: true, chosen: chosen);
        expect(out.kind, 'started');
        return launcher.started.single.args;
      }

      // Xash3D joining a P48 cstrike server gets gs.
      expect(
        await runJoin(
          const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (Xash3D)', folder: 'cstrike', proto: 48),
          [xashEntry],
        ),
        ['-nointro', '-console', '-game', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );

      // Xash3D joining a P49 cstrike server does not get gs.
      expect(
        await runJoin(
          const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (Xash3D)', folder: 'cstrike', proto: 49),
          [xashEntry],
        ),
        ['-nointro', '-console', '-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );

      // Xash3D joining a locked P48 valve server omits -game valve and passes +password + gs.
      expect(
        await runJoin(
          const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (Xash3D)', folder: 'valve', proto: 48, locked: true),
          [xashEntry],
        ),
        ['-nointro', '-console', '+password', 'secret', '+connect', '1.2.3.4:27015', 'gs'],
      );

      // Xash3D explicitly chosen for a Steam P48 server still gets gs.
      expect(
        await runJoin(
          const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (Steam)', folder: 'cstrike', proto: 48),
          [xashEntry, steamEntry],
          chosen: 'x1',
        ),
        ['-nointro', '-console', '-game', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );

      // Steam hl.exe joining a P48 server listed under Xash3D never gets gs.
      expect(
        await runJoin(
          const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (Xash3D)', folder: 'cstrike', proto: 48),
          [xashEntry, steamEntry],
          chosen: 's1',
        ),
        ['-console', '-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );

      // Xash3D joining a Crossplay server whose legacy details replied with P46 (sv_won_protocols=48,46) gets gs.
      const crossplayP46 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']);
      expect(
        await runJoin(
          const JoinRow(
            host: '1.2.3.4',
            port: 27015,
            game: 'Half-Life (WON)',
            folder: 'cstrike',
            proto: 46,
            rehldsWon: crossplayP46,
          ),
          [xashEntry],
          chosen: 'x1',
        ),
        ['-nointro', '-console', '-game', 'cstrike', '+setinfo', '_gd', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );
    });

    test('Xash3D speaks GoldSrc 45/46/48 and native 49, emits won45/won/gs, rejects <= 43, and scopes CS16Client to 48/49', () async {
      const genericXash = JoinEntry(
        id: 'x-generic',
        title: 'Half-Life (Xash3D)',
        exe: r'C:\Games\Xash3D\xash3d.exe',
        gameKey: 'halflife_xash3d',
      );
      const xashCs13 = JoinEntry(
        id: 'x-cs13',
        title: 'Counter-Strike 1.3 (Xash3D)',
        exe: r'C:\Games\Xash3D\xash3d.exe',
        gameKey: 'halflife_xash3d',
        launchOptions: '-game cstrike13',
      );
      const xashCs16 = JoinEntry(
        id: 'x-cs16',
        title: 'Counter-Strike 1.6 (CS16Client)',
        exe: r'C:\Games\CS16Client\xash3d.exe',
        gameKey: 'counterstrike16',
        launchOptions: '-game cstrike',
      );
      const xashBeta61 = JoinEntry(
        id: 'x-b61',
        title: 'Counter-Strike Beta 6.1 (Xash3D)',
        exe: r'C:\Games\Xash3D\xash3d.exe',
        gameKey: 'halflife_xash3d',
        launchOptions: '-game cstrk61',
      );
      const xashManual46 = JoinEntry(
        id: 'x-manual-46',
        title: 'Half-Life (Xash3D)',
        exe: r'C:\Games\Xash3D\xash3d.exe',
        gameKey: 'halflife_xash3d',
        goldVersion: '1.1.1.0',
      );

      expect(xash3dGoldSrcProtocols, const {45, 46, 48, 49});
      expect(goldProtocolOfEntry(cat, genericXash), 48);
      expect(goldProtocolOfEntry(cat, xashCs13), 48);
      expect(goldProtocolOfEntry(cat, xashCs16), 48);
      expect(goldProtocolOfEntry(cat, xashManual46), 46);

      for (final p in const [45, 46, 48, 49]) {
        expect(xash3dSpeaksProtocol(genericXash, p, catalog: cat), isTrue, reason: 'generic Xash3D P$p');
      }
      for (final p in const [43, 42, 41, 40, 38, 36, 35, 31]) {
        expect(xash3dSpeaksProtocol(genericXash, p, catalog: cat), isFalse, reason: 'generic Xash3D rejects P$p');
      }
      expect(xash3dSpeaksProtocol(xashCs16, 48, catalog: cat), isTrue);
      expect(xash3dSpeaksProtocol(xashCs16, 49, catalog: cat), isTrue);
      expect(xash3dSpeaksProtocol(xashCs16, 46, catalog: cat), isFalse);
      expect(xash3dSpeaksProtocol(xashCs16, 45, catalog: cat), isFalse);
      expect(xash3dSpeaksProtocol(xashManual46, 46, catalog: cat), isTrue);
      expect(xash3dSpeaksProtocol(xashManual46, 48, catalog: cat), isFalse);

      // WON-only P45 / P46 servers: general Xash3D and CS 1.3 (Xash3D) are accepted; CS16Client is rejected.
      const wonOnly45 = RehldsWonInfo(engineVersion: '1.0', protocols: [45], clients: ['cs13']);
      const wonOnly45NoClients = RehldsWonInfo(engineVersion: '1.0', protocols: [45]);
      const wonOnly46 = RehldsWonInfo(engineVersion: '1.0', protocols: [46], clients: ['1.1.1.0']);
      const wonOnly46Cs = RehldsWonInfo(engineVersion: '1.0', protocols: [46], clients: ['cs15']);
      const wonOnly46NoClients = RehldsWonInfo(engineVersion: '1.0', protocols: [46]);
      expect(entryCompatibleWithRehldsWon(cat, xashCs13, rehldsWon: wonOnly45, serverProto: 45, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, xashCs13, rehldsWon: wonOnly45NoClients, serverProto: 45, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, genericXash, rehldsWon: wonOnly45, serverProto: 45, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, genericXash, rehldsWon: wonOnly46, serverProto: 46, serverFolder: 'valve'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, xashCs16, rehldsWon: wonOnly45, serverProto: 45, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, xashCs16, rehldsWon: wonOnly45NoClients, serverProto: 45, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, xashCs16, rehldsWon: wonOnly46Cs, serverProto: 46, serverFolder: 'cstrike'), isFalse);
      expect(entryCompatibleWithRehldsWon(cat, xashCs16, rehldsWon: wonOnly46NoClients, serverProto: 46, serverFolder: 'cstrike'), isFalse);

      // Older protocols <= 43 are rejected by Xash3D.
      for (final p in const [43, 42, 41, 40, 38, 36, 35, 31]) {
        final oldWon = RehldsWonInfo(engineVersion: '1.0', protocols: [p]);
        expect(entryCompatibleWithRehldsWon(cat, genericXash, rehldsWon: oldWon, serverProto: p, serverFolder: 'valve'), isFalse, reason: 'P$p');
      }
      const cross4840 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 40], clients: ['cs16', 'b61']);
      expect(entryCompatibleWithRehldsWon(cat, xashBeta61, rehldsWon: cross4840, serverProto: 40, serverFolder: 'cstrk61'), isFalse);

      // Crossplay servers (sv_won_protocols=48,46 or 48,45): generic Xash3D and matching Xash3D CS clients ARE accepted.
      const cross4846 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']);
      const cross4845 = RehldsWonInfo(engineVersion: '1.0', protocols: [48, 45], clients: ['cs16', 'cs13']);
      expect(entryCompatibleWithRehldsWon(cat, genericXash, rehldsWon: cross4846, serverProto: 46, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, xashCs16, rehldsWon: cross4846, serverProto: 46, serverFolder: 'cstrike'), isTrue);
      expect(entryCompatibleWithRehldsWon(cat, xashCs13, rehldsWon: cross4845, serverProto: 45, serverFolder: 'cstrike'), isTrue);

      // Connect protocol token selection and duplicate-token guard.
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 48, isXash3d: true), ['+connect', '1.2.3.4:27015', 'gs']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 46, isXash3d: true), ['+connect', '1.2.3.4:27015', 'won']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 45, isXash3d: true), ['+connect', '1.2.3.4:27015', 'won45']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 49, isXash3d: true), ['+connect', '1.2.3.4:27015']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 43, isXash3d: true), ['+connect', '1.2.3.4:27015']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 45, isXash3d: true, rehldsWon: cross4845), ['+connect', '1.2.3.4:27015', 'gs']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 45, isXash3d: true, rehldsWon: cross4845, wonToken: 'cs13'), ['+connect', '1.2.3.4:27015', 'won45']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 45, isXash3d: true, rehldsWon: wonOnly45), ['+connect', '1.2.3.4:27015', 'won45']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 46, isXash3d: true, rehldsWon: wonOnly46), ['+connect', '1.2.3.4:27015', 'won']);
      expect(withXash3dProto(['+connect', '1.2.3.4:27015'], proto: 46, isXash3d: true, rehldsWon: cross4846, wonToken: 'b71'), ['+connect', '1.2.3.4:27015', 'won']);
      for (final existing in const ['gs', 'goldsrc', '48', 'won', '46', 'won45', '45', '49', 'current']) {
        expect(
          withXash3dProto(['+connect', '1.2.3.4:27015', existing], proto: 48, isXash3d: true),
          ['+connect', '1.2.3.4:27015', existing],
          reason: 'does not append duplicate token after $existing',
        );
      }

      // JoinFlow double-click joins plain WON P45/P46 and reHLDSWON P45 with won45/won, and rejects P43.
      Future<(JoinOutcome, List<LaunchSpec>)> runFlow(JoinRow row, List<JoinEntry> entries) async {
        final launcher = _FakeLauncher();
        final flow = JoinFlow(
          catalog: cat,
          clock: FakeClock(),
          ui: _NoUi(),
          launcher: launcher,
          passwords: SavedPasswords(_MemStore()),
          settings: {},
          history: History(),
          log: JoinLog(),
          entries: entries,
        );
        final out = await flow.connect(row, password: '', asked: true);
        return (out, launcher.started);
      }

      final (out45, specs45) = await runFlow(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'valve', proto: 45),
        [genericXash],
      );
      expect(out45.kind, 'started');
      expect(specs45.single.args, ['+connect', '1.2.3.4:27015', 'won45']);

      final (out46, specs46) = await runFlow(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'valve', proto: 46),
        [genericXash],
      );
      expect(out46.kind, 'started');
      expect(specs46.single.args, ['+connect', '1.2.3.4:27015', 'won']);

      final (out43, specs43) = await runFlow(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'valve', proto: 43),
        [genericXash],
      );
      expect(out43.kind, 'cancel');
      expect(specs43, isEmpty);

      final (outCs13Cross, specsCs13Cross) = await runFlow(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Half-Life (WON)', folder: 'cstrike', proto: 45, rehldsWon: cross4845),
        [xashCs13],
      );
      expect(outCs13Cross.kind, 'started');
      expect(specsCs13Cross.single.args, ['-game', 'cstrike13', '+setinfo', '_gd', 'cstrike13', '+connect', '1.2.3.4:27015', 'won45']);
    });
  });

  group('XASH3D parameter list and mutual exclusion', () {
    test('returns only real Xash3D FWGS flags and zero invalid GoldSrc flags', () {
      final params = jt.params(xashDef);
      final byName = {for (final p in params) p.name: p};
      final joined = {for (final p in params) p.values.join(' ')};
      final firstFlags = {for (final p in params) p.values.first};

      expect(params.length, 15);
      for (final expected in const [
        '-console',
        '-toconsole',
        '-nointro',
        '-windowed',
        '-fullscreen',
        '-borderless',
        '-ref gl',
        '-ref soft',
        '-nosound',
        '-noenginejoy',
        '-log',
        '-dev 1',
        '-nowriteconfig',
        '+rcon_password <RCONPASSWORD>',
        '+rcon_address <CONNECTADDRPORT>',
      ]) {
        expect(joined, contains(expected));
      }

      for (final invalid in const ['-novid', '-nojoy', '-win', '-full', '-gl', '-d3d', '-noforcemaccel', '-noforcemparms', '-noforcemspd']) {
        expect(firstFlags, isNot(contains(invalid)));
      }

      expect(byName['Windowed mode']!.incompatibleNames, ['Fullscreen mode', 'Borderless fullscreen']);
      expect(byName['Fullscreen mode']!.incompatibleNames, ['Windowed mode', 'Borderless fullscreen']);
      expect(byName['Borderless fullscreen']!.incompatibleNames, ['Windowed mode', 'Fullscreen mode']);
      expect(byName['OpenGL renderer']!.incompatibleNames, ['Software renderer']);
      expect(byName['Software renderer']!.incompatibleNames, ['OpenGL renderer']);
    });

    test('GameOptions.setParam enforces display mode and renderer mutual exclusion', () {
      final params = jt.params(xashDef);
      TemplateParam byName(String n) => params.firstWhere((p) => p.name == n);

      var opts = '-nointro -console';
      opts = GameOptions.setParam(byName('Windowed mode'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-windowed']);

      opts = GameOptions.setParam(byName('Fullscreen mode'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-fullscreen']);

      opts = GameOptions.setParam(byName('Borderless fullscreen'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-borderless']);

      opts = GameOptions.setParam(byName('Windowed mode'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-windowed']);

      opts = GameOptions.setParam(byName('OpenGL renderer'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-windowed', '-ref', 'gl']);

      opts = GameOptions.setParam(byName('Software renderer'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-windowed', '-ref', 'soft']);

      opts = GameOptions.setParam(byName('OpenGL renderer'), opts, true, all: params);
      expect(splitOptions(opts), ['-nointro', '-console', '-windowed', '-ref', 'gl']);
    });
  });
}
