@Tags(<String>['bench', 'slow'])
library;

import 'dart:io' show ProcessInfo;
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _BenchRconLink implements RconLink {
  @override
  String get protocol => 'HL2';
  @override
  bool get hasKickChange => false;
  @override
  bool get canLog => false;
  @override
  void Function(String dir, String text)? traffic;

  @override
  Future<String> connect() async => 'hostname: Bench Server\nversion : 1.0\n';
  @override
  Future<String> exec(String command) async => 'ok: $command';
  @override
  Future<String> version() async => '1.0';
  @override
  Future<List<RconPlayer>> players() async => const <RconPlayer>[
    RconPlayer('1', 'PlayerOne', 'STEAM_1:0:11111', '24', '198.51.100.1:27005'),
    RconPlayer('2', 'PlayerTwo', 'STEAM_1:0:22222', '31', '198.51.100.2:27005'),
  ];
  @override
  Future<List<(String, String)>> mapFiles() async => const <(String, String)>[];
  @override
  Future<List<RconBan>> bans() async => const <RconBan>[];
  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) async => '';
  @override
  Future<String> say(String text) async => '';
  @override
  Future<String> ban(RconPlayer p, int minutes) async => '';
  @override
  Future<String> unban(RconBan b) async => '';
  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) async => '';
  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async => '';
  @override
  Future<void> stopLog() async {}
  @override
  void close() {}
}

List<ServerRecord> _syntheticRows(int count, {String game = 'Quake 3 Arena'}) {
  final rng = math.Random(20261231);
  const maps = <String>['q3dm6', 'q3dm17', 'q3tourney2', 'pro-q3dm6', 'ospdm5', 'cpm22', 'de_dust2'];
  const modes = <String>['FFA', 'CTF', 'TDM', 'Duel', 'CA'];
  const versions = <String>['1.32c', '1.32e', 'ioq3-1.36', '1.1.2.7'];
  const prefixes = <String>['^1EU ', '^2DE ', '^4NA ', '^3UK ', 'Classic ', 'Pro ', 'Arena ', 'Fast '];
  return List<ServerRecord>.generate(count, (i) {
    final max = 8 + (rng.nextInt(4) * 8);
    final players = rng.nextInt(max + 1);
    final bots = players > 0 && rng.nextInt(5) == 0 ? rng.nextInt(math.min(4, players) + 1) : 0;
    final ping = rng.nextInt(15) == 0 ? 0 : 12 + rng.nextInt(180);
    return ServerRecord(
      name: '${prefixes[i % prefixes.length]}Server #$i ${modes[i % modes.length]}',
      game: game,
      players: players,
      bots: bots,
      max: max,
      map: maps[i % maps.length],
      mode: modes[i % modes.length],
      version: versions[i % versions.length],
      pingMs: ping,
      password: i % 11 == 0,
      host: '198.51.${(i ~/ 250) % 256}.${(i % 250) + 1}',
      port: 27960 + (i % 100),
    );
  }, growable: false);
}

double _median(List<double> values) {
  final sorted = List<double>.of(values)..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0;
}

