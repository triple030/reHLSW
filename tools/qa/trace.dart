// Requirements traceability: every rule id of docs/spec against the tests that name or run it.
// Usage: dart tools/qa/trace.dart [--results FILE.json]... [--out FILE.tsv] [--baseline FILE.tsv] [--quiet]
// --results: json reporter files of the suites (golden cases count only when they ran and passed).
// --baseline: exit 1 when a rule covered there is no longer covered.
import 'dart:convert';
import 'dart:io';

late String root;

void main(List<String> args) {
  root = File.fromUri(Platform.script).parent.parent.parent.path;
  final results = <String>[];
  String? out, baseline;
  var quiet = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--results':
        results.add(args[++i]);
      case '--out':
        out = args[++i];
      case '--baseline':
        baseline = args[++i];
      case '--quiet':
        quiet = true;
      case '--lint-tests':
        exit(lintTests(readTests()));
      default:
        stderr.writeln('unknown argument ${args[i]}');
        exit(2);
    }
  }
  final rules = readSpecs();
  final cases = readCases();
  final run = readResults(results);
  final tests = readTests();
  final notes = readNotes();
  link(rules, cases, run, tests, notes, results.isNotEmpty);
  rules.sort(order);
  final tsv = toTsv(rules);
  if (out != null) File(out).writeAsStringSync(tsv);
  summary(rules, quiet);
  if (baseline != null) exit(compare(rules, baseline));
}


class Rule {
  Rule(this.area, this.id, this.line, this.heading, this.text);
  final String area; // "07"
  final String id; // "J13b" or "rule 20a"
  final int line;
  final String heading;
  String text;
  String key = '';
  bool owner = false;
  String date = '';
  final caseRefs = <String>{};
  final testFileRefs = <String>{};
  final evidence = <String, int>{}; // what -> level
  String verdict = '';
  String note = '';
  int get level => evidence.values.fold(0, (a, b) => a > b ? a : b);
}

// evidence levels
const lvMention = 1, lvFile = 2, lvCovered = 3;

final _idLine = RegExp(r'^- (?:\*\*)?([A-Z]{1,2}\d+[a-z]?)\b(.*)$');
final _numLine = RegExp(r'^(\d+[a-z]?)\. (.*)$');
final _date = RegExp(r'\d{4}-\d{2}-\d{2}');
final _owner = RegExp(r'\bowner\b', caseSensitive: false);
final _tick = RegExp(r'`([^`]+)`');
final _bracket = RegExp(r'\[([a-z0-9][a-z0-9, -]*)\]');

List<Rule> readSpecs() {
  final dir = Directory('$root/docs/spec');
  final files = dir.listSync().whereType<File>().where((f) => RegExp(r'[\\/]\d\d-[^\\/]+\.md$').hasMatch(f.path)).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final rules = <Rule>[];
  for (final f in files) {
    final area = f.uri.pathSegments.last.substring(0, 2);
    var heading = '';
    Rule? last;
    final lines = f.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (l.startsWith('#')) {
        heading = l.replaceAll('#', '').trim();
        last = null;
        continue;
      }
      if (l.trim().isEmpty) {
        last = null;
        continue;
      }
      final m = _idLine.firstMatch(l);
      final n = m == null ? _numLine.firstMatch(l) : null;
      if (m != null) {
        last = Rule(area, m.group(1)!, i + 1, heading, l.substring(2));
        rules.add(last);
      } else if (n != null && (area == '01' || area == '02' || area == '03')) {
        last = Rule(area, 'rule ${n.group(1)}', i + 1, heading, l);
        rules.add(last);
      } else if (last != null && l.startsWith('    ')) {
        last.text += ' ${l.trim()}';
      } else {
        last = null;
      }
    }
  }
  final seen = <String, int>{};
  for (final r in rules) {
    final k = '${r.area} ${r.id}';
    final c = (seen[k] ?? 0) + 1;
    seen[k] = c;
    r.key = c == 1 ? k : '$k#$c';
    final o = _owner.firstMatch(r.text);
    if (o != null) {
      r.owner = true;
      final near = _date.firstMatch(r.text.substring(o.start, (o.end + 40).clamp(0, r.text.length)));
      r.date = near?.group(0) ?? _date.firstMatch(r.text)?.group(0) ?? '';
    }
    for (final t in _tick.allMatches(r.text)) {
      final v = t.group(1)!;
      if (RegExp(r'^[a-z0-9_]+_test(\.dart)?$').hasMatch(v)) r.testFileRefs.add(v.replaceAll('.dart', ''));
      if (RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(v)) r.caseRefs.add(v);
      // a case of another area: `08-library/games-list-rows`
      final other = RegExp(r'^\d\d-[a-z-]+/([a-z0-9][a-z0-9-]*)$').firstMatch(v);
      if (other != null) r.caseRefs.add(other.group(1)!);
    }
    for (final b in _bracket.allMatches(r.text)) {
      for (final v in b.group(1)!.split(',')) {
        if (v.trim().isNotEmpty) r.caseRefs.add(v.trim());
      }
    }
  }
  return rules;
}


