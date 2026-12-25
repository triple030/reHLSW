import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;

void main() {
  final c = shippedCatalog();

  group('vrisingConnectToken & vrisingConnectUrl', () {
    test('matches live-verified StunBase64URL test vectors', () {
      expect(
        vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 9877, expectPassword: false, persistenceVersion: 4),
        'AgMAAP4oTQAqTRAA',
      );
      expect(
        vrisingConnectToken(ipv4: '134.255.221.187', gamePort: 9876, queryPort: 9877, expectPassword: false, persistenceVersion: 4),
        'Ane7_w0pTQAqTRAA',
      );
      expect(
        vrisingConnectUrl(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 9877),
        'steam://run/1604030//connect=AgMAAP4oTQAqTRAA/',
      );
      expect(
        vrisingConnectUrl(ipv4: '134.255.221.187', gamePort: 9876, queryPort: 9877),
        'steam://run/1604030//connect=Ane7_w0pTQAqTRAA/',
      );
      expect(steamUrlRx.hasMatch('steam://run/1604030//connect=AgMAAP4oTQAqTRAA/'), isTrue);
      expect(steamUrlRx.hasMatch('steam://run/1604030//connect=Ane7_w0pTQAqTRAA/'), isTrue);
    });

    test('sets expectPassword bit (bit 81) and encodes persistenceVersion (bits 82..89)', () {
      final unlocked = vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 9877, expectPassword: false, persistenceVersion: 4)!;
      final locked = vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 9877, expectPassword: true, persistenceVersion: 4)!;
      expect(locked, isNot(unlocked));
      expect(locked.length, 16);
      expect(locked.contains('='), isFalse);

      final uBytes = base64Url.decode(unlocked);
      final lBytes = base64Url.decode(locked);
      expect(uBytes.length, 12);
      expect(lBytes.length, 12);
      // Bit 81 is byte 10, bit 1 (0x02).
      expect(lBytes[10] ^ uBytes[10], 0x02);
      for (var i = 0; i < 12; i++) {
        if (i != 10) expect(lBytes[i], uBytes[i], reason: 'byte $i');
      }

      // persistenceVersion = 5 -> byte 10 bits 2..7 hold (5 << 2) = 0x14 (with bit 1 = 0).
      final pv5 = vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 9877, expectPassword: false, persistenceVersion: 5)!;
      final pv5Bytes = base64Url.decode(pv5);
      expect((pv5Bytes[10] >> 2) | ((pv5Bytes[11] & 0x03) << 6), 5);
    });

    test('rejects invalid IPv4, hostnames, and out-of-range ports or persistenceVersion', () {
      expect(vrisingConnectToken(ipv4: 'vrising.example.org', gamePort: 9876), isNull);
      expect(vrisingConnectToken(ipv4: '999.1.2.3', gamePort: 9876), isNull);
      expect(vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 0), isNull);
      expect(vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 65536), isNull);
      expect(vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, queryPort: -1), isNull);
      expect(vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 65536), isNull);
      expect(vrisingConnectToken(ipv4: '127.0.0.1', gamePort: 9876, persistenceVersion: 256), isNull);
      expect(vrisingConnectUrl(ipv4: '127.0.0.1', gamePort: 9876, appId: 0), isNull);
    });
  });

  group('readVRisingPersistenceVersion & SteamLibrary.appInstallDir', () {
    test('reads PersistenceVersion from VRising_Data/VersionDataSettings.json and falls back to 4', () {
      final fs = MemLibFs();
      const installDir = r'D:\SteamLibrary\steamapps\common\VRising';
      const settingsPath = r'D:\SteamLibrary\steamapps\common\VRising\VRising_Data\VersionDataSettings.json';

      expect(readVRisingPersistenceVersion(fs, null), 4);
      expect(readVRisingPersistenceVersion(fs, ''), 4);
      expect(readVRisingPersistenceVersion(fs, installDir), 4);

      fs.put(settingsPath, utf8.encode('{"PersistenceVersion": 7, "Other": "x"}'));
      expect(readVRisingPersistenceVersion(fs, installDir), 7);

      // UTF-8 BOM and string integer are tolerated.
      fs.put(settingsPath, [0xEF, 0xBB, 0xBF, ...utf8.encode('{"PersistenceVersion": "9"}')]);
      expect(readVRisingPersistenceVersion(fs, installDir), 9);

      // Corrupt or out-of-range values fall back to 4.
      fs.put(settingsPath, utf8.encode('{broken json'));
      expect(readVRisingPersistenceVersion(fs, installDir), 4);

      fs.put(settingsPath, utf8.encode('{"PersistenceVersion": 0}'));
      expect(readVRisingPersistenceVersion(fs, installDir), 4);

      fs.put(settingsPath, utf8.encode('{"PersistenceVersion": 999}'));
      expect(readVRisingPersistenceVersion(fs, installDir), 4);
    });

    test('SteamLibrary.appInstallDir finds installed app 1604030 across libraries', () {
      final fs = MemLibFs()..mkdirs(r'C:\Steam\steamapps');
      fs.put(
        r'C:\Steam\steamapps\appmanifest_1604030.acf',
        utf8.encode('"AppState"\n{\n  "appid" "1604030"\n  "name" "V Rising"\n  "StateFlags" "4"\n  "installdir" "VRising"\n}\n'),
      );
      final steam = SteamLibrary(
        fs,
        registry: MapRegistry({r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'}),
        windows: true,
      );
      final dir = steam.appInstallDir(vrisingSteamAppId);
      expect(dir, r'C:\Steam\steamapps\common\VRising');
      expect(steam.appInstallDir(999999), isNull);
    });
  });

  group('V Rising StartPlan & JoinFlow', () {
    final vrising = c.byKey('vrising')!;

    test('catalog metadata disables steam://connect and CLI passwords', () {
      expect(vrising.steamApp, 1604030);
      expect(vrising.steamRun, isTrue);
      expect(vrising.passwordMode, 'none');
      expect(vrising.joinArgs, isEmpty);
      expect(steamUrl(vrising, vrising.name, '134.255.221.187', 9876), isNull);
    });

    test('planStart always returns steam://run/1604030//connect=<token>/ URI (never -applaunch or bare exe)', () {
      const entry = JoinEntry(
        id: 'vr-1',
        title: 'V Rising',
        exe: r'D:\SteamLibrary\steamapps\common\VRising\VRising.exe',
        gameKey: 'vrising',
        steamAppId: 1604030,
        direct: true,
      );
      final plan = planStart(
        entry,
        def: vrising,
        join: const JoinTarget(
          [],
          ipv4: '134.255.221.187',
          port: 9877,
          gamePort: 9876,
          queryPort: 9877,
          locked: false,
          persistenceVersion: 4,
          game: 'V Rising',
        ),
        windows: true,
        steamClientExe: r'C:\Steam\steam.exe',
      );
      expect(plan.kind, StartKind.steam);
      expect(plan.spec, isNull, reason: 'must never use steam.exe -applaunch');
      expect(plan.url, 'steam://run/1604030//connect=Ane7_w0pTQAqTRAA/');
      expect(plan.steamExe, entry.exe);
      expect(plan.joinShown, 'steam://run/1604030//connect=Ane7_w0pTQAqTRAA/');

      // Launch (without join) still respects direct exe setting.
      final launchPlan = planStart(entry, def: vrising, windows: true);
      expect(launchPlan.kind, StartKind.program);
      expect(launchPlan.spec!.file, entry.exe);
    });

    test('JoinFlow resolves hostname to IPv4, skips password prompt on locked server, sets expectPassword, and uses persistenceVersion', () async {
      const entry = JoinEntry(
        id: 'vr-1',
        title: 'V Rising',
        exe: r'D:\SteamLibrary\steamapps\common\VRising\VRising.exe',
        gameKey: 'vrising',
        steamAppId: 1604030,
        useSteam: true,
      );

      // 1. Unlocked hostname server -> resolves IPv4 and opens verified URI (never -applaunch).
      {
        final clock = FakeClock();
        final ui = ScriptUi();
        final launcher = FakeLauncher();
        final flow = JoinFlow(
          catalog: c,
          clock: clock,
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(MemStore()),
          settings: <String, String>{},
          history: History(),
          log: JoinLog(),
          entries: const [entry],
          resolve: (host, ms) async => host == 'play.vrising.example' ? '134.255.221.187' : null,
          findSteamExe: () => r'C:\Steam\steam.exe',
        );
        final out = await clock.run(() => flow.connect(
              const JoinRow(host: 'play.vrising.example', port: 9876, qport: 9877, game: 'V Rising', locked: false),
              asked: true,
            ));
        expect(out.kind, 'steam');
        expect(out.detail, 'steam://run/1604030//connect=Ane7_w0pTQAqTRAA/');
        expect(launcher.started, isEmpty);
        expect(launcher.opened, ['steam://run/1604030//connect=Ane7_w0pTQAqTRAA/']);
        expect(ui.asked, isEmpty);
      }

      // 2. Locked server -> no reHLSW password dialog, expectPassword=true, custom PersistenceVersion read from install dir.
      {
        var pwPrompted = false;
        String? seenDir;
        final clock = FakeClock();
        final ui = ScriptUi()
          ..pw = (_) {
            pwPrompted = true;
            return const PasswordReply('ignored', false);
          };
        final launcher = FakeLauncher();
        final flow = JoinFlow(
          catalog: c,
          clock: clock,
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(MemStore()),
          settings: <String, String>{},
          history: History(),
          log: JoinLog(),
          entries: const [entry],
          findSteamExe: () => r'C:\Steam\steam.exe',
          vrisingPersistenceVersion: (dir) {
            seenDir = dir;
            return 6;
          },
        );
        final out = await clock.run(() => flow.connect(
              const JoinRow(host: '127.0.0.1', port: 9876, qport: 9877, game: 'V Rising', locked: true),
              asked: true,
            ));
        final expectedUrl = vrisingConnectUrl(ipv4: '127.0.0.1', gamePort: 9876, queryPort: 9877, expectPassword: true, persistenceVersion: 6)!;
        expect(pwPrompted, isFalse);
        expect(seenDir, r'D:\SteamLibrary\steamapps\common\VRising');
        expect(out.kind, 'steam');
        expect(out.detail, expectedUrl);
        expect(launcher.started, isEmpty);
        expect(launcher.opened, [expectedUrl]);
      }

      // 3. No library entry but installed in Steam -> opens URI directly on Steam choice (never -applaunch).
      {
        final clock = FakeClock();
        final ui = ScriptUi()..answer = (t, b) => 'Steam';
        final launcher = FakeLauncher();
        final flow = JoinFlow(
          catalog: c,
          clock: clock,
          ui: ui,
          launcher: launcher,
          passwords: SavedPasswords(MemStore()),
          settings: <String, String>{},
          history: History(),
          log: JoinLog(),
          entries: const [],
          steamInstalled: (app) => app == 1604030,
          findSteamExe: () => r'C:\Steam\steam.exe',
        );
        final out = await clock.run(() => flow.connect(
              const JoinRow(host: '127.0.0.1', port: 9876, qport: 9877, game: 'V Rising', locked: false),
              asked: true,
            ));
        expect(out.kind, 'steam');
        expect(out.detail, 'steam://run/1604030//connect=AgMAAP4oTQAqTRAA/');
        expect(launcher.started, isEmpty);
        expect(launcher.opened, ['steam://run/1604030//connect=AgMAAP4oTQAqTRAA/']);
      }
    });
  });

  group('Direct Steam joins for hellletloose and risingstorm2', () {
    test('risingstorm2 uses game port via steam.exe -applaunch 418460 +connect <ip>:<gamePort> and skips password prompt', () async {
      final rs2 = c.byKey('risingstorm2')!;
      expect(rs2.steamApp, 418460);
      expect(rs2.steamRun, isTrue);
      expect(rs2.antiCheat, isTrue);
      expect(rs2.passwordMode, 'none');
      expect(isLauncherGame(rs2), isFalse);
      expect(steamUrl(rs2, rs2.name, '198.51.100.20', 7777), isNull);

      const entry = JoinEntry(
        id: 'rs2-1',
        title: 'Rising Storm 2: Vietnam',
        exe: r'D:\SteamLibrary\steamapps\common\Rising Storm 2\Binaries\Win64\VNGame.exe',
        gameKey: 'risingstorm2',
        steamAppId: 418460,
        direct: true,
      );
      var pwPrompted = false;
      final clock = FakeClock();
      final ui = ScriptUi()
        ..pw = (_) {
          pwPrompted = true;
          return const PasswordReply('secret', false);
        };
      final launcher = FakeLauncher();
      final flow = JoinFlow(
        catalog: c,
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(MemStore()),
        settings: <String, String>{},
        history: History(),
        log: JoinLog(),
        entries: const [entry],
        resolve: (host, ms) async => '198.51.100.20',
        findSteamExe: () => r'C:\Steam\steam.exe',
      );
      final out = await clock.run(() => flow.connect(
            const JoinRow(host: 'rs2.example.org', port: 7777, qport: 27015, game: 'Rising Storm 2: Vietnam', locked: true),
            asked: true,
          ));
      expect(pwPrompted, isFalse);
      expect(out.kind, 'steam');
      expect(launcher.opened, isEmpty);
      expect(launcher.started.single.file, r'C:\Steam\steam.exe');
      expect(launcher.started.single.args, ['-applaunch', '418460', '+connect', '198.51.100.20:7777']);
    });
  });
}
