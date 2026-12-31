// 16 X100: a check run (--shot, --perf, --offscreen) starts no program, opens no link and stays on the loopback.
// Each test puts a counting part where the real one would be, lowest seam first, and asserts it was never reached.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/check_run.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/start_check.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw_core/io.dart' show IoDownloadTransport;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

/// Stands in for the real network: every call that would leave is counted.
class CountingNet implements Network, PinnedHttp {
  final List<String> calls = <String>[];
  @override
  Future<String?> resolve(String host, int timeoutMs) async {
    calls.add('resolve $host');
    return null;
  }

  @override
  Future<UdpLink?> udp(String host, int port) async {
    calls.add('udp $host:$port');
    return null;
  }

  @override
  Future<BulkUdp?> bulkUdp() async => _Bulk(this);
  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    calls.add('tcp $host:$port');
    return null;
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    calls.add('get $url');
    return null;
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    calls.add('http $host:$port$path');
    return null;
  }

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    calls.add('pinned $url');
    return null;
  }

  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async {
    calls.add('pin $url');
    return null;
  }
}

class _Bulk implements BulkUdp {
  _Bulk(this.net);
  final CountingNet net;
  @override
  Future<void> send(List<int> b, Endpoint to) async => net.calls.add('packet ${to.host}:${to.port}');
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async => null;
  @override
  void close() {}
}

class CountingDownloads implements DownloadTransport {
  int n = 0;
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    n++;
    return null;
  }
}

class CountingHttp implements plat.HttpTransport {
  final List<String> sent = <String>[];
  @override
  Future<plat.HttpAns> send(plat.HttpReq req, {required Duration timeout}) async {
    sent.add('${req.url}');
    return plat.HttpAns.bytes(200, const {}, const []);
  }

  @override
  void close() {}
}

class CountingDesktop extends StubDesktopPlatform {
  final List<String> calls = <String>[];
  @override
  Future<bool> registerDeepLink(String exePath) async {
    calls.add('register');
    return true;
  }

  @override
  Future<bool> unregisterDeepLink(String exePath) async {
    calls.add('unregister');
    return true;
  }
  @override
  Future<String?> pickExe(String title) async {
    calls.add('pickExe');
    return '/mock/games/picked.exe';
  }

  @override
  Future<String?> pickGameFile(String title) async {
    calls.add('pickGameFile');
    return '/mock/games/picked.exe';
  }

  @override
  Future<String?> pickImage(String title) async {
    calls.add('pickImage');
    return '/mock/games/picked.png';
  }

  @override
  Future<String?> pickFolder(String title) async {
    calls.add('pickFolder');
    return '/mock/games';
  }

  @override
  void openFolder(String path) => calls.add('openFolder');
  @override
  void revealFile(String filePath) => calls.add('revealFile');
  @override
  void openHttpsUrl(String url) => calls.add('openHttpsUrl');
  @override
  bool? isSteamAppRunning(int appId, {String exePath = '', String modFolder = ''}) => appId == 550;
}