class Case {
  Case(this.area, this.id, this.what);
  final String area; // "07-join-launch"
  final String id;
  final String what;
}

Map<String, List<Case>> readCases() {
  final byId = <String, List<Case>>{};
  final g = Directory('$root/tests/golden');
  if (!g.existsSync()) return byId;
  for (final a in g.listSync().whereType<Directory>()) {
    final area = a.uri.pathSegments.where((s) => s.isNotEmpty).last;
    for (final c in a.listSync().whereType<Directory>()) {
      final f = File('${c.path}/case.json');
      if (!f.existsSync()) continue;
      var what = '';
      try {
        final j = jsonDecode(f.readAsStringSync());
        if (j is Map && j['what'] is String) what = j['what'] as String;
      } catch (_) {}
      final id = c.uri.pathSegments.where((s) => s.isNotEmpty).last;
      byId.putIfAbsent(id, () => []).add(Case(area, id, what));
    }
  }
  return byId;
}

/// Test names that passed and were not skipped, from json reporter files.
Set<String> readResults(List<String> files) {
  final names = <int, String>{};
  final passed = <String>{};
  for (final p in files) {
    names.clear();
    for (final l in File(p).readAsLinesSync()) {
      if (!l.startsWith('{')) continue;
      Object? e;
      try {
        e = jsonDecode(l);
      } catch (_) {
        continue;
      }
      if (e is! Map) continue;
      if (e['type'] == 'testStart') {
        final t = e['test'] as Map;
        names[t['id'] as int] = t['name'] as String;
      } else if (e['type'] == 'testDone' && e['result'] == 'success' && e['skipped'] != true && e['hidden'] != true) {
        final n = names[e['testID'] as int];
        if (n != null) passed.add(n);
      }
    }
  }
  return passed;
}


class TestBlock {
  TestBlock(this.file, this.kind, this.name, this.start, this.end, this.nameStart, this.nameEnd);
  final String file, kind, name;
  final int start, end, nameStart, nameEnd;
  bool skipped = false;
  bool asserts = false;
}

class TestFile {
  TestFile(this.rel, this.src, this.mask);
  final String rel;
  final String src;
  final List<int> mask; // 0 code, 1 comment, 2 string
  final blocks = <TestBlock>[];
  bool get anyAsserting => blocks.any((b) => b.kind != 'group' && b.asserts && !b.skipped && !skippedByGroup(b));
  bool skippedByGroup(TestBlock t) => blocks.any((g) => g.kind == 'group' && g.skipped && g.start < t.start && g.end >= t.end);
}

List<TestFile> readTests() {
  final dirs = <Directory>[Directory('$root/app/test')];
  final pk = Directory('$root/packages');
  if (pk.existsSync()) {
    for (final p in pk.listSync().whereType<Directory>()) {
      dirs.add(Directory('${p.path}/test'));
    }
  }
  final out = <TestFile>[];
  for (final d in dirs) {
    if (!d.existsSync()) continue;
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      final rel = f.path.substring(root.length + 1).replaceAll('\\', '/');
      final t = TestFile(rel, src, maskOf(src));
      scanBlocks(t);
      out.add(t);
    }
  }
  return out;
}

