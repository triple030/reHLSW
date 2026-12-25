// Audit of the own-master games (03 rule 20c): per source entry the servers listed, then how many answer at all
// (a raw probe of every listed address, both Quake 3 requests), how many the program keeps for the game, which
// answers it drops and what they are, and how many the fake rules mark.
// dart run tool/source_audit.dart DATA_DIR OUT_DIR GAMEKEY [GAMEKEY ...]
// dart run tool/source_audit.dart DATA_DIR OUT_DIR --all   (every game with a list but no Steam part: about 40 minutes)
// Writes OUT_DIR/audit.tsv (one row a game: listed, answered, shown, fakes, dropped and to which game, silent) and
// OUT_DIR/<game>.txt (entries, dropped answers, silent addresses).
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

Future<void> main(List<String> a) async {
  final catalog = Catalog.build(DirCatalogFiles(a[0]));
  final dir = Directory(a[1])..createSync(recursive: true);
  final tsv = File('${dir.path}/audit.tsv');
  if (!tsv.existsSync()) tsv.writeAsStringSync('game\tsource\tlisted\tanswered\tshown\tfakes\tdropped\tdropped to\tsilent\tentries\n');
  final clock = SystemClock();
  final keys = a.length > 2 && a[2] == '--all'
      ? [
          for (final g in catalog.games)
            if (hasInternetSource(g) && !splitSource(g.onlineSource).any((p) => p.startsWith('valve') || p.startsWith('steam'))) g.key
        ]
      : a.sublist(2);
  for (final k in keys) {
    final d = catalog.byKey(k);
    if (d == null) {
      stdout.writeln('$k: not in the catalog');
      continue;
    }
    final env = QueryEnv(catalog: catalog, net: IoNetwork(clock), clock: clock);
    final cache = MasterCache(clock);
    final log = StringBuffer('# ${d.key} (${d.name}) ${d.onlineSource}\n');
    final entries = <String, List<Endpoint>>{};
    final listedAll = <Endpoint>{};
    // 1. every list entry alone (same cache keys as the program, so its scan below takes these answers)
    for (final part in splitSource(d.onlineSource)) {
      final i = part.indexOf(':');
      final kind = i < 0 ? part : part.substring(0, i);
      final arg = i < 0 ? '' : part.substring(i + 1);
      Future<void> take(String label, String key, Future<List<Endpoint>> Function() ask) async {
        final l = await cache.list<Endpoint>(key, ask).catchError((Object _) => <Endpoint>[]);
        entries[label] = l;
        listedAll.addAll(l);
      }

      switch (kind) {
        case 'dp':
          for (final e in arg.split(',').map((x) => x.trim().split('/')).where((e) => e.length == 3)) {
            await take('${e[0]}:${e[1]} ${e[2]}', 'dp:${e[0]}:${e[1]}:${e[2]}', () => dpmasterList(env, '${e[0]}:${e[1]}', e[2]));
          }
        case 'dpmaster':
          for (final m in catalog.masterLists['dpmaster'] ?? const <String>[]) {
            for (final pr in dpmasterProtocols) {
              await take('$m $pr', 'dp:$m:$pr', () => dpmasterList(env, m.replaceAll('/', ':'), pr));
            }
          }
        case 'qwm' || 'q2m' || 'd3m' || 'cubem' || 'zanm' || 'odamexm':
          final dflt = const {'qwm': 27000, 'q2m': 27900, 'd3m': 27650, 'cubem': 28787, 'zanm': 15300, 'odamexm': 15000}[kind]!;
          final read = switch (kind) {
            'qwm' => qwList,
            'q2m' => q2List,
            'd3m' => d3List,
            'cubem' => cubeList,
            'zanm' => zandronumList,
            _ => odamexList,
          };
          for (final m in arg.split(',').where((x) => x.trim().isNotEmpty).map((x) => x.trim().split('/'))) {
            final port = m.length > 1 ? int.tryParse(m[1]) ?? dflt : dflt;
            await take('$kind ${m[0]}:$port', '$kind:${m.join('/')}', () => read(env, m[0], port));
          }
        default:
          entries['$kind (streamed)'] = const [];
      }
    }
    // 2. the program's own list path
    final streamed = <String>{};
    final sw = Stopwatch()..start();
    var kept = <ServerRecord>[];
    var note = '';
    try {
      final r = await InternetLists(env, cache: cache).list(d, listed: (rows) {
        for (final f in rows) {
          streamed.add('${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}');
        }
      }).timeout(const Duration(seconds: 240));
      kept = r.rows;
      note = r.note;
    } on Object catch (e) {
      note = '$e';
    }
    final keptKeys = {for (final f in kept) '${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}'};
    final keptGame = {for (final f in kept) '${f.host}:${f.port}'};
    // 3. raw answers of every listed address (list kinds only)
    final fam = d.family.isEmpty ? null : Queries(env).families.of(d);
    infoOnly.clear();
    final raw = listedAll.isEmpty || fam == null ? <Endpoint, ServerRecord>{} : await rawProbe(env, fam, d, targets(listedAll));
    final dropped = <String>[];
    for (final MapEntry(key: ep, value: f) in raw.entries) {
      if (keptKeys.contains('$ep') || keptGame.contains('${f.host}:${f.port}')) continue;
      final best = catalog.byRules(f.raw);
      final why = [
        if (!familyRuleOk(catalog, d, f)) 'family rule',
        if (!strictOk(catalog, d, f)) 'strict',
        if (!(f.proto == 0 || (f.proto >= d.minProto && f.proto <= d.maxProto))) 'proto ${f.proto}',
        if (d.folders != null && !d.folders!.any((x) => f.folder.toLowerCase().startsWith(x.toLowerCase()))) 'folder ${f.folder}',
      ];
      String kv(String k) => f.raw?[k] ?? '';
      dropped.add('$ep\tbest=${best?.key ?? '-'}\t${why.join(',')}\tversion=${kv('version')}\tgamename=${kv('gamename')}\tcom_gamename=${kv('com_gamename')}'
          '\tfs_game=${kv('fs_game')}\tprotocol=${kv('protocol')}\tname=${Q3Text.strip(f.name)}');
    }
    final silent = [for (final e in targets(listedAll)) if (!raw.containsKey(e) && !keptKeys.contains('$e')) e];
    final aliveIp = {for (final e in raw.keys) e.host};
    final fakes = judgeFakes([for (final f in kept) fakeItemOf(f)], farm: !isDoomList(d.name)).where((x) => x != null).length;
    final listed = listedAll.isNotEmpty ? listedAll.length : streamed.length;
    final bad = listedAll.length - targets(listedAll).length;
    final answered = listedAll.isNotEmpty ? raw.length : kept.length;
    final ent = [for (final e in entries.entries) '${e.key}=${e.value.length}'].join('; ');
    // the game the dropped answers belong to (by the rules; "-": none, the program did not keep it)
    final to = <String, int>{};
    for (final x in dropped) {
      final b = x.split('\t')[1].replaceFirst('best=', '');
      to[b] = (to[b] ?? 0) + 1;
    }
    final toText = [for (final e in to.entries) '${e.key} ${e.value}'].join(', ');
    final line = '${d.key}\t${d.onlineSource}\t$listed\t$answered\t${kept.length}\t$fakes\t${dropped.length}\t$toText\t${silent.length}\t$ent; invalid=$bad';
    stdout.writeln('${d.key}: listed $listed, answered $answered, kept ${kept.length}, fakes $fakes, dropped ${dropped.length}, '
        'silent ${silent.length}, info only ${infoOnly.length} (kept ${infoOnly.where((e) => keptKeys.contains('$e')).length}), not public or invalid $bad (${silent.where((e) => aliveIp.contains(e.host)).length} on an answering address), ${sw.elapsed.inSeconds} s ${note.isEmpty ? '' : '($note)'}');
    tsv.writeAsStringSync('$line\n', mode: FileMode.append);
    log.writeln('entries: $ent');
    log.writeln('note: $note');
    log.writeln('\n## dropped (answered, not kept)');
    for (final x in dropped) {
      log.writeln(x);
    }
    log.writeln('\n## kept');
    for (final f in kept) {
      log.writeln('${f.host}:${f.port}\tq${f.queryPort}\t${f.version}\t${f.players}/${f.max}\t${Q3Text.strip(f.name)}');
    }
    log.writeln('\n## silent (listed, no answer to any request)');
    for (final e in silent) {
      final from = [for (final x in entries.entries) if (x.value.contains(e)) x.key].join(', ');
      log.writeln('$e\t${aliveIp.contains(e.host) ? 'address answers on another port' : ''}\t$from');
    }
    File('${dir.path}/${d.key}.txt').writeAsStringSync(log.toString());
    await Future<void>.delayed(const Duration(seconds: 3));
  }
  exit(0);
}

