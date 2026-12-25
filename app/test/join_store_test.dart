// 07 J16c: opening the Steam store page from "Not installed" is no game start.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

void main() {
  test('07 J16c: the Steam store page is no start: no recent game, no windows closed, no playing, no quiet time', () async {
    final fs = MemLibFs();
    final library = AppLibrary(catalog, Library(fs, r'C:\User'), fs: fs);
    final m = model();
    final launcher = FakeLauncher();
    final ui = ScriptUi()..answer = 'Steam Store';
    var launched = 0;
    final jc = JoinController(model: m, ui: ui, launcher: launcher, store: MemStore(), system: FakeSystem(), library: library)..onGameLaunched = () => launched++;
    final row = ListRow(
      const ServerRecord(name: 'CS2 DM', game: 'Counter-Strike 2', players: 8, max: 16, map: 'de_dust2', pingMs: 25, host: '198.51.100.10', port: 27015),
      query: const Endpoint('198.51.100.10', 27015),
    );
    final out = await jc.connect(row, force: true);
    expect(ui.asked.single, startsWith('ask: Not installed'));
    expect(launcher.opened.single, startsWith('steam://store/'));
    expect(out.detail, 'store');
    expect(launched, 0, reason: 'Close all windows when a game starts must not fire for a store page');
    expect(m.recentGames, isNot(contains('Counter-Strike 2')));
    expect(jc.quiet(row), isFalse);
    expect(m.playing, '');
    expect(m.note, 'Opened the Steam store for 198.51.100.10:27015');
    jc.dispose();
    m.dispose();
  });
}