/// Marks comments (1) and string literals (2) of Dart source.
List<int> maskOf(String s) {
  final m = List<int>.filled(s.length, 0);
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (c == '/' && i + 1 < s.length && s[i + 1] == '/') {
      final e = s.indexOf('\n', i);
      final end = e < 0 ? s.length : e;
      for (var k = i; k < end; k++) {
        m[k] = 1;
      }
      i = end;
    } else if (c == '/' && i + 1 < s.length && s[i + 1] == '*') {
      final e = s.indexOf('*/', i + 2);
      final end = e < 0 ? s.length : e + 2;
      for (var k = i; k < end; k++) {
        m[k] = 1;
      }
      i = end;
    } else if (c == "'" || c == '"') {
      final raw = i > 0 && s[i - 1] == 'r';
      final triple = s.startsWith(c * 3, i);
      final q = triple ? c * 3 : c;
      var k = i + q.length;
      while (k < s.length) {
        if (!raw && s[k] == '\\') {
          k += 2;
          continue;
        }
        if (s.startsWith(q, k)) break;
        if (!triple && s[k] == '\n') break;
        k++;
      }
      final end = (k + q.length).clamp(0, s.length);
      for (var x = i; x < end; x++) {
        m[x] = 2;
      }
      i = end;
    } else {
      i++;
    }
  }
  return m;
}

final _call = RegExp(r'\b(test|testWidgets|group)\s*\(');
final _assert = RegExp(r'\b(expect\w*|fail|throwsA)\s*[(<]|\bthrows\w+\b');
final _skip = RegExp(r'\bskip\s*:\s*(?!false\b)');
final _helper = RegExp(r'\b([_a-zA-Z]\w*)\s*\(');
const _kw = {'if', 'for', 'while', 'switch', 'catch', 'test', 'group', 'testWidgets', 'setUp', 'tearDown', 'setUpAll', 'tearDownAll', 'return', 'main'};

int closeParen(TestFile t, int open) {
  var d = 0;
  for (var k = open; k < t.src.length; k++) {
    if (t.mask[k] != 0) continue;
    final c = t.src[k];
    if (c == '(' || c == '{' || c == '[') d++;
    if (c == ')' || c == '}' || c == ']') {
      d--;
      if (d == 0) return k;
    }
  }
  return t.src.length - 1;
}

void scanBlocks(TestFile t) {
  // helpers of this file that assert
  final helpers = <String>{};
  for (final h in _helper.allMatches(t.src)) {
    final name = h.group(1)!;
    if (_kw.contains(name) || t.mask[h.start] != 0) continue;
    final open = h.end - 1;
    final close = closeParen(t, open);
    var k = close + 1;
    while (k < t.src.length && ' \t\r\nasync'.contains(t.src[k])) {
      k++;
    }
    if (k >= t.src.length || t.src[k] != '{') continue;
    final end = closeParen(t, k);
    if (_codeHas(t, _assert, k, end)) helpers.add(name);
  }
  for (final c in _call.allMatches(t.src)) {
    if (t.mask[c.start] != 0) continue;
    final open = c.end - 1;
    final end = closeParen(t, open);
    var ns = open + 1;
    while (ns < end && ' \t\r\n'.contains(t.src[ns])) {
      ns++;
    }
    var ne = ns;
    while (ne < end && !(t.mask[ne] == 0 && t.src[ne] == ',')) {
      ne++;
    }
    final b = TestBlock(t.rel, c.group(1)!, t.src.substring(ns, ne).trim(), c.start, end, ns, ne);
    // skip: at depth 1 of the call
    var d = 0;
    for (var k = open; k <= end; k++) {
      if (t.mask[k] != 0) continue;
      final ch = t.src[k];
      if (ch == '(' || ch == '{' || ch == '[') d++;
      if (ch == ')' || ch == '}' || ch == ']') d--;
      if (d == 1 && ch == 's' && _skip.matchAsPrefix(t.src, k) != null && (k == 0 || !RegExp(r'\w').hasMatch(t.src[k - 1]))) {
        b.skipped = true;
      }
    }
    b.asserts = _codeHas(t, _assert, open, end) ||
        _helper.allMatches(t.src.substring(open, end)).any((h) => helpers.contains(h.group(1)) && t.mask[open + h.start] == 0);
    t.blocks.add(b);
  }
}

bool _codeHas(TestFile t, RegExp r, int from, int to) {
  for (final m in r.allMatches(t.src.substring(from, to))) {
    if (t.mask[from + m.start] == 0) return true;
  }
  return false;
}


class Note {
  Note(this.verdict, this.text);
  final String verdict, text;
}

