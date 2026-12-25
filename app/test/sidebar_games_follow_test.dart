// 05 L29c: the games of the sidebar on Lists follow the answers of the entries.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';

import 'lists_games_test.dart' show starred;

void main() {
  test('05 L29c: an answer that moves entries to another game changes the sidebar games and counts at once', () async {
    final m = await starred();
    m.setTab(ServersTab.lists);
    await pumpEventQueue();
    expect(m.listGames, contains('Counter-Strike 1.5'));
    await pumpEventQueue();
    var told = 0;
    m.addListener(() => told++);
    for (final r in m.view.where((x) => x.rec.name.startsWith('Old CS'))) {
      r.answer(r.rec.copyWith(folder: 'valve'), at: m.now(), mono: m.mono());
    }
    m.rowsTouched();
    expect(told, 1, reason: 'the sidebar listens to the model, not to rowsTick');
    expect(m.countOf('Counter-Strike 1.5'), isNull);
    expect(m.listGames, isNot(contains('Counter-Strike 1.5')));
    expect(m.listGames, contains('Half-Life (WON)'));
  });
}
