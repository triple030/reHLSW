// 08 G26, G27, G33e, G34b for the free standalone games: each catalog game with an official free
// download has a client that passes the loader on Windows (and Linux where the project ships a readable build).
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

void main() {
  final dir = '${repoRoot().path}/data/gamedownloader';
  List<ClientManifest> all(String os) => [
        for (final f in Directory(dir).listSync().whereType<File>())
          if (f.path.endsWith('.yml')) ...parseManifests(f.readAsStringSync(), f.uri.pathSegments.last, os),
      ];
  final win = all('windows'), linux = all('linux');

  // game key -> (first client on Windows, its program, expected executable on Linux: native or Proton/Wine fallback)
  const games = <String, (String, String, String)>{
    'q3rally': ('Q3Rally 0.9.1', 'q3rally.x86_64.exe', 'q3rally.x86_64'),
    'smokinguns': ("Smokin' Guns 1.1", 'smokinguns.exe', 'smokinguns.exe'),
    'unvanquished': ('Unvanquished 0.56.2', 'daemon.exe', 'daemon'),
    'teeworlds': ('DDNet 20.3', 'DDNet.exe', 'DDNet'),
    'redeclipse': ('Red Eclipse 2.0.0', 'bin/amd64/redeclipse.exe', 'redeclipse.sh'),
    'assaultcube': ('AssaultCube 1.3.0.2', 'bin_win32/ac_client.exe', 'bin_unix/linux_64_client'),
    'sauerbraten': ('Sauerbraten 2020 Edition', 'bin64/sauerbraten.exe', 'bin_unix/linux_64_client'),
    'urbanterror': ('Urban Terror 4.3.4', 'Quake3-UrT.exe', 'Quake3-UrT.x86_64'),
    'openra_ca': ('OpenRA Combined Arms 1.10', 'CombinedArms.exe', 'CombinedArms.AppImage'),
    'openra_hv': ('OpenHV 20250725', 'OpenHV.exe', 'OpenHV.AppImage'),
    'ss14': ('SS14 Launcher 0.41.1', 'bin_x64/SS14.Launcher.exe', 'SS14.Launcher'),
    'luanti': ('Luanti 5.18.1', 'bin/luanti.exe', 'luanti'),
    'openrct2': ('OpenRCT2 0.5.8', 'openrct2.exe', 'OpenRCT2.AppImage'),
  };

  games.forEach((key, want) {
    test('$key has its official free client', () {
      final w = clientsFor(win, key).where((m) => m.steamApp == 0).toList();
      expect(w, isNotEmpty);
      expect(w.first.name, want.$1);
      expect(w.first.exe, want.$2);
      expect(w.first.servers, isTrue);
      if (key == 'assaultcube' || key == 'sauerbraten') {
        expect(w.first.client!.manual, isTrue);
        expect(w.first.client!.page, startsWith('https://'));
      } else {
        expect(w.first.source, isNotEmpty);
      }
      final l = [for (final m in clientsFor(linux, key)) if (m.steamApp == 0) m.exe];
      expect(l, contains(want.$3));
    });
  });

  test('OpenArena is no client of Quake 3 any more: it cannot join Quake 3 servers (protocol 71)', () {
    expect(clientsFor(win, 'quake3').map((m) => m.name), isNot(contains('OpenArena')));
    expect(clientsFor(win, 'openarena').map((m) => m.games), everyElement(['openarena']));
  });

  test('a program path below the install folder, and start-in', () {
    final sha = 'a' * 64;
    String? check(String exe, [String extra = '']) {
      final t = 'game: x\nname: X\nexe: $exe\n${extra}items:\n  - name: X\n    url: https://github.com/a/b/releases/download/v1.0/x.zip\n    sha256: $sha\n    required: yes\n';
      try {
        parseManifests(t, 'x.yml', 'windows');
        return null;
      } on ManifestError catch (e) {
        return e.message;
      }
    }

    expect(check('bin/amd64/redeclipse.exe'), isNull);
    expect(check('bin64/sauerbraten.exe', 'start-in: install\n'), isNull);
    for (final bad in ['../x.exe', 'a/../x.exe', '/x.exe', r'bin\x.exe', 'a/b/c/d/x.exe', './x.exe', 'bin/x.bat', 'C:/x.exe']) {
      expect(check(bad), isNotNull, reason: bad);
    }
    expect(check('x.exe', 'start-in: folder\n'), isNotNull);
    final m = parseManifests(File('$dir/redeclipse.yml').readAsStringSync(), 'redeclipse.yml', 'windows').single;
    expect(m.startInInstall, isTrue);
    expect(parseManifests(File('$dir/q3rally.yml').readAsStringSync(), 'q3rally.yml', 'windows').single.startInInstall, isFalse);
  });

  test('inner names only a plain zip', () {
    final sha = 'a' * 64;
    String? check(String inner) {
      final t = 'game: x\nname: X\nexe: x.exe\nitems:\n  - name: X\n    url: https://github.com/a/b/releases/download/v1.0/x.zip\n    sha256: $sha\n    required: yes\n    inner: $inner\n';
      try {
        return parseManifests(t, 'x.yml', 'windows').single.client!.inner;
      } on ManifestError catch (e) {
        return 'error ${e.message}';
      }
    }

    expect(check('windows-amd64.zip'), 'windows-amd64.zip');
    for (final bad in ['../a.zip', 'a/b.zip', 'a.exe', '.zip']) {
      expect(check(bad), startsWith('error'), reason: bad);
    }
  });
}
