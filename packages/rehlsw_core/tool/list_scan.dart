// Measures the internet list of games on the real network: servers the sources list against servers that answer.
// dart run tool/list_scan.dart DATA_DIR OUT.tsv [GAMEKEY ...]   (no keys: every game with a GameSpy, UT2004, PowerServer, AvP2 or W3D Hub source, and Arma 2)
// One game after the other with a pause, masters as the program asks them (docs/reference/MASTER-PROBING.md).
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

Future<void> main(List<String> a) async {
  final catalog = Catalog.build(DirCatalogFiles(a[0]));
  final out = File(a[1])..writeAsStringSync('game\tsource\tlisted\tanswered\tseconds\tnote\n');
  final keys = a.length > 2
      ? a.sublist(2)
      : [
          for (final g in catalog.games)
            if (const ['gs', 'ut2k4', 'pws:', 'avp2m:', 'w3d:'].any((x) => g.onlineSource.startsWith(x)) || g.key == 'arma2') g.key
        ];
  final clock = SystemClock();
  for (final k in keys) {
    final d = catalog.byKey(k);
    if (d == null) continue;
    final env = QueryEnv(catalog: catalog, net: IoNetwork(clock), clock: clock);
    final listed = <String>{};
    final sw = Stopwatch()..start();
    var line = '';
    try {
      final r = await InternetLists(env).list(d, listed: (rows) {
        for (final f in rows) {
          listed.add('${f.host}:${f.port}');
        }
      }).timeout(const Duration(seconds: 150));
      // rows shown unqueried (W3D Hub) and the Steam appid flow are not streamed: they count as listed too
      final n = listed.length < r.rows.length ? r.rows.length : listed.length;
      line = '$k\t${d.onlineSource}\t$n\t${r.rows.length}\t${sw.elapsed.inSeconds}\t${r.note}';
    } on Object catch (e) {
      line = '$k\t${d.onlineSource}\t${listed.length}\t-1\t${sw.elapsed.inSeconds}\t$e';
    }
    stdout.writeln(line);
    out.writeAsStringSync('$line\n', mode: FileMode.append);
    await Future<void>.delayed(const Duration(seconds: 4));
  }
  exit(0);
}
