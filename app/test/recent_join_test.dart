import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  testWidgets('Sidebar Recent: single click opens History details, double click joins directly', (t) async {
    final net = q3Net();
    net.answers['198.51.100.10:27960'] = const ServerRecord(
      host: '198.51.100.10',
      port: 27960,
      queryPort: 27960,
      name: 'Frag Arena',
      game: q3,
      map: 'q3dm17',
      players: 4,
      max: 16,
      pingMs: 25,
    );
    // a fixed clock: both taps fall into the double click time whatever the load
    final m = model(net: net, now: () => DateTime(2026, 12, 2, 3));
    m.history.record(q3, '198.51.100.10', 27960, 0, 'Frag Arena');

    final launcher = FakeLauncher();
    const q3Entry = JoinEntry(
      id: 'q3-1',
      gameKey: 'quake3',
      title: q3,
      exe: r'C:\Games\Quake3\quake3.exe',
    );
    await pumpApp(t, m, launcher: launcher, entries: const <JoinEntry>[q3Entry]);

    final recent = find.byKey(const ValueKey<String>('recent:0'));
    expect(recent, findsOneWidget);

    // Single click selects in History without launching. Only 100 ms of test time pass before the second click:
    // pumpAndSettle advanced the clock past the 500 ms double click time whenever anything kept animating.
    await t.tap(recent);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(m.tab, ServersTab.history);
    expect(launcher.started, isEmpty);

    // Second click within 500 ms (double click) joins directly
    await t.tap(recent);
    await t.pumpAndSettle();
    expect(launcher.started, hasLength(1));
    expect(launcher.started.single.args.join(' '), contains('198.51.100.10:27960'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  // The double click window runs on the test clock: with the wall clock a loaded machine would miss the double click,
  // and two clicks 600 ms apart on the test clock would still join.
  testWidgets('Sidebar Recent: two clicks 600 ms apart are two single clicks, no join', (t) async {
    final net = q3Net();
    final m = model(net: net);
    m.history.record(q3, '198.51.100.10', 27960, 0, 'Frag Arena');
    final launcher = FakeLauncher();
    const q3Entry = JoinEntry(id: 'q3-1', gameKey: 'quake3', title: q3, exe: r'C:\Games\Quake3\quake3.exe');
    await pumpApp(t, m, launcher: launcher, entries: const <JoinEntry>[q3Entry]);
    final recent = find.byKey(const ValueKey<String>('recent:0'));
    await t.tap(recent);
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(recent);
    await t.pump(const Duration(milliseconds: 100));
    expect(launcher.started, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