void main() {
  tearDown(() => CheckRun.current = const CheckRun());

  test('16 X100: which start is a check run, and what the switches give', () {
    expect(CheckRun.of(const <String>[]).on, isFalse);
    expect(CheckRun.of(const ['--dark', '--show=connect']).on, isFalse, reason: 'a show alone is no check run');
    expect(CheckRun.of(const ['--live-net']).on, isFalse);
    for (final a in const ['--shot=/mock/out/a.png', '--perf=idle', '--offscreen']) {
      final c = CheckRun.of([a]);
      expect((c.on, c.offline, c.liveNet, c.startLog), (true, true, false, null), reason: a);
    }
    final live = CheckRun.of(const ['--offscreen', '--perf=scan', '--perf-log=/mock/out/perf.log', '--live-net']);
    expect((live.on, live.offline, live.startsFile), (true, false, '/mock/out/perf.log.starts.jsonl'));
    expect(CheckRun.of(const ['--shot=/mock/out/a.png']).startsFile, '/mock/out/a.png.starts.jsonl');
    expect(CheckRun.of(const ['--shot=/mock/out/a.png', '--start-log=/mock/chk/s.jsonl']).startsFile, '/mock/chk/s.jsonl');
    // no switch gives a check run the real launcher
    final l = FakeLauncher();
    for (final args in const [
      ['--shot=a.png', '--live-net'],
      ['--perf=scan', '--live-net', '--live-launcher', '--real'],
    ]) {
      expect(CheckRun.of(args).launcher(l), isA<CheckLauncher>(), reason: '$args');
    }
    expect(identical(const CheckRun().launcher(l), l), isTrue, reason: 'a normal run has the real launcher');
  });

  test('16 X100: the launcher of a check run starts no program and opens no link; the planned start is in the log', () async {
    final dir = Directory.systemTemp.createTempSync('rehlsw-check-run');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    final real = FakeLauncher();
    final shot = '${dir.path}${sep}a.png';
    final l = CheckRun.of(['--shot=$shot']).launcher(real);
    // a program of the library, a program beside the picture, a start with administrator rights, links
    final inside = '${dir.path}${sep}quake3.exe';
    expect(await l.start(const LaunchSpec('/mock/games/quake3/quake3.exe', ['+connect', '192.0.2.7:27960'], '/mock/games/quake3')), isNull);
    expect(await l.start(LaunchSpec(inside, const [], dir.path)), isNull);
    expect(await l.start(LaunchSpec(inside, const [], dir.path, shellLine: '')), isNull);
    expect(await l.open('steam://connect/192.0.2.7:27015'), isNull);
    expect(await l.open('https://store.steampowered.com/app/240/'), isNull);
    expect(real.started, isEmpty);
    expect(real.opened, isEmpty);
    final lines = [for (final x in File('$shot.starts.jsonl').readAsLinesSync()) jsonDecode(x) as Map<String, dynamic>];
    expect(lines.map((x) => x['started']), everyElement(isFalse));
    expect(lines.first['file'], '/mock/games/quake3/quake3.exe');
    expect(lines.first['args'], ['+connect', '192.0.2.7:27960']);
    expect(lines[3]['url'], 'steam://connect/192.0.2.7:27015');
    // only --start-log lets the program in its own folder start (the recorder); still no link, no other program
    final log = '${dir.path}${sep}s.jsonl';
    final r2 = FakeLauncher();
    final l2 = CheckRun.of(['--shot=$shot', '--start-log=$log']).launcher(r2);
    await l2.start(LaunchSpec(inside, const ['+set', 'r_mode', '4'], dir.path));
    await l2.start(const LaunchSpec('/mock/games/quake3/quake3.exe', [], '/mock/games/quake3'));
    await l2.open('steam://run/240//-console/');
    expect(r2.started.map((s) => s.file), [inside]);
    expect(r2.opened, isEmpty);
    // a run without a picture or a log records nowhere and starts nothing
    final r3 = FakeLauncher();
    await CheckRun.of(const ['--offscreen']).launcher(r3).start(LaunchSpec(inside, const [], dir.path));
    expect(r3.started, isEmpty);
  });

  test('16 X100: the network of a check run: lists, queries, masters and the LAN search send nothing; --live-net gives it back', () async {
    final real = CountingNet();
    final check = CheckRun.of(const ['--shot=a.png']);
    final clock = FakeClock();
    final env = QueryEnv(catalog: catalog, net: check.network(real), clock: clock);
    expect(env.raw, isA<LoopbackNetwork>());
    final net = CoreNet(env);
    final q3 = catalog.byKey('quake3')!, css = catalog.byKey('cs_source')!;
    await clock.run(() async {
      await net.scan(q3);
      await net.scan(css);
      await net.probe(q3, '192.168.1.20', 27960, 27960);
      await net.probe(null, 'example.org', 27015, 27015);
      await net.requery(q3, const [Endpoint('203.0.113.9', 27960), Endpoint('192.168.1.255', 27960)]);
      // the LAN search: no broadcast, no multicast, no sweep, no ping
      expect(await net.lanSearch([q3, css]), isEmpty);
    });
    expect(real.calls, isEmpty);
    expect((env.raw as LoopbackNetwork).refused, greaterThan(0), reason: 'the scans did ask');
    // the switch of the measuring tools
    final live = CheckRun.of(const ['--offscreen', '--perf=scan', '--live-net']);
    expect(identical(live.network(real), real), isTrue);
    expect(identical(const CheckRun().network(real), real), isTrue);
  });

  test('16 X100: downloads, release looks, the backend, updates and the crash upload send nothing', () async {
    final check = CheckRun.of(const ['--perf=idle']);
    final d = CountingDownloads();
    expect(await check.downloads(d).get('https://api.github.com/repos/a/b/releases/latest'), isNull);
    expect(await check.downloads(d).get('https://example.org/client.zip', head: true), isNull);
    expect(d.n, 0);
    final h = CountingHttp();
    for (final t in [check.http(h), check.backendHttp(h)!, check.backendHttp(null)!]) {
      for (final url in const ['https://backend.example.org/v1/news', 'https://github.com/a/b/releases/download/v1/x.zip', 'http://192.168.1.2/v1/crash']) {
        await expectLater(t.send(plat.HttpReq('POST', Uri.parse(url)), timeout: const Duration(seconds: 1)), throwsA(isA<SocketException>()), reason: url);
      }
    }
    expect(h.sent, isEmpty);
    // the local stack of the backend tests stays reachable
    await check.http(h).send(plat.HttpReq('GET', Uri.parse('https://127.0.0.1:18443/v1/news')), timeout: const Duration(seconds: 1));
    expect(h.sent, ['https://127.0.0.1:18443/v1/news']);
    // the library of a check run is built on it by itself
    CheckRun.current = check;
    expect(AppLibrary(catalog, Library(MemLibFs(), '/user')).transport, isNot(isA<IoDownloadTransport>()));
    CheckRun.current = const CheckRun();
    expect(identical(const CheckRun().downloads(d), d), isTrue);
    expect(const CheckRun().backendHttp(null), isNull);
  });

  test('16 X100: file dialogs answer as cancelled; Explorer, the browser and the link registration do nothing', () async {
    final real = CountingDesktop();
    final d = CheckRun.of(const ['--shot=a.png']).desktop(real);
    expect(await d.pickExe('t'), isNull);
    expect(await d.pickGameFile('t'), isNull);
    expect(await d.pickImage('t'), isNull);
    expect(await d.pickFolder('t'), isNull);
    d
      ..openFolder('/mock/games')
      ..revealFile('/mock/games/x.exe')
      ..openHttpsUrl('https://example.org/');
    await d.registerDeepLink('/mock/bin/rehlsw.exe');
    await d.unregisterDeepLink('/mock/bin/rehlsw.exe');
    expect(d.isSteamAppRunning(550), isTrue);
    expect(d.isSteamAppRunning(240), isFalse);
    expect(real.calls, isEmpty);
    expect(identical(const CheckRun().desktop(real), real), isTrue);
  });

  test('16 X100: no shortcut is written, Explorer is not started, no installer or restart runs', () async {
    final check = CheckRun.of(const ['--offscreen']);
    var n = 0;
    final sys = check.actions(
      GameActionSys(isDir: (_) => true, exists: (_) => true, write: (_, _) => n++, start: (_, _) async => n++, desktop: () => '/mock/desktop'),
    );
    await sys.start('explorer.exe', const ['/mock/games']);
    sys.write('/mock/desktop/Q.lnk', const [1, 2, 3]);
    expect(await check.shellStart((exe, args, waitMs, {cancel}) async {
      n++;
      return null;
    })('/mock/setup.exe', '/S', 1000), checkRunNote);
    await check.restart((exe, args) async => n++)('/mock/bin/rehlsw.exe', const ['--restart']);
    expect(n, 0);
    // the Games flows of a check run are built on it by themselves (a path that does not exist, in case they are not)
    CheckRun.current = check;
    final games = GamesSys.real();
    expect(games.redistRun, Platform.isWindows ? isNotNull : isNull);
  });

  test('16 X100: the real parts are made in one place each, behind the check run', () {
    String src(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');
    int count(String s, String what) => what.allMatches(s).length;
    final main = src('lib/main.dart');
    expect(main, contains('CheckRun.current = CheckRun.of(args)'));
    expect(main.indexOf('CheckRun.current = CheckRun.of(args)'), lessThan(main.indexOf('AppEnv.load(')), reason: 'set before any part is built');
    expect(main, matches(RegExp(r'check\.launcher\(\s*IoProcessLauncher\(')));
    expect(count(main, 'IoProcessLauncher('), 1);
    expect(main, contains('DesktopPlatform.current = check.desktop(DesktopPlatform.current)'));
    expect(main, contains('gameActionSys = check.actions(gameActionSys)'));
    expect(main, contains('check.restart(AppServices.realLaunch)'));
    expect(main, contains('check.logSocket(openLogSocket)'));
    expect(count(main, 'openLogSocket'), 2, reason: 'the import and the guarded use');
    final env = src('lib/core/env.dart');
    expect(env, contains('final ioNet = cio.IoNetwork(clock, allowOwnHttp: false);'));
    expect(env, contains('CheckRun.current.network(ioNet)'));
    expect(count(env, 'IoNetwork('), 1);
    final lib = src('lib/core/library.dart');
    expect(lib, contains('CheckRun.current.downloads(IoDownloadTransport())'));
    expect(count(lib, 'IoDownloadTransport('), 1);
    final services = src('lib/core/services.dart');
    expect(services, contains('CheckRun.current.http(plat.IoTransport())'));
    expect(count(services, 'IoTransport('), 1);
    expect(count(services, 'CheckRun.current.backendHttp('), 0);
    // every other file of the program: no process, no socket, no HTTP client of its own
    final allowed = <String, Pattern>{
      'lib/core/desktop_io.dart': RegExp(r'Process\.(start|run|runSync)\(|ShellExecute'), // behind DesktopPlatform.current
      'lib/core/game_actions.dart': 'Process.start(', // GameActionSys.real, behind check.actions
      'lib/core/install.dart': RegExp(r'Process\.(start|run|runSync)\('), // 7z tool probe and extraction, behind CheckRun.current
      'lib/core/join.dart': 'Process.start(', // IoProcessLauncher, behind check.launcher
      'lib/core/linux_runner.dart': 'Process.start(', // Linux installer, behind CheckRun.current
      'lib/core/services.dart': 'Process.start(', // realLaunch, behind check.restart
      'lib/core/sound_alert.dart': 'Process.start(', // Linux alert sound (paplay/aplay), behind CheckRun.current
      'lib/core/win32.dart': 'Process.run(', // the link registration, behind DesktopPlatform.current
      'lib/ui/games/games_flows.dart': 'Process.run(', // chmod of installed files (Linux)
    };
    final reach = RegExp(r'\bProcess\.(start|run|runSync)\(|\bHttpClient\(|\b(Raw)?(Secure)?Socket\.(connect|startConnect)\(|RawDatagramSocket\.bind\(|ShellExecute');
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final p = f.path.replaceAll(r'\', '/');
      final s = f.readAsStringSync();
      for (final m in reach.allMatches(s)) {
        final hit = m.group(0)!;
        final ok = allowed[p];
        final known = ok != null && (ok is RegExp ? ok.hasMatch(hit) : hit == ok) || (p == 'lib/core/join.dart' && hit == 'ShellExecute');
        if (!known) bad.add('$p: $hit');
      }
    }
    expect(bad, isEmpty, reason: 'a new way out of the program goes through CheckRun (16 X100)');
    // the installer starts of the Games flows; no script start is left (08 G3a)
    final flows = src('lib/ui/games/games_flows.dart');
    expect(count(flows, 'winShellStart'), 2, reason: 'the import and one guarded use');
    expect(count(flows, 'CheckRun.current.shellStart(winShellStart)'), 1);
    expect(flows, isNot(contains('ScriptRun')));
    expect(flows, isNot(contains('RegistryCleaner')));
  });
}
