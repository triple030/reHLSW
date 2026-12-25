// Counts of json reporter files: passed, failed, skipped, and the golden cases among them.
// Usage: dart tools/qa/results.dart FILE.json...   (one line per file: NAME pass fail skip goldenPass goldenFail goldenSkip)
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  for (final p in args) {
    final names = <int, String>{}, files = <int, String>{}, suites = <int, String>{};
    var pass = 0, fail = 0, skip = 0, gp = 0, gf = 0, gs = 0;
    final failed = <String>[];
    final f = File(p);
    if (!f.existsSync()) {
      stdout.writeln('${f.uri.pathSegments.last} missing');
      continue;
    }
    for (final l in f.readAsLinesSync()) {
      if (!l.startsWith('{')) continue;
      Object? e;
      try {
        e = jsonDecode(l);
      } catch (_) {
        continue;
      }
      if (e is! Map) continue;
      switch (e['type']) {
        case 'suite':
          final s = e['suite'] as Map;
          suites[s['id'] as int] = (s['path'] ?? '').toString();
        case 'testStart':
          final t = e['test'] as Map;
          names[t['id'] as int] = t['name'] as String;
          files[t['id'] as int] = suites[t['suiteID']] ?? '';
        case 'testDone':
          if (e['hidden'] == true) {
            // a load error is reported as a hidden test that fails
            if (e['result'] != 'success') {
              fail++;
              failed.add(names[e['testID']] ?? '?');
            }
            continue;
          }
          final golden = (files[e['testID']] ?? '').replaceAll('\\', '/').endsWith('golden_test.dart');
          if (e['skipped'] == true) {
            skip++;
            if (golden) gs++;
          } else if (e['result'] == 'success') {
            pass++;
            if (golden) gp++;
          } else {
            fail++;
            if (golden) gf++;
            failed.add(names[e['testID']] ?? '?');
          }
      }
    }
    stdout.writeln('${f.uri.pathSegments.last.replaceAll('.json', '')} $pass $fail $skip $gp $gf $gs');
    for (final n in failed.take(20)) {
      stderr.writeln('  failed: $n');
    }
  }
}
