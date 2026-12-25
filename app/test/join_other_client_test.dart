// 07 J14, J13f: Connect using other client is offered before the first join; a chosen version that does not speak
// the server asks Version not supported (Start anyway, Choose other version, Cancel), never the Choose executable... note.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

class _Ui implements JoinUi {
  final List<String> asked = <String>[];
  (JoinEntry, bool)? Function(List<JoinEntry?> rows) pick = (_) => null;
  (String, bool) Function(String title, List<String> buttons) remember = (t, b) => ('Cancel', false);

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asked.add('ask: $title');
    return 'Cancel';
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    asked.add('choose: $game');
    return pick(rows);
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    asked.add('note: ${lines.join(' / ')}');
    return null;
  }

  @override
  void clipboard(String text) {}

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asked.add('ask: $title: $text (${buttons.join(', ')})');
    return remember(title, buttons);
  }
}

const String steamExe = '/mock/steam/steamapps/common/Half-Life/hl.exe';

LibraryEntry _won() => LibraryEntry(id: '11111111-1111-4111-8111-111111111111')
  ..title = 'Half-Life 1.1.2.0'
  ..exePath = '/mock/sierra/Half-Life/hl.exe'
  ..gameKey = 'halflife_won'
  ..goldVersion = '1.1.2.0';

LibraryEntry _steam() => LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
  ..title = 'Half-Life'
  ..exePath = steamExe
  ..gameKey = 'halflife_steam';

