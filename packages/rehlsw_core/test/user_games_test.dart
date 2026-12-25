/// Writing and removing a game block in games_user.yml (01-game-catalog rules 45, 46).
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  const g = GameDef(key: 'hutmod', name: 'Example Shooter', family: 'q3', titles: ['exampleshooter']);
  const file = '# my notes\nmasters:\n  won2:\n    - a.example\ngames:\n  other:\n    title: Other\n';
  test('a new block goes under games:, every other line stays', () {
    final r = upsertGameText(file, g);
    expect(r.error, isNull);
    expect(r.text, startsWith('# my notes\nmasters:\n  won2:\n    - a.example\ngames:\n  other:\n    title: Other\n\n  hutmod:\n'));
    final root = Yaml.parse(r.text!) as YMap;
    expect((root.get('games')! as YMap).items.map((e) => e.key), ['other', 'hutmod']);
  });
  test('a second write replaces the block', () {
    final once = upsertGameText(file, g).text!;
    final twice = upsertGameText(once, g.copyWith(name: 'Renamed')).text!;
    expect(RegExp('hutmod:').allMatches(twice).length, 1);
    expect(twice, contains('title: Renamed'));
  });
  test('removing takes only its block (01 rule 46)', () {
    final once = upsertGameText(file, g).text!;
    expect(removeGameText(once, 'hutmod'), file);
    expect(removeGameText(file, 'nothere'), isNull);
  });
  test('a broken file is not written', () {
    expect(upsertGameText('games:\n\tx: 1\n', g).error, contains('Fix it first'));
  });
}