Map<String, Note> readNotes() {
  final f = File('$root/tools/qa/trace-notes.tsv');
  final out = <String, Note>{};
  if (!f.existsSync()) return out;
  for (final l in f.readAsLinesSync()) {
    if (l.startsWith('#') || l.trim().isEmpty) continue;
    final p = l.split('\t');
    if (p.length >= 3) out[p[0]] = Note(p[1], p[2]);
  }
  return out;
}


final _ref = RegExp(r'\b(0[1-9]|1[0-6])(?:-[a-z]+(?:-[a-z]+)?)?[ -]+(?:rules?\s+)?([A-Z]{1,2}\d+[a-z]?|\d+[a-z]?)\b');
final _more = RegExp(r'(\s*(?:,|and|/|to)\s*(?:rules?\s+)?)([A-Z]{1,2}\d+[a-z]?|\d+[a-z]?)\b');
final _bare = RegExp(r'\b([A-Z]{1,2})(\d+)([a-z]?)\b');
final _bareRule = RegExp(r'\brules?\s+(\d+[a-z]?)\b');

void link(List<Rule> rules, Map<String, List<Case>> cases, Set<String> passed, List<TestFile> tests, Map<String, Note> notes, bool haveResults) {
  final byKey = <String, List<Rule>>{};
  final areasOfPrefix = <String, Set<String>>{};
  final idsOfArea = <String, Set<String>>{};
  for (final r in rules) {
    byKey.putIfAbsent('${r.area} ${r.id}', () => []).add(r);
    idsOfArea.putIfAbsent(r.area, () => {}).add(r.id);
    final p = RegExp(r'^[A-Z]+').firstMatch(r.id)?.group(0);
    if (p != null) areasOfPrefix.putIfAbsent(p, () => {}).add(r.area);
  }
  final areaName = <String, String>{};
  for (final cs in cases.values) {
    for (final c in cs) {
      areaName[c.area.substring(0, 2)] = c.area;
    }
  }

  void add(String area, String id, String what, int level) {
    for (final r in byKey['$area $id'] ?? const <Rule>[]) {
      final old = r.evidence[what] ?? 0;
      if (level > old) r.evidence[what] = level;
    }
  }

  // golden cases named by the rule or naming the rule in "what"
  bool ran(Case c) => passed.any((n) => n.endsWith(' ${c.id}') && n.contains(c.area.substring(0, 2)));
  for (final r in rules) {
    for (final id in r.caseRefs) {
      for (final c in cases[id] ?? const <Case>[]) {
        r.evidence['golden ${c.area.substring(0, 2)}/${c.id}'] = !haveResults ? lvFile : (ran(c) ? lvCovered : lvMention);
      }
    }
  }
  for (final cs in cases.values) {
    for (final c in cs) {
      final a = c.area.substring(0, 2);
      for (final m in _bare.allMatches(c.what)) {
        final id = '${m.group(1)}${m.group(2)}${m.group(3)}';
        if (idsOfArea[a]?.contains(id) ?? false) add(a, id, 'golden $a/${c.id}', !haveResults ? lvFile : (ran(c) ? lvCovered : lvMention));
      }
    }
  }

  // tests
  for (final t in tests) {
    final explicitAreas = <String, int>{};
    final hits = <(String, String, int, int)>[]; // area, id, start, end
    for (final m in _ref.allMatches(t.src)) {
      final area = m.group(1)!;
      var id = m.group(2)!;
      if (RegExp(r'^\d').hasMatch(id)) {
        // "03 7a" without the word: only a numbered rule that exists (dates like 2026-12-01 never match one)
        if (!m.group(0)!.contains('rule') && !(idsOfArea[area]?.contains('rule $id') ?? false)) continue;
        id = 'rule $id';
      }
      explicitAreas[area] = (explicitAreas[area] ?? 0) + 1;
      hits.add((area, id, m.start, m.end));
      // lists and ranges: "S86 to S93", "rules 27a, 28"
      var pos = m.end;
      var prev = id;
      while (true) {
        final n = _more.matchAsPrefix(t.src, pos);
        if (n == null) break;
        var nid = n.group(2)!;
        final numeric = prev.startsWith('rule ');
        if (RegExp(r'^\d').hasMatch(nid) != numeric) break;
        if (numeric) nid = 'rule $nid';
        if (n.group(1)!.contains('to')) {
          for (final x in rangeIds(prev, nid, idsOfArea[area] ?? const {})) {
            hits.add((area, x, m.start, n.end));
          }
        }
        hits.add((area, nid, m.start, n.end));
        prev = nid;
        pos = n.end;
      }
    }
    // bare "rule N": the file's own area (path), else the area it names most
    for (final m in _bareRule.allMatches(t.src)) {
      if (m.start >= 3 && RegExp(r'\d[ -]').matchAsPrefix(t.src, m.start - 2) != null) continue;
      var area = numericArea(t.rel);
      if (area == null) {
        final ranked = ['01', '02', '03'].where(explicitAreas.containsKey).toList()..sort((a, b) => explicitAreas[b]!.compareTo(explicitAreas[a]!));
        if (ranked.isNotEmpty) area = ranked.first;
      }
      if (area == null) continue;
      var pos = m.end;
      var prev = 'rule ${m.group(1)}';
      hits.add((area, prev, m.start, m.end));
      while (true) {
        final n = _more.matchAsPrefix(t.src, pos);
        if (n == null || !RegExp(r'^\d').hasMatch(n.group(2)!)) break;
        final nid = 'rule ${n.group(2)}';
        if (n.group(1)!.contains('to')) {
          for (final x in rangeIds(prev, nid, idsOfArea[area] ?? const {})) {
            hits.add((area, x, m.start, n.end));
          }
        }
        hits.add((area, nid, m.start, n.end));
        prev = nid;
        pos = n.end;
      }
    }
    // bare ids in comments and strings
    for (final m in _bare.allMatches(t.src)) {
      if (t.mask[m.start] == 0) continue;
      if (m.start >= 3 && _ref.matchAsPrefix(t.src, m.start - 3) != null) continue;
      final p = m.group(1)!;
      final id = '$p${m.group(2)}${m.group(3)}';
      final cand = areasOfPrefix[p];
      if (cand == null) continue;
      String? area;
      if (cand.length == 1) {
        area = cand.first;
      } else {
        final ranked = cand.where((a) => explicitAreas.containsKey(a)).toList()..sort((a, b) => explicitAreas[b]!.compareTo(explicitAreas[a]!));
        area = ranked.isNotEmpty ? ranked.first : hintArea(t.rel, cand);
      }
      if (area == null || !(idsOfArea[area]?.contains(id) ?? false)) continue;
      hits.add((area, id, m.start, m.end));
    }
    for (final (area, id, s, e) in hits) {
      final (what, level) = place(t, s, e);
      add(area, id, what, level);
    }
  }

  // test files the spec names
  final byStem = <String, TestFile>{};
  for (final t in tests) {
    byStem[t.rel.split('/').last.replaceAll('.dart', '')] = t;
  }
  for (final r in rules) {
    for (final f in r.testFileRefs) {
      final t = byStem[f];
      if (t == null) {
        r.evidence['missing test file $f'] = lvMention;
      } else {
        r.evidence[t.rel] = (r.evidence[t.rel] ?? 0) > lvFile ? r.evidence[t.rel]! : (t.anyAsserting ? lvFile : lvMention);
      }
    }
  }

  for (final r in rules) {
    final n = notes[r.key];
    final lv = r.level;
    r.verdict = switch (lv) { lvCovered => 'covered', lvFile => 'file', lvMention => 'mentioned', _ => 'none' };
    if (n != null) {
      if (n.verdict == 'obsolete' || n.verdict == 'contradicted' || ((n.verdict == 'covered' || n.verdict == 'untestable') && lv < lvCovered)) {
        r.verdict = n.verdict;
      }
      r.note = n.text;
    }
  }
}