void main() {
  late _Ui ui;
  late FakeLauncher launcher;
  late JoinController join;

  setUp(() {
    final fs = MemLibFs();
    final library = AppLibrary(catalog, Library(fs, '/user')..entries.addAll([_won(), _steam()]), fs: fs);
    ui = _Ui();
    launcher = FakeLauncher();
    join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library);
  });
  tearDown(() => join.dispose());

  // a WON server of 1.1.1.0 (protocol 46): neither install speaks it
  ListRow row() => ListRow(
    rec('WON 1.1.1.0', '198.51.100.9', 27015, game: 'Half-Life (WON)').copyWith(proto: 46),
    query: const Endpoint('198.51.100.9', 27015),
  );

  test('the menu entry is there before the first join: the library is read when the menu opens', () {
    expect(join.entries, isEmpty, reason: 'nothing read yet: the old menu greyed the entry out');
    expect(join.choices.length, 2);
  });

  test('Steam Half-Life chosen for a WON 1.1.1.0 server: Version not supported, no Choose executable... note', () async {
    ui.pick = (rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.exe == steamExe), false);
    final out = await join.otherClient(row());
    expect(out.kind, 'cancel');
    expect(ui.asked.where((a) => a.startsWith('note:')), isEmpty);
    final q = ui.asked.where((a) => a.startsWith('ask: Version not supported')).single;
    expect(q, contains('does not support ${catalog.goldVersion(46)} servers.'));
    expect(q, endsWith('(Start anyway, Choose other version, Cancel)'));
    expect(launcher.started, isEmpty);
    expect(launcher.opened, isEmpty);
  });

  test('Start anyway with Remember my choice: it starts, and next time it starts without asking', () async {
    ui.pick = (rows) => (rows.whereType<JoinEntry>().firstWhere((e) => e.exe == steamExe), false);
    ui.remember = (t, b) => ('Start anyway', true);
    final out = await join.otherClient(row());
    expect(out.kind, anyOf('started', 'steam'));
    expect(launcher.started.length + launcher.opened.length, 1);
    ui.asked.clear();
    ui.remember = (t, b) => fail('asked again');
    expect((await join.otherClient(row())).kind, out.kind);
    expect(ui.asked.where((a) => a.startsWith('ask:')), isEmpty);
  });

  test('Half-Life and Counter-Strike servers offer all HL/CS client versions at the top before AVAILABLE GAMES', () async {
    final fs = MemLibFs();
    final cs15 = LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
      ..title = 'Counter-Strike 1.5 retail (WON 1.1.1.0)'
      ..exePath = '/mock/games/counter-strike/cstrike.exe'
      ..gameKey = 'halflife_won'
      ..goldVersion = '1.1.1.0';
    final xash = LibraryEntry(id: '44444444-4444-4444-8444-444444444444')
      ..title = 'Half-Life (Xash3D)'
      ..exePath = '/mock/games/xash3d/xash3d.exe'
      ..gameKey = 'halflife_xash3d';
    final q3 = LibraryEntry(id: '55555555-5555-4555-8555-555555555555')
      ..title = 'Quake 3 Arena'
      ..exePath = '/mock/games/quake3/quake3.exe'
      ..gameKey = 'quake3';
    final lib = AppLibrary(catalog, Library(fs, '/user')..entries.addAll([_won(), _steam(), cs15, xash, q3]), fs: fs);
    final testUi = _Ui();
    final testLauncher = FakeLauncher();
    final jc = JoinController(model: model(), ui: testUi, launcher: testLauncher, store: MemStore(), system: FakeSystem(), library: lib, windows: true);
    addTearDown(jc.dispose);

    List<JoinEntry?>? seenRows;
    testUi.pick = (rows) {
      seenRows = rows;
      return null;
    };
    final cs16Row = ListRow(
      rec('CS 1.6 Server', '198.51.100.10', 27015, game: 'Counter-Strike 1.6').copyWith(folder: 'cstrike', proto: 48),
      query: const Endpoint('198.51.100.10', 27015),
    );
    await jc.otherClient(cs16Row);
    expect(seenRows, isNotNull);
    final sep = seenRows!.indexOf(null);
    expect(sep, greaterThan(0));
    final topIds = [for (final e in seenRows!.sublist(0, sep)) e!.id];
    final restIds = [for (final e in seenRows!.sublist(sep + 1)) e!.id];
    expect(topIds, containsAll([_won().id, _steam().id, cs15.id, xash.id]));
    expect(topIds, isNot(contains(q3.id)));
    expect(restIds, [q3.id]);
  });

  test('repairEntries expands Windows 8.3 short paths and drops identical auto-detected duplicates', () {
    final fs = _ShortPathFs({
      '/mock/games/COUNTE~2/cstrike.exe': '/mock/games/Counter-Strike/cstrike.exe',
      '/mock/games/COUNTE~2': '/mock/games/Counter-Strike',
      '/mock/games/QUAKE3~1/quake3.exe': '/mock/games/Quake 3 Arena/quake3.exe',
      '/mock/games/QUAKE3~1': '/mock/games/Quake 3 Arena',
    });
    final csLong = LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
      ..title = 'Counter-Strike 1.5 retail (WON 1.1.1.0)'
      ..path = '/mock/games/Counter-Strike'
      ..exePath = '/mock/games/Counter-Strike/cstrike.exe'
      ..gameKey = 'halflife_won'
      ..launchOptions = '-console';
    final csShort = LibraryEntry(id: '44444444-4444-4444-8444-444444444444')
      ..title = 'Counter-Strike 1.5 retail (WON 1.1.1.0)'
      ..path = '/mock/games/COUNTE~2'
      ..exePath = '/mock/games/COUNTE~2/cstrike.exe'
      ..gameKey = 'halflife_won'
      ..launchOptions = '-console';
    final q3Short = LibraryEntry(id: '55555555-5555-4555-8555-555555555555')
      ..title = 'Quake 3 Arena'
      ..path = '/mock/games/QUAKE3~1'
      ..exePath = '/mock/games/QUAKE3~1/quake3.exe'
      ..gameKey = 'quake3';
    final lib = AppLibrary(catalog, Library(fs, '/user')..entries.addAll([csLong, csShort, q3Short]), fs: fs);
    lib.repairEntries();

    expect(lib.lib.entries.length, 2, reason: 'duplicate auto-detected 8.3 entry is removed');
    expect(lib.lib.byId(csShort.id), isNull);
    final q3 = lib.lib.byId(q3Short.id)!;
    expect(q3.path, '/mock/games/Quake 3 Arena');
    expect(q3.exePath, '/mock/games/Quake 3 Arena/quake3.exe');
  });

  test('connectWithEntry preserves chosen Xash3D gameKey on WON crossplay servers and passes gs', () async {
    final fs = MemLibFs();
    final xash = LibraryEntry(id: '66666666-6666-4666-8666-666666666666')
      ..title = 'Half-Life (Xash3D)'
      ..exePath = '/mock/games/xash3d/my_xash_launcher.exe'
      ..gameKey = 'halflife_xash3d'
      ..launchOptions = '-console';
    final lib = AppLibrary(catalog, Library(fs, '/user')..entries.add(xash), fs: fs);
    final testLauncher = FakeLauncher();
    final jc = JoinController(model: model(), ui: _Ui(), launcher: testLauncher, store: MemStore(), system: FakeSystem(), library: lib, windows: true);
    addTearDown(jc.dispose);

    final crossRow = ListRow(
      rec('WON Crossplay', '198.51.100.12', 27015, game: 'Half-Life (WON)').copyWith(
        folder: 'cstrike',
        proto: 46,
        rehldsWon: const RehldsWonInfo(engineVersion: '1.0', protocols: [48, 46], clients: ['cs16', 'cs15']),
      ),
      query: const Endpoint('198.51.100.12', 27015),
    );
    final out = await jc.connectWithEntry(crossRow, lib.joinEntries.single);
    expect(out.kind, 'started');
    expect(testLauncher.started.single.file, '/mock/games/xash3d/my_xash_launcher.exe');
    expect(testLauncher.started.single.args.last, 'gs', reason: 'preserved halflife_xash3d gameKey drives Xash3D gs flag');
  });

  test('otherClient launches an OpenArena client chosen for a Quake 3 server without returning missing', () async {
    final fs = MemLibFs();
    final oa = LibraryEntry(id: '77777777-7777-4777-8777-777777777777')
      ..title = 'OpenArena'
      ..exePath = '/mock/games/openarena/openarena.exe'
      ..gameKey = 'openarena';
    final lib = AppLibrary(catalog, Library(fs, '/user')..entries.add(oa), fs: fs);
    final testUi = _Ui()..pick = (rows) => (rows.whereType<JoinEntry>().single, false);
    final testLauncher = FakeLauncher();
    final jc = JoinController(model: model(), ui: testUi, launcher: testLauncher, store: MemStore(), system: FakeSystem(), library: lib, windows: true);
    addTearDown(jc.dispose);

    final q3Row = ListRow(
      rec('Q3 Server', '198.51.100.13', 27960, game: 'Quake 3 Arena').copyWith(folder: 'osp'),
      query: const Endpoint('198.51.100.13', 27960),
    );
    final out = await jc.otherClient(q3Row);
    expect(out.kind, 'started');
    expect(testLauncher.started.single.file, '/mock/games/openarena/openarena.exe');
    expect(testLauncher.started.single.args, <String>['+set', 'fs_game', 'osp', '+connect', '198.51.100.13:27960']);
  });
}

class _ShortPathFs extends MemLibFs {
  _ShortPathFs(this.map);
  final Map<String, String> map;

  @override
  String realPath(String path) => map[path] ?? super.realPath(path);
}
