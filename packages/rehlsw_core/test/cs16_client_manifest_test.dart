import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/runner.dart' show repoRoot;
import 'library_test.dart' show makeZip;

class _FakeLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = [];
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }

  @override
  Future<String?> open(String url) async => null;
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
  final text = File('${repoRoot().path}/data/gamedownloader/counterstrike16.yml').readAsStringSync();

  group('counterstrike16.yml CS16Client (Xash3D) manifest', () {
    test('passes checkManifest and serves counterstrike16 on Windows and Linux', () {
      expect(checkManifest(text, 'counterstrike16.yml'), isNull);
      for (final os in const ['windows', 'linux']) {
        final list = parseManifests(text, 'counterstrike16.yml', os);
        expect(list.length, 1, reason: os);
        final m = list.single;
        expect(m.name, 'CS16Client (Xash3D)', reason: os);
        expect(m.title, 'Counter-Strike 1.6', reason: os);
        expect(m.games, ['counterstrike16'], reason: os);
        expect(m.order, 1, reason: os);
        expect(m.supported, isTrue, reason: os);
        expect(m.servers, isTrue, reason: os);
        expect(m.openFolder, isTrue, reason: os);
        expect(m.windowsFallback, isFalse, reason: os);
        expect(m.steamApp, 0, reason: os);
        expect(m.connect, isEmpty, reason: os);
        expect(m.options, '-game cstrike -nointro -console', reason: os);
        expect(m.exe, os == 'windows' ? 'xash3d.exe' : 'xash3d', reason: os);
        expect(m.about.length, lessThanOrEqualTo(90), reason: os);
      }
    });

    test('parses manual rolling GitHub links for Xash3D FWGS, CS16Client, and Steam Store without steam-app', () {
      final win = parseManifests(text, 'counterstrike16.yml', 'windows').single;
      final lin = parseManifests(text, 'counterstrike16.yml', 'linux').single;

      expect(win.available, isFalse);
      expect(lin.available, isFalse);
      expect(win.info, 'Manual download from GitHub releases (rolling build)');
      expect(win.client!.manual, isTrue);
      expect(win.client!.page, 'https://github.com/FWGS/xash3d-fwgs/releases');
      expect(win.source, isEmpty);

      expect(lin.info, 'Manual download from GitHub releases (rolling build)');
      expect(lin.client!.manual, isTrue);
      expect(lin.client!.page, 'https://github.com/FWGS/xash3d-fwgs/releases');
      expect(lin.source, isEmpty);

      expect(
        win.extras.map((e) => e.name).toList(),
        ['CS16Client (GitHub releases)', 'Counter-Strike 1.6 on Steam'],
      );
      expect(
        lin.extras.map((e) => e.name).toList(),
        ['CS16Client (GitHub releases)', 'Counter-Strike 1.6 on Steam'],
      );

      final winCs = win.extras.firstWhere((e) => e.name.startsWith('CS16Client'));
      expect(winCs.manual, isTrue);
      expect(winCs.group, 'Components');
      expect(winCs.page, 'https://github.com/FWGS/cs16-client/releases');

      final store = win.extras.firstWhere((e) => e.name == 'Counter-Strike 1.6 on Steam');
      expect(store.manual, isTrue);
      expect(store.page, 'https://store.steampowered.com/app/10/');
      expect(store.group, 'Store');
    });

    test('only and only-linux filter out .pdb/.lib debug files while allowing runtime DLLs/SOs and extras.pk3', () {
      const mz = <int>[0x4D, 0x5A, 0x90, 0x00];
      const pk = <int>[0x50, 0x4B, 0x03, 0x04];

      final winCs = ClientItem(
        name: 'CS16Client',
        allowLibraries: true,
        only: const [
          'cstrike/cl_dlls/client_amd64.dll',
          'cstrike/cl_dlls/menu_amd64.dll',
          'cstrike/dlls/mp_amd64.dll',
          'cstrike/dlls/yapb_amd64.dll',
          'cstrike/extras.pk3',
        ],
      );
      final linCs = ClientItem(
        name: 'CS16Client',
        allowLibraries: true,
        only: const [
          'cstrike/cl_dlls/client_amd64.so',
          'cstrike/cl_dlls/menu_amd64.so',
          'cstrike/dlls/cs_amd64.so',
          'cstrike/dlls/yapb_amd64.so',
          'cstrike/extras.pk3',
        ],
      );

      // Windows archive includes .pdb and .lib files that must be skipped.
      expect(placeEntry(winCs, 'cstrike/cl_dlls/client_amd64.dll'), 'cstrike/cl_dlls/client_amd64.dll');
      expect(placeEntry(winCs, 'cstrike/cl_dlls/menu_amd64.dll'), 'cstrike/cl_dlls/menu_amd64.dll');
      expect(placeEntry(winCs, 'cstrike/dlls/mp_amd64.dll'), 'cstrike/dlls/mp_amd64.dll');
      expect(placeEntry(winCs, 'cstrike/dlls/yapb_amd64.dll'), 'cstrike/dlls/yapb_amd64.dll');
      expect(placeEntry(winCs, 'cstrike/extras.pk3'), 'cstrike/extras.pk3');
      expect(placeEntry(winCs, 'cstrike/dlls/mp_amd64.pdb'), isNull);
      expect(placeEntry(winCs, 'cstrike/cl_dlls/client_amd64.pdb'), isNull);
      expect(placeEntry(winCs, 'cstrike/cl_dlls/client_amd64.lib'), isNull);
      expect(placeEntry(winCs, 'cstrike/evil.exe'), isNull);

      // Linux archive keeps all 4 .so libraries and extras.pk3.
      expect(placeEntry(linCs, 'cstrike/cl_dlls/client_amd64.so'), 'cstrike/cl_dlls/client_amd64.so');
      expect(placeEntry(linCs, 'cstrike/cl_dlls/menu_amd64.so'), 'cstrike/cl_dlls/menu_amd64.so');
      expect(placeEntry(linCs, 'cstrike/dlls/cs_amd64.so'), 'cstrike/dlls/cs_amd64.so');
      expect(placeEntry(linCs, 'cstrike/dlls/yapb_amd64.so'), 'cstrike/dlls/yapb_amd64.so');
      expect(placeEntry(linCs, 'cstrike/extras.pk3'), 'cstrike/extras.pk3');
      expect(placeEntry(linCs, 'cstrike/dlls/mp_amd64.dll'), isNull);

      // End-to-end StagedFiles zip unpack verifies only the 5 Windows files land on disk.
      final zip = makeZip([
        ('cstrike/cl_dlls/client_amd64.dll', mz, false),
        ('cstrike/cl_dlls/client_amd64.lib', utf8.encode('lib'), false),
        ('cstrike/cl_dlls/client_amd64.pdb', utf8.encode('pdb'), false),
        ('cstrike/cl_dlls/menu_amd64.dll', mz, false),
        ('cstrike/cl_dlls/menu_amd64.pdb', utf8.encode('pdb'), false),
        ('cstrike/dlls/mp_amd64.dll', mz, false),
        ('cstrike/dlls/mp_amd64.pdb', utf8.encode('pdb'), false),
        ('cstrike/dlls/yapb_amd64.dll', mz, false),
        ('cstrike/dlls/yapb_amd64.pdb', utf8.encode('pdb'), false),
        ('cstrike/extras.pk3', pk, false),
      ]);
      final fs = MemLibFs();
      final staged = StagedFiles(fs, 'C:/G/CS16');
      expect(staged.addZip(zip, winCs, lanInflate, allowLibraries: winCs.allowLibraries), 5);
      staged.commit();

      expect(fs.exists('C:/G/CS16/cstrike/cl_dlls/client_amd64.dll'), isTrue);
      expect(fs.exists('C:/G/CS16/cstrike/cl_dlls/menu_amd64.dll'), isTrue);
      expect(fs.exists('C:/G/CS16/cstrike/dlls/mp_amd64.dll'), isTrue);
      expect(fs.exists('C:/G/CS16/cstrike/dlls/yapb_amd64.dll'), isTrue);
      expect(fs.exists('C:/G/CS16/cstrike/extras.pk3'), isTrue);
      expect(fs.exists('C:/G/CS16/cstrike/dlls/mp_amd64.pdb'), isFalse);
      expect(fs.exists('C:/G/CS16/cstrike/cl_dlls/client_amd64.lib'), isFalse);
    });

    test('joinArgsFor and JoinFlow append gs for P48 CS 1.6 servers on xash3d.exe', () async {
      final cat = shippedCatalog();
      final jt = JoinTemplates(cat);
      final csDef = cat.byKey('counterstrike16')!;

      expect(
        joinArgsFor(jt, csDef, '1.2.3.4', 27015, mod: 'cstrike', proto: 48, xash3d: true),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );
      expect(
        joinArgsFor(jt, csDef, '1.2.3.4', 27015, mod: 'cstrike', password: 'secret', proto: 48, xash3d: true),
        ['+password', 'secret', '-game', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );
      expect(
        joinArgsFor(jt, csDef, '1.2.3.4', 27015, mod: 'cstrike', proto: 49, xash3d: true),
        ['-game', 'cstrike', '+connect', '1.2.3.4:27015'],
      );

      final csXashEntry = JoinEntry(
        id: 'cs-xash',
        title: 'Counter-Strike 1.6',
        exe: 'C:/Games/CounterStrike16/xash3d.exe',
        launchOptions: '-game cstrike -nointro -console',
        gameKey: 'counterstrike16',
      );
      expect(isXash3dEntry(csXashEntry), isTrue);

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
        entries: [csXashEntry],
      );
      final out = await flow.connect(
        const JoinRow(host: '1.2.3.4', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
        asked: true,
      );
      expect(out.kind, 'started');
      expect(
        launcher.started.single.args,
        ['-nointro', '-console', '-game', 'cstrike', '+connect', '1.2.3.4:27015', 'gs'],
      );
    });
  });
}
