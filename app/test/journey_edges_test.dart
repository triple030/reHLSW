// Journeys of charter 8 (errors and edges): what a user sees at the end of a bad day. No network, a
// silent master, 10,000 rows, hostile names, empty lists, a broken games_user.yml, a data folder that stops taking
// files, a clock that jumps, two scans at once, the window closed during a scan. Fakes only, nothing on the wire.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, FileSystemException;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart' show SaveWatchFs;
import 'package:rehlsw/core/rows.dart' show ListRow;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show World, exeNamed;
import 'journey_games_test.dart' show hut, hutExe, openAdd, step, walkTo;
import 'journey_support_b.dart';
import 'skins_support.dart';
import 'support.dart';

const String q3 = 'Quake 3 Arena';

List<ServerRecord> many(int n) => <ServerRecord>[
  for (var i = 0; i < n; i++) rec('Server ${i.toString().padLeft(5, '0')}', '198.51.${i ~/ 250}.${i % 250 + 1}', 27960, players: i % 16, ping: 10 + i % 300),
];

/// The texts drawn inside [of].
List<String> textsIn(WidgetTester t, Finder of) => <String>[
  for (final e in find.descendant(of: of, matching: find.byType(RichText)).evaluate()) (e.widget as RichText).text.toPlainText(),
];

/// The key of the row drawn at the top of the server list.
String topRow(WidgetTester t) {
  final rows = <(double, String)>[
    for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('row:1')).evaluate())
      (t.getTopLeft(find.byWidget(e.widget)).dy, (e.widget.key! as ValueKey<String>).value),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return rows.isEmpty ? '' : rows.first.$2;
}

final RegExp rawError = RegExp(r'Exception|Error\b|errno|Instance of|null\b|Null |#0 ');

/// Library files whose whole writes are refused while [on].
class _Refusing extends SaveWatchFs {
  _Refusing(super.inner);
  static bool on = false;
  @override
  void writeAtomic(String path, List<int> bytes) => on ? throw const FileSystemException('disk full') : inner.writeAtomic(path, bytes);
}

