// Shipped client manifests (data/gamedownloader/*.yml), redist pins and the language files
// read through the real readers: nothing dropped without a problem line, every download https and pinned, one hash per
// address, safe paths and folder names, plain ASCII, no bare Half-Life version names (08 G24 to G25, G33).
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

void main() {
  final root = repoRoot().path;
  final dir = Directory('$root/data/gamedownloader');
  final files = [
    for (final f in dir.listSync().whereType<File>())
      if (f.path.endsWith('.yml')) f,
  ]..sort((a, b) => a.path.compareTo(b.path));
  String nameOf(File f) => f.uri.pathSegments.last;

  // every map of a client file that holds items: the root (one client) or each entry of clients
  Iterable<YMap> clientMaps(YMap r) sync* {
    final cl = r.get('clients');
    if (cl is YList) {
      yield* cl.items.whereType<YMap>();
    } else {
      yield r;
    }
  }

  Iterable<YMap> itemMaps(YMap r) sync* {
    for (final c in clientMaps(r)) {
      final it = c.get('items');
      if (it is YList) yield* it.items.whereType<YMap>();
    }
    final ex = r.get('extras');
    if (ex is YList) yield* ex.items.whereType<YMap>();
  }

  String text(YMap m, String k) {
    final v = m.get(k);
    return v is YScalar ? v.value : '';
  }

  // keys whose value is a list or a map by design
  const nested = {'clients', 'extras', 'items', 'iwads', 'preset', 'notes', 'notes-windows', 'notes-linux', 'only', 'only-linux', 'game-data'};

  group('shipped client manifests', () {
    test('every file reads on Windows and on Linux without a problem line', () {
      final problems = <String>[];
      for (final f in files) {
        for (final os in ['windows', 'linux']) {
          try {
            final l = parseManifests(f.readAsStringSync(), nameOf(f), os);
            if (l.isEmpty) problems.add('${nameOf(f)} $os: no client');
          } on Object catch (e) {
            problems.add('${nameOf(f)} $os: $e');
          }
        }
      }
      expect(problems, isEmpty);
    });

    test('a text with a colon and a blank never reads as a map (the entry would be dropped without a problem)', () {
      final bad = <String>[];
      for (final f in files) {
        final r = Yaml.parse(f.readAsStringSync(), nameOf(f));
        void walk(YMap m, String where) {
          for (final e in m.items) {
            final v = e.value;
            if (v is YMap && !nested.contains(e.key) && !e.key.startsWith('preset')) {
              bad.add('${nameOf(f)} $where.${e.key} line ${e.keyLine} is a map');
            }
            if (v is YList && !nested.contains(e.key) && !e.key.startsWith('only') && !e.key.startsWith('notes')) {
              bad.add('${nameOf(f)} $where.${e.key} line ${e.keyLine} is a list');
            }
          }
        }

        if (r is! YMap) {
          bad.add('${nameOf(f)} is no map');
          continue;
        }
        walk(r, 'file');
        for (final c in clientMaps(r)) {
          if (!identical(c, r)) walk(c, 'client');
        }
        for (final it in itemMaps(r)) {
          walk(it, 'item');
        }
      }
      expect(bad, isEmpty);
    });

    test('an item of the file is never lost: Windows items with an own url or a manual page stay', () {
      final lost = <String>[];
      for (final f in files) {
        final r = Yaml.parse(f.readAsStringSync(), nameOf(f)) as YMap;
        final clients = parseManifests(f.readAsStringSync(), nameOf(f), 'windows');
        final names = {for (final c in clients) for (final i in c.items) i.name};
        for (final it in itemMaps(r)) {
          final hasUrl = text(it, 'url').isNotEmpty || text(it, 'manual') == 'yes' || text(it, 'manual-windows') == 'yes';
          final name = text(it, 'name');
          if (hasUrl && name.isNotEmpty && !names.contains(name.length > 90 ? name.substring(0, 90) : name)) {
            // an item of a client that serves another system only is allowed to be gone: its client is unsupported
            final owner = clients.where((c) => c.supported).isEmpty;
            if (!owner) lost.add('${nameOf(f)}: "$name"');
          }
        }
      }
      expect(lost, isEmpty);
    });

    test('hard static-pin guard: zero sha256: github, zero installer: yes, zero .7z, zero unpinned/rolling urls', () {
      final bad = <String>[];
      final latestRx = RegExp(r'/releases/latest/download/', caseSensitive: false);
      final tagRx = RegExp(r'^https://github\.com/[^/]+/[^/]+/releases/download/([^/]+)/');
      for (final f in files) {
        final r = Yaml.parse(f.readAsStringSync(), nameOf(f)) as YMap;
        for (final it in itemMaps(r)) {
          for (final e in it.items) {
            if (e.key == 'installer' || e.key.startsWith('installer-')) {
              bad.add('${nameOf(f)} line ${e.keyLine}: forbidden ${e.key}');
            }
            if (!(e.key == 'url' || e.key.startsWith('url-') || e.key == 'fallback-url' || e.key.startsWith('fallback-url-'))) continue;
            final v = e.value;
            if (v is! YScalar) continue;
            final u = Uri.tryParse(v.value);
            if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty || u.hasPort) {
              bad.add('${nameOf(f)} ${e.key} line ${e.keyLine}: ${v.value}');
            }
            final pathLower = (u?.path ?? v.value).toLowerCase();
            if (pathLower.endsWith('.7z') || pathLower.endsWith('.rar') || pathLower.endsWith('.tar.zst')) {
              bad.add('${nameOf(f)} ${e.key} line ${e.keyLine}: unsupported archive ${v.value}');
            }
            if (latestRx.hasMatch(v.value)) {
              bad.add('${nameOf(f)} ${e.key} line ${e.keyLine}: unpinned /releases/latest/download/ url');
            }
            final tm = tagRx.firstMatch(v.value);
            if (tm != null && rollingTag(tm.group(1)!)) {
              bad.add('${nameOf(f)} ${e.key} line ${e.keyLine}: rolling tag "${tm.group(1)!}"');
            }
            final suffix = e.key.substring(e.key.startsWith('fallback-url') ? 12 : 3);
            final prefix = e.key.startsWith('fallback-url') ? 'fallback-sha256' : 'sha256';
            final sha = text(it, '$prefix$suffix').isNotEmpty ? text(it, '$prefix$suffix') : (suffix.isEmpty ? '' : text(it, prefix));
            if (sha.toLowerCase() == 'github') {
              bad.add('${nameOf(f)} ${e.key} line ${e.keyLine}: sha256: github is forbidden');
            } else if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha.toLowerCase())) {
              bad.add('${nameOf(f)} ${e.key} line ${e.keyLine}: missing or invalid literal 64-hex sha256');
            }
          }
        }
      }
      expect(bad, isEmpty, reason: bad.join('\n'));
    });

    test('the parsed clients carry a literal 64-hex SHA-256 pin for every download item', () {
      final bad = <String>[];
      for (final f in files) {
        for (final os in ['windows', 'linux']) {
          for (final c in parseManifests(f.readAsStringSync(), nameOf(f), os)) {
            for (final i in c.items) {
              if (i.manual) continue;
              expect(i.installer, isFalse, reason: '${nameOf(f)} $os ${c.name}: ${i.name}');
              final specs = [i.spec, if (i.fallbackSpec.isNotEmpty) i.fallbackSpec];
              for (final s in specs) {
                if (!RegExp(r'#[0-9a-f]{64}$').hasMatch(s)) {
                  bad.add('${nameOf(f)} $os ${c.name}: ${i.name} lacks literal 64-hex SHA-256 ($s)');
                }
              }
            }
          }
        }
      }
      expect(bad, isEmpty);
    });

    test('one address never has two hashes (the primary and the fallback of every file together)', () {
      final byUrl = <String, Set<String>>{};
      final where = <String, String>{};
      for (final f in files) {
        for (final os in ['windows', 'linux']) {
          for (final c in parseManifests(f.readAsStringSync(), nameOf(f), os)) {
            for (final i in c.items) {
              for (final s in [i.spec, i.fallbackSpec]) {
                final d = directParts(s);
                if (d == null) continue;
                byUrl.putIfAbsent(d.$1, () => <String>{}).add(d.$2);
                where[d.$1] = nameOf(f);
              }
            }
          }
        }
      }
      final two = [for (final e in byUrl.entries) if (e.value.length > 1) '${e.key} (${where[e.key]}): ${e.value.join(' ')}'];
      expect(two, isEmpty);
    });

    test('a program path is relative, plain and never leaves the install folder', () {
      final bad = <String>[];
      for (final f in files) {
        final r = Yaml.parse(f.readAsStringSync(), nameOf(f)) as YMap;
        for (final c in [r, ...clientMaps(r)]) {
          for (final k in ['exe', 'exe-linux', 'preset-file', 'preset-fallback-file', 'preset-file-linux', 'into', 'verify-file']) {
            final v = text(c, k);
            if (v.isEmpty) continue;
            if (v.startsWith('/') || v.startsWith(r'\') || v.contains('..') || v.contains(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(v) || v.contains('//')) {
              bad.add('${nameOf(f)} $k: $v');
            }
          }
          if (text(c, 'exe-linux').toLowerCase().endsWith('.exe') && !text(c, 'exe-linux').contains('/')) {
            // a Windows program in a Linux field is allowed only for a Proton or Wine fallback client; the reader decides
          }
        }
        for (final it in itemMaps(r)) {
          for (final k in ['only', 'only-linux']) {
            final o = it.get(k);
            if (o is! YList) continue;
            for (final p in o.items.whereType<YScalar>()) {
              final v = p.value;
              if (v.startsWith('/') || v.contains('..') || v.contains(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(v)) bad.add('${nameOf(f)} $k: $v');
            }
          }
          for (final k in ['inner', 'inner-linux']) {
            final v = text(it, k);
            if (v.isNotEmpty && !RegExp(r'^[A-Za-z0-9_\-][A-Za-z0-9._\-]{0,59}\.zip$').hasMatch(v)) bad.add('${nameOf(f)} $k: $v');
          }
          for (final k in ['into', 'into-linux']) {
            final v = text(it, k);
            if (v.isNotEmpty && (v.startsWith('/') || v.contains('..') || v.contains(r'\'))) bad.add('${nameOf(f)} $k: $v');
          }
        }
      }
      expect(bad, isEmpty);
    });

    test('a client name is unique per game (two clients of one name would hide one another)', () {
      final seen = <String, String>{};
      final twice = <String>[];
      for (final f in files) {
        for (final c in parseManifests(f.readAsStringSync(), nameOf(f), 'windows')) {
          for (final g in c.games) {
            final k = '$g/${c.name.toLowerCase()}';
            final was = seen[k];
            if (was != null) twice.add('$k in ${nameOf(f)} and $was');
            seen[k] = nameOf(f);
          }
        }
      }
      expect(twice, isEmpty);
    });

    test('plain 7-bit ASCII, no control character, and no bare Half-Life version name', () {
      final bad = <String>[];
      final bare = RegExp(r'\b(?:HL|Half-Life|WON) 1\.[01](?![0-9.x]*\.[0-9x])\b');
      for (final f in [...files, File('${dir.path}/README.txt')]) {
        final t = f.readAsStringSync();
        for (final u in t.codeUnits) {
          if (u > 126 || (u < 32 && u != 10 && u != 13)) {
            bad.add('${nameOf(f)}: character $u');
            break;
          }
        }
        var n = 0;
        for (final line in const LineSplitter().convert(t)) {
          n++;
          for (final m in bare.allMatches(line)) {
            final before = line.substring(0, m.start);
            if (before.endsWith('Action ')) continue;
            bad.add('${nameOf(f)}:$n bare version name "${m.group(0)}"');
          }
        }
      }
      expect(bad, isEmpty);
    });
  });

  group('shipped redist pins', () {
    test('every entry has an https download on the allowed hosts, a SHA-256 and an exact size', () {
      final r = Yaml.parse(File('$root/data/redist/redist.yml').readAsStringSync(), 'redist.yml') as YMap;
      expect(r.items, isNotEmpty);
      for (final e in r.items) {
        final m = e.value as YMap;
        final url = text(m, 'url');
        final u = Uri.parse(url);
        expect(u.scheme, 'https', reason: e.key);
        expect(['download.microsoft.com', 'www.openal.org'], contains(u.host), reason: e.key);
        expect(text(m, 'sha256'), matches(RegExp(r'^[0-9a-f]{64}$')), reason: e.key);
        expect(int.tryParse(text(m, 'size')) ?? 0, greaterThan(0), reason: e.key);
        if (text(m, 'zip-file').isNotEmpty) {
          expect(text(m, 'zip-sha256'), matches(RegExp(r'^[0-9a-f]{64}$')), reason: e.key);
          expect(int.tryParse(text(m, 'zip-size')) ?? 0, greaterThan(0), reason: e.key);
        }
        expect(text(m, 'page'), startsWith('https://'), reason: e.key);
      }
    });
  });
}