void main() {
  group('Headless performance benchmarks', () {
    for (final count in const <int>[10000, 40000]) {
      test('ServersModel filter and sort latency ($count rows)', () async {
        const game = 'Quake 3 Arena';
        final rows = _syntheticRows(count, game: game);
        final m = ServersModel(
          catalog: catalog,
          net: FakeNet(internet: <String, List<ServerRecord>>{game: rows}),
          settings: plat.Settings()
            ..set('ui.density', 'compact')
            ..setBool('srv.hideDead', true),
          fs: plat.MemFs(),
          userDir: '/user',
        );
        addTearDown(m.dispose);

        m.chooseGame(game);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(m.view.length, greaterThan(0));

        // Warm up JIT.
        m.setFilters(name: 'EU', minPlayers: 1);
        expect(m.view.length, greaterThan(0));
        m.setFilters(name: '', clearMinPlayers: true);
        expect(m.view.length, greaterThan(0));

        final filterTimes = <double>[];
        final sortTimes = <double>[];

        const queries = <String>['EU -Duel', 'DE -CTF', 'Pro -FFA', 'Arena -CA', 'Classic -TDM'];
        for (final q in queries) {
          m.setFilters(name: '', map: '', clearMinPlayers: true, noPassword: false);
          m.view;
          final swF = Stopwatch()..start();
          m.setFilters(name: q, map: 'dm', minPlayers: 1, noPassword: true);
          final matched = m.view;
          swF.stop();
          expect(matched.length, greaterThan(0));
          filterTimes.add(swF.elapsedMicroseconds / 1000.0);
        }

        m.setFilters(name: '', map: '', clearMinPlayers: true, noPassword: false);
        m.view;
        const cols = <String>['servers', 'players', 'latency', 'map', 'version'];
        for (final col in cols) {
          final swS = Stopwatch()..start();
          m.sortBy(col);
          final sorted = m.view;
          swS.stop();
          expect(sorted.length, greaterThan(0));
          sortTimes.add(swS.elapsedMicroseconds / 1000.0);
        }

        final filterMed = _median(filterTimes);
        final sortMed = _median(sortTimes);
        final rssMb = ProcessInfo.currentRss ~/ (1024 * 1024);
        // ignore: avoid_print
        print(
          'BENCH rows=$count filterMs=${filterMed.toStringAsFixed(2)} '
          'sortMs=${sortMed.toStringAsFixed(2)} rssMb=$rssMb',
        );
        expect(filterMed, greaterThanOrEqualTo(0));
        expect(sortMed, greaterThanOrEqualTo(0));
      });
    }

    testWidgets('ServerList horizontal scroll pixel ticks rowBuilds and frame time', (t) async {
      const game = 'Quake 3 Arena';
      final rows = _syntheticRows(500, game: game);
      final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{game: rows}));
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings);
      m.chooseGame(game);
      await t.pump(const Duration(milliseconds: 20));
      expect(m.view.length, 500);

      final ctl = ServerListController(m, ui);
      addTearDown(ctl.dispose);

      // Narrow width (640px) so total column width overflows horizontally and maxX > 120.
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 640,
                height: 600,
                child: ServerList(controller: ctl),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(ctl.maxX, greaterThan(120), reason: 'columns must overflow horizontally for this benchmark');

      ServerListController.rowBuilds = 0;
      const steps = 30;
      final sw = Stopwatch()..start();
      for (var i = 1; i <= steps; i++) {
        ctl.scrollXTo((i * ctl.maxX) / steps, ctl.maxX);
        await t.pump();
      }
      sw.stop();

      final builds = ServerListController.rowBuilds;
      final avgMs = sw.elapsedMicroseconds / 1000.0 / steps;
      // ignore: avoid_print
      print(
        'BENCH hscroll steps=$steps rowBuilds=$builds '
        'totalMs=${(sw.elapsedMicroseconds / 1000.0).toStringAsFixed(2)} '
        'avgFrameMs=${avgMs.toStringAsFixed(2)}',
      );
      expect(ctl.scrollX, greaterThan(0));
    });

    testWidgets('DetailsBand rebuilds during 50-line RCON console burst', (t) async {
      const game = 'Counter-Strike 2';
      final srv = rec('RCON Bench', '198.51.100.42', 27015, game: game, players: 8, max: 16, ping: 22);
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{game: <ServerRecord>[srv]},
        answers: <String, ServerRecord>{'198.51.100.42:27015': srv},
      );
      final m = model(net: net);
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings)..setInfo(true);
      m.chooseGame(game);
      await t.pump(const Duration(milliseconds: 20));
      final row = m.view.first;
      m.select(row);

      final details = DetailsController(m, queries: false)..follow(true);
      addTearDown(details.dispose);

      final rcon = RconController(
        catalog: catalog,
        store: MemStore(),
        open: (host, port, pw, set, {user = ''}) => _BenchRconLink(),
      );
      addTearDown(rcon.dispose);
      rcon
        ..follow(row)
        ..password = 'bench-pass';
      await rcon.connect();
      expect(rcon.connected, isTrue);

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 1100,
                      height: 260,
                      child: DetailsBand(
                        controller: details,
                        ui: ui,
                        height: 260,
                        onResize: (_) {},
                        onCollapse: () {},
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      var detailsBodyRebuilds = 0;
      var detailsBandRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool _) {
        final name = e.widget.runtimeType.toString();
        if (name == 'DetailsBody') detailsBodyRebuilds++;
        if (name == 'DetailsBand') detailsBandRebuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      const burst = 50;
      final sw = Stopwatch()..start();
      for (var i = 0; i < burst; i++) {
        await rcon.send('echo line_$i');
        await t.pump();
      }
      sw.stop();

      // ignore: avoid_print
      print(
        'BENCH rcon_burst lines=$burst detailsBandRebuilds=$detailsBandRebuilds '
        'detailsBodyRebuilds=$detailsBodyRebuilds '
        'totalMs=${(sw.elapsedMicroseconds / 1000.0).toStringAsFixed(2)}',
      );
      expect(rcon.console.lines.length, greaterThanOrEqualTo(burst));
    });

    testWidgets('Live detail tick frame build timing', (t) async {
      const game = 'Quake 3 Arena';
      final rows = _syntheticRows(200, game: game);
      final targetRec = rows.first;
      final net = FakeNet(
        internet: <String, List<ServerRecord>>{game: rows},
        answers: <String, ServerRecord>{'${targetRec.host}:${targetRec.port}': targetRec},
      );
      final m = model(net: net);
      addTearDown(m.dispose);
      final ui = UiSettings(m.settings)..setInfo(true);
      m.chooseGame(game);
      await t.pump(const Duration(milliseconds: 20));
      final sel = m.view.first;
      m.select(sel);

      final listCtl = ServerListController(m, ui);
      addTearDown(listCtl.dispose);
      final details = DetailsController(m, queries: false)..follow(true);
      addTearDown(details.dispose);

      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: RehlswColors.dark,
            child: Overlay(
              initialEntries: <OverlayEntry>[
                OverlayEntry(
                  builder: (_) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 1200,
                      height: 760,
                      child: Column(
                        children: <Widget>[
                          Expanded(child: ServerList(controller: listCtl)),
                          DetailsBand(
                            controller: details,
                            ui: ui,
                            height: 240,
                            onResize: (_) {},
                            onCollapse: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pump();

      var detailsBodyRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool _) {
        if (e.widget.runtimeType.toString() == 'DetailsBody') {
          detailsBodyRebuilds++;
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      ServerListController.rowBuilds = 0;
      const ticks = 20;
      final frameTimes = <double>[];
      for (var i = 0; i < ticks; i++) {
        final nextRec = sel.rec.copyWith(pingMs: 20 + (i % 40), players: (i % sel.rec.max) + 1);
        final res = LiveResult()
          ..info = nextRec
          ..players = <PlayerInfo>[
            for (var p = 0; p < 8; p++) PlayerInfo('Player$p', 10 + p + (i % 3), '${20 + p}'),
          ]
          ..playersReceived = true
          ..rules = const <(String, String)>[('sv_maxclients', '16'), ('g_gametype', '0'), ('timelimit', '15')];
        final sw = Stopwatch()..start();
        details.took(sel, res);
        await t.pump();
        sw.stop();
        frameTimes.add(sw.elapsedMicroseconds / 1000.0);
      }

      final medMs = _median(frameTimes);
      final totalMs = frameTimes.fold<double>(0, (a, b) => a + b);
      // ignore: avoid_print
      print(
        'BENCH live_tick ticks=$ticks rowBuilds=${ServerListController.rowBuilds} '
        'detailsBodyRebuilds=$detailsBodyRebuilds '
        'medianFrameMs=${medMs.toStringAsFixed(2)} totalMs=${totalMs.toStringAsFixed(2)}',
      );
      expect(detailsBodyRebuilds, greaterThan(0));
    });
  });
}