/// Where a mention sits: in a test (name, body, comment just above) or only in the file.
(String, int) place(TestFile t, int s, int e) {
  TestBlock? inner;
  for (final b in t.blocks) {
    if (b.start <= s && e <= b.end + 1 && (inner == null || b.start >= inner.start)) inner = b;
  }
  // a comment right above a test or group belongs to it
  if (inner == null || (inner.kind == 'group' && !(s >= inner.nameStart && e <= inner.nameEnd))) {
    final next = t.blocks.where((b) => b.start >= e).fold<TestBlock?>(null, (a, b) => a == null || b.start < a.start ? b : a);
    if (next != null && (inner == null || next.start < inner.end)) {
      var only = true;
      for (var k = e; k < next.start; k++) {
        if (t.mask[k] == 0 && t.src[k].trim().isNotEmpty) {
          only = false;
          break;
        }
      }
      if (only) inner = next;
    }
  }
  if (inner == null) return (t.rel, t.anyAsserting ? lvFile : lvMention);
  final members = inner.kind == 'group' ? t.blocks.where((b) => b.kind != 'group' && b.start > inner!.start && b.end <= inner.end).toList() : [inner];
  final live = members.where((b) => b.asserts && !b.skipped && !t.skippedByGroup(b)).toList();
  final label = '${t.rel}: ${short(inner.name)}';
  if (live.isNotEmpty) return (label, lvCovered);
  if (inner.kind == 'group' && members.isEmpty) return (t.rel, t.anyAsserting ? lvFile : lvMention);
  return ('$label (${members.any((b) => b.skipped || t.skippedByGroup(b)) ? 'skipped' : 'no assertion'})', lvMention);
}

