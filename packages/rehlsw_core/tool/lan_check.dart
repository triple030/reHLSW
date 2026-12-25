// The app's LAN search (09 N49 to N51) on the real network for some games, each row printed.
// dart run tool/lan_check.dart DATA KNOWNHOSTS GAMEKEY [GAMEKEY ...]   (KNOWNHOSTS: own test machines, comma separated;
// GAMEKEY all: every game with LAN ports, as the app asks)
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

Future<void> main(List<String> a) async {
  if (a.length < 3) {
    stderr.writeln('usage: lan_check.dart DATA KNOWNHOSTS GAMEKEY [GAMEKEY ...]');
    exit(2);
  }
  final catalog = Catalog.build(DirCatalogFiles(a[0]));
  final clock = SystemClock();
  final io = IoNetwork(clock);
  final env = QueryEnv(catalog: catalog, net: io, clock: clock);
  final lan = IoLanSearchNet(io);
  await lan.refresh();
  final s = LanSearch(env, lan, known: LanKnown(hosts: a[1]));
  final games = a[2] == 'all'
      ? [for (final g in catalog.games) if (g.lanPorts.isNotEmpty) g]
      : [for (final k in a.skip(2)) catalog.byKey(k)!];
  final sw = Stopwatch()..start();
  await s.search(games, status: (t) => stdout.writeln('status: $t'));
  stdout.writeln('games: ${games.length}  rows: ${s.rows.rows.length}  ms: ${sw.elapsedMilliseconds}');
  lan.close();
  for (final f in s.rows.rows) {
    stdout.writeln('row: ${f.game} | ${f.name} | ${f.host}:${f.port} query ${f.queryPort} | ${f.map} | ${f.players}/${f.max} | '
        'mode ${f.mode} | version ${f.version} | ping ${f.pingMs}');
  }
}