void main() {
  for (final skin in journeyLooks) {
    testWidgets('03 rule 67 05 L24 $skin: without DNS the Quake 3 list ends with one plain sentence and the window stays usable', (t) async {
      final w = World();
      final r = coreRig(w.catalog);
      final s = await pumpShell(t, skin, world: w, realNet: r.net);
      await runScan(t, r.clock, s.m, () => s.m.chooseGame(q3));
      await step(t);
      expect(s.m.scanning, isFalse);
      expect(s.m.view, isEmpty);
      expect(emptyHint(t), 'No Quake 3 master server answered.');
      expect(r.fake.lookups, isNotEmpty, reason: 'the masters were looked up');
      expect(r.fake.sentTo, isEmpty, reason: 'no packet without an address');
      // the window still works: another list and back, Refresh all again
      await chooseTab(t, skin, ServersTab.history);
      await step(t);
      expect(emptyHint(t), 'Servers you join show here.');
      await chooseTab(t, skin, ServersTab.internet);
      await step(t);
      await runScan(t, r.clock, s.m, () => unawaited(s.m.refreshAll()));
      await step(t);
      expect(emptyHint(t), 'No Quake 3 master server answered.');
      expect(t.takeException(), isNull);
      await endShell(t);
    });

    testWidgets('05 L0 $skin: 10,000 servers are counted, sorted by a click on Name and reached with End', (t) async {
      final s = await pumpShell(t, skin, net: FakeNet(internet: <String, List<ServerRecord>>{q3: many(10000)}), game: q3);
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 600));
      expect(s.m.view.length, 10000);
      expect(footerText(t), matches(RegExp('10[,. ]?000')), reason: '$skin: the count line');
      final titles = <String>[
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('header:')).evaluate()) (e.widget.key! as ValueKey<String>).value,
      ];
      final name = key('header:Servers');
      expect(name, findsOneWidget, reason: '$skin: the Name title among $titles');
      await t.tap(name);
      await t.pump(const Duration(milliseconds: 300));
      final first = s.m.view.first.rec.name;
      expect(first, anyOf('Server 00000', 'Server 09999'));
      await t.tap(name);
      await t.pump(const Duration(milliseconds: 300));
      expect(s.m.view.first.rec.name, first == 'Server 00000' ? 'Server 09999' : 'Server 00000', reason: '$skin: a second click turns the order');
      // any shown row taken, then End and Home
      await t.tap(key(topRow(t)));
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pump(const Duration(milliseconds: 300));
      expect(key('row:${s.m.view.last.key}'), findsOneWidget, reason: '$skin: End shows the last of 10,000 rows');
      expect(s.m.selected?.key, s.m.view.last.key);
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pump(const Duration(milliseconds: 300));
      expect(topRow(t), 'row:${s.m.view.first.key}', reason: '$skin: Home shows the first row');
      // the other lists and back: nothing lost
      await chooseTab(t, skin, ServersTab.history);
      await step(t);
      await chooseTab(t, skin, ServersTab.internet);
      await step(t);
      expect(s.m.view.length, 10000);
      expect(s.net.scans, 1, reason: 'coming back asks nobody again');
      expect(t.takeException(), isNull);
      await endShell(t);
    });

    testWidgets('J-84 05 L25c (L0, L25) $skin: a click on a column title with no row chosen shows the top of the new order', (t) async {
      final s = await pumpShell(t, skin, net: FakeNet(internet: <String, List<ServerRecord>>{q3: many(300)}), game: q3);
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 600));
      expect(s.m.selected, isNull);
      expect(topRow(t), 'row:${s.m.view.first.key}', reason: 'the list starts at its top');
      await t.tap(key('header:Players'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(key('header:Players'));
      await t.pump(const Duration(milliseconds: 300));
      final at = <String>[for (final r in s.m.view) 'row:${r.key}'].indexOf(topRow(t));
      expect(at, 0, reason: '$skin: sorted by Players, fullest first, the list shows row ${at + 1} of 300 at its top (the row that was the top before)');
      await endShell(t);
    });

    testWidgets('02 rule 37 $skin: a 200 character name, CJK, colour codes and control characters draw in one row each', (t) async {
      final long = 'A very long server name ' * 9;
      const cjk = '\u4e2d\u6587\u670d\u52a1\u5668 \ud55c\uad6d\uc5b4 \u30b5\u30fc\u30d0\u30fc';
      const codes = '^1Red ^4Blue^7 Arena';
      const ctl = 'Tab\there\nnew\u202eline';
      final rows = <ServerRecord>[
        rec('Plain', '198.51.100.1', 27960),
        rec(long, '198.51.100.2', 27960),
        rec(cjk, '198.51.100.3', 27960),
        rec(codes, '198.51.100.4', 27960),
        rec(ctl, '198.51.100.5', 27960),
      ];
      expect(long.length, greaterThan(200));
      final s = await pumpShell(t, skin, net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}, answers: <String, ServerRecord>{for (final r in rows) '${r.host}:${r.port}': r}), game: q3);
      await t.pump(const Duration(milliseconds: 600));
      expect(s.m.view.length, 5);
      Finder row(String host) => key('row:${s.m.view.firstWhere((r) => r.rec.host == host).key}');
      final plain = t.getSize(row('198.51.100.1'));
      for (final r in rows) {
        expect(t.getSize(row(r.host)), plain, reason: '$skin: the row of ${r.host} has the height and width of every row');
      }
      expect(textsIn(t, row('198.51.100.3')), contains(cjk), reason: '$skin: the CJK name reads as it is');
      expect(textsIn(t, row('198.51.100.2')).any((x) => x.startsWith('A very long server name')), isTrue);
      final coloured = textsIn(t, row('198.51.100.4'));
      expect(coloured.any((x) => x.contains('Red') && x.contains('Arena')), isTrue, reason: '$skin: $coloured');
      expect(coloured.any((x) => x.contains('^')), isFalse, reason: '$skin: no colour code is shown: $coloured');
      // the core cleans tabs, line breaks and direction marks out of every name it reads (02 rule 37); a row that got
      // them all the same still is one line high (checked above)
      // each one selected: the bands below take the name too
      for (final r in rows) {
        await t.tap(row(r.host));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull, reason: '$skin: ${r.host} selected');
      }
      await endShell(t);
    });

    testWidgets('05 L24 $skin: every empty list says why it is empty', (t) async {
      final s = await pumpShell(t, skin);
      expect(emptyHint(t), contains('to list its internet servers'));
      await chooseTab(t, skin, ServersTab.lan);
      await step(t);
      await t.pump(const Duration(seconds: 1));
      expect(s.net.lanSearches, greaterThan(0));
      expect(emptyHint(t), 'No servers found on the LAN.');
      await chooseTab(t, skin, ServersTab.lists);
      await step(t);
      expect(emptyHint(t), startsWith('This list is empty.'));
      await chooseTab(t, skin, ServersTab.history);
      await step(t);
      expect(emptyHint(t), 'Servers you join show here.');
      expect(t.takeException(), isNull);
      await endShell(t);
    });

    testWidgets('08 G52 (01 rule 46a) $skin: with a broken games_user.yml the window starts and Add a game says the line and leaves the file alone', (t) async {
      const broken = 'games:\n  mygame:\n    name: "My game\n   bad indent: [\n';
      final w = World();
      w.fs.put('/user/games_user.yml', utf8.encode(broken));
      w.catalog.reload(w.build());
      w.fs.put(hutExe, exeNamed(hut));
      final s = await pumpShell(t, skin, world: w, net: FakeNet(internet: <String, List<ServerRecord>>{q3: many(3)}), game: q3);
      await t.pump(const Duration(milliseconds: 600));
      expect(s.m.view.length, 3, reason: 'the shipped games work');
      await openGames(t, skin);
      await openAdd(t);
      await walkTo(t, 5);
      await t.tap(key('add-game:add'));
      await step(t);
      expect(key('dialog:add-game'), findsOneWidget, reason: 'the window stays with what was typed');
      final note = shownText(t, 'add-game:note');
      // the old looks wrap the sentence: its first line is enough
      expect(note, startsWith('games_user.yml has a problem (line 3, character '), reason: note);
      expect(utf8.decode(w.fs.read('/user/games_user.yml', max: 1 << 20)!), broken, reason: 'the user\'s file is not written over');
      expect(w.catalog.byName(hut), isNull);
      expect(t.takeException(), isNull);
      await endShell(t);
    });

    testWidgets('05 L26 $skin: Refresh all flips to Stop refresh during a scan, stops cleanly, and restarts fresh without duplicate servers', (t) async {
      final net = FakeNet(internet: <String, List<ServerRecord>>{q3: many(40)})..hold = Completer<void>();
      final s = await pumpShell(t, skin, net: net, game: q3);
      await t.pump(const Duration(milliseconds: 300));
      expect(net.scans, 1);
      expect(s.m.scanning, isTrue);
      // Programmatic refreshAll while scanning starts no duplicate scan.
      unawaited(s.m.refreshAll());
      s.m.chooseGame(q3);
      await t.pump(const Duration(milliseconds: 50));
      expect(net.scans, 1, reason: '$skin: one scan runs');
      // Pressing the button while scanning stops the scan immediately.
      final stopBtn = isClassic(skin) ? skinButton(skin, 'Stop refresh') : skinButton(skin, 'Refresh all');
      await t.tap(stopBtn);
      await t.pump(const Duration(milliseconds: 50));
      expect(s.m.scanning, isFalse, reason: '$skin: Stop refresh cancels scan');
      expect(net.lastScanCancelled?.call(), isTrue);
      net.hold!.complete();
      // Pressing Refresh all again starts a fresh scan and lists every server once.
      net.hold = Completer<void>();
      await t.tap(skinButton(skin, 'Refresh all'));
      await t.pump(const Duration(milliseconds: 50));
      expect(s.m.scanning, isTrue);
      expect(net.scans, 2);
      net.hold!.complete();
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 600));
      expect(s.m.scanning, isFalse);
      expect(s.m.view.length, 40);
      expect(<String>{for (final r in s.m.view) r.key}.length, 40);
      expect(footerText(t), contains('40'));
      expect(t.takeException(), isNull);
      await endShell(t);
    });

    testWidgets('05 L27 13 S43 $skin: the window closed during a scan: nothing throws, the favorites file is whole', (t) async {
      final fs = plat.MemFs();
      final net = FakeNet(internet: <String, List<ServerRecord>>{q3: many(400)}, answers: <String, ServerRecord>{'198.51.100.10:27960': rec('Kept', '198.51.100.10', 27960)})
        ..stream = true
        ..hold = Completer<void>();
      final s = await pumpShell(t, skin, net: net, fs: fs);
      await t.runAsync(() => s.m.addServers('Favorites', '198.51.100.10:27960', game: q3));
      s.m.chooseGame(q3);
      await t.pump(const Duration(milliseconds: 300));
      expect(s.m.scanning, isTrue);
      expect(s.m.view.length, 400, reason: 'the list streams');
      // the window goes while half of the answers are still out
      await t.pumpWidget(const SizedBox());
      s.m.dispose();
      net.hold!.complete();
      await t.pump(const Duration(seconds: 2));
      expect(t.takeException(), isNull);
      final lists = jsonDecode(utf8.decode(fs.read('/user/favorites.json', max: 1 << 20)!));
      expect(jsonEncode(lists), contains('198.51.100.10'));
      // the next start reads it
      final again = model(fs: fs);
      expect(<String>[for (final e in again.lists.entries('Favorites')) e.host], <String>['198.51.100.10']);
      again.dispose();
    });
  }

  for (final kind in <String>['no DNS', 'silent masters']) {
    for (final gameKey in <String>['quake3', 'counterstrike2', 'ut2004', 'teeworlds', 'openttd', 'halo', 'quake2', 'doom', 'renegade']) {
      test('03 rule 65 67 $kind, $gameKey: the scan ends within a minute with a plain sentence and every source as no answer', () async {
        final d = catalog.byKey(gameKey)!;
        final r = coreRig(catalog, names: kind != 'no DNS');
        final m = ServersModel(catalog: catalog, net: r.net, settings: plat.Settings(), fs: plat.MemFs(), userDir: '/user');
        final from = r.clock.nowMs();
        await r.clock.run(() async {
          m.chooseGame(d.name);
          await r.clock.delay(50);
          while (m.scanning) {
            await r.clock.delay(100);
          }
        });
        final note = m.internetList?.note ?? '';
        expect(m.view, isEmpty);
        expect(note, isNotEmpty, reason: '${d.name}: an empty list says why');
        expect(note, endsWith('.'));
        expect(rawError.hasMatch(note), isFalse, reason: 'no program text in a message: $note');
        expect(r.clock.nowMs() - from, lessThan(60000), reason: '${d.name}: a user does not wait a minute for nothing');
        final sources = m.internetList?.sources ?? const [];
        expect(sources, isNotEmpty);
        expect(<String>{for (final x in sources) x.provider}, <String>{'no answer'}, reason: '${d.name}: Server sources shows each one');
        m.dispose();
      });
    }
  }

  test('13 S6a 05 L27: a data folder that stops taking files: nothing throws, the favorite stays for this run, the old file is whole', () async {
    final fs = plat.MemFs();
    final m = model(fs: fs, net: FakeNet());
    await m.addServers('Favorites', '198.51.100.10:27960', game: q3);
    final before = utf8.decode(fs.read('/user/favorites.json', max: 1 << 20)!);
    // a full disk or a folder turned read only
    fs.readOnlyDirs.add('/user');
    await m.addServers('Favorites', '198.51.100.11:27960', game: q3);
    m.saveHistory();
    m.saveCache();
    expect(<String>[for (final e in m.lists.entries('Favorites')) e.host], <String>['198.51.100.10', '198.51.100.11']);
    expect(utf8.decode(fs.read('/user/favorites.json', max: 1 << 20)!), before);
    expect(fs.files.keys.where((k) => k.endsWith('.tmp')), isEmpty, reason: 'no half file left');
    m.dispose();
  });

  test('J-82 13 S6b: a save the data folder refuses during the run is said once (full disk, folder turned read only)', () async {
    final fs = plat.MemFs();
    var ran = Duration.zero;
    var redraws = 0;
    final m = model(fs: fs, net: FakeNet(), mono: () => ran)..addListener(() => redraws++);
    String onDisk() => utf8.decode(fs.read('/user/favorites.json', max: 1 << 20)!);
    await m.addServers('Favorites', '198.51.100.10:27960', game: q3);
    expect(m.note, isNot(contains('not kept')));
    ran += const Duration(seconds: 5);
    fs.readOnlyDirs.add('/user');
    redraws = 0;
    await m.addServers('Favorites', '198.51.100.11:27960', game: q3);
    expect(m.note, ServersModel.notKept, reason: 'the favorite is gone at the next start and nothing said so; the result line of the add must not hide it');
    expect(redraws, greaterThan(0), reason: 'the footer is drawn again');
    expect(m.saveRefused, isTrue);
    // once: the next refused saves say nothing
    ran += const Duration(seconds: 5);
    expect(m.note, '');
    m
      ..saveLists()
      ..saveHistory()
      ..saveCache()
      ..ignore(<ListRow>[ListRow(rec('Gone', '198.51.100.99', 27960), query: const Endpoint('198.51.100.99', 27960))]);
    expect(m.note, 'Ignored 198.51.100.99:27960', reason: 'said once, not once per save');
    expect(onDisk(), isNot(contains('198.51.100.11')));
    // the folder takes files again: the next save that works writes the refused ones too
    fs.readOnlyDirs.clear();
    m.saveHistory();
    expect(onDisk(), contains('198.51.100.11'), reason: 'the favorite is kept after all');
    expect(utf8.decode(fs.read('/user/ignored.txt', max: 1 << 20)!), contains('198.51.100.99'));
    expect(m.saveRefused, isFalse);
    // a new refusal is said again
    ran += const Duration(seconds: 5);
    fs.readOnlyDirs.add('/user');
    m.saveLists();
    expect(m.note, ServersModel.notKept);
    m.dispose();
  });

  test('J-82 13 S6b: a refused save of the settings or the library reaches the same notice; a folder unwritable at the start is said by the start alone', () async {
    final fs = plat.MemFs();
    final m = model(fs: fs, net: FakeNet());
    // the settings file (the store tells every write)
    final store = plat.SettingsStore(fs: fs, dir: '/user', errorLine: (_) {})..onSaved = (ok) => m.saved('settings.json', ok);
    store.saveNow();
    expect(m.note, '');
    fs.readOnlyDirs.add('/user');
    store.saveNow();
    expect(m.note, ServersModel.notKept);
    m.dispose();
    // the library's files
    final m2 = model(net: FakeNet());
    final inner = MemLibFs();
    final watch = SaveWatchFs(_Refusing(inner))..onSaved = m2.saved;
    final lib = Library(watch, '/user')..load();
    lib.save();
    expect((lib.saved, m2.note), (true, ''));
    _Refusing.on = true;
    addTearDown(() => _Refusing.on = false);
    lib.save();
    expect((lib.saved, m2.note), (false, ServersModel.notKept));
    m2.dispose();
    // the start said it (13 S6a): the saves of the run say nothing more
    final m3 = model(fs: plat.MemFs()..readOnlyDirs.add('/user'), net: FakeNet())..refusedAtStart();
    await m3.addServers('Favorites', '198.51.100.10:27960', game: q3);
    expect(m3.note, isNot(ServersModel.notKept));
    m3.dispose();
    // the program wires both (main.dart is not run by tests)
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('env.store.onSaved = (ok) => model.saved('));
    expect(main, contains('library.saveWatch?.onSaved = model.saved;'));
    expect(main, contains('model.refusedAtStart();'));
  });

  // Two clocks, as the program has them: the system clock a user or a time server can set, and the running time.
  test('05 L32a: the clock set forward does not end a notice early; rows and the choice stay', () async {
    var now = DateTime(2026, 12, 7, 12);
    var ran = Duration.zero;
    final m = model(net: FakeNet(internet: <String, List<ServerRecord>>{q3: many(5)}), now: () => now, mono: () => ran);
    m.chooseGame(q3);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    m.select(m.view[2]);
    m.note = 'Copied';
    expect(m.note, 'Copied');
    now = now.add(const Duration(days: 1));
    ran += const Duration(seconds: 1);
    expect(m.note, 'Copied', reason: 'one second of its four is over');
    ran += const Duration(seconds: 3);
    expect(m.note, '');
    expect(m.view.length, 5);
    expect(m.selected?.key, m.view[2].key);
    m.dispose();
  });

  test('J-83 05 L32a: a notice goes after 4 s also when the system clock was set back meanwhile', () async {
    var now = DateTime(2026, 12, 7, 12);
    var ran = Duration.zero;
    final m = model(net: FakeNet(), now: () => now, mono: () => ran);
    m.note = 'Copied';
    // a time correction of one hour (dual boot, time server), then 10 s pass
    now = now.subtract(const Duration(hours: 1)).add(const Duration(seconds: 10));
    ran += const Duration(seconds: 10);
    expect(m.note, '', reason: 'the notice stays ${m.noteLeft?.inMinutes} more minutes');
    m.dispose();
  });
}
