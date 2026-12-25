/// Fuzz target for language files (13 S60 to S61a, 16 X99): entries and placeholder entries of garbage
/// never throw, never stall, and what they show holds no control or direction override character. FUZZ_N as in fuzz_test.dart.
library;

import 'dart:io';
import 'dart:math';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

final int n = int.tryParse(Platform.environment['FUZZ_N'] ?? '') ?? 20000;

String randomText(Random r, List<String> parts, int max) {
  final sb = StringBuffer();
  final k = r.nextInt(max + 1);
  for (var i = 0; i < k; i++) {
    sb.write(parts[r.nextInt(parts.length)]);
  }
  return sb.toString();
}

void main() {
  test('language files against garbage: no error, no stall, no hidden character shown', () {
    final r = Random(81);
    final parts = ['a', 'b', ' ', '{a}', '{b}', '{n}', '{n2}', '{', '}', ' => ', '=>', r'\n', '.', ',', '1', '9', '#', '@name = ', String.fromCharCode(0x202E), String.fromCharCode(0x1B), String.fromCharCode(0x2067), String.fromCharCode(0xD800), 'x'];
    final texts = ['a', 'ab a b', '1 a 2 b', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab', '9,9 a.', 'a' * 300, 'ab' * 150, '{a}', ' a b  ', ''];
    var worst = 0;
    for (var i = 0; i < n ~/ 20; i++) {
      final lines = [for (var k = 0; k < 1 + r.nextInt(40); k++) randomText(r, parts, 30)];
      final sw = Stopwatch()..start();
      final d = Languages.parse(lines);
      for (final v in d.values) {
        expect(v.codeUnits.any((c) => (c < 0x20 && c != 0x0A) || c == 0x202E || c == 0x2067 || (c >= 0x7F && c <= 0x9F)), isFalse, reason: '${v.codeUnits}');
        expect(v.length, lessThan(Languages.maxText));
      }
      final name = Languages.nameOf(lines);
      if (name != null) expect(name.length, lessThanOrEqualTo(Languages.maxName));
      Languages.versionOf(lines.join('\n'));
      final p = Placeholders(d);
      for (final t in texts) {
        p.translate(t);
        p.translate(randomText(r, parts, 20));
      }
      final ms = sw.elapsedMilliseconds;
      if (ms > worst) worst = ms;
      if (ms > 500) fail('a language file of ${lines.length} lines took $ms ms: $lines');
    }
    // the worst shapes at their bounds: 500 entries of 3 text placeholders each, every one almost fitting
    final hard = [for (var i = 0; i < 500; i++) '{a}a{b}a{c}a${i % 10}! => {c}{b}{a}'];
    final p = Placeholders(Languages.parse(hard));
    final sw = Stopwatch()..start();
    for (final t in ['${'a' * 399}?', '${'a' * 200}1${'a' * 150}', 'a' * 400, 'a' * 401]) {
      p.translate(t);
    }
    expect(sw.elapsedMilliseconds, lessThan(2000));
  }, timeout: const Timeout(Duration(minutes: 20)));
}
