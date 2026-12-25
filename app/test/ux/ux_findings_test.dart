// The open findings of the UX crawler (docs/qa/2026-12-07/ux-sweep.md), one test per finding id of ux_known.tsv.
// Skipped; with QA_FINDINGS=1 a test operates the finding's elements again and fails while the defect shows.
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'ux_crawl.dart';

void main() {
  final by = <String, List<UxKnown>>{};
  for (final k in uxKnown().values) {
    if (k.finding) {
      (by[k.id] ??= <UxKnown>[]).add(k);
    }
  }
  final ids = by.keys.toList()..sort((a, b) => int.parse(a.substring(3)).compareTo(int.parse(b.substring(3))));
  for (final id in ids) {
    final lines = by[id]!;
    final note = lines.firstWhere((k) => k.note.isNotEmpty, orElse: () => lines.first).note;
    testWidgets('$id ${lines.first.severity}: $note', skip: skipFinding, timeout: const Timeout(Duration(minutes: 30)), (t) async {
      expect(await uxRecheck(t, lines), isEmpty, reason: '$id still shows');
    });
  }
}
