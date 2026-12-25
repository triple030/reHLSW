// 05 L11a: the Mode list keeps the chosen mode.
import 'package:flutter_test/flutter_test.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  test('05 L11a: a chosen mode that no row has stays in the Mode list', () async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await pumpEventQueue();
    m.setFilters(mode: 'Zombie Siege');
    expect(m.modes, contains('Zombie Siege'));
    expect(m.modes.first, 'All');
    m.setFilters(mode: '');
    expect(m.modes, isNot(contains('Zombie Siege')));
  });
}
