import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/linux_runner.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show NeverDl;
import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

class _FakeLinuxFs extends LinuxRunnerFs {
  _FakeLinuxFs({
    Set<String>? files,
    Set<String>? executables,
    Set<String>? dirs,
    Map<String, String>? texts,
  }) : _files = <String>{...?files, ...?executables, ...?texts?.keys},
       _executables = <String>{...?executables},
       _dirs = <String>{...?dirs},
       _texts = <String, String>{...?texts} {
    for (final p in <String>[..._files, ..._dirs]) {
      _registerParents(p);
    }
  }

  final Set<String> _files;
  final Set<String> _executables;
  final Set<String> _dirs;
  final Map<String, String> _texts;

  void _registerParents(String path) {
    var cur = _norm(path);
    while (true) {
      final i = cur.lastIndexOf('/');
      if (i <= 0) {
        if (i == 0) {
          _dirs.add('/');
        }
        break;
      }
      cur = cur.substring(0, i);
      _dirs.add(cur);
    }
  }

  static String _norm(String path) {
    var p = path.replaceAll(r'\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  @override
  bool fileExists(String path) => _files.contains(_norm(path));

  @override
  bool isExecutable(String path) => _executables.contains(_norm(path));

  @override
  bool dirExists(String path) => _dirs.contains(_norm(path));

  @override
  List<String> listDirs(String path) {
    final base = _norm(path);
    final prefix = base == '/' ? '/' : '$base/';
    final out = <String>{};
    for (final d in _dirs) {
      if (d.length <= prefix.length || !d.startsWith(prefix)) {
        continue;
      }
      final rest = d.substring(prefix.length);
      if (!rest.contains('/')) {
        out.add(rest);
      }
    }
    final list = out.toList()..sort();
    return list;
  }

  @override
  List<String> listFiles(String path) {
    final base = _norm(path);
    final prefix = base == '/' ? '/' : '$base/';
    final out = <String>{};
    for (final f in _files) {
      if (f.length <= prefix.length || !f.startsWith(prefix)) {
        continue;
      }
      final rest = f.substring(prefix.length);
      if (!rest.contains('/')) {
        out.add(rest);
      }
    }
    final list = out.toList()..sort();
    return list;
  }

  @override
  String? readText(String path, {int maxBytes = 4096}) => _texts[_norm(path)];
}

void main() {
  const home = '/home/alice';
  const exe = '/home/alice/Games/Counter-Strike 1.5/hl.exe';
  const workDir = '/home/alice/Games/Counter-Strike 1.5';
  const gameArgs = <String>['-game', 'cstrike', '+connect', '198.51.100.10:27015'];

  Map<String, String> baseEnv({
    String path = '/usr/local/bin:/usr/bin:/bin',
    String? runner,
    String? wined3d,
    String? xdgDataHome,
    String? protonPath,
    String? gameId,
    String? vkIcdFilenames,
  }) => <String, String>{
    'HOME': home,
    'PATH': path,
    'REHLSW_RUNNER': ?runner,
    'REHLSW_WINED3D': ?wined3d,
    'XDG_DATA_HOME': ?xdgDataHome,
    'PROTONPATH': ?protonPath,
    'GAMEID': ?gameId,
    'VK_ICD_FILENAMES': ?vkIcdFilenames,
  };

  group('umu-run preference and environment', () {
    test('prefers umu-run over Steam Proton and Wine, passing discovered PROTONPATH', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '/usr/bin/umu-run',
          '/usr/bin/wine',
          '$home/.local/share/Steam/compatibilitytools.d/GE-Proton9-25/proton',
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/radeon_icd.x86_64.json',
        },
        texts: const <String, String>{
          '/sys/class/drm/card0/device/vendor': '0x1002\n',
          '/sys/class/drm/card0/device/device': '0x73df\n',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final res = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir);

      expect(res.error, isNull);
      final plan = res.plan!;
      expect(plan.kind, LinuxRunnerKind.umu);
      expect(plan.executable, '/usr/bin/umu-run');
      expect(plan.arguments, <String>[exe, ...gameArgs]);
      expect(plan.prefixDir, '$home/.local/share/rehlsw/prefixes/counter-strike-15');
      expect(plan.environment['GAMEID'], '0');
      expect(plan.environment['WINEPREFIX'], plan.prefixDir);
      expect(
        plan.environment['PROTONPATH'],
        '$home/.local/share/Steam/compatibilitytools.d/GE-Proton9-25',
      );
      expect(plan.environment.containsKey('PROTON_USE_WINED3D'), isFalse);
    });

    test('uses ~/.local/bin/umu-run without PROTONPATH when no Proton is installed', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '$home/.local/bin/umu-run',
          '/usr/bin/wine',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/radeon_icd.x86_64.json',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final res = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir);

      expect(res.error, isNull);
      final plan = res.plan!;
      expect(plan.kind, LinuxRunnerKind.umu);
      expect(plan.executable, '$home/.local/bin/umu-run');
      expect(plan.environment['GAMEID'], '0');
      expect(plan.environment['WINEPREFIX'], '$home/.local/share/rehlsw/prefixes/counter-strike-15');
      expect(plan.environment.containsKey('PROTONPATH'), isFalse);
    });

    test('preserves explicit PROTONPATH and GAMEID when set in environment', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '/usr/bin/umu-run',
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
        },
        files: const <String>{'/usr/share/vulkan/icd.d/radeon_icd.x86_64.json'},
      );

