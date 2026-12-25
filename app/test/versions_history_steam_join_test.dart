import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/sidebar.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

Uint8List _utf16le(String s) {
  final out = Uint8List(s.length * 2);
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    out[2 * i] = c & 0xFF;
    out[2 * i + 1] = (c >> 8) & 0xFF;
  }
  return out;
}

void main() {
  test('AppLibrary.detectVersions reads UT99 (469) and Quake 3 (1.32) so Games list shows version instead of exe name', () {
    final fs = MemLibFs()
      ..writeAtomic(r'C:\Games\UT99\System\UnrealTournament.exe', Uint8List(16))
      ..writeAtomic(r'C:\Games\UT99\System\Engine.dll', _utf16le('Unreal Tournament v469'))
      ..writeAtomic(r'C:\Games\Q3\quake3.exe', Uint8List.fromList('... Q3 1.32c win-x86 ...'.codeUnits));

    final lib = Library(fs, r'C:\User');
    final ut = LibraryEntry(id: '11111111-1111-4111-8111-111111111111')
      ..title = 'Unreal Tournament'
      ..gameKey = 'ut99'
      ..exePath = r'C:\Games\UT99\System\UnrealTournament.exe'
      ..showVersion = true;
    final q3 = LibraryEntry(id: '22222222-2222-4222-8222-222222222222')
      ..title = 'Quake 3 Arena'
      ..gameKey = 'quake3'
      ..exePath = r'C:\Games\Q3\quake3.exe'
      ..showVersion = true;
    lib.entries.addAll([ut, q3]);

    final appLib = AppLibrary(catalog, lib, fs: fs);
    expect(appLib.detectVersions(), 2);
    expect(ut.buildVersion, '469');
    expect(q3.buildVersion, '1.32c');

    final notes = {for (final r in lib.listRows()) r.entry.gameKey: r.note};
    expect(notes['ut99'], '469');
    expect(notes['quake3'], '1.32c');
  });

  // 05 L24: History has no picker (lists_games_test); the rule holds on Internet
  testWidgets('the sidebar does not duplicate the selected game in GamePicker', (t) async {
    final m = model();
    final ui = UiSettings(m.settings);
    m.pickGame('Unreal Tournament 2004');

    await t.pumpWidget(
      RehlswHost(
        child: SizedBox(
          width: 240,
          height: 500,
          child: ServersSidebar(width: 240, model: m, ui: ui),
        ),
      ),
    );
    await t.pump();

    // The game row appears once in the sidebar list, while the picker stays neutral ("Choose game").
    expect(find.text('Choose game'), findsOneWidget);
    expect(find.text('Unreal Tournament 2004'), findsOneWidget);
  });

  test('Joining CS2 with a Steam library entry (empty exe) launches via Steam instead of failing with no exe', () async {
    final fs = MemLibFs();
    final lib = Library(fs, r'C:\User')
      ..entries.add(
        LibraryEntry(id: '33333333-3333-4333-8333-333333333333')
          ..title = 'Counter-Strike 2'
          ..gameKey = 'counterstrike2'
          ..steamAppId = 730,
      );
    final appLib = AppLibrary(catalog, lib, fs: fs);
    final m = model();
    final launcher = FakeLauncher();
    final ui = _ScriptUi([]);
    final jc = JoinController(
      model: m,
      ui: ui,
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      library: appLib,
    );
    final row = ListRow(
      const ServerRecord(
        name: 'CS2 DM',
        game: 'Counter-Strike 2',
        players: 8,
        max: 16,
        map: 'de_dust2',
        pingMs: 25,
        host: '198.51.100.10',
        port: 27015,
      ),
      query: const Endpoint('198.51.100.10', 27015),
    );

    final out = await jc.connect(row, force: true);
    expect(out.kind, 'steam');
    expect(launcher.opened, contains('steam://connect/198.51.100.10:27015'));
  });

  test('Joining with an entry that has neither exe nor Steam app opens Game required dialog instead of failing', () async {
    final m = model();
    final launcher = FakeLauncher();
    final ui = _ScriptUi(['Cancel']);
    final jc = JoinController(
      model: m,
      ui: ui,
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      entries: const [
        JoinEntry(id: '44444444-4444-4444-8444-444444444444', title: 'Quake 3 Arena', gameKey: 'quake3'),
      ],
    );
    final row = ListRow(
      const ServerRecord(
        name: 'Q3 Server',
        game: 'Quake 3 Arena',
        players: 4,
        max: 16,
        map: 'q3dm17',
        pingMs: 30,
        host: '198.51.100.20',
        port: 27960,
      ),
      query: const Endpoint('198.51.100.20', 27960),
    );

    final out = await jc.connect(row, force: true);
    expect(out.kind, 'cancel');
    expect(ui.askedTitles, contains('Game required'));
  });
}

class _ScriptUi implements JoinUi {
  _ScriptUi(this._answers);
  final List<String> _answers;
  final List<String> askedTitles = [];

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    askedTitles.add(title);
    return _answers.isEmpty ? 'Cancel' : _answers.removeAt(0);
  }

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;

  @override
  void clipboard(String text) {}

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
}
