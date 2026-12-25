import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const q3 = 'Quake 3 Arena';
final MemLibFs memFs = MemLibFs();

class _NeverDl implements DownloadTransport {
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) => Completer<DownloadResponse?>().future;
}

AppLibrary library({List<LibraryEntry> entries = const []}) {
  final lib = Library(memFs, '/user');
  lib.entries.addAll(entries);
  return AppLibrary(
    catalog,
    lib,
    clients: loadManifests(DirManifestSource('../data/gamedownloader', '/none'), 'windows'),
    fs: MemLibFs(),
    transport: _NeverDl(),
  );
}

Future<void> pumpWith(WidgetTester t, AppLibrary lib, FakeNet net, {FakeLauncher? launcher, FakeSystem? system}) async {
  final m = model(net: net);
  // the sidebar Servers list holds the pinned and recent games (05 L28)
  m.settings.set('games.pinned', 'quake3,xonotic,counterstrike2');
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  t.view.physicalSize = const Size(1200, 744);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    RehlswApp(ui: UiSettings(m.settings), model: m, launcher: launcher ?? FakeLauncher(), store: MemStore(), system: system ?? FakeSystem(), library: lib),
  );
  await t.pump();
}

Finder sub(String game) => find.descendant(of: find.byKey(ValueKey<String>('game:$game')), matching: find.text('free'));

void main() {
  testWidgets('sidebar: "free" only for a free client that is not installed (L29)', (t) async {
    final lib = library(entries: [
      LibraryEntry(id: 'quake3-1')
        ..title = q3
        ..exePath = r'C:\Games\Quake3\quake3.exe'
        ..gameKey = 'quake3',
    ]);
    await pumpWith(t, lib, FakeNet());
    expect(sub(q3), findsNothing);
    expect(sub('Xonotic'), findsOneWidget);
    expect(sub('Counter-Strike 2'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('no install: "Game required", Choose executable... takes a program file and joins (J13)', (t) async {
    final dir = Directory.systemTemp.createTempSync('rehlsw_lib');
    addTearDown(() => dir.deleteSync(recursive: true));
    final exe = File('${dir.path}${Platform.pathSeparator}quake3.exe')..writeAsStringSync('MZ');
    final s = rec('Duel', '198.51.100.7', 27960);
    final net = FakeNet(internet: {q3: [s]}, answers: {'198.51.100.7:27960': s});
    final launcher = FakeLauncher();
    final system = FakeSystem()..picked = exe.path;
    final lib = library();
    await pumpWith(t, lib, net, launcher: launcher, system: system);
    await t.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Duel')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Game required')), findsOneWidget);
    expect(find.text('Quake 3 Arena is not in your games yet.\nAdd the game executable to join this server.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Choose executable...')));
    await t.pump();
    await t.pump();
    await t.pump();
    expect(lib.lib.entries.single.exePath, exe.path);
    // the entry survives a reload (library.json keeps GUID ids only)
    final again = Library(lib.lib.fs, '/user')..load();
    expect(again.entries.single.exePath, exe.path);
    expect(launcher.started.single.file, exe.path);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
  testWidgets('no install: Install Client of "Game required" opens the install window (J13a)', (t) async {
    final s = rec('Duel', '198.51.100.7', 27960);
    final net = FakeNet(internet: {q3: [s]}, answers: {'198.51.100.7:27960': s});
    await pumpWith(t, library(), net);
    await t.tap(find.descendant(of: find.byType(ServerList), matching: find.text('Duel')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Game required')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Install client...')));
    await t.pump();
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Install - Quake 3 Arena'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  test('Steam scanner binds steam-exe MP binaries directly and detects Garry\'s Mod bin/win64/gmod.exe', () {
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steamapps\appmanifest_2620.acf',
          '"AppState"{"appid" "2620" "name" "Call of Duty" "StateFlags" "4" "installdir" "Call of Duty"}'.codeUnits)
      ..put(r'C:\Steam\steamapps\common\Call of Duty\CoDMP.exe', 'MZ'.codeUnits)
      ..put(r'C:\Steam\steamapps\appmanifest_223470.acf',
          '"AppState"{"appid" "223470" "name" "POSTAL 2" "StateFlags" "4" "installdir" "POSTAL2Complete"}'.codeUnits)
      ..put(r'C:\Steam\steamapps\common\POSTAL2Complete\ShareThePain\System\Postal2MP.exe', 'MZ'.codeUnits)
      ..put(r'C:\Steam\steamapps\appmanifest_11020.acf',
          '"AppState"{"appid" "11020" "name" "TrackMania Nations Forever" "StateFlags" "4" "installdir" "TrackMania Nations Forever"}'.codeUnits)
      ..put(r'C:\Steam\steamapps\common\TrackMania Nations Forever\TmForever.exe', 'MZ'.codeUnits)
      ..put(r'C:\Steam\steamapps\appmanifest_4000.acf',
          '"AppState"{"appid" "4000" "name" "GarrysMod" "StateFlags" "4" "installdir" "GarrysMod"}'.codeUnits)
      ..put(r'C:\Steam\steamapps\common\GarrysMod\bin\win64\gmod.exe', 'MZ'.codeUnits);

    final lib = Library(fs, '/user');
    final app = AppLibrary(
      catalog,
      lib,
      registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'}),
      fs: fs,
      transport: _NeverDl(),
    );
    expect(app.findInstalled(), 4);

    final cod = lib.entries.singleWhere((e) => e.gameKey == 'callofduty');
    expect(cod.exePath, r'C:\Steam\steamapps\common\Call of Duty\CoDMP.exe');
    expect(joinsUsingSteam(cod), isFalse);

    final postal = lib.entries.singleWhere((e) => e.gameKey == 'postal2');
    expect(postal.exePath, r'C:\Steam\steamapps\common\POSTAL2Complete\ShareThePain\System\Postal2MP.exe');
    expect(joinsUsingSteam(postal), isFalse);

    final tm = lib.entries.singleWhere((e) => e.gameKey == 'trackmania_nf');
    expect(tm.exePath, r'C:\Steam\steamapps\common\TrackMania Nations Forever\TmForever.exe');
    expect(joinsUsingSteam(tm), isFalse);

    final gmod = lib.entries.singleWhere((e) => e.gameKey == 'garrysmod');
    expect(gmod.exePath, r'C:\Steam\steamapps\common\GarrysMod\bin\win64\gmod.exe');
  });
}
