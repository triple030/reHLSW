import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/servers_window.dart';

import 'support.dart';

void main() {
  testWidgets('the window builds', (tester) async {
    final m = model();
    await pumpApp(tester, m);
    expect(find.byType(ServersWindow), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
