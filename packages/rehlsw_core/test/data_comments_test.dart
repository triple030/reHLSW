/// Comments of the shipped data files (01 rule 48, 08 G24c): the format help stands once, a data file holds few
/// comments and none with a date; the usergames example is a live file.
library;

import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

/// The part of [line] from its comment sign on, null without one (the YAML subset: `#` at the line start or after a
/// blank, outside quotes).
String? commentOf(String line) {
  String? q;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (q != null) {
      if (c == q) q = null;
    } else if (c == "'" || c == '"') {
      q = c;
    } else if (c == '#' && (i == 0 || line[i - 1] == ' ' || line[i - 1] == '\t')) {
      return line.substring(i);
    }
  }
  return null;
}

/// The files that are the format reference themselves.
const Set<String> _reference = {'games/index.yml'};

/// Comment lines a file may always hold, and the share of its lines above that.
const int _free = 6;
const double _share = 0.25;

void main() {
  final data = '${repoRoot().path}/data';
  final files = <String, List<String>>{
    for (final sub in const ['games', 'gamedownloader', 'usergames', 'redist'])
      for (final f in Directory('$data/$sub').listSync().whereType<File>().where((f) => f.path.endsWith('.yml')))
        '$sub/${f.uri.pathSegments.last}': f.readAsLinesSync(),
  };

  test('01 rule 48 a shipped data file holds comments on at most a quarter of its lines', () {
    expect(files.length, greaterThan(150));
    final over = <String>[];
    files.forEach((name, lines) {
      if (_reference.contains(name)) return;
      final filled = lines.where((l) => l.trim().isNotEmpty).length;
      final comments = lines.where((l) => commentOf(l) != null).length;
      final allowed = comments <= _free ? _free : (filled * _share).floor();
      if (comments > allowed) over.add('$name: $comments comment lines of $filled');
    });
    expect(over, isEmpty);
  });

  test('01 rule 48 no comment of a data file carries a date', () {
    final dated = <String>[];
    final rx = RegExp(r'\b(19|20)\d\d-\d\d-\d\d\b');
    files.forEach((name, lines) {
      for (var i = 0; i < lines.length; i++) {
        final c = commentOf(lines[i]);
        if (c != null && rx.hasMatch(c)) dated.add('$name:${i + 1}: $c');
      }
    });
    expect(dated, isEmpty);
    expect(rx.hasMatch(File('$data/gamedownloader/README.txt').readAsStringSync()), isFalse);
  });

  test('08 G24c the client file format stands once: README.txt names every field the shipped files use', () {
    final readme = File('$data/gamedownloader/README.txt').readAsStringSync();
    final words = RegExp(r'[a-z0-9\-]+').allMatches(readme).map((m) => m.group(0)!).toSet();
    final missing = <String>{};
    void walk(YNode n, {bool preset = false}) {
      if (n is YMap) {
        for (final e in n.items) {
          if (!preset && !words.contains(e.key)) missing.add(e.key);
          walk(e.value, preset: e.key == 'preset');
        }
      } else if (n is YList) {
        for (final x in n.items) {
          walk(x, preset: preset);
        }
      }
    }

    files.forEach((name, lines) {
      if (!name.startsWith('gamedownloader/')) return;
      walk(Yaml.parse(lines.join('\n'), name));
      // the pointer, then data: no second copy of the help
      expect(lines.takeWhile((l) => l.startsWith('#')).length, lessThanOrEqualTo(2), reason: name);
      expect(lines.first, contains('README.txt'), reason: name);
    });
    expect(missing, isEmpty, reason: 'fields README.txt does not explain');
    // README.txt is no client file: the loader takes .yml only
    expect(checkManifest(readme, 'README.txt'), isNotNull);
  });

  test('01 rule 48 the usergames example is a live file: listed in the index it loads without a problem', () {
    final shipped = <String, String>{
      for (final sub in const ['games', 'redist'])
        for (final f in Directory('$data/$sub').listSync().whereType<File>()) '$sub/${f.uri.pathSegments.last}': f.readAsStringSync(),
    };
    final example = File('$data/usergames/example_quake.yml').readAsStringSync();
    final index = File('$data/usergames/index.yml').readAsStringSync();
    // as shipped the index lists nothing
    final plain = Catalog.build(MapCatalogFiles(shipped, {'usergames/index.yml': index, 'usergames/example_quake.yml': example}));
    expect(plain.problems, isEmpty);
    expect(plain.byKey('my_quake'), isNull);
    final cat = Catalog.build(
        MapCatalogFiles(shipped, {'usergames/index.yml': '$index  - example_quake.yml\n', 'usergames/example_quake.yml': example}));
    expect([for (final p in cat.problems) '${p.file}:${p.line}: ${p.detail}'], isEmpty);
    final d = cat.byKey('my_quake');
    expect([d?.name, d?.family, d?.lanPorts, d?.templateKey], ['My QuakeWorld', 'qw', [27500], 'MyQuake']);
    final jt = JoinTemplates(cat);
    expect(jt.build(d, '192.0.2.1', 27500), ['+connect', '192.0.2.1:27500']);
    expect([for (final p in jt.params(d)) p.name], ['-window']);
    // the shipped games stay as they are
    expect(cat.games.length, plain.games.length + 1);
  });
}
