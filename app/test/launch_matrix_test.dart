// 07 J10, 08 G18 over the whole catalog: Launch without a server and the desktop shortcut of every game start the program
// with the same command line (the template's default parameters, never join arguments); a Steam entry opens its app.
// LAUNCH_MATRIX=FILE writes the table (QA report).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'game_actions_test.dart' show FakeSys;
import 'library_test.dart' show library;
import 'support.dart';

bool holdsUtf16(List<int> bytes, String text) {
  final u = Uint8List(text.length * 2);
  for (var i = 0; i < text.length; i++) {
    u[2 * i] = text.codeUnitAt(i) & 0xFF;
    u[2 * i + 1] = text.codeUnitAt(i) >> 8;
  }
  outer:
  for (var i = 0; i + u.length <= bytes.length; i++) {
    for (var k = 0; k < u.length; k++) {
      if (bytes[i + k] != u[k]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  test('every game: Launch and the shortcut start the program with the same arguments, the defaults of its template', () async {
    final t = JoinTemplates(catalog);
    final out = StringBuffer('game\tkey\tlaunch\tshortcut\tsteam launch\n');
    final bad = <String>[];
    for (final d in catalog.games.where(isListedGame)) {
      final lib = library();
      final exe = 'C:\\Games\\${d.key}\\game.exe';
      final added = lib.addExe(d, exe)!;
      final e = lib.lib.byId(added.id)!;
      final row = gameRows(lib).mine.firstWhere((r) => r.id == e.id);
      final launcher = FakeLauncher();
      final err = await gamesActions(lib, launcher, findServers: (_) {}).launch!(row);
      final spec = launcher.started.single;
      final want = t.defaultOptions(d).split(' ').where((x) => x.isNotEmpty).toList();
      if (err != null || spec.file != exe || spec.args.join(' ') != want.join(' ')) {
        bad.add('${d.key}: launch ${spec.file} ${spec.args} want $want');
      }
      final sys = FakeSys()
        ..dirs.add(r'C:\Users\player\Desktop')
        ..files[exe] = const <int>[1];
      final note = addDesktopShortcut(launchPlanOf(lib, e, windows: true), row.title, sys.sys);
      final link = sys.files.entries.where((x) => x.key.endsWith('.lnk')).map((x) => x.value).firstOrNull;
      if (link == null || !note.startsWith('Shortcut added') || (spec.args.isNotEmpty && !holdsUtf16(link, quoteArgs(spec.args)))) {
        bad.add('${d.key}: shortcut $note');
      }
      var steam = '';
      if (d.steamApp > 0) {
        final s = library(entries: [
          LibraryEntry(id: '00000000-0000-4000-8000-00000000c001')
            ..title = d.name
            ..gameKey = d.key
            ..steamAppId = d.steamApp
            ..launchOptions = t.defaultOptions(d),
        ]);
        final l2 = FakeLauncher();
        await gamesActions(s, l2, findServers: (_) {}).launch!(gameRows(s).mine.single);
        steam = l2.opened.single;
        // 08 G13: the launch options go along (steam://run/APP//OPTIONS/)
        if (steam != steamGameUrl(d.steamApp, t.defaultOptions(d))) bad.add('${d.key}: steam $steam');
      }
      out.writeln('${d.name}\t${d.key}\t${spec.args.join(' ')}\t${link == null ? '-' : 'same'}\t$steam');
    }
    final f = Platform.environment['LAUNCH_MATRIX'];
    if (f != null && f.isNotEmpty) {
      File(f).writeAsStringSync(out.toString());
    }
    expect(bad, isEmpty);
    expect(utf8.encode(out.toString()).length, greaterThan(1000));
  });
}
