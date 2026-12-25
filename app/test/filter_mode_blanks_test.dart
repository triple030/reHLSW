// 05 L11b: the Mode filter ignores blanks around a mode.
import 'package:flutter_test/flutter_test.dart';

import 'model_test.dart' show q3;
import 'support.dart';

void main() {
  test('05 L11b: the choice CTF shows the server whose mode reads " CTF "', () async {
    final a = rec('Padded', '198.51.100.7', 27960, mode: ' CTF ');
    final b = rec('Plain', '198.51.100.8', 27960, mode: 'CTF');
    final c = rec('Other', '198.51.100.9', 27960, mode: 'FFA');
    final m = model(net: FakeNet(internet: {q3: [a, b, c]}, answers: {for (final r in [a, b, c]) '${r.host}:${r.port}': r}));
    m.chooseGame(q3);
    await pumpEventQueue();
    expect(m.modes, contains('CTF'));
    m.setFilters(mode: 'CTF');
    expect(m.view.map((r) => r.rec.name).toSet(), {'Padded', 'Plain'});
  });
}
