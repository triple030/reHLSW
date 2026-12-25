// 06 S9b: the hints of the empty Players and Cvars tables wait for the first query.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/details_band.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('06 S9b: no hint while the first query of the shown row is out; "did not answer" after it ended silent', () async {
    final net = q3Net();
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    m.select(m.view.first);
    final d = DetailsController(m, tick: const Duration(hours: 1));
    addTearDown(d.dispose);
    d.follow(true);
    expect(d.tried, isFalse);
    expect(d.playersHint(0), isNull);
    expect(d.cvarsHint(), isNull);
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(d.tried, isTrue);
    expect(d.answered, isTrue);
  });
}
