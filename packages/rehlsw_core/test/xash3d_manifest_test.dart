import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/library_adapter.dart' show MemTransport, answer;
import 'golden/runner.dart' show repoRoot;
import 'library_test.dart' show makeZip;

void main() {
  group('valve_hl.yml standalone halflife_xash3d manifest', () {
    final text = File('${repoRoot().path}/data/gamedownloader/valve_hl.yml').readAsStringSync();

    test('passes checkManifest and serves only halflife_xash3d on Windows and Linux', () {
      expect(checkManifest(text, 'valve_hl.yml'), isNull);
      for (final os in const ['windows', 'linux']) {
        final list = parseManifests(text, 'valve_hl.yml', os);
        expect(list.length, 1, reason: os);
        final m = list.single;
        expect(m.name, 'Xash3D FWGS', reason: os);
        expect(m.title, 'Half-Life (Xash3D)', reason: os);
        expect(m.games, ['halflife_xash3d'], reason: os);
        expect(m.supported, isTrue, reason: os);
        expect(m.openFolder, isTrue, reason: os);
        expect(m.steamApp, 0, reason: os);
        expect(m.exe, os == 'windows' ? 'xash3d.exe' : 'xash3d', reason: os);
      }
    });

    test('parses manual GitHub release links for Xash3D FWGS, game libraries, and Steam Store without steam-app', () {
      final win = parseManifests(text, 'valve_hl.yml', 'windows').single;
      final lin = parseManifests(text, 'valve_hl.yml', 'linux').single;

      expect(win.available, isFalse);
      expect(lin.available, isFalse);
      expect(win.client!.manual, isTrue);
      expect(win.client!.page, 'https://github.com/FWGS/xash3d-fwgs/releases');
      expect(win.source, isEmpty);
      expect(win.info, 'Manual download from GitHub releases (rolling build)');
      expect(win.notes, isNotEmpty);

      expect(lin.client!.manual, isTrue);
      expect(lin.client!.page, 'https://github.com/FWGS/xash3d-fwgs/releases');
      expect(lin.source, isEmpty);
      expect(lin.info, 'Manual download from GitHub releases (rolling build)');
      expect(lin.notes, isNotEmpty);

      expect(
        win.extras.map((e) => e.name).toList(),
        ['Xash3D 64-bit game libraries (GitHub releases)', 'Half-Life on Steam'],
      );
      expect(
        lin.extras.map((e) => e.name).toList(),
        ['Xash3D 64-bit game libraries (GitHub releases)', 'Half-Life on Steam'],
      );

      final libs = lin.extras.firstWhere((e) => e.group == 'Components');
      expect(libs.manual, isTrue);
      expect(libs.page, 'https://github.com/FWGS/hlsdk-mega-build/releases');

      final store = win.extras.firstWhere((e) => e.group == 'Store');
      expect(store.name, 'Half-Life on Steam');
      expect(store.manual, isTrue);
    });

    test('OS-specific notes-windows/notes-linux and info-windows/info-linux override shared fields', () {
      final sha = 'a' * 64;
      final yml = '''
game: quake3
name: Sample
exe: app.exe
exe-linux: app
info: Default info
info-windows: Win info
info-linux: Lin info
about: Default about
about-linux: Lin about
notes:
  - Shared note
notes-windows:
  - Windows only note
notes-linux: []
items:
  - name: Sample
    url: https://github.com/o/r/releases/download/v1.0/win.zip
    sha256: $sha
    url-linux: https://github.com/o/r/releases/download/v1.0/lin.tar.gz
    sha256-linux: $sha
    required: yes
''';
      final w = parseManifests(yml, 'sample.yml', 'windows').single;
      final l = parseManifests(yml, 'sample.yml', 'linux').single;
      expect(w.info, 'Win info');
      expect(w.about, 'Default about');
      expect(w.notes, ['Windows only note']);
      expect(l.info, 'Lin info');
      expect(l.about, 'Lin about');
      expect(l.notes, isEmpty);
    });

    test('own manifests cannot use steam-app, steam-depots, libs, or manual-windows', () {
      final sha = 'a' * 64;
      final base = 'game: mygame\nname: Test\nexe: test.exe\nitems:\n'
          '  - name: Client\n    url: https://github.com/o/r/releases/download/v1.0/c.zip\n    sha256: $sha\n    required: yes\n';
      for (final extra in [
        '  - name: HLDS\n    steam-app: 90\n    steam-depots: 1, 71\n',
        '  - name: Libs\n    url: https://github.com/o/r/releases/download/v1.0/l.zip\n    sha256: $sha\n    libs: yes\n',
        '  - name: LibsLinux\n    url-linux: https://github.com/o/r/releases/download/v1.0/l.zip\n    sha256-linux: $sha\n    libs-linux: yes\n',
        '  - name: Man\n    manual-windows: yes\n    page: https://github.com/o/r\n',
      ]) {
        expect(() => parseManifests('$base$extra', 'own-mygame.yml', 'windows', own: true), throwsA(isA<ManifestError>()), reason: extra);
      }
    });
  });

  group('StagedFiles allowLibraries security boundaries', () {
    const mz = <int>[0x4D, 0x5A, 0x90, 0x00];
    const elf = <int>[0x7F, 0x45, 0x4C, 0x46];

    test('allowLibraries permits only .dll and .so while blocking .exe, scripts, and disguised files', () {
      final zip = makeZip([
        ('valve/cl_dlls/client_amd64.dll', mz, false),
        ('valve/dlls/hl_amd64.dll', mz, true),
        ('valve/cl_dlls/client_amd64.so', elf, false),
        ('valve/dlls/hl_amd64.so', elf, true),
        ('valve/evil.exe', mz, false),
        ('valve/run.bat', utf8.encode('@echo off'), false),
        ('valve/run.sh', utf8.encode('#!/bin/sh\n'), false),
        ('valve/disguised.wad', mz, false),
        ('valve/readme.txt', utf8.encode('ok'), false),
      ]);

      final fsLibs = MemLibFs()..put('C:/G/HL/xash3d.exe', mz);
      final stLibs = StagedFiles(fsLibs, 'C:/G/HL');
      final item = ClientItem(name: '64-bit valve libs', allowLibraries: true);
      expect(stLibs.addZip(zip, item, lanInflate, allowLibraries: true), 5);
      stLibs.commit();

      expect(fsLibs.exists('C:/G/HL/valve/cl_dlls/client_amd64.dll'), isTrue);
      expect(fsLibs.exists('C:/G/HL/valve/dlls/hl_amd64.dll'), isTrue);
      expect(fsLibs.exists('C:/G/HL/valve/cl_dlls/client_amd64.so'), isTrue);
      expect(fsLibs.exists('C:/G/HL/valve/dlls/hl_amd64.so'), isTrue);
      expect(fsLibs.exists('C:/G/HL/valve/readme.txt'), isTrue);
      expect(fsLibs.exists('C:/G/HL/valve/evil.exe'), isFalse);
      expect(fsLibs.exists('C:/G/HL/valve/run.bat'), isFalse);
      expect(fsLibs.exists('C:/G/HL/valve/run.sh'), isFalse);
      expect(fsLibs.exists('C:/G/HL/valve/disguised.wad'), isFalse);

      // Even with allowLibraries: true, replacing an existing .exe is refused.
      expect(() => StagedFiles(fsLibs, 'C:/G/HL').addFile('xash3d.exe', mz, allowLibraries: true), throwsA(isA<DownloadRefused>()));

      // Default allowLibraries: false still blocks .dll and .so on extras.
      final fsPlain = MemLibFs();
      final stPlain = StagedFiles(fsPlain, 'C:/G/HL2');
      expect(stPlain.addZip(zip, ClientItem(name: 'Plain extra'), lanInflate), 1);
      stPlain.commit();
      expect(fsPlain.exists('C:/G/HL2/valve/readme.txt'), isTrue);
      expect(fsPlain.exists('C:/G/HL2/valve/dlls/hl_amd64.dll'), isFalse);
      expect(fsPlain.exists('C:/G/HL2/valve/dlls/hl_amd64.so'), isFalse);
    });
  });

  test('ReleaseResolver resolves assets beyond index 500 in large GitHub releases', () async {
    final assets = <Map<String, Object?>>[
      for (var i = 0; i < 650; i++)
        {
          'name': 'mod-$i.zip',
          'size': 100,
          'browser_download_url': 'https://github.com/FWGS/hlsdk-mega-build/releases/download/continuous/mod-$i.zip',
        },
      {
        'name': 'valve-linux-amd64.zip',
        'size': 1397191,
        'browser_download_url': 'https://github.com/FWGS/hlsdk-mega-build/releases/download/continuous/valve-linux-amd64.zip',
        'digest': 'sha256:${'a' * 64}',
      },
    ];
    final body = utf8.encode(jsonEncode({
      'tag_name': 'continuous',
      'published_at': '2026-12-01T00:00:00Z',
      'assets': assets,
    }));
    final tr = MemTransport({
      'https://api.github.com/repos/FWGS/hlsdk-mega-build/releases/tags/continuous': (_) => answer(200, Uint8List.fromList(body)),
    });
    final r = ReleaseResolver(tr, MemLibFs(), 'C:/cache', nowMs: () => 0);
    final a = await r.resolve('github:FWGS/hlsdk-mega-build/valve-linux-amd64.zip@continuous');
    expect(a.name, 'valve-linux-amd64.zip');
    expect(a.size, 1397191);
    expect(a.sha256, 'a' * 64);
  });
}
