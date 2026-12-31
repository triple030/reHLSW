import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/debug_log_file.dart';
import 'package:rehlsw/core/error_log.dart';
import 'package:rehlsw/core/queries_adapter.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

void main() {
  tearDown(() {
    DebugLog.sink = null;
    DebugLog.resetOnce();
  });

  test('DebugLog is off by default and no-ops safely when disabled', () {
    expect(DebugLog.sink, isNull);
    expect(DebugLog.enabled, isFalse);
    expect(() => DebugLog.log('scan', 'refreshAll start game=counterstrike16 purge=true'), returnsNormally);
    expect(DebugLog.logOnce('k1', 'asset', 'miss kind=icon key=test'), isFalse);
  });

  test('DebugLogFile.resolvePath activates only on explicit flag or env var and respects skipEnv', () {
    const userDir = '/tmp/rehlsw_user';
    final expectedDefault = DebugLogFile.normalizePath('$userDir${Platform.pathSeparator}debug.log');

    expect(DebugLogFile.resolvePath(const <String>[], const <String, String>{}, userDir: userDir), isNull);
    expect(
      DebugLogFile.resolvePath(const <String>['--dark'], const <String, String>{'REHLSW_DEBUG_LOG': '0'}, userDir: userDir),
      isNull,
    );
    expect(
      DebugLogFile.resolvePath(const <String>['--debug-log'], const <String, String>{}, userDir: userDir),
      expectedDefault,
    );
    expect(
      DebugLogFile.resolvePath(const <String>['--debug-log=/var/tmp/custom.log'], const <String, String>{}, userDir: userDir),
      DebugLogFile.normalizePath('/var/tmp/custom.log'),
    );
    expect(
      DebugLogFile.resolvePath(const <String>[], const <String, String>{'REHLSW_DEBUG_LOG': '1'}, userDir: userDir),
      expectedDefault,
    );
    expect(
      DebugLogFile.resolvePath(
        const <String>[],
        const <String, String>{'REHLSW_DEBUG_LOG': '1'},
        userDir: userDir,
        skipEnv: true,
      ),
      isNull,
    );
    expect(
      DebugLogFile.resolvePath(
        const <String>['--debug-log=/var/tmp/override.log'],
        const <String, String>{'REHLSW_DEBUG_LOG': '1'},
        userDir: userDir,
      ),
      DebugLogFile.normalizePath('/var/tmp/override.log'),
    );

    if (Platform.isWindows) {
      final mixed = DebugLogFile.resolvePath(
        const <String>['--debug-log'],
        const <String, String>{},
        userDir: r'C:/Users/Peer/Release/data/user',
      );
      expect(mixed, r'C:\Users\Peer\Release\data\user\debug.log');
      expect(mixed, isNot(contains('/')));
      expect(DebugLogFile.normalizePath(r'\\server/share/logs//debug.log'), r'\\server\share\logs\debug.log');
    }
  });

  test('DebugLogFile.isSafeLogPath rejects control chars, UNC/device prefixes, and Windows reserved names', () {
    expect(DebugLogFile.isSafeLogPath(''), isFalse);
    expect(DebugLogFile.isSafeLogPath('/tmp/bad\x00.log', windows: false), isFalse);
    expect(DebugLogFile.isSafeLogPath('/tmp/bad\n.log', windows: false), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'\\server\share\debug.log', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath('//server/share/debug.log', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'\\.\pipe\rehlsw', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'\\?\C:\Temp\debug.log', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'C:\Temp\CON', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'C:\Temp\nul.log', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'C:\Temp\COM1.txt', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'C:\Temp\LPT9', windows: true), isFalse);
    expect(DebugLogFile.isSafeLogPath(r'C:\Temp\debug.log', windows: true), isTrue);
    expect(DebugLogFile.isSafeLogPath('/tmp/debug.log', windows: false), isTrue);
  });

  test('DebugLogFile buffers, flushes on err/flush/close, scrubs user paths, rejects directories, and rotates', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_debug_log_test_');
    addTearDown(() {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });
    final dirAsFile = Directory('${tmp.path}${Platform.pathSeparator}as_dir')..createSync();
    final badWriter = DebugLogFile(dirAsFile.path);
    expect(badWriter.open(), isFalse);
    expect(badWriter.openFailed, isTrue);

    final logPath = '${tmp.path}${Platform.pathSeparator}debug.log';
    final prevPath = DebugLogFile.prevPathOf(logPath);
    expect(prevPath, '${tmp.path}${Platform.pathSeparator}debug.prev.log');

    final fixedNow = DateTime(2026, 12, 27, 19, 5, 9, 42);
    final writer = DebugLogFile(logPath, maxBytes: 220, now: () => fixedNow)..attach();
    addTearDown(writer.close);

    expect(DebugLog.enabled, isTrue);
    DebugLog.log('live', '1.2.3.4:27015 ok ping=14ms info=yes players=8 rules=32 chal=cached burstPkts=2 rtt=16ms');
    // Buffered until flush() / threshold / timer / err / close.
    expect(File(logPath).existsSync(), isFalse);
    writer.flush();

    final firstContent = File(logPath).readAsStringSync();
    expect(
      firstContent,
      '2026-12-27 19:05:09.042 [live] 1.2.3.4:27015 ok ping=14ms info=yes players=8 rules=32 chal=cached burstPkts=2 rtt=16ms\n',
    );

    // err tag flushes synchronously and user paths / URL credentials are scrubbed.
    DebugLog.log('err', r'failed at C:\Users\Alice\dir /home/bob/x /Users/carol/y https://u:p@example.com/a');
    final afterErr = File(logPath).readAsStringSync();
    expect(afterErr, contains(r'C:\Users\<user>\dir'));
    expect(afterErr, contains('/home/<user>/x'));
    expect(afterErr, contains('/Users/<user>/y'));
    expect(afterErr, contains('https://***@example.com/a'));
    expect(afterErr, isNot(contains('Alice')));
    expect(afterErr, isNot(contains('bob')));
    expect(afterErr, isNot(contains('carol')));
    expect(afterErr, isNot(contains('u:p@')));

    // Write additional lines to exceed maxBytes (220) and trigger rotation.
    DebugLog.log('scan', 'refreshAll start game=counterstrike16 purge=true');
    DebugLog.log('scan', 'refreshAll done game=counterstrike16 listed=50 answered=48 silent=2 elapsed=1200ms');
    writer.flush();

    expect(File(prevPath).existsSync(), isTrue);
    expect(File(logPath).existsSync(), isTrue);
    expect(File(logPath).readAsStringSync(), contains('refreshAll done'));
    expect(File(logPath).lengthSync(), lessThanOrEqualTo(220));

    writer.close();
    expect(DebugLog.enabled, isFalse);
  });

  test('DebugLog.scrub, isSensitiveKey, safeVal, logOnce, and ErrorLog mirror work cleanly', () {
    const raw =
        'connect 1.2.3.4:27015 +password hunter2 --password "my secret" '
        '+set password setpass ServerPassword=svpw sv_setsteamaccount GSLT9999 '
        'steam://connect/1.2.3.4:27015/joinpw '
        'steam://run/10//+connect%201.2.3.4:27015%20%2Bpassword%20encpw%20-console '
        '-password%3Dencpw2%20-game '
        'https://alice:topsecret@example.com/feed '
        'rcon_password superrcon sv_password=clanpass '
        'url=https://api.steampowered.com/test?key=0123456789ABCDEF0123456789ABCDEF&limit=10 '
        'REHLSW_STEAM_KEY=FEDCBA9876543210 Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig '
        'token=tok_live_987654321 api_key=key_abc123\nnextline';

    final clean = DebugLog.scrub(raw);
    for (final secret in const <String>[
      'hunter2',
      'my secret',
      'setpass',
      'svpw',
      'GSLT9999',
      'joinpw',
      'encpw',
      'encpw2',
      'topsecret',
      'superrcon',
      'clanpass',
      '0123456789ABCDEF0123456789ABCDEF',
      'FEDCBA9876543210',
      'eyJhbGciOiJIUzI1NiJ9',
      'tok_live_987654321',
      'key_abc123',
    ]) {
      expect(clean, isNot(contains(secret)), reason: 'must scrub $secret');
    }
    expect(clean, isNot(contains('\n')));

    // Safe diagnostic metadata remains intact.
    expect(clean, contains('connect 1.2.3.4:27015'));
    expect(clean, contains('&limit=10'));
    expect(clean, contains('-console'));
    expect(clean, contains('-game'));
    expect(clean, contains('nextline'));

    // Cap line length before regex scrubbing.
    final huge = 'a' * 3000;
    expect(DebugLog.scrub(huge).length, DebugLog.maxLineLength + 3);

    // Sensitive keys vs false-positive non-sensitive keys.
    expect(DebugLog.safeVal('steam.key', 'SECRET123'), '***');
    expect(DebugLog.safeVal('rcon.pass', 'hunter2'), '***');
    expect(DebugLog.safeVal('rconpassword', 'hunter2'), '***');
    expect(DebugLog.safeVal('auth.token', 'tok123'), '***');
    expect(DebugLog.safeVal('keywords', 'vac,secure,eu'), 'vac,secure,eu');
    expect(DebugLog.safeVal('srv.rcon', 'true'), 'true');
    expect(DebugLog.safeVal('hint.steamKey', '1'), '1');
    expect(DebugLog.safeVal('ui.skin', 'reHLSW'), 'reHLSW');

    final seen = <(String, String)>[];
    DebugLog.sink = (tag, msg) => seen.add((tag, msg));
    expect(DebugLog.logOnce('asset:icon:foo', 'asset', 'miss kind=icon key=foo'), isTrue);
    expect(DebugLog.logOnce('asset:icon:foo', 'asset', 'miss kind=icon key=foo'), isFalse);
    expect(seen.length, 1);

    final errLog = ErrorLog()
      ..onAdd = (line) {
        if (DebugLog.enabled) DebugLog.log('err', line);
      };
    errLog.add('sample error with rcon_password mysecret');
    expect(seen.last.$1, 'err');
    expect(seen.last.$2, isNot(contains('mysecret')));
  });

  test('AdaptiveGoldsrcTracker emits delta live logs, 30s summary, stop line, and raw 0xfe rxTypes', () async {
    final clock = FakeClock();
    final fake = FakeNetwork(clock, replyDelayMs: 5);
    final cat = Catalog.build(MapCatalogFiles(const <String, String>{}));
    const d = GameDef(key: 'counterstrike16', name: 'Counter-Strike 1.6', family: 'goldsrc', steamApp: 10);
    final env = QueryEnv(catalog: cat, net: fake, clock: clock);
    final q = Queries(env);
    final adapter = GoldsrcQueryAdapter();
    const host = '198.51.100.7';
    const port = 27015;
    const chal = <int>[0x11, 0x22, 0x33, 0x44];
    final infoReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x54, ...'Source Engine Query\x00'.codeUnits];
    final infoReply = <int>[
      0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48,
      ...'Delta Test\x00de_dust2\x00cstrike\x00Counter-Strike\x00'.codeUnits,
      10, 0, 8, 16, 0, 0x64, 0x6C, 0, 1,
      ...'1.1.2.7\x00'.codeUnits,
    ];
    // Split 0x44 player reply (2 fragments with 0xFE FF FF FF GoldSrc split header).
    final fullPlayers = Uint8List.fromList(<int>[
      0xFF, 0xFF, 0xFF, 0xFF, 0x44, 1,
      0, ...'Alice\x00'.codeUnits, 5, 0, 0, 0, 0, 0, 0x80, 0x3F,
    ]);
    final split0 = <int>[0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 0x02, ...fullPlayers.sublist(0, 10)];
    final split1 = <int>[0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 0x12, ...fullPlayers.sublist(10)];
    final rulesReply = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x45, 0, 0];

    fake.udpServer(host, port)
      ..on(infoReq, <List<int>>[
        <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x41, ...chal],
      ])
      ..on(<int>[...infoReq, ...chal], <List<int>>[infoReply])
      ..on(<int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 0xFF, 0xFF, 0xFF, 0xFF], <List<int>>[
        <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x41, ...chal],
      ])
      ..on(<int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, ...chal], <List<int>>[split0, split1])
      ..on(<int>[0xFF, 0xFF, 0xFF, 0xFF, 0x56, ...chal], <List<int>>[rulesReply]);

    final lines = <String>[];
    DebugLog.sink = (tag, msg) {
      if (tag == 'live') lines.add(msg);
    };

    final tracker = AdaptiveGoldsrcTracker(q, d, host, port, adapter: adapter);
    await clock.run(() async {
      await tracker.start();
      await clock.delay(35000);
      tracker.stop();
    }, limitMs: 60000);

    expect(lines.any((l) => l.startsWith('start ')), isTrue);
    expect(lines.any((l) => l.contains('rxTypes=') && l.contains('0xfe')), isTrue);
    expect(lines.any((l) => l.startsWith('summary game=counterstrike16 $host:$port ')), isTrue);
    expect(lines.any((l) => l.startsWith('stop game=counterstrike16 $host:$port ')), isTrue);
    // Steady-state cached ok ticks are suppressed (far fewer than 30 per-tick lines).
    final tickLines = lines.where((l) => l.startsWith('game=counterstrike16 ')).length;
    expect(tickLines, lessThan(6));
  });

  test('DebugPerfMonitor is strictly opt-in, skips idle windows, emits compact perf line, and detaches on stop', () {
    ui.TimingsCallback? registered;
    var addCalls = 0;
    var removeCalls = 0;
    var rowBuildCounter = 10;
    int? fakeRssMb = 148;

    final mon = DebugPerfMonitor(
      interval: const Duration(hours: 1),
      rssMb: () => fakeRssMb,
      rowBuilds: () => rowBuildCounter,
      addTimingsCallback: (cb) {
        addCalls++;
        registered = cb;
      },
      removeTimingsCallback: (cb) {
        if (identical(registered, cb)) {
          removeCalls++;
          registered = null;
        }
      },
    );

    // Off when DebugLog is disabled: zero registrations, zero allocations.
    expect(DebugLog.enabled, isFalse);
    expect(mon.start(), isFalse);
    expect(mon.active, isFalse);
    expect(addCalls, 0);
    expect(registered, isNull);

    final logged = <(String, String)>[];
    DebugLog.sink = (tag, msg) => logged.add((tag, msg));

    expect(mon.start(), isTrue);
    expect(mon.active, isTrue);
    expect(addCalls, 1);
    expect(registered, isNotNull);

    // Idle window (0 rendered frames) must not emit any [perf] line.
    mon.flush();
    expect(logged, isEmpty);

    // Feed 3 synthetic frame timings (one janky > 16.67 ms) and advance rowBuilds delta.
    rowBuildCounter = 45;
    registered!(<ui.FrameTiming>[
      ui.FrameTiming(
        vsyncStart: 0,
        buildStart: 0,
        buildFinish: 2000,
        rasterStart: 2000,
        rasterFinish: 4000,
        rasterFinishWallTime: 4000,
      ),
      ui.FrameTiming(
        vsyncStart: 16000,
        buildStart: 16000,
        buildFinish: 20000,
        rasterStart: 20000,
        rasterFinish: 23000,
        rasterFinishWallTime: 23000,
      ),
      ui.FrameTiming(
        vsyncStart: 32000,
        buildStart: 32000,
        buildFinish: 44000,
        rasterStart: 44000,
        rasterFinish: 54000,
        rasterFinishWallTime: 54000,
      ),
    ]);
    mon.flush();

    expect(logged, hasLength(1));
    expect(logged.single.$1, 'perf');
    final line = logged.single.$2;
    expect(line, contains('frames=3 '));
    expect(line, contains('buildP50Ms=4.0 '));
    expect(line, contains('buildP95Ms=12.0 '));
    expect(line, contains('rasterP50Ms=3.0 '));
    expect(line, contains('rasterP95Ms=10.0 '));
    expect(line, contains('jank16=1 '));
    expect(line, contains('rssMb=148 '));
    expect(line, contains('rowBuilds=35'));

    // Next flush with null RSS (web-style) omits rssMb cleanly.
    logged.clear();
    fakeRssMb = null;
    rowBuildCounter = 45;
    registered!(<ui.FrameTiming>[
      ui.FrameTiming(
        vsyncStart: 0,
        buildStart: 0,
        buildFinish: 1000,
        rasterStart: 1000,
        rasterFinish: 2000,
        rasterFinishWallTime: 2000,
      ),
    ]);
    mon.flush();
    expect(logged, hasLength(1));
    expect(logged.single.$2, isNot(contains('rssMb=')));
    expect(logged.single.$2, contains('rowBuilds=0'));

    mon.stop();
    expect(mon.active, isFalse);
    expect(removeCalls, 1);
    expect(registered, isNull);
  });
}