String short(String name) {
  var n = name.replaceAll(RegExp(r'''^r?['"]+|['"]+$'''), '').replaceAll(RegExp(r'\s+'), ' ');
  if (n.length > 60) n = '${n.substring(0, 57)}...';
  return n;
}

String? hintArea(String path, Set<String> cand) {
  final p = path.toLowerCase();
  const hints = {
    '04': ['filter', 'fake', 'ban', 'blacklist', 'observer'],
    '06': ['info', 'details'],
    '13': ['settings', 'skin', 'colour', 'theme', 'density', 'consent'],
  };
  for (final a in cand) {
    if ((hints[a] ?? const []).any(p.contains)) return a;
  }
  return null;
}

String? numericArea(String path) {
  final p = path.toLowerCase().split('/').last;
  const hints = {
    '01': ['catalog', 'user_games', 'game_order', 'yaml', 'identify'],
    '03': ['master', 'round_test', 'valve', 'steam', 'gamespy'],
    '02': ['quer', 'budget', 'legacy', 'uncovered', 'probe', 'famil'],
  };
  for (final e in hints.entries) {
    if (e.value.any(p.contains)) return e.key;
  }
  return null;
}

Iterable<String> rangeIds(String from, String to, Set<String> ids) {
  final a = RegExp(r'^(rule |[A-Z]+)(\d+)').firstMatch(from), b = RegExp(r'^(rule |[A-Z]+)(\d+)').firstMatch(to);
  if (a == null || b == null || a.group(1) != b.group(1)) return const [];
  final lo = int.parse(a.group(2)!), hi = int.parse(b.group(2)!);
  if (hi < lo || hi - lo > 60) return const [];
  return ids.where((x) {
    final m = RegExp(r'^(rule |[A-Z]+)(\d+)').firstMatch(x);
    if (m == null || m.group(1) != a.group(1)) return false;
    final v = int.parse(m.group(2)!);
    return v > lo && v < hi;
  });
}


int order(Rule a, Rule b) {
  if (a.owner != b.owner) return a.owner ? -1 : 1;
  if (a.owner && a.date != b.date) return b.date.compareTo(a.date);
  final c = a.area.compareTo(b.area);
  return c != 0 ? c : a.line.compareTo(b.line);
}

/// One line, ASCII only (the matrix is checked like every text file: language names of 13 S60 become ?).
String clean(String s) => s.replaceAll('\t', ' ').replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'[^\x00-\x7F]'), '?').trim();

String demand(Rule r) {
  var t = clean(r.text);
  t = t.replaceFirst(RegExp(r'^(\*\*)?' + RegExp.escape(r.id.replaceFirst('rule ', '')) + r'(\*\*)?\.?:?\s*'), '');
  if (t.length > 160) t = '${t.substring(0, 157)}...';
  return t;
}

/// Where the best evidence runs: app (widget or model tests of the app), core (package tests only), or none.
String layer(Rule r) {
  final best = r.level;
  if (best == 0) return '';
  final keys = r.evidence.entries.where((e) => e.value == best).map((e) => e.key);
  return keys.any((k) => k.startsWith('app/')) ? 'app' : 'core';
}

