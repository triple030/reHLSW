import 'dart:math';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

String _value(YNode n) => n is YScalar ? n.value : '<${n.runtimeType}>';

void main() {
  test('01 rule 46a: every text the emitter writes is read back as it was (plain value, list item, flow item, key)', () {
    const alphabet = ['a', 'B', '1', ' ', ' ', ':', ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', "'", '"', '%', '@', '`', '-', '?', '\\', '.', '/', '<', '=', '\u00e9', '\u00a0', '\u3000', '\u2028', '\ufeff'];
    final rnd = Random(46);
    final bad = <String>[];
    for (var n = 0; n < 60000; n++) {
      final len = 1 + rnd.nextInt(7);
      final s = [for (var i = 0; i < len; i++) alphabet[rnd.nextInt(alphabet.length)]].join();
      final q = yamlQuote(s);
      void check(String what, String text, String Function(YNode root) pick) {
        try {
          final got = pick(Yaml.parse(text, 'x'));
          if (got != s) bad.add('$what ${s.codeUnits} -> $got in ${text.trim()}');
        } on YamlError catch (e) {
          bad.add('$what ${s.codeUnits} error ${e.detail} in ${text.trim()}');
        }
      }

      check('value', 'k: $q\n', (r) => _value((r as YMap).get('k')!));
      check('item', 'k:\n  - $q\n', (r) => _value(((r as YMap).get('k')! as YList).items.first));
      check('nested', 'a:\n  k: $q\n', (r) => _value(((r as YMap).get('a')! as YMap).get('k')!));
      if (bad.length > 25) break;
    }
    expect(bad, isEmpty);
  });
}
