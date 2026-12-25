// 01 rule 11b, 11c (old app YamlException.Marked, Offender; GamesCatalog stamp reload).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

FileProblem _first(String text) {
  final problems = <FileProblem>[];
  readGameText('usergames/a.yml', text, [], problems, FileReadState(), {});
  expect(problems, isNotEmpty);
  return problems.first;
}

void main() {
  test('a YAML error keeps its source line and names the character', () {
    final p = _first('games:\n  mine:\n\tname: x\n');
    expect(p.line, 3);
    expect(p.source, '\tname: x');
    expect(p.offender, 'TAB');
  });

  test('a field problem keeps the line of the field', () {
    final p = _first('games:\n  mine:\n    title: Mine\n    quer: 1\n');
    expect(p.line, 4);
    expect(p.source, '    quer: 1');
    expect(p.source.substring(p.col - 1 - p.sourceFrom).startsWith('quer'), isTrue);
    expect(p.offender, '"q"');
  });

  test('offender of special characters and the end of the line', () {
    expect(const FileProblem('f', 1, 1, 'x', ' a').offender, 'space');
    expect(const FileProblem('f', 1, 1, 'x', ' a').offender, 'no-break space');
    expect(const FileProblem('f', 1, 3, 'x', 'ab').offender, 'end of line');
    expect(const FileProblem('f', 1, 1, 'x', '\u0007').offender, 'control character U+0007');
    expect(const FileProblem('f', 0, 0, 'x').offender, '');
  });

  test('a long line is kept as a window of at most 200 characters around the character', () {
    final long = 'a' * 5000;
    final p = FileProblem.at('f', 1, 4000, 'x', long);
    expect(p.source.length, lessThanOrEqualTo(FileProblem.maxSource));
    expect(p.sourceFrom, greaterThan(0));
    expect(4000 - 1 - p.sourceFrom, inInclusiveRange(0, p.source.length - 1));
    final short = FileProblem.at('f', 1, 2, 'x', 'abc\r');
    expect(short.source, 'abc');
    expect(short.sourceFrom, 0);
  });

  test('reload: a catalog takes the games and problems of a fresh one in place', () {
    Catalog build(String user) => Catalog.build(MapCatalogFiles({
          'games/index.yml': 'files:\n  - a.yml\n',
          'games/a.yml': 'games:\n  alpha:\n    title: Alpha\n',
        }, {'games_user.yml': user}));
    final c = build('games:\n  beta:\n    title: Beta\n');
    expect(c.byKey('beta')?.name, 'Beta');
    final g0 = c.generation;
    c.reload(build('games:\n  gamma:\n    title: Gamma\n  bad:\n    name: B\n    quer: 1\n'));
    expect(c.byKey('beta'), isNull);
    expect(c.byKey('gamma')?.name, 'Gamma');
    expect(c.byName('Gamma')?.key, 'gamma');
    expect(c.problems, isNotEmpty);
    expect(c.generation, g0 + 1);
  });
}
