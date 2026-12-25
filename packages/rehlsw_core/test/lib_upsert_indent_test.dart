import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

YNode? _at(String text, List<String> path) {
  YNode? n = Yaml.parse(text, 'games_user.yml');
  for (final p in path) {
    if (n is! YMap) return null;
    n = n.get(p);
  }
  return n;
}

void main() {
  final tpl = emitOwnTemplate('own_x', const OwnTemplate(name: 'X', connect: ['+connect', '<CONNECTADDRPORT>']));
  const path = ['join-templates', 'games'];

  void check(String file, {List<String> keep = const []}) {
    final r = upsertNestedBlock(file, path, 'own_x', tpl);
    expect(r.error, isNull);
    final t = r.text!;
    final node = _at(t, [...path, 'own_x']);
    expect(node, isA<YMap>(), reason: t);
    expect((node as YMap).get('name'), isA<YScalar>());
    for (final k in keep) {
      expect(_at(t, [...path, k]), isNotNull, reason: t);
    }
    // a second write replaces, never doubles
    final again = upsertNestedBlock(t, path, 'own_x', tpl).text!;
    expect('own_x:'.allMatches(again).length, 1, reason: again);
    expect(_at(again, [...path, 'own_x']), isA<YMap>());
    // and the block goes again without touching the rest
    final gone = removeNestedBlock(again, path, 'own_x')!;
    expect(_at(gone, [...path, 'own_x']), isNull);
    for (final k in keep) {
      expect(_at(gone, [...path, k]), isNotNull, reason: gone);
    }
  }

  test('01 rule 46a: a file that indents by 4 gets the template inside games', () {
    check('join-templates:\n    games:\n        MINE:\n            name: Mine\n            connect: [x, <CONNECTADDRPORT>]\n', keep: ['MINE']);
  });

  test('01 rule 46a: a file that indents by 4 and has no games gets games at its own indent', () {
    check('join-templates:\n    lists:\n        L: []\n');
  });

  test('01 rule 46a: join-templates with an empty value under a 3 space file', () {
    check('games:\n   a:\n      title: A\njoin-templates:\n');
  });

  test('01 rule 46a: masters of a 4 space file keep one block per slot', () {
    final r = upsertNestedBlock('masters:\n    won2:\n        - a.example\n', const ['masters'], 'q3', '  q3:\n    - b.example\n');
    expect(r.error, isNull);
    final m = _at(r.text!, const ['masters']) as YMap;
    expect(m.items.map((i) => i.key).toList(), ['won2', 'q3'], reason: r.text);
  });

  test('01 rule 46a: comments, no final newline and a key that starts like the new key', () {
    check('join-templates:\n  games:\n    own_x2:\n      name: M\n      connect: [x]\n    # last\n  lists:\n    L: []', keep: ['own_x2']);
    check('join-templates:\n  games:\n    own_x:\n      # note\n      name: Old\n      connect: [x]\n    own_x2:\n      name: M\n      connect: [x]\n', keep: ['own_x2']);
  });
}
