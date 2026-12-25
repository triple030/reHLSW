// The fixed findings of the UX crawler (lane ux-fix 2026-12-08): their former baseline lines (ux_fixed.tsv, the
// columns of ux_known.tsv, the rule in the note of an id's first line) operated again; none may show again.
import 'package:flutter_test/flutter_test.dart';

import 'ux_crawl.dart';

void main() {
  final by = <String, List<UxKnown>>{};
  for (final k in uxKnown('test/ux/ux_fixed.tsv').values) {
    (by[k.id] ??= <UxKnown>[]).add(k);
  }
  final ids = by.keys.toList()..sort((a, b) => int.parse(a.substring(3)).compareTo(int.parse(b.substring(3))));
  for (final id in ids) {
    final lines = by[id]!;
    final note = lines.firstWhere((k) => k.note.isNotEmpty, orElse: () => lines.first).note;
    testWidgets('$note ($id)', timeout: const Timeout(Duration(minutes: 30)), (t) async {
      expect(await uxRecheck(t, lines), isEmpty, reason: '$id shows again');
    });
  }
}
