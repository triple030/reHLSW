// QuakeWorld joins of the app.
// 07 J14: two library entries of one game on the same program file (ezQuake and nQuake installs) are one version:
// a join starts it without Choose a version, and the game menu has no Choose version...
// 07 J1g: the console opens after the connect; an old +toggleconsole leaves the options once.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

class _Ui implements JoinUi {
  final List<String> asked = <String>[];

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asked.add('ask: $title');
    return 'Cancel';
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    asked.add('choose: $game (${rows.length})');
    return null;
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    asked.add('note: $title');
    return null;
  }

  @override
  void clipboard(String text) {}

  (String, bool) Function(String title, List<String> buttons) remember = (t, b) => ('Cancel', false);

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asked.add('ask: $title: $text (${buttons.join(', ')})');
    return remember(title, buttons);
  }
}

LibraryEntry _qw(String id, String client) => LibraryEntry(id: id)
  ..title = 'QuakeWorld'
  ..path = r'C:\Games\QuakeWorld'
  ..exePath = r'C:\Games\QuakeWorld\ezquake.exe'
  ..clientName = client
  ..gameKey = 'quakeworld';

void main() {
  test('ezQuake and nQuake on one ezquake.exe: the join starts it, no Choose a version', () async {
    final fs = MemLibFs();
    final lib = Library(fs, '/user')
      ..entries.addAll([
        _qw('cd9af65b-ef49-4c52-6f7d-bc73abd61c14', 'ezQuake'),
        _qw('e5b7e5f5-4fb0-4832-7b59-a136bf4049f6', 'nQuake'),
      ]);
    final library = AppLibrary(catalog, lib, fs: fs);
    expect(library.executableVersionsFor('quakeworld').length, 1, reason: 'one version for Launch and Choose version...');
    final ui = _Ui(), launcher = FakeLauncher();
    final join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library);
    for (final folder in ['', 'qw', 'fortress', 'ktx']) {
      ui.asked.clear();
      launcher.started.clear();
      final row = ListRow(
        rec('QW $folder', '198.51.100.7', 27500, game: 'QuakeWorld').copyWith(folder: folder),
        query: const Endpoint('198.51.100.7', 27500),
      );
      final out = await join.connect(row);
      expect(ui.asked.where((a) => a.startsWith('choose:')), isEmpty, reason: 'folder "$folder": ${ui.asked}');
      expect(out.kind, 'started', reason: 'folder "$folder"');
      expect(launcher.started.single.file, r'C:\Games\QuakeWorld\ezquake.exe');
      expect(launcher.started.single.args.join(' '), endsWith('+connect 198.51.100.7:27500'), reason: '07 J1g');
    }
    join.dispose();
  });

  test('07 J1g: QuakeWorld defaults to +set cl_onload console and migrates old options once; manual edits stay', () {
    final fs = MemLibFs();
    LibraryEntry old() => _qw('cd9af65b-ef49-4c52-6f7d-bc73abd61c14', 'ezQuake')..launchOptions = '+cl_onload console +toggleconsole -width 1280';
    var library = AppLibrary(catalog, Library(fs, '/user')..entries.add(old()), fs: fs)..repairEntries();
    expect(library.lib.entries.single.launchOptions, '+set cl_onload console -width 1280');
    final manual = _qw('cd9af65b-ef49-4c52-6f7d-bc73abd61c14', 'ezQuake')..launchOptions = '-width 1280';
    library = AppLibrary(catalog, Library(fs, '/user')..entries.add(manual), fs: fs)..repairEntries();
    expect(library.lib.entries.single.launchOptions, '-width 1280', reason: 'the migration ran once');
  });

  test('08 G13c an empty Join servers with saved next to a Steam start reads as never set, once', () {
    final fs = MemLibFs();
    LibraryEntry css() => LibraryEntry(id: 'b7d1c0de-0000-4000-8000-000000000070')
      ..title = 'Counter-Strike: Source'
      ..gameKey = 'cs_source'
      ..exePath = r'C:\Steam\steamapps\common\Counter-Strike Source\hl2.exe'
      ..steamAppId = 240
      ..launcher = 'steam'
      ..joinLauncher = ''
      ..useSteam = true;
    var library = AppLibrary(catalog, Library(fs, '/user')..entries.add(css()), fs: fs)..repairEntries();
    expect(library.lib.entries.single.joinLauncher, isNull);
    expect(joinsUsingSteam(library.lib.entries.single), isTrue);
    library = AppLibrary(catalog, Library(fs, '/user')..entries.add(css()), fs: fs)..repairEntries();
    expect(library.lib.entries.single.joinLauncher, '', reason: 'a choice made after the clean-up stays');
  });
}
