import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

class _DirManifestSource implements ManifestSource {
  _DirManifestSource(this.dir);
  final Directory dir;

  @override
  List<String> shippedNames() => [
        for (final f in dir.listSync().whereType<File>())
          if (f.path.toLowerCase().endsWith('.yml')) f.uri.pathSegments.last,
      ]..sort();

  @override
  String? shipped(String name) {
    final f = File('${dir.path}/$name');
    return f.existsSync() ? f.readAsStringSync() : null;
  }

  @override
  String? own(String name) => null;
}

bool _unsupportedArchiveUrl(String url) {
  final u = url.toLowerCase();
  return u.endsWith('.tar.zst') || u.endsWith('.rar');
}

void main() {
  final dir = Directory('${repoRoot().path}/data/gamedownloader');
  final src = _DirManifestSource(dir);

  test('loadManifests for linux loads all shipped manifests with zero problems', () {
    final problems = <String>[];
    final all = loadManifests(src, 'linux', problems: problems);
    expect(problems, isEmpty, reason: problems.join('\n'));
    expect(all, isNotEmpty);

    for (final m in all.where((c) => c.supported && c.steamApp == 0)) {
      if (m.windowsFallback) {
        if (m.file != 'mta.yml') {
          expect(m.exe.toLowerCase().endsWith('.exe'), isTrue, reason: '${m.file} / ${m.name} fallback should use Windows .exe');
        }
        expect(m.info, contains('Proton/Wine'), reason: '${m.file} / ${m.name} fallback must mark Proton/Wine in info');
        expect(m.info.length, lessThanOrEqualTo(90), reason: '${m.file} / ${m.name} info exceeds 90 chars');
      } else if (!m.client!.manual) {
        expect(m.exe, isNotEmpty, reason: '${m.file} / ${m.name} missing exe-linux');
        expect(m.exe.toLowerCase().endsWith('.exe'), isFalse, reason: '${m.file} / ${m.name} has Windows exe on linux');
      }
      expect(m.client, isNotNull, reason: '${m.file} / ${m.name} missing required client item');
      expect(m.client!.installer, isFalse, reason: '${m.file} / ${m.name} must not use installer: yes');
      if (m.client!.manual) {
        expect(m.client!.page, isNotEmpty, reason: '${m.file} / ${m.name}: manual client needs a release page');
      } else {
        expect(validFetchSpec(m.source), isTrue, reason: '${m.file} / ${m.name}: ${m.source}');
      }
      for (final it in m.items.where((i) => !i.manual)) {
        expect(validFetchSpec(it.spec), isTrue, reason: '${m.file} / ${m.name} / ${it.name}');
        if (!it.copy && it.keepAs.isEmpty && !it.installer) {
          expect(_unsupportedArchiveUrl(it.url), isFalse, reason: '${m.file} / ${m.name} / ${it.name}: unsupported archive ${it.url}');
        }
        if (it.spec.startsWith('url:')) {
          expect(directParts(it.spec)!.$2, hasLength(64), reason: '${m.file} / ${m.name} / ${it.name} must be SHA-256 pinned');
        }
      }
    }
  });

  test('expanded native Linux x86_64 manifests resolve cleanly', () {
    final linux = loadManifests(src, 'linux');
    final win = loadManifests(src, 'windows');

    // ET: Legacy: portable x64 zip on Windows, portable tar.gz on Linux, with ET 2.60b pak0-pak2
    final etWin = clientsFor(win, 'wolfenstein_et');
    expect(etWin.map((m) => (m.name, m.exe, m.client!.installer, m.client!.strip)), [
      ('ET: Legacy', 'etl.exe', false, 1),
    ]);
    expect(etWin.first.source, 'url:https://www.etlegacy.com/download/file/793#b516a01af3da376a7ec355b7c9a72675ad7cf1e06f08d3b5b2453e0250d7cf79');
    expect(placeEntry(etWin.first.client!, 'etlegacy-v2.86.2-x64/etl.exe', allowPrograms: true), 'etl.exe');
    expect(etWin.first.extras.map((e) => (e.isDefault, e.copy, e.into)), [
      (true, true, 'etmain/'),
      (true, true, 'etmain/'),
      (true, true, 'etmain/'),
    ]);
    final etLin = clientsFor(linux, 'wolfenstein_et');
    expect(etLin.map((m) => (m.name, m.exe, m.client!.installer, m.client!.strip)), [('ET: Legacy', 'etl.x86_64', false, 1)]);
    expect(etLin.single.source, 'url:https://www.etlegacy.com/download/file/785#7f0d5aa3f630cbe6574592d1f41b2feb5542c5e7decada30f84251b3f8908018');
    expect(placeEntry(etLin.single.client!, 'etlegacy-v2.86.2-x86_64/etl.x86_64', allowPrograms: true), 'etl.x86_64');
    expect(etLin.single.extras.map((e) => (e.isDefault, e.copy, e.into)), [
      (true, true, 'etmain/'),
      (true, true, 'etmain/'),
      (true, true, 'etmain/'),
    ]);

    // OpenRA: 3 AppImages on Linux
    for (final (key, exe) in [
      ('openra_ra', 'OpenRA-Red-Alert.AppImage'),
      ('openra_cnc', 'OpenRA-Tiberian-Dawn.AppImage'),
      ('openra_d2k', 'OpenRA-Dune-2000.AppImage'),
    ]) {
      final m = clientsFor(linux, key).single;
      expect(m.exe, exe, reason: key);
      expect(m.client!.copy, isTrue, reason: key);
      expect(m.client!.keepAs, exe, reason: key);
    }

    // Unvanquished: inner linux-amd64.zip
    final unv = clientsFor(linux, 'unvanquished').single;
    expect(unv.exe, 'daemon');
    expect(unv.client!.strip, 1);
    expect(unv.client!.inner, 'linux-amd64.zip');
    expect(unv.client!.only, ['pkg/', 'linux-amd64.zip', 'README.txt']);
    expect(placeEntry(unv.client!, 'unvanquished_0.56.2/linux-amd64.zip', allowPrograms: true), 'linux-amd64.zip');
    expect(placeEntry(unv.client!, 'unvanquished_0.56.2/windows-amd64.zip', allowPrograms: true), isNull);

    // ioquake3 on Linux
    final ioq3 = clientsFor(linux, 'quake3').firstWhere((m) => m.name == 'ioquake3');
    expect(ioq3.exe, 'ioquake3.x86_64');
    expect(ioq3.source, 'url:https://files.ioquake3.org/Linux.zip#97e28e46e667b9964d61b71923577165bc5111d3a6bb6cb94c286b294213f627');

    // World of Padman on Linux
    final wop = clientsFor(linux, 'padman').single;
    expect(wop.exe, 'wop.x86_64');
    expect(wop.source, contains('wop-1.7.0-unified.zip'));

    // vkQuake AppImage on Linux
    final vkq = clientsFor(linux, 'netquake').firstWhere((m) => m.name == 'vkQuake');
    expect(vkq.exe, 'vkQuake.AppImage');
    expect(vkq.client!.copy, isTrue);
    expect(vkq.client!.keepAs, 'vkQuake.AppImage');

    // Xonotic and Nexuiz invoke ELF binaries directly so chmod u+x applies to the real binary
    expect(clientsFor(linux, 'xonotic').single.exe, 'xonotic-linux64-sdl');
    expect(clientsFor(linux, 'nexuiz').single.exe, 'nexuiz-linux-x86_64-sdl');

    // Xash3D FWGS: manual GitHub release link on both Windows and Linux (rolling continuous repo)
    final xashWin = clientsFor(win, 'halflife_xash3d').single;
    expect(xashWin.client!.manual, isTrue);
    expect(xashWin.client!.page, 'https://github.com/FWGS/xash3d-fwgs/releases');
    expect(xashWin.extras.map((e) => e.name).toList(), ['Xash3D 64-bit game libraries (GitHub releases)', 'Half-Life on Steam']);

    final xashLin = clientsFor(linux, 'halflife_xash3d').single;
    expect(xashLin.windowsFallback, isFalse);
    expect(xashLin.exe, 'xash3d');
    expect(xashLin.client!.manual, isTrue);
    expect(xashLin.client!.page, 'https://github.com/FWGS/xash3d-fwgs/releases');
  });

  test('Windows-only clients fall back to Proton/Wine on Linux while native Linux builds take priority', () {
    final linux = loadManifests(src, 'linux');

    // Portable Windows-only games supported via Proton/Wine on Linux
    final portableGames = <String, (String, String)>{
      'jediknight2': ('JK2MV (64 bit)', 'jk2mvmp.exe'),
      'quake2': ('Yamagi Quake II', 'yquake2.exe'),
      'crysis': ('CryMP', 'CryMP-Client64.exe'),
      'smokinguns': ("Smokin' Guns 1.1", 'smokinguns.exe'),
    };
    portableGames.forEach((key, expected) {
      final list = clientsFor(linux, key).where((m) => m.steamApp == 0).toList();
      expect(list, isNotEmpty, reason: '$key must have a supported client on Linux');
      expect(list.first.name, expected.$1, reason: key);
      expect(list.first.exe, expected.$2, reason: key);
      expect(list.first.windowsFallback, isTrue, reason: key);
      expect(list.first.info, contains('Proton/Wine'), reason: key);
      expect(list.first.client!.installer, isFalse, reason: key);
    });

    // Native Linux .tar.xz and .tar.bz2 OSS clients (no Proton/Wine fallback)
    final win = loadManifests(src, 'windows');
    for (final (key, name, linExe, strip, suffix, winManual) in const <(String, String, String, int, String, bool)>[
      ('openttd', 'OpenTTD', 'openttd', 1, '.tar.xz', false),
      ('teeworlds', 'DDNet 20.3', 'DDNet', 1, '.tar.xz', false),
      ('assaultcube', 'AssaultCube 1.3.0.2', 'bin_unix/linux_64_client', 0, '.tar.bz2', true),
      ('redeclipse', 'Red Eclipse 2.0.0', 'redeclipse.sh', 1, '.tar.bz2', false),
      ('sauerbraten', 'Sauerbraten 2020 Edition', 'bin_unix/linux_64_client', 1, '.tar.bz2', true),
      ('doom', 'Zandronum', 'zandronum', 0, '.tar.bz2', false),
    ]) {
      final mLin = clientsFor(linux, key).firstWhere((m) => m.name == name);
      expect(mLin.windowsFallback, isFalse, reason: '$key / $name must be native Linux');
      expect(mLin.exe, linExe, reason: '$key / $name');
      expect(mLin.client!.installer, isFalse, reason: '$key / $name must unpack archive on Linux');
      expect(mLin.client!.strip, strip, reason: '$key / $name');
      expect(mLin.client!.url.toLowerCase(), endsWith(suffix), reason: '$key / $name');
      expect(mLin.info.toLowerCase(), isNot(contains('proton')), reason: '$key / $name');

      final mWin = clientsFor(win, key).firstWhere((m) => m.name == name);
      expect(mWin.client!.manual, winManual, reason: '$key / $name Windows manual flag');
    }

    // Doom: Odamex, LZDoom via Proton/Wine; Zandronum and UZDoom (5.0.4) stay native Linux
    final doomClients = clientsFor(linux, 'doom');
    expect(doomClients.map((m) => m.name), containsAll(<String>['Odamex', 'Zandronum', 'UZDoom', 'LZDoom']));
    expect(doomClients.any((m) => m.name == 'GZDoom'), isFalse);
    expect(doomClients.any((m) => m.name == 'Brutal Doom'), isFalse);
    expect(doomClients.firstWhere((m) => m.name == 'Odamex').windowsFallback, isTrue);
    expect(doomClients.firstWhere((m) => m.name == 'Zandronum').windowsFallback, isFalse);
    expect(doomClients.firstWhere((m) => m.name == 'Zandronum').exe, 'zandronum');
    expect(doomClients.firstWhere((m) => m.name == 'UZDoom').windowsFallback, isFalse);
    expect(doomClients.firstWhere((m) => m.name == 'UZDoom').exe, 'UZDoom.AppImage');
    expect(doomClients.firstWhere((m) => m.name == 'UZDoom').info, 'Version 5.0.4');

    // Teeworlds: DDNet 20.3 and Teeworlds 0.7.5 are both native Linux
    final teeClients = clientsFor(linux, 'teeworlds');
    expect(teeClients.firstWhere((m) => m.name == 'DDNet 20.3').windowsFallback, isFalse);
    expect(teeClients.firstWhere((m) => m.name == 'DDNet 20.3').exe, 'DDNet');
    expect(teeClients.firstWhere((m) => m.name == 'Teeworlds 0.7.5').windowsFallback, isFalse);
    expect(teeClients.firstWhere((m) => m.name == 'Teeworlds 0.7.5').exe, 'teeworlds');

    // Added FOSS multiplayer clients on Linux
    expect(clientsFor(linux, 'openra_ca').single.exe, 'CombinedArms.AppImage');
    expect(clientsFor(linux, 'openra_hv').single.exe, 'OpenHV.AppImage');
    expect(clientsFor(linux, 'ss14').single.exe, 'SS14.Launcher');
    expect(clientsFor(linux, 'openrct2').single.exe, 'OpenRCT2.AppImage');
    final luantiLin = clientsFor(linux, 'luanti').single;
    expect(luantiLin.windowsFallback, isFalse);
    expect(luantiLin.client!.manual, isTrue);
    expect(luantiLin.client!.page, 'https://github.com/luanti-org/luanti/releases');

    // Manual browser-link installer titles stay visible in catalog without executing installers
    for (final key in const <String>['multitheftauto', 'unreal', 'ut99', 'ut2004', 'warsow', 'samp']) {
      final list = clientsFor(win, key).where((m) => m.steamApp == 0).toList();
      expect(list, hasLength(1), reason: key);
      expect(list.single.client!.manual, isTrue, reason: key);
      expect(list.single.client!.page, startsWith('https://'), reason: key);
    }

    // installer-kind-linux, installer-linux, and eula-linux are forbidden in user own-*.yml files
    expect(
      () => parseManifests(
        'game: ut99\nname: Custom\nexe-linux: ut-bin\ninstaller-kind-linux: linux-sh\nitems:\n  - name: C\n    url-linux: https://example.test/install.sh\n    sha256-linux: ${'a' * 64}\n    required: yes\n',
        'own-ut99.yml',
        'linux',
        own: true,
      ),
      throwsA(isA<ManifestError>()),
    );
    for (final itemField in const <String>['installer-linux: no', 'eula-linux: https://legal.epicgames.com/en-US/epicgames/tos']) {
      expect(
        () => parseManifests(
          'game: ut99\nname: Custom\nexe-linux: ut-bin\nitems:\n  - name: C\n    url-linux: https://example.test/app.tar.xz\n    sha256-linux: ${'a' * 64}\n    $itemField\n    required: yes\n',
          'own-ut99.yml',
          'linux',
          own: true,
        ),
        throwsA(isA<ManifestError>()),
      );
    }

    // Native Linux wins in etlegacy.yml (single portable client, no installer row)
    final etLin = clientsFor(linux, 'wolfenstein_et');
    expect(etLin, hasLength(1));
    expect(etLin.single.windowsFallback, isFalse);
    expect(etLin.single.exe, 'etl.x86_64');

    // Core native Linux games stay untouched
    for (final (key, exe) in const <(String, String)>[
      ('jediacademy', 'openjk.x86_64'),
      ('quakeworld', 'ezQuake-x86_64.AppImage'),
      ('netquake', 'vkQuake.AppImage'),
      ('quake3', 'ioquake3.x86_64'),
      ('xonotic', 'xonotic-linux64-sdl'),
      ('unvanquished', 'daemon'),
      ('openra_ra', 'OpenRA-Red-Alert.AppImage'),
    ]) {
      final m = clientsFor(linux, key).first;
      expect(m.windowsFallback, isFalse, reason: '$key must stay native Linux');
      expect(m.exe, exe, reason: key);
    }

    // Shared-URL item OS overrides (into-linux / only-linux) apply even without url-linux
    final iortcwWin = clientsFor(win, 'rtcw').firstWhere((m) => m.name == 'ioRTCW');
    final iortcwLin = clientsFor(linux, 'rtcw').firstWhere((m) => m.name == 'ioRTCW');
    final patchWin = iortcwWin.items.firstWhere((i) => i.name.contains('1.41 patch data'));
    final patchLin = iortcwLin.items.firstWhere((i) => i.name.contains('1.41 patch data'));
    expect(patchWin.into, 'iortcw-1.51c-win-x64/');
    expect(patchLin.into, 'iortcw-1.51c-linux-x86_64/');

    final sharedOnly = parseManifests(
      'game: rtcw\nname: Test\nexe: a.exe\nexe-linux: a\nitems:\n'
      '  - name: Client\n'
      '    url: https://github.com/o/r/releases/download/v1/win.zip\n'
      '    sha256: ${'a' * 64}\n'
      '    url-linux: https://github.com/o/r/releases/download/v1/lin.tar.gz\n'
      '    sha256-linux: ${'b' * 64}\n'
      '    required: yes\n'
      '  - name: Shared Data\n'
      '    url: https://github.com/o/r/releases/download/v1/data.zip\n'
      '    sha256: ${'c' * 64}\n'
      '    only: [win/]\n'
      '    only-linux: [lin/]\n',
      'test.yml',
      'linux',
    ).single;
    expect(sharedOnly.extras.single.only, ['lin/']);
  });
}