      final runner = LinuxRunner(
        fs: fs,
        environment: baseEnv(protonPath: '/opt/custom-proton', gameId: 'umu-default'),
      );
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;

      expect(plan.environment['PROTONPATH'], '/opt/custom-proton');
      expect(plan.environment['GAMEID'], 'umu-default');
    });
  });

  group('Steam Proton and GE-Proton discovery and sorting', () {
    test('sorts newest GE-Proton first, then Experimental, then newest numbered Proton, ignoring dirs without proton script', () {
      final fs = _FakeLinuxFs(
        files: const <String>{
          '$home/.local/share/Steam/compatibilitytools.d/GE-Proton9-7/proton',
          '$home/.local/share/Steam/compatibilitytools.d/GE-Proton10-4/proton',
          '$home/.local/share/Steam/compatibilitytools.d/GE-Proton9-25/proton',
          '$home/.local/share/Steam/compatibilitytools.d/GE-Proton-Broken/README.md',
          '$home/.local/share/Steam/steamapps/common/Proton 7.0/proton',
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
          '$home/.local/share/Steam/steamapps/common/Proton 9.0 (Beta)/proton',
          '$home/.local/share/Steam/steamapps/common/Proton 10.0/proton',
          '$home/.local/share/Steam/steamapps/common/Proton 8.0/proton',
          '$home/.local/share/Steam/steamapps/common/Proton - Experimental/proton',
          '$home/.local/share/Steam/steamapps/common/Proton EasyAntiCheat Runtime/eac.so',
          '$home/.local/share/Steam/steamapps/common/Proton BattlEye Runtime/be.so',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final protons = runner.discoverProtons();

      expect(
        protons.map((p) => p.name).toList(),
        <String>[
          'GE-Proton10-4',
          'GE-Proton9-25',
          'GE-Proton9-7',
          'Proton - Experimental',
          'Proton 10.0',
          'Proton 9.0',
          'Proton 9.0 (Beta)',
          'Proton 8.0',
          'Proton 7.0',
        ],
      );
    });

    test('launches direct Steam Proton when umu-run is absent, including Flatpak Steam', () {
      const flatpakSteam = '$home/.var/app/com.valvesoftware.Steam/.local/share/Steam';
      const protonScript = '$flatpakSteam/steamapps/common/Proton 9.0/proton';
      final fs = _FakeLinuxFs(
        executables: const <String>{
          protonScript,
          '/usr/bin/wine',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/intel_icd.x86_64.json',
        },
        texts: const <String, String>{
          '/sys/class/drm/card0/device/vendor': '0x8086\n',
          '/sys/class/drm/card0/device/device': '0x9a49\n',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final res = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir);

      expect(res.error, isNull);
      final plan = res.plan!;
      expect(plan.kind, LinuxRunnerKind.proton);
      expect(plan.executable, protonScript);
      expect(plan.arguments, <String>['run', exe, ...gameArgs]);
      expect(plan.environment['STEAM_COMPAT_DATA_PATH'], plan.prefixDir);
      expect(plan.environment['STEAM_COMPAT_CLIENT_INSTALL_PATH'], flatpakSteam);
      expect(plan.environment.containsKey('PROTON_USE_WINED3D'), isFalse);
    });

    test('discovers Proton under ~/.steam/debian-installation', () {
      const debSteam = '$home/.steam/debian-installation';
      const protonScript = '$debSteam/steamapps/common/Proton 8.0/proton';
      final fs = _FakeLinuxFs(files: const <String>{protonScript});

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final protons = runner.discoverProtons();

      expect(protons, hasLength(1));
      expect(protons.first.scriptPath, protonScript);
      expect(protons.first.steamRoot, debSteam);
    });
  });

  group('Wine fallback and REHLSW_RUNNER override', () {
    test('falls back to system wine with per-game WINEPREFIX when umu-run and Proton are missing', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/wine'},
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final res = runner.resolve(
        exePath: '/home/alice/Games/Quake 3/quake3.exe',
        gameArgs: const <String>['+connect', '198.51.100.2:27960'],
        workDir: '/home/alice/Games/Quake 3',
      );

      expect(res.error, isNull);
      final plan = res.plan!;
      expect(plan.kind, LinuxRunnerKind.wine);
      expect(plan.executable, '/usr/bin/wine');
      expect(plan.arguments, const <String>['/home/alice/Games/Quake 3/quake3.exe', '+connect', '198.51.100.2:27960']);
      expect(plan.prefixDir, '$home/.local/share/rehlsw/prefixes/quake-3');
      expect(plan.environment, <String, String>{'WINEPREFIX': plan.prefixDir});
    });

    test('REHLSW_RUNNER overrides auto-detection order for wine, proton, and umu', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '/usr/bin/umu-run',
          '/usr/bin/wine',
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
        },
        files: const <String>{'/usr/share/vulkan/icd.d/radeon_icd.x86_64.json'},
      );

      final winePlan = LinuxRunner(fs: fs, environment: baseEnv(runner: 'wine'))
          .resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir)
          .plan!;
      expect(winePlan.kind, LinuxRunnerKind.wine);
      expect(winePlan.executable, '/usr/bin/wine');

      final protonPlan = LinuxRunner(fs: fs, environment: baseEnv(runner: 'proton'))
          .resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir)
          .plan!;
      expect(protonPlan.kind, LinuxRunnerKind.proton);
      expect(protonPlan.arguments.first, 'run');

      final umuPlan = LinuxRunner(fs: fs, environment: baseEnv(runner: 'umu'))
          .resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir)
          .plan!;
      expect(umuPlan.kind, LinuxRunnerKind.umu);
      expect(umuPlan.executable, '/usr/bin/umu-run');
    });

    test('REHLSW_RUNNER returns clear error when the requested runner is not installed', () {
      final fs = _FakeLinuxFs(executables: const <String>{'/usr/bin/wine'});

      final res = LinuxRunner(fs: fs, environment: baseEnv(runner: 'proton'))
          .resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir);

      expect(res.plan, isNull);
      expect(res.error, contains('proton'));
      expect(res.error, contains(LinuxRunner.missingRunnerMessage));
    });

    test('returns actionable error when neither umu-run, Proton, nor wine is installed', () {
      final fs = _FakeLinuxFs();
      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final res = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir);

      expect(res.plan, isNull);
      expect(res.error, LinuxRunner.missingRunnerMessage);
    });
  });

  group('Vulkan capability check and PROTON_USE_WINED3D fallback', () {
    test('sets PROTON_USE_WINED3D=1 on Intel 965GM (0x8086:0x2a02) even when Mesa ICD JSONs exist', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/intel_icd.x86_64.json',
          '/usr/share/vulkan/icd.d/lvp_icd.x86_64.json',
        },
        texts: const <String, String>{
          '/sys/class/drm/card0/device/vendor': '0x8086\n',
          '/sys/class/drm/card0/device/device': '0x2a02\n',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      expect(runner.hasHardwareVulkan(), isFalse);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.environment['PROTON_USE_WINED3D'], '1');
    });

    test('sets PROTON_USE_WINED3D=1 when only lavapipe (lvp_icd) is present', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
        files: const <String>{'/usr/share/vulkan/icd.d/lvp_icd.x86_64.json'},
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      expect(runner.hasHardwareVulkan(), isFalse);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.environment['PROTON_USE_WINED3D'], '1');
    });

    test('sets PROTON_USE_WINED3D=1 when no Vulkan ICDs exist at all', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      expect(runner.hasHardwareVulkan(), isFalse);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.environment['PROTON_USE_WINED3D'], '1');
    });

    test('respects VK_ICD_FILENAMES pointing only to lavapipe', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
        files: const <String>{
          '/usr/share/vulkan/icd.d/radeon_icd.x86_64.json',
          '/usr/share/vulkan/icd.d/lvp_icd.x86_64.json',
        },
      );

      final runner = LinuxRunner(
        fs: fs,
        environment: baseEnv(vkIcdFilenames: '/usr/share/vulkan/icd.d/lvp_icd.x86_64.json'),
      );
      expect(runner.hasHardwareVulkan(), isFalse);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.environment['PROTON_USE_WINED3D'], '1');
    });

    test('does NOT set PROTON_USE_WINED3D when hardware Vulkan GPU and ICD exist', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/radeon_icd.x86_64.json',
          '/usr/share/vulkan/icd.d/lvp_icd.x86_64.json',
        },
        texts: const <String, String>{
          '/sys/class/drm/card0/device/vendor': '0x1002\n',
          '/sys/class/drm/card0/device/device': '0x73df\n',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      expect(runner.hasHardwareVulkan(), isTrue);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.environment.containsKey('PROTON_USE_WINED3D'), isFalse);
    });

    test('does NOT set PROTON_USE_WINED3D on dual-GPU system with legacy Intel plus dedicated AMD', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
        files: const <String>{'/usr/share/vulkan/icd.d/radeon_icd.x86_64.json'},
        texts: const <String, String>{
          '/sys/class/drm/card0/device/vendor': '0x8086\n',
          '/sys/class/drm/card0/device/device': '0x2a02\n',
          '/sys/class/drm/card1/device/vendor': '0x1002\n',
          '/sys/class/drm/card1/device/device': '0x67df\n',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      expect(runner.hasHardwareVulkan(), isTrue);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.environment.containsKey('PROTON_USE_WINED3D'), isFalse);
    });

    test('REHLSW_WINED3D=1 forces WineD3D and REHLSW_WINED3D=0 disables it', () {
      final hwFs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
        files: const <String>{'/usr/share/vulkan/icd.d/radeon_icd.x86_64.json'},
      );
      final forcedOn = LinuxRunner(fs: hwFs, environment: baseEnv(wined3d: '1'))
          .resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir)
          .plan!;
      expect(forcedOn.environment['PROTON_USE_WINED3D'], '1');

      final noVulkanFs = _FakeLinuxFs(executables: const <String>{'/usr/bin/umu-run'});
      final forcedOff = LinuxRunner(fs: noVulkanFs, environment: baseEnv(wined3d: '0'))
          .resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir)
          .plan!;
      expect(forcedOff.environment.containsKey('PROTON_USE_WINED3D'), isFalse);
    });
  });

  group('prefix slug generation and prefixes directory', () {
    test('produces clean safe slugs and blocks path traversal', () {
      expect(
        LinuxRunner.prefixSlug('/games/Counter-Strike 1.5/hl.exe', workDir: '/games/Counter-Strike 1.5'),
        'counter-strike-15',
      );
      expect(
        LinuxRunner.prefixSlug('/games/Quake 3/quake3.exe', workDir: '/games/Quake 3/'),
        'quake-3',
      );
      expect(
        LinuxRunner.prefixSlug('/games/UT2004/System/UT2004.exe', workDir: '/games/UT2004/System'),
        'ut2004',
      );
      expect(
        LinuxRunner.prefixSlug('/games/My Game (2004) [v1.2]!/bin/game.exe'),
        'my-game-2004-v12',
      );
      expect(
        LinuxRunner.prefixSlug('../../../', workDir: '../../..'),
        'default',
      );
      expect(
        LinuxRunner.prefixSlug('!!!...???', workDir: '   ...   '),
        'default',
      );

      final longName = 'a' * 120;
      final slug = LinuxRunner.prefixSlug('/games/$longName/game.exe', workDir: '/games/$longName');
      expect(slug.length, lessThanOrEqualTo(64));
      expect(RegExp(r'^[a-z0-9_-]+$').hasMatch(slug), isTrue);
    });

    test('resolves prefixesDir precedence: explicit > dataDir > XDG_DATA_HOME > HOME', () {
      final fs = _FakeLinuxFs();

      expect(
        LinuxRunner(
          fs: fs,
          environment: baseEnv(xdgDataHome: '/xdg/data'),
          prefixesDir: '/custom/prefixes/',
          dataDir: '/app/data',
        ).resolvePrefixesDir(),
        '/custom/prefixes',
      );

      expect(
        LinuxRunner(
          fs: fs,
          environment: baseEnv(xdgDataHome: '/xdg/data'),
          dataDir: '/app/data/',
        ).resolvePrefixesDir(),
        '/app/data/prefixes',
      );

      expect(
        LinuxRunner(
          fs: fs,
          environment: baseEnv(xdgDataHome: '/xdg/data/'),
        ).resolvePrefixesDir(),
        '/xdg/data/rehlsw/prefixes',
      );

      expect(
        LinuxRunner(
          fs: fs,
          environment: baseEnv(),
        ).resolvePrefixesDir(),
        '$home/.local/share/rehlsw/prefixes',
      );
    });
  });

  group('Windows installer translation and LinuxInstallerTrust', () {
    test('converts POSIX paths to Wine Z:\\ paths and translates NSIS /D= and Inno /DIR=', () {
      expect(LinuxRunner.toWinePath('/home/alice/Games/UT99'), r'Z:\home\alice\Games\UT99');
      expect(LinuxRunner.toWinePath('/home/alice/My Games/UT99/'), r'Z:\home\alice\My Games\UT99');
      expect(LinuxRunner.toWinePath('/'), r'Z:\');
      expect(LinuxRunner.toWinePath('C:/Games/UT99/'), r'C:\Games\UT99');
      expect(LinuxRunner.toWinePath(''), '');

      expect(
        LinuxRunner.translateInstallerArgs('/D=/home/alice/Games/UnrealTournament'),
        const <String>[r'/D=Z:\home\alice\Games\UnrealTournament'],
      );
      expect(
        LinuxRunner.translateInstallerArgs('/DIR="/home/alice/My Games/Warsow"'),
        const <String>[r'/DIR=Z:\home\alice\My Games\Warsow'],
      );
      expect(LinuxRunner.translateInstallerArgs(''), isEmpty);
    });

    test('resolveInstaller strips .rehlsw-installer so installer shares the game Wine/Proton prefix', () {
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
        files: const <String>{'/usr/share/vulkan/icd.d/radeon_icd.x86_64.json'},
      );
      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      const installerExe = '/home/alice/Games/UnrealTournament/.rehlsw-installer/UT_GOTY.exe';
      final res = runner.resolveInstaller(
        exePath: installerExe,
        rawArgs: '/D=/home/alice/Games/UnrealTournament',
      );

      expect(res.error, isNull);
      final plan = res.plan!;
      expect(plan.kind, LinuxRunnerKind.umu);
      expect(plan.executable, '/usr/bin/umu-run');
      expect(plan.arguments, const <String>[installerExe, r'/D=Z:\home\alice\Games\UnrealTournament']);
      // Exact same prefix slug as launching System/UnrealTournament.exe later.
      final launchPlan = runner.resolve(
        exePath: '/home/alice/Games/UnrealTournament/System/UnrealTournament.exe',
        gameArgs: const <String>[],
        workDir: '/home/alice/Games/UnrealTournament/System',
      ).plan!;
      expect(plan.prefixDir, launchPlan.prefixDir);
      expect(plan.prefixDir, '$home/.local/share/rehlsw/prefixes/unrealtournament');
    });

    test('LinuxInstallerTrust verifies SHA-256 and rejects tampered or oversized files', () {
      final dir = Directory.systemTemp.createTempSync('rehlsw_linux_trust_');
      addTearDown(() {
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
        }
      });
      final file = File('${dir.path}/setup.exe')..writeAsBytesSync(const <int>[0x4D, 0x5A, 1, 2, 3, 4]);
      final digest = sha256Hex(file.readAsBytesSync());
      const trust = LinuxInstallerTrust();

      expect(trust.signerName(file.path), '');
      expect(trust.check(file.path, 'Any Signer'), 'Signature checks need Windows.');

      final held = trust.hold(file.path, digest);
      expect(held, isNotNull);
      held!.release();

      expect(trust.hold(file.path, '0' * 64), isNull);
      expect(trust.hold(file.path, digest, maxBytes: 2), isNull);
      expect(trust.hold('${dir.path}/missing.exe', digest), isNull);
    });
  });

  group('Proton-installed .exe launch and join routing on Linux', () {
    test('Games -> Launch and Servers -> Connect route Proton-installed JK2MV .exe through wine -> LinuxRunner', () async {
      final mem = MemLibFs();
      final jk2Entry = LibraryEntry(id: 'jk2-linux-proton')
        ..title = 'Jedi Knight 2'
        ..gameKey = 'jediknight2'
        ..path = '/home/alice/Games/JediKnight2'
        ..exePath = '/home/alice/Games/JediKnight2/jk2mvmp.exe'
        ..clientName = 'JK2MV (64 bit)'
        ..connectArgs = '+connect <ADDRPORT>';
      final lib = AppLibrary(
        catalog,
        Library(mem, '/user')..entries.add(jk2Entry),
        clients: loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'linux'),
        fs: mem,
        transport: NeverDl(),
      );

      // 1. Games -> Launch builds LaunchSpec('wine', [exe]) on Linux.
      final startPlan = launchPlanOf(lib, jk2Entry, windows: false);
      expect(startPlan.kind, StartKind.program);
      expect(startPlan.spec!.file, 'wine');
      expect(startPlan.spec!.args, const <String>['/home/alice/Games/JediKnight2/jk2mvmp.exe']);
      expect(startPlan.spec!.workDir, '/home/alice/Games/JediKnight2');

      // 2. Servers -> Connect builds LaunchSpec('wine', [exe, '+connect', 'addr:port']) on Linux.
      final launcher = FakeLauncher();
      final jc = JoinController(
        model: model(),
        ui: ScriptUi(),
        launcher: launcher,
        store: MemStore(),
        system: FakeSystem(),
        library: lib,
        windows: false,
      );
      addTearDown(jc.dispose);

      final srv = ListRow(
        rec('JK2 FFA', '198.51.100.22', 28070, game: catalog.byKey('jediknight2')!.name),
        query: const Endpoint('198.51.100.22', 28070),
      );
      final out = await jc.connect(srv, force: true);
      expect(out.kind, 'started');
      expect(launcher.started, hasLength(1));
      final spec = launcher.started.single;
      expect(spec.file, 'wine');
      expect(spec.args, const <String>['/home/alice/Games/JediKnight2/jk2mvmp.exe', '+connect', '198.51.100.22:28070']);

      // 3. LinuxRunner resolves that LaunchSpec to umu-run/Proton/Wine cleanly.
      final fs = _FakeLinuxFs(
        executables: const <String>{'/usr/bin/umu-run'},
        files: const <String>{'/usr/share/vulkan/icd.d/radeon_icd.x86_64.json'},
      );
      final resolved = LinuxRunner(fs: fs, environment: baseEnv()).resolve(
        exePath: spec.args.first,
        gameArgs: spec.args.sublist(1),
        workDir: spec.workDir,
      );
      expect(resolved.error, isNull);
      expect(resolved.plan!.kind, LinuxRunnerKind.umu);
      expect(resolved.plan!.arguments, spec.args);
      expect(resolved.plan!.prefixDir, '$home/.local/share/rehlsw/prefixes/jediknight2');
    });
  });

  group('Managed runnersDir GE-Proton priority and hasProton()', () {
    test('prefers managed <userDir>/runners/GE-Proton over stock wine without Steam', () {
      const runnersDir = '$home/.config/rehlsw/runners';
      const geDir = '$runnersDir/GE-Proton11-19-x86_64';
      const geProton = '$geDir/proton';
      final fs = _FakeLinuxFs(
        executables: const <String>{
          geProton,
          '/usr/bin/wine',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/intel_icd.x86_64.json',
        },
        texts: const <String, String>{
          '/sys/class/drm/card0/device/vendor': '0x8086\n',
          '/sys/class/drm/card0/device/device': '0x2a02\n',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv(), runnersDir: runnersDir);
      expect(runner.hasProton(), isTrue);
      expect(runner.hasWine(), isTrue);

      final res = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir);
      expect(res.error, isNull);
      final plan = res.plan!;
      expect(plan.kind, LinuxRunnerKind.proton);
      expect(plan.executable, geProton);
      expect(plan.arguments, <String>['run', exe, ...gameArgs]);
      expect(plan.environment['STEAM_COMPAT_DATA_PATH'], plan.prefixDir);
      expect(plan.environment['STEAM_COMPAT_CLIENT_INSTALL_PATH'], runnersDir);
      expect(plan.environment['PROTON_USE_WINED3D'], '1');
    });

    test('pairs managed <userDir>/runners/GE-Proton with umu-run when umu-run is installed', () {
      const runnersDir = '$home/.config/rehlsw/runners';
      const geDir = '$runnersDir/GE-Proton11-19-x86_64';
      final fs = _FakeLinuxFs(
        executables: const <String>{
          '/usr/bin/umu-run',
          '/usr/bin/wine',
          '$geDir/proton',
          '$home/.local/share/Steam/compatibilitytools.d/GE-Proton9-25/proton',
        },
        files: const <String>{
          '/usr/share/vulkan/icd.d/radeon_icd.x86_64.json',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv(), runnersDir: runnersDir);
      final plan = runner.resolve(exePath: exe, gameArgs: gameArgs, workDir: workDir).plan!;
      expect(plan.kind, LinuxRunnerKind.umu);
      expect(plan.executable, '/usr/bin/umu-run');
      expect(plan.environment['PROTONPATH'], geDir);
    });

    test('ignores .part staging folders in runnersDir and compares -x86_64 versions accurately', () {
      const runnersDir = '$home/.config/rehlsw/runners';
      final fs = _FakeLinuxFs(
        files: const <String>{
          '$runnersDir/.ge-proton-GE-Proton99-1.part/proton',
          '$runnersDir/GE-Proton11-19-x86_64/proton',
          '$runnersDir/GE-Proton10-4/proton',
          '$home/.local/share/Steam/steamapps/common/Proton 9.0/proton',
        },
      );

      final runner = LinuxRunner(fs: fs, environment: baseEnv(), runnersDir: runnersDir);
      final protons = runner.discoverProtons();
      expect(
        protons.map((p) => p.name).toList(),
        const <String>['GE-Proton11-19-x86_64', 'GE-Proton10-4', 'Proton 9.0'],
      );
    });

    test('hasProton() is false when only stock wine is installed and true with GE-Proton', () {
      final wineOnly = LinuxRunner(
        fs: _FakeLinuxFs(executables: const <String>{'/usr/bin/wine'}),
        environment: baseEnv(),
        runnersDir: '$home/.config/rehlsw/runners',
      );
      expect(wineOnly.hasProton(), isFalse);
      expect(wineOnly.hasWine(), isTrue);

      final nothing = LinuxRunner(
        fs: _FakeLinuxFs(),
        environment: baseEnv(),
        runnersDir: '$home/.config/rehlsw/runners',
      );
      expect(nothing.hasProton(), isFalse);
      expect(nothing.hasWine(), isFalse);

      final withGe = LinuxRunner(
        fs: _FakeLinuxFs(
          executables: const <String>{'$home/.config/rehlsw/runners/GE-Proton11-19-x86_64/proton'},
        ),
        environment: baseEnv(),
        runnersDir: '$home/.config/rehlsw/runners',
      );
      expect(withGe.hasProton(), isTrue);
    });

    test('resolveRunnersDir() precedence: explicit > dataDir > HOME', () {
      final fs = _FakeLinuxFs();
      expect(
        LinuxRunner(fs: fs, environment: baseEnv(), runnersDir: '/custom/runners/', dataDir: '/app/data').resolveRunnersDir(),
        '/custom/runners',
      );
      expect(
        LinuxRunner(fs: fs, environment: baseEnv(), dataDir: '/app/data/').resolveRunnersDir(),
        '/app/data/runners',
      );
      expect(
        LinuxRunner(fs: fs, environment: baseEnv()).resolveRunnersDir(),
        '$home/.config/rehlsw/runners',
      );
    });
  });


  group('Linux runner check in GamesFlows', () {
    Future<BuildContext> pumpHost(WidgetTester t) async {
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      late BuildContext ctx;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Overlay(
              key: UniqueKey(),
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (c) {
                    ctx = c;
                    return const SizedBox.expand();
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      return ctx;
    }

    testWidgets('proceeds without prompt when Steam Proton or system Wine is already installed', (t) async {
      final ctx = await pumpHost(t);
      final entry = LibraryEntry(id: 'jk2')..exePath = '/home/alice/Games/JK2/jk2mvmp.exe';

      for (final exe in const <String>['/user/runners/GE-Proton11-19-x86_64/proton', '/usr/bin/wine']) {
        final fs = MemLibFs();
        final lib = AppLibrary(catalog, Library(fs, '/user'), fs: fs, transport: NeverDl());
        var asked = false;
        final flows = GamesFlows(
          lib,
          plat.Settings(),
          sys: GamesSys(
            windows: false,
            linuxRunner: LinuxRunner(
              fs: _FakeLinuxFs(executables: <String>{exe}),
              environment: baseEnv(),
              runnersDir: '/user/runners',
            ),
            askDialog: (_, _, _, _) async {
              asked = true;
              return 'OK';
            },
          ),
        );
        expect(await flows.beforeLaunch(ctx, entry), isTrue, reason: exe);
        expect(asked, isFalse, reason: exe);
      }
    });

    testWidgets('shows a plain Proton or Wine required notice when neither is installed', (t) async {
      final ctx = await pumpHost(t);
      final entry = LibraryEntry(id: 'jk2')..exePath = '/home/alice/Games/JK2/jk2mvmp.exe';
      final mem = MemLibFs();
      final lib = AppLibrary(catalog, Library(mem, '/user'), fs: mem, transport: NeverDl());
      final prompts = <(String, String, List<String>)>[];
      final flows = GamesFlows(
        lib,
        plat.Settings(),
        sys: GamesSys(
          windows: false,
          linuxRunner: LinuxRunner(
            fs: _FakeLinuxFs(),
            environment: baseEnv(),
            runnersDir: '/user/runners',
          ),
          askDialog: (_, title, text, buttons) async {
            prompts.add((title, text, buttons));
            return 'OK';
          },
        ),
      );

      expect(await flows.beforeLaunch(ctx, entry), isFalse);
      expect(prompts, hasLength(1));
      expect(prompts.single.$1, 'Proton or Wine required');
      expect(prompts.single.$2, LinuxRunner.missingRunnerMessage);
      expect(prompts.single.$3, const <String>['OK']);
    });
  });
  group('Intel Gen4 software GL child process env sanitization', () {
    test('strips injected LIBGL_ALWAYS_SOFTWARE and merges game overrides when REHLSW_INJECTED_SW_GL=1', () {
      final parent = <String, String>{
        'HOME': '/home/alice',
        'DISPLAY': ':0',
        'PATH': '/usr/bin:/bin',
        'LD_LIBRARY_PATH': '/opt/lib',
        'LIBGL_ALWAYS_SOFTWARE': '1',
        'REHLSW_INJECTED_SW_GL': '1',
        'REHLSW_NO_IMPELLER': '1',
      };

      final native = linuxChildProcessEnv(parentEnv: parent, isLinux: true);
      expect(native.includeParentEnvironment, isFalse);
      expect(native.environment, isNotNull);
      expect(native.environment!.containsKey('LIBGL_ALWAYS_SOFTWARE'), isFalse);
      expect(native.environment!.containsKey('REHLSW_INJECTED_SW_GL'), isFalse);
      expect(native.environment!.containsKey('REHLSW_NO_IMPELLER'), isFalse);
      expect(native.environment!['HOME'], '/home/alice');
      expect(native.environment!['DISPLAY'], ':0');
      expect(native.environment!['LD_LIBRARY_PATH'], '/opt/lib');

      final proton = linuxChildProcessEnv(
        parentEnv: parent,
        isLinux: true,
        overrides: const <String, String>{
          'STEAM_COMPAT_DATA_PATH': '/home/alice/.config/rehlsw/prefixes/ut99',
          'PROTON_USE_WINED3D': '1',
          'LD_LIBRARY_PATH': '/custom/game/lib',
        },
      );
      expect(proton.includeParentEnvironment, isFalse);
      expect(proton.environment!.containsKey('LIBGL_ALWAYS_SOFTWARE'), isFalse);
      expect(proton.environment!.containsKey('REHLSW_INJECTED_SW_GL'), isFalse);
      expect(proton.environment!.containsKey('REHLSW_NO_IMPELLER'), isFalse);
      expect(proton.environment!['DISPLAY'], ':0');
      expect(proton.environment!['STEAM_COMPAT_DATA_PATH'], '/home/alice/.config/rehlsw/prefixes/ut99');
      expect(proton.environment!['PROTON_USE_WINED3D'], '1');
      expect(proton.environment!['LD_LIBRARY_PATH'], '/custom/game/lib');
    });

    test('preserves user-explicit LIBGL_ALWAYS_SOFTWARE=1 when REHLSW_INJECTED_SW_GL is absent', () {
      final parent = <String, String>{
        'HOME': '/home/alice',
        'DISPLAY': ':0',
        'LIBGL_ALWAYS_SOFTWARE': '1',
      };

      final native = linuxChildProcessEnv(parentEnv: parent, isLinux: true);
      expect(native.includeParentEnvironment, isTrue);
      expect(native.environment, isNull);

      final wine = linuxChildProcessEnv(
        parentEnv: parent,
        isLinux: true,
        overrides: const <String, String>{'WINEPREFIX': '/home/alice/pfx'},
      );
      expect(wine.includeParentEnvironment, isTrue);
      expect(wine.environment, const <String, String>{'WINEPREFIX': '/home/alice/pfx'});
    });

    test('IoProcessLauncher strips injected sw GL for native games, Wine/Proton games, and xdg-open', () async {
      final tmp = Directory.systemTemp.createTempSync('rehlsw_swgl_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final nativeExe = File('${tmp.path}/ioquake3')..writeAsStringSync('#!/bin/sh\n');
      final winExe = File('${tmp.path}/UnrealTournament.exe')..writeAsStringSync('MZ');

      final injectedParent = <String, String>{
        'HOME': tmp.path,
        'DISPLAY': ':0',
        'PATH': '/usr/bin:/bin',
        'LIBGL_ALWAYS_SOFTWARE': '1',
        'REHLSW_INJECTED_SW_GL': '1',
        'REHLSW_NO_IMPELLER': '1',
      };
      final userParent = <String, String>{
        'HOME': tmp.path,
        'DISPLAY': ':0',
        'PATH': '/usr/bin:/bin',
        'LIBGL_ALWAYS_SOFTWARE': '1',
      };

      final calls = <({String exe, Map<String, String>? env, bool includeParent})>[];
      Future<Process> recordStart(
        String executable,
        List<String> arguments, {
        String? workingDirectory,
        Map<String, String>? environment,
        bool includeParentEnvironment = true,
        bool runInShell = false,
        ProcessStartMode mode = ProcessStartMode.normal,
      }) async {
        calls.add((exe: executable, env: environment, includeParent: includeParentEnvironment));
        return _FakeChildProcess(4242);
      }

      final runner = LinuxRunner(
        fs: _FakeLinuxFs(executables: const <String>{'/usr/bin/wine'}),
        environment: injectedParent,
        prefixesDir: '${tmp.path}/prefixes',
      );

      final injectedLauncher = IoProcessLauncher(
        linuxRunner: runner,
        parentEnvironment: injectedParent,
        isLinux: true,
        startProcess: recordStart,
      );

      // 1. Native Linux game (e.g. Quake 3 / NetQuake)
      expect(await injectedLauncher.start(LaunchSpec(nativeExe.path, const <String>['+connect', '1.2.3.4'], tmp.path)), isNull);
      expect(calls.last.exe, nativeExe.path);
      expect(calls.last.includeParent, isFalse);
      expect(calls.last.env!.containsKey('LIBGL_ALWAYS_SOFTWARE'), isFalse);
      expect(calls.last.env!.containsKey('REHLSW_INJECTED_SW_GL'), isFalse);
      expect(calls.last.env!.containsKey('REHLSW_NO_IMPELLER'), isFalse);
      expect(calls.last.env!['DISPLAY'], ':0');

      // 2. Windows .exe launched via LinuxRunner (Wine/Proton)
      expect(await injectedLauncher.start(LaunchSpec(winExe.path, const <String>['1.2.3.4'], tmp.path)), isNull);
      expect(calls.last.exe, '/usr/bin/wine');
      expect(calls.last.includeParent, isFalse);
      expect(calls.last.env!.containsKey('LIBGL_ALWAYS_SOFTWARE'), isFalse);
      expect(calls.last.env!.containsKey('REHLSW_INJECTED_SW_GL'), isFalse);
      expect(calls.last.env!.containsKey('REHLSW_NO_IMPELLER'), isFalse);
      expect(calls.last.env!['WINEPREFIX'], isNotEmpty);
      expect(calls.last.env!['DISPLAY'], ':0');

      // 3. steam:// link via xdg-open
      expect(await injectedLauncher.open('steam://connect/1.2.3.4:27015'), isNull);
      expect(calls.last.exe, endsWith('/xdg-open'));
      expect(calls.last.includeParent, isFalse);
      expect(calls.last.env!.containsKey('LIBGL_ALWAYS_SOFTWARE'), isFalse);

      // 4. User-explicit LIBGL_ALWAYS_SOFTWARE=1 without REHLSW_INJECTED_SW_GL=1 is preserved
      final userLauncher = IoProcessLauncher(
        linuxRunner: LinuxRunner(
          fs: _FakeLinuxFs(executables: const <String>{'/usr/bin/wine'}),
          environment: userParent,
          prefixesDir: '${tmp.path}/prefixes',
        ),
        parentEnvironment: userParent,
        isLinux: true,
        startProcess: recordStart,
      );
      expect(await userLauncher.start(LaunchSpec(nativeExe.path, const <String>[], tmp.path)), isNull);
      expect(calls.last.includeParent, isTrue);
      expect(calls.last.env, isNull);

      expect(await userLauncher.start(LaunchSpec(winExe.path, const <String>[], tmp.path)), isNull);
      expect(calls.last.includeParent, isTrue);
      expect(calls.last.env!['WINEPREFIX'], isNotEmpty);
    });

    test('discoverProtons finds Steam Proton under ~/.steam/steam and Snap Steam root', () {
      final fs = _FakeLinuxFs(
        files: const <String>{
          '$home/.steam/steam/steamapps/common/Proton 9.0/proton',
          '$home/snap/steam/common/.local/share/Steam/compatibilitytools.d/GE-Proton9-20/proton',
        },
      );
      final runner = LinuxRunner(fs: fs, environment: baseEnv());
      final found = runner.discoverProtons();
      expect(found.map((p) => p.name), containsAll(<String>['GE-Proton9-20', 'Proton 9.0']));
      expect(found.first.steamRoot, '$home/snap/steam/common/.local/share/Steam');
      expect(found.last.steamRoot, '$home/.steam/steam');
    });

  });
}

class _FakeChildProcess implements Process {
  _FakeChildProcess(this.pid);

  @override
  final int pid;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
