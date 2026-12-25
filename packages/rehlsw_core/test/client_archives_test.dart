// 08 G33, G34: every shipped client archive holds the program its manifest names (found up to 4 folders deep). The program
// names of the real archives were read from their zip directories (ranged GET, fixtures/client-zips.json).
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

void main() {
  final dir = '${repoRoot().path}/data/gamedownloader';
  final archives = jsonDecode(File('test/fixtures/client-zips.json').readAsStringSync()) as List;

  for (final a in archives.cast<Map<String, Object?>>()) {
    final os = a['os']! as String, client = a['client']! as String;
    final mf = File('$dir/${a['file']}');
    if (!mf.existsSync()) continue;
    test('$client ($os): ${a['archive']} holds the program the entry starts', () {
      final m = parseManifests(mf.readAsStringSync(), '${a['file']}', os).firstWhere((x) => x.name == client);
      final placed = [
        for (final n in (a['programs']! as List).cast<String>()) ?placeEntry(m.client!, n, allowPrograms: true),
      ];
      // the install looks for the program up to 4 folders deep (findProgram of the app)
      // a program path of the manifest (bin/amd64/redeclipse.exe, G34b) is taken as it is
      final hit = m.exe.contains('/')
          ? placed.where((p) => p.toLowerCase() == m.exe.toLowerCase())
          : placed.where((p) => p.split('/').last.toLowerCase() == m.exe.toLowerCase() && p.split('/').length <= 5);
      expect(hit, isNotEmpty, reason: 'exe ${m.exe}, placed: $placed');
    });
  }
}