String toTsv(List<Rule> rules) {
  final b = StringBuffer('rule\tline\towner\tverdict\tlayer\tdemand\tevidence\tnote\n');
  for (final r in rules) {
    final ev = r.evidence.entries.toList()..sort((x, y) => y.value != x.value ? y.value.compareTo(x.value) : x.key.compareTo(y.key));
    final shown = ev.take(4).map((e) => e.key).join('; ') + (ev.length > 4 ? '; +${ev.length - 4} more' : '');
    b.writeln([r.key, r.line, r.owner ? 'owner ${r.date}'.trim() : '', r.verdict, layer(r), demand(r), clean(shown), clean(r.note)].join('\t'));
  }
  return b.toString();
}

void summary(List<Rule> rules, bool quiet) {
  final count = <String, int>{};
  final areas = <String, Map<String, int>>{};
  for (final r in rules) {
    count[r.verdict] = (count[r.verdict] ?? 0) + 1;
    areas.putIfAbsent(r.area, () => {})[r.verdict] = (areas[r.area]![r.verdict] ?? 0) + 1;
  }
  const kinds = ['covered', 'file', 'mentioned', 'none', 'untestable', 'obsolete', 'contradicted'];
  stdout.writeln('rules ${rules.length}: ${kinds.map((k) => '$k ${count[k] ?? 0}').join(', ')}');
  final owner = rules.where((r) => r.owner).toList();
  stdout.writeln('owner rules ${owner.length}: covered ${owner.where((r) => r.verdict == 'covered').length}');
  final cov = rules.where((r) => r.verdict == 'covered').toList();
  stdout.writeln('covered rules checked in app tests ${cov.where((r) => layer(r) == 'app').length}, only in package tests ${cov.where((r) => layer(r) == 'core').length}');
  stdout.writeln('app share by area (covered rules checked through the app): ${appShare(cov)}');
  if (quiet) return;
  stdout.writeln('area  ${kinds.map((k) => k.padLeft(12)).join()}');
  for (final a in areas.keys.toList()..sort()) {
    stdout.writeln('$a    ${kinds.map((k) => '${areas[a]![k] ?? 0}'.padLeft(12)).join()}');
  }
}

/// Per area: covered rules whose best evidence is an app test, of all covered rules ("01 0/41").
String appShare(List<Rule> covered) {
  final all = <String, int>{}, app = <String, int>{};
  for (final r in covered) {
    all[r.area] = (all[r.area] ?? 0) + 1;
    if (layer(r) == 'app') app[r.area] = (app[r.area] ?? 0) + 1;
  }
  return [for (final a in all.keys.toList()..sort()) '$a ${app[a] ?? 0}/${all[a]}'].join(', ');
}

int compare(List<Rule> rules, String path) {
  final f = File(path);
  if (!f.existsSync()) return 0;
  final was = <String, String>{};
  for (final l in f.readAsLinesSync().skip(1)) {
    final p = l.split('\t');
    if (p.length > 3) was[p[0]] = p[3];
  }
  var bad = 0;
  for (final r in rules) {
    if (was[r.key] == 'covered' && r.verdict != 'covered') {
      stderr.writeln('lost coverage: ${r.key} (now ${r.verdict})');
      bad++;
    }
  }
  return bad == 0 ? 0 : 1;
}


final _sleep = RegExp(r'\bsleep\(|Future<void>\.delayed\(|Future\.delayed\(');
final _wall = RegExp(r'DateTime\.now\(\)');
final _constAssert = RegExp(r'expect\(\s*(true|false|null|\d+)\s*,');

/// Tests that cannot fail or lean on time: no assertion, an assertion on a constant, real sleeps, the wall clock.
int lintTests(List<TestFile> files) {
  var n = 0;
  for (final t in files) {
    for (final b in t.blocks) {
      if (b.kind == 'group') continue;
      final body = t.src.substring(b.start, b.end);
      final notes = <String>[
        if (!b.asserts && !b.skipped) 'no assertion',
        if (_constAssert.hasMatch(body)) 'assertion on a constant',
        if (_sleep.hasMatch(body)) 'real delay',
        if (_wall.hasMatch(body)) 'wall clock',
      ];
      if (notes.isEmpty) continue;
      n++;
      final line = '\n'.allMatches(t.src.substring(0, b.start)).length + 1;
      stdout.writeln('${t.rel}:$line\t${notes.join(', ')}\t${short(b.name)}');
    }
  }
  stderr.writeln('$n tests flagged');
  return 0;
}
