import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'journey_servers_test.dart' show Run, key, type;
import 'journey_support_a.dart';
import 'skins_support.dart';
import 'support.dart';

class _UnaskableNet extends FakeNet {
  _UnaskableNet({required this.askableKeys, super.answers});

  final Set<String> askableKeys;
  final List<String> probedHosts = <String>[];

  @override
  bool canAsk(GameDef? d) => d != null && askableKeys.contains(d.key);

  @override
  Future<ServerRecord?> probe(GameDef? d, String host, int port, int qport) {
    probedHosts.add('$host:$port');
    return super.probe(d, host, port, qport);
  }
}

void main() {
  setUpAll(loadFonts);

  test('desktop rejects unresolvable bare word asdf while accepting DNS-resolved LAN host and IPv4 fallback', () async {
    final m = ServersModel(
      catalog: catalog,
      net: FakeNet(),
      settings: plat.Settings(),
      fs: plat.MemFs(),
      userDir: '/user',
      queryResolve: (host, _) async => host == 'lanbox' ? '192.168.1.50' : null,
    );
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);

    // Unresolvable gibberish word must NOT invent asdf:27015.
    expect(await m.findPort('asdf', queries: true), isNull);
    expect(await m.addServers('Favorites', 'asdf', queries: true), noAddressTyped);
    expect(await m.quickAddSubmit('asdf'), isFalse);
    expect(m.note, noAddressTyped);
    expect(await m.enterAddress('asdf'), isFalse);
    expect(m.lists.entries('Favorites'), isEmpty);

    // DNS-resolved LAN host falls back to 27015 cleanly when no UDP port answers.
    expect(await m.findPort('lanbox', queries: true), 27015);
    expect(await m.addServers('Favorites', 'lanbox', queries: true), pasteNote(1, 0, typed: true));
    expect(m.lists.entries('Favorites').map((e) => '${e.host}:${e.port}').toList(), <String>['lanbox:27015']);

    // Mixed input keeps valid IP:port and drops unresolvable bare word.
    expect(await m.addServers('Favorites', 'asdf 198.51.100.9:27960', queries: true), pasteNote(1, 0, typed: true));
    expect(
      m.lists.entries('Favorites').map((e) => '${e.host}:${e.port}').toList(),
      <String>['lanbox:27015', '198.51.100.9:27960'],
    );
  });

  test('Web mode rejects bare words and unresolvable hostnames without inventing :27015', () async {
    final m = model();
    addTearDown(m.dispose);
    m.setTab(ServersTab.lists);

    expect(await m.findPort('asdf', queries: false), isNull);
    expect(await m.findPort('play.example.org', queries: false), isNull);
    expect(await m.findPort('198.51.100.10', queries: false), 27015);
    expect(await m.addServers('Favorites', 'asdf', queries: false), noAddressTyped);
    expect(m.lists.entries('Favorites'), isEmpty);

    // Preview marks bare words as not an address when queries are unavailable (Web).
    expect(addPreview(m, 'Favorites', 'asdf', queries: false), <String>['asdf   not an address']);
    expect(addPreview(m, 'Favorites', '198.51.100.10', queries: false), <String>['198.51.100.10   needs a port']);
  });

  test('persisted invalid hosts self-heal on load and save once', () {
    final fs = plat.MemFs();
    final badJson = netJson(<String, Object?>{
      'schemaVersion': 1,
      'Current': 'Favorites',
      'Lists': <String, Object?>{
        'Favorites': <Object?>[
          <String, Object?>{'Key': '', 'Game': '', 'Host': 'a..b.com', 'Port': 27015, 'QPort': 0, 'Title': ''},
          <String, Object?>{'Key': '', 'Game': '', 'Host': '-bad.org', 'Port': 27015, 'QPort': 0, 'Title': ''},
          <String, Object?>{'Key': '', 'Game': '', 'Host': '198.51.100.5', 'Port': 27015, 'QPort': 0, 'Title': 'Valid'},
        ],
      },
    });
    fs.write('/user/favorites.json', badJson.codeUnits);
    final m = model(fs: fs);
    addTearDown(m.dispose);

    expect(m.lists.entries('Favorites').map((e) => '${e.host}:${e.port}').toList(), <String>['198.51.100.5:27015']);
    // Re-reading saved favorites.json confirms pruned entries were rewritten cleanly.
    final resaved = String.fromCharCodes(fs.read('/user/favorites.json')!);
    expect(resaved, isNot(contains('a..b.com')));
    expect(resaved, isNot(contains('-bad.org')));
    expect(resaved, contains('198.51.100.5'));
  });

  test('refreshEntries skips unaskable rows without blocking later askable entries or looping', () async {
    final net = _UnaskableNet(
      askableKeys: <String>{'quake3'},
      answers: <String, ServerRecord>{
        '198.51.100.200:27960': rec('Live Q3', '198.51.100.200', 27960, game: 'Quake 3 Arena'),
      },
    );
    final m = model(net: net);
    addTearDown(m.dispose);

    // Add more unaskable entries than refreshEntriesMax, followed by one askable Quake 3 server.
    final items = <ListEntry>[
      for (var i = 0; i < 420; i++)
        ListEntry(host: '192.0.2.${(i % 250) + 1}', port: 27000 + i, game: '', title: ''),
      ListEntry(host: '198.51.100.200', port: 27960, game: 'Quake 3 Arena', title: 'Q3'),
    ];
    m.lists.add('Favorites', items);
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    await m.refreshEntries();

    expect(net.probedHosts, <String>['198.51.100.200:27960']);
    // Subsequent periodic refresh does NOT re-probe anything within the refresh interval.
    net.probedHosts.clear();
    await m.refreshEntries();
    expect(net.probedHosts, isEmpty);
  });

  testWidgets('PasteBar keeps unresolvable gibberish in field and empty filtered Lists shows Reset filters button', (t) async {
    final r = Run('reHLSW', net: FakeNet());
    await r.open(t);
    await chooseTab(t, 'reHLSW', ServersTab.lists);
    await turn(t);

    // Typing gibberish 'asdf' keeps it in paste-field and adds nothing.
    String field() => t.widget<EditableText>(find.descendant(of: key('paste-field'), matching: find.byType(EditableText))).controller.text;
    await type(t, 'paste-field', 'asdf');
    await t.tap(key('paste-add'));
    await turn(t, 100);
    expect(r.m.lists.entries('Favorites'), isEmpty);
    expect(r.m.note, noAddressTyped);
    expect(field(), 'asdf');

    // Add a real server, apply a narrowing filter that hides it, then click the 1-click Reset filters button.
    r.m.lists.add('Favorites', <ListEntry>[ListEntry(host: '198.51.100.12', port: 27015, game: 'Quake 3 Arena', title: 'Arena')]);
    r.m.setFilters(name: 'nonexistent-filter-xyz');
    await turn(t);
    expect(r.m.entryCount, 1);
    expect(r.m.view, isEmpty);
    final resetBtn = key('empty:reset-filters');
    expect(resetBtn, findsOneWidget);

    await t.tap(resetBtn);
    await turn(t);
    expect(r.m.fName, isEmpty);
    expect(r.m.view.length, 1);
    expect(t.takeException(), isNull);
    await closeApp(t);
  });
}
