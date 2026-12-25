// 02 rules 94e, 94f: the code page guess stays fast on 64 KiB of hostile bytes (sharp s runs, spaced
// letters, blanks and dashes, CJK pairs, random bytes); every mode, never an error.
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/src/common/legacy_text.dart';
import 'package:test/test.dart';

Uint8List fill(List<int> unit) => Uint8List.fromList([for (var i = 0; i < 65536; i++) unit[i % unit.length]]);

void main() {
  final rnd = Random(94);
  final inputs = <String, Uint8List>{
    'sharp s': fill([0xDF]),
    'small letter and sharp s': fill([0x61, 0xDF]),
    'Cyrillic small and Ya': fill([0xE0, 0xDF]),
    'spaced letters': fill([0xC0, 0x20]),
    'letters three blanks apart': fill([0xC0, 0x20, 0x20, 0x20]),
    'letters four blanks apart': fill([0xC0, 0x20, 0x20, 0x20, 0x20]),
    'letters and dashes': fill([0xC0, 0x20, 0x2D, 0x20]),
    'blanks and dashes only after one letter': Uint8List.fromList([0xC0, ...List.filled(65535, 0x2D)]),
    'GB 2312 pairs': fill([0xB0, 0xA1]),
    'Shift JIS pairs': fill([0x82, 0xA0]),
    'UTF-8 Cyrillic': fill([0xD0, 0x9F]),
    'cut UTF-8': fill([0xD0]),
    'random high bytes': Uint8List.fromList(List.generate(65536, (_) => 0x80 + rnd.nextInt(128))),
    'random bytes': Uint8List.fromList(List.generate(65536, (_) => rnd.nextInt(256))),
  };
  for (final MapEntry(key: what, value: b) in inputs.entries) {
    test('64 KiB of $what: every mode under 250 ms', () {
      final s = String.fromCharCodes(b);
      for (final f in <String Function()>[
        () => legacyText(b),
        () => rawText(s, RawText.latin1),
        () => rawText(s, RawText.q3),
        () => rawText(s, RawText.quake),
      ]) {
        final sw = Stopwatch()..start();
        final out = f();
        expect(sw.elapsedMilliseconds, lessThan(250), reason: what);
        expect(out.length, lessThanOrEqualTo(65536));
      }
    });
  }
}
