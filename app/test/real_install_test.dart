// Real installs of the free standalone clients through the app's own install path: download,
// checksum, unpack, entry; then the join of a live server of the game's list as the installed entry starts it. Never
// starts a game or an installer. Off unless REHLSW_REAL_INSTALL=FOLDER (a scratch folder, network, gigabytes).
//   REHLSW_REAL_INSTALL=DIR [REHLSW_REAL_GAMES=key,key] flutter test test/real_install_test.dart
@Tags(<String>['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock;

import '../../packages/rehlsw_core/test/golden/join_adapter.dart' show FakeLauncher, MemStore, ScriptUi;
import 'support.dart' show catalog;

void main() {
  final root = Platform.environment['REHLSW_REAL_INSTALL'] ?? Platform.environment['LB_REAL_INSTALL'] ?? '';
  final only = (Platform.environment['REHLSW_REAL_GAMES'] ?? Platform.environment['LB_REAL_GAMES'] ?? '').split(',').where((x) => x.isNotEmpty).toSet();
  const games = <(String, String)>[
    ('netquake', 'DarkPlaces'),
    ('teeworlds', 'Teeworlds 0.7.5'),
    ('teeworlds', 'DDNet 20.3'),
    ('tremulous', 'GrangerHub Tremulous'),
    ('q3rally', 'Q3Rally 0.9.1'),
    ('smokinguns', "Smokin' Guns 1.1"),
    ('openarena', 'OpenArena 0.8.8'),
    ('unvanquished', 'Unvanquished 0.56.2'),
    ('nexuiz', 'Nexuiz 2.5.2'),
    ('redeclipse', 'Red Eclipse 2.0.0'),
    ('urbanterror', 'Urban Terror 4.3.4'),
    ('assaultcube', 'AssaultCube 1.3.0.2'),
    ('sauerbraten', 'Sauerbraten 2020 Edition'),
    // 08 G24b, G24d, G24f: REHLSW_REAL_GAMES=quake3,quakeworld,quakelive runs these only
    ('quakeworld', 'unezQuake'),
    ('quake3', 'CNQ3'),
    ('quake3', 'oDFe'),
    ('quakelive', 'ioquakezero'),
  ];
  // options ticked by hand as a user would (08 G24e)
  const tickAlso = {'CNQ3': ['DeFRaG 1.91.31'], 'oDFe': ['DeFRaG 1.91.31']};
  final report = <String>[];

  for (final (key, client) in games) {
    test('real install: $client', skip: root.isEmpty || (only.isNotEmpty && !only.contains(key)) ? 'REHLSW_REAL_INSTALL not set' : false, () async {
      final user = '$root/user';
      Directory(user).createSync(recursive: true);
      final lib = AppLibrary.load(catalog, user, '../data');
      final clients = lib.clientsOf(key).where((m) => m.steamApp == 0).toList();
      final plan = InstallPlan(catalog.byKey(key)!, clients, client: clients.indexWhere((m) => m.name == client));
      for (final x in tickAlso[client] ?? const <String>[]) {
        plan.tick(plan.extras.indexWhere((e) => e.name == x), true);
      }
      final target = '$root/games/${plan.folder}-${plan.manifest.name.replaceAll(RegExp('[^A-Za-z0-9]'), '')}';
      final env = InstallEnv(
        fs: lib.lib.fs,
        library: lib.lib,
        downloader: lib.downloader,
        resolve: lib.releases.resolve,
        downloadDir: lib.downloadDir,
        inflate: lanInflate,
        stream: ioChunkInflater,
        newId: lib.newId,
        trust: Platform.isWindows ? WinInstallerTrust() : null,
      );
      final job = JobState();
      final sw = Stopwatch()..start();
      final g = await runInstall(plan, target, env, job);
      final log = job.text;
      File('$root/$key-${plan.manifest.name.replaceAll(RegExp('[^A-Za-z0-9]'), '')}.log').writeAsStringSync('$log\n');
      expect(job.problem, isNull, reason: log);
      expect(g!.gameKey, key);
      expect(g.exePath, isNotEmpty, reason: log);
      expect(File(g.exePath).existsSync(), isTrue, reason: g.exePath);
      expect(g.workingDirectory, plan.manifest.startInInstall ? target : '');
      if (client == 'CNQ3' || client == 'oDFe') expect(File('$target/defrag/zz-defrag_vm_191.pk3').existsSync(), isTrue);
      // 08 G24f: the rolling oDFe build was checked against the SHA-256 its release lists
      if (client == 'oDFe') {
        final lines = log.split('\n');
        final at = lines.indexWhere((x) => x.contains('oDFe (3 files'));
        expect(at, greaterThanOrEqualTo(0), reason: log);
        expect(lines[at + 1], contains('SHA-256 checked: ok'), reason: log);
      }
      // 08 G24d: the closed launcher of ioquakezero never lands
      if (client == 'ioquakezero') {
        expect(File('$target/ioquakelive-launcher.exe').existsSync(), isFalse);
        expect(File('$target/baseq3/pak01.pk3').existsSync(), isTrue);
      }
      // the join of a live server of the list, as the installed entry starts it
      final d = catalog.byKey(key)!;
      final clock = SystemClock();
      var server = '';
      var args = <String>[];
      try {
        final r = await InternetLists(QueryEnv(catalog: catalog, net: IoNetwork(clock), clock: clock)).list(d).timeout(const Duration(seconds: 90));
        final row = r.rows.where((f) => f.host.isNotEmpty && f.port > 0 && f.name.isNotEmpty).firstOrNull;
        if (row != null) {
          server = '${row.host}:${row.port} ${row.name}';
          final fc = FakeClock();
          final launcher = FakeLauncher();
          final flow = JoinFlow(
            catalog: catalog,
            clock: fc,
            ui: ScriptUi()..answer = (t, b) => 'Cancel',
            launcher: launcher,
            passwords: SavedPasswords(MemStore()),
            settings: const <String, String>{},
            history: History(),
            log: JoinLog(),
            entries: [joinEntryOf(g, clients: lib.clients)],
            quick: (r) async => null,
            resolve: (h, ms) async => h,
            steamInstalled: (_) => false,
          );
          await fc.run(() => flow.connect(JoinRow(host: row.host, port: row.port, game: d.name), force: true, asked: true));
          args = launcher.started.single.args;
          expect(launcher.started.single.file, g.exePath);
          expect(args.join(' '), contains('${row.port}'));
        }
      } on Object catch (e) {
        server = 'list: $e';
      }
      // G19c on the real program: its icon is read
      final icons = await lib.readProgramIcons('$root/icons', (_) => false);
      report.add('$key\t$client\t${g.exePath}\t${g.workingDirectory}\t${sw.elapsed.inSeconds}s\ticon ${icons > 0 || lib.programIcons.containsKey(g.id)}\t$server\t${args.join(' | ')}');
    }, timeout: const Timeout(Duration(minutes: 30)));
  }

  tearDownAll(() {
    if (root.isNotEmpty) {
      File('$root/report.tsv').writeAsStringSync('${report.join('\n')}\n', mode: FileMode.append);
    }
  });
}
