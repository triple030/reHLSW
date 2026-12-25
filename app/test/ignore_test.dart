// 05 L36: servers ignored for good: row menu, "(N ignored)" link, Ignored servers, kept over a restart.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

void main() {
  testWidgets('Ignore server hides the row for good; the link opens Ignored servers; Stop ignoring shows it again (05 L36)', (t) async {
    final fs = plat.MemFs();
    // Hide fake servers on (off by default): the farm of q3Net has a Server 3 of its own
    final m = model(net: q3Net(), fs: fs)..setFilters(fake: true);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m, ui: UiSettings(m.settings)..setInfo(false));
    t.view.physicalSize = const Size(1600, 744);
    await t.pump();
    final before = m.view.length;

    await t.tap(find.text('Server 3'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('row-menu:ignore'));
    await t.pumpAndSettle();
    expect(find.text('Server 3'), findsNothing);
    expect(m.view.length, before - 1);
    expect(find.text('1 ignored'), findsOneWidget);

    // kept over a restart
    final again = ServersModel(catalog: m.catalog, net: q3Net(), settings: m.settings, fs: fs, userDir: m.userDir);
    again.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(again.view.any((r) => r.rec.name == 'Server 3'), isFalse);
    expect(again.ignored.length, 1);
    again.dispose();

    await t.tap(key('ignored-link'));
    await t.pumpAndSettle();
    expect(find.text('Ignored servers'), findsOneWidget, reason: 'dialog open');
    expect(find.textContaining('198.51.100'), findsWidgets, reason: 'address listed');
    final k = m.ignored.all.single;
    await t.tap(key('ignored:$k'));
    await t.pump();
    await t.tap(key('ignored:stop'));
    await t.pumpAndSettle();
    expect(m.ignored.length, 0);
    await t.tap(key('ignored:close'));
    await t.pumpAndSettle();
    expect(find.text('Server 3'), findsOneWidget);
    expect(find.text('1 ignored'), findsNothing);
  });

  test('own lists keep an ignored server; History and Internet do not show it (05 L36)', () async {
    final m = model(net: q3Net());
    m.chooseGame(q3);
    await Future<void>.delayed(Duration.zero);
    final r = m.view.firstWhere((x) => x.rec.name == 'Server 2');
    m.addToList('Favorites', [r]);
    m.ignore([r]);
    expect(m.view.contains(r), isFalse);
    m.setTab(ServersTab.lists);
    expect(m.view.any((x) => x.key == r.key), isTrue);
  });

  testWidgets('row menu stays compact without Ignored servers... entry', (t) async {
    final m = model(net: q3Net());
    m.history.record(q3, '203.0.113.9', 27960, 0, 'Joined Once');
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.ignore([m.view.firstWhere((x) => x.rec.name == 'Server 3')]);
    m.setTab(ServersTab.history);
    await pumpApp(t, m, size: const Size(1600, 744));
    await t.pumpAndSettle();
    expect(key('ignored-link'), findsNothing, reason: 'no ignored server among the History rows');

    await t.tapAt(t.getCenter(key('row:203.0.113.9:27960')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Ignored servers...'), findsNothing);
    expect(key('row-menu:ignore'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