/// Addresses that answered getinfo only (Quake 3 family).
final Set<Endpoint> infoOnly = {};

/// Every address asked with the family's requests, two rounds, 3 s wait each; first answer kept.
/// Quake 3: the silent ones then get getinfo (two rounds more), noted in [infoOnly].
Future<Map<Endpoint, ServerRecord>> rawProbe(QueryEnv env, QueryFamily fam, GameDef d, List<Endpoint> eps) async {
  final udp = await env.net.bulkUdp();
  final out = <Endpoint, ServerRecord>{};
  if (udp == null) return out;
  final want = eps.toSet();
  final sentAt = <Endpoint, int>{};
  final challenged = <Endpoint, int>{};
  var stop = false;
  var probes = fam.probes(d);
  var phase = 0;
  final rx = () async {
    while (!stop) {
      final m = await udp.receive(50);
      if (m == null) continue;
      final (b, ep) = m;
      if (!want.contains(ep) || out.containsKey(ep)) continue;
      final ch = fam.challengeFor(b);
      if (ch != null) {
        final n = (challenged[ep] ?? 0) + 1;
        challenged[ep] = n;
        if (n <= 2) await udp.send(ch, ep);
        continue;
      }
      final f = parseSafe(fam, d, b, ep, env.clock.nowMs() - (sentAt[ep] ?? 0));
      if (f != null) {
        out[ep] = f.copyWith(queryPort: ep.port);
        if (phase == 1) infoOnly.add(ep);
      }
    }
  }();
  for (var round = 0; round < (fam.name == 'q3' ? 4 : 2); round++) {
    if (round == 2) {
      phase = 1;
      probes = [Uint8List.fromList([255, 255, 255, 255, ...'getinfo xxx'.codeUnits])];
    }
    final next = <String, int>{};
    for (final e in eps) {
      if (out.containsKey(e)) continue;
      final now = env.clock.nowMs();
      final at = next[e.host] ?? now;
      if (at > now) await env.clock.delay(at - now);
      next[e.host] = env.clock.nowMs() + 150;
      sentAt[e] = env.clock.nowMs();
      for (final p in probes) {
        try {
          await udp.send(p, e);
        } on Object {
          // an address the system refuses
        }
      }
      await env.clock.delay(4);
    }
    await env.clock.delay(3000);
  }
  stop = true;
  await rx;
  udp.close();
  return out;
}
