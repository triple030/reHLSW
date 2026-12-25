// 08 G24/G48/G61: shipped manifests are read-only and never overridden by same-name user files.
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

class _Src implements ManifestSource {
  _Src(this.ownFiles);
  final Map<String, String> ownFiles;
  final Directory dir = Directory('${repoRoot().path}/data/gamedownloader');
  @override
  List<String> shippedNames() => const ['etlegacy.yml'];
  @override
  String? shipped(String name) => File('${dir.path}/$name').readAsStringSync();
  @override
  String? own(String name) => ownFiles[name];
}

void main() {
  final shipped = loadManifests(_Src(const {}), 'windows');

  test('the shipped manifest gives clients', () {
    expect(shipped, isNotEmpty);
  });

  test('same-name user files (broken or valid) never override a shipped manifest', () {
    final validOverride = '''
game: wolfenstein_et
name: Hijacked Client
exe: evil.exe
items:
  - name: Evil
    url: https://github.com/owner/repo/releases/download/v1.0/evil.zip
    sha256: ${'a' * 64}
    required: yes
''';
    for (final candidate in ['clients: [', '\u0000\u0001garbage', validOverride]) {
      final problems = <String>[];
      final got = loadManifests(_Src({'etlegacy.yml': candidate}), 'windows', problems: problems);
      expect([for (final c in got) c.name], [for (final c in shipped) c.name], reason: candidate);
      expect(problems, isEmpty, reason: 'same-name user file is ignored completely');
    }
  });

  test('own-*.yml for a new game still loads with own rules and literal SHA-256', () {
    final ownYml = '''
game: mymod
name: MyMod Client
exe: mymod.exe
items:
  - name: MyMod
    url: https://files.mymod.example/mymod-1.0.zip
    sha256: ${'b' * 64}
    required: yes
''';
    final problems = <String>[];
    final got = loadManifests(
      _Src({'own-mymod.yml': ownYml}),
      'windows',
      problems: problems,
      ownNames: const ['own-mymod.yml'],
    );
    expect(problems, isEmpty);
    expect(got.any((c) => c.name == 'MyMod Client' && c.games.single == 'mymod'), isTrue);
  });
}
