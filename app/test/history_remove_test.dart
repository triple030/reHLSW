// 05 L22a: Remove server in the History row menu and the sidebar Recent menu.
import 'dart:convert';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

ServersModel joined(plat.MemFs fs) {
  final m = model(net: q3Net(), fs: fs);
  m.history
    ..record(q3, '198.51.100.10', 27960, 0, 'Frag Arena')
    ..record(q3, '198.51.100.11', 27960, 0, 'Rail Only')
    ..record(q3, '198.51.100.12', 27960, 0, 'Clan War');
  m.saveHistory();
  return m;
}

List<String> saved(plat.MemFs fs) {
  final raw = jsonDecode(utf8.decode(fs.files['/user/history.json']!));
  final List<Object?> entries;
  if (raw is Map<String, Object?>) {
    expect(raw['schemaVersion'], 1);
    entries = raw['entries']! as List<Object?>;
  } else {
    entries = raw as List<Object?>;
  }
  return [for (final e in entries) (e! as Map)['Title'] as String];
}

void main() {
  test('removeFromHistory takes the rows out of model and file', () {
    final fs = plat.MemFs();
    final m = joined(fs);
    m.setTab(ServersTab.history);
    expect(m.view.length, 3);
    m.removeFromHistory([m.view.firstWhere((r) => r.title == 'Rail Only')]);
    expect([for (final h in m.history.all) h.title], ['Clan War', 'Frag Arena']);
    expect(m.view.length, 2);
    expect(saved(fs), ['Clan War', 'Frag Arena']);
    expect([for (final r in m.recent) r.$1], ['Clan War', 'Frag Arena']);

    // gone after a restart too
    final again = ServersModel(catalog: m.catalog, net: q3Net(), settings: m.settings, fs: fs, userDir: m.userDir);
    expect(again.history.all.length, 2);
    again.dispose();
    m.dispose();
  });

  testWidgets('History row menu: Remove server (05 L22a)', (t) async {
    final fs = plat.MemFs();
    final m = joined(fs);
    m.setTab(ServersTab.history);
    await pumpApp(t, m, size: const Size(1600, 744));
    await t.pumpAndSettle();

    await t.tapAt(t.getCenter(key('row:198.51.100.11:27960')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.text('Server info...'), findsOneWidget, reason: 'row menu');
    expect(find.text('Remove server'), findsOneWidget);
    await t.tap(key('row-menu:remove-history'));
    await t.pumpAndSettle();
    expect(m.history.all.length, 2);
    expect(m.view.any((r) => r.title == 'Rail Only'), isFalse);
    expect(key('row:198.51.100.11:27960'), findsNothing);
    expect(find.text('Rail Only'), findsNothing, reason: 'list and sidebar Recent');
    expect(saved(fs), ['Clan War', 'Frag Arena']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('the row menu of other tabs has no Remove server', (t) async {
    // the fixture's fakes carry the same names
    final m = model(net: q3Net())..setFilters(fake: true);
    m.chooseGame(q3);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await pumpApp(t, m, size: const Size(1600, 744));
    await t.pump();
    await t.tap(find.text('Server 3'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(key('row-menu:ignore'), findsOneWidget);
    expect(key('row-menu:remove-history'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('sidebar Recent menu: Remove server (05 L22a)', (t) async {
    final fs = plat.MemFs();
    final m = joined(fs);
    await pumpApp(t, m);
    await t.pumpAndSettle();
    expect(key('recent:2'), findsOneWidget);

    // the newest first: recent:1 is Rail Only
    await t.tap(key('recent:1'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('recent-menu:remove'));
    await t.pumpAndSettle();
    expect([for (final h in m.history.all) h.title], ['Clan War', 'Frag Arena']);
    expect(key('recent:2'), findsNothing);
    expect(find.text('Rail Only'), findsNothing);
    expect(saved(fs), ['Clan War', 'Frag Arena']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
