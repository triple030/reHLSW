// 05 L26a: a failed Internet scan says it stopped, never the exception's text.
import 'package:flutter_test/flutter_test.dart';

import 'model_test.dart' show q3;
import 'support.dart';

void main() {
  test('05 L26a a failed scan reads "The scan stopped. Refresh to try again." and shows no exception text', () async {
    final net = FakeNet()..scanError = const FormatException('SocketException: OS Error 10013, port 0x1F4');
    final m = model(net: net);
    m.chooseGame(q3);
    await pumpEventQueue();
    final note = m.internetList?.note ?? '';
    expect(note, 'The scan stopped. Refresh to try again.');
    expect(note, isNot(contains('Exception')));
    expect(m.internetList?.scanning, isFalse);
  });
}
