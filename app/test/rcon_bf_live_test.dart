// 12 R15a: the rcon band's controller against a real Battlefield 1942 server (tools/gameservers/bf1942.ps1, 127.0.0.1 only):
// the game address in the list, the remote console on its own port. Runs only with REHLSW_BF1942_TEST=host:rconport,
// REHLSW_BF1942_GAME=host:gameport and REHLSW_BF1942_PW=file (user admin), never a foreign server. REHLSW_BF1942_FAILFIRST=1 fails every check once.
@Tags(<String>['rcon-live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

void main() {
  final env = Platform.environment;
  final target = env['REHLSW_BF1942_TEST'] ?? env['LB_BF1942_TEST'] ?? '',
      game = env['REHLSW_BF1942_GAME'] ?? env['LB_BF1942_GAME'] ?? '',
      pwFile = env['REHLSW_BF1942_PW'] ?? env['LB_BF1942_PW'] ?? '';
  final failFirst = (env['REHLSW_BF1942_FAILFIRST'] ?? env['LB_BF1942_FAILFIRST']) == '1';
  final skip = target.isEmpty || game.isEmpty || pwFile.isEmpty ? 'REHLSW_BF1942_TEST, REHLSW_BF1942_GAME and REHLSW_BF1942_PW not set' : null;
  String want(String s) => failFirst ? '$s (fail first)' : s;

  (String, int) split(String s) => (s.substring(0, s.lastIndexOf(':')), int.parse(s.substring(s.lastIndexOf(':') + 1)));

  test('the band connects to the rcon port, not the game port; no status or version after; port and user kept', () async {
    final (host, gamePort) = split(game);
    final rconPort = split(target).$2;
    final opened = <int>[];
    final store = MemStore();
    final clock = SystemClock();
    final c = RconController(
      catalog: catalog,
      store: store,
      open: (h, p, pw, set, {user = ''}) {
        opened.add(p);
        return CoreRconLink(RconClient(IoNetwork(clock), clock, h, p, pw, set, user: user));
      },
    )..follow(ListRow(rec('BF live', host, gamePort, game: 'Battlefield 1942'), query: Endpoint(host, gamePort)));
    try {
      expect(c.needsPort, isTrue);
      c
        ..user = 'admin'
        ..password = File(pwFile).readAsStringSync().trim();

      // the old way: TCP to the game port reaches no console
      c.rconPort = '$gamePort';
      await c.connect();
      expect(c.state, RconState.off, reason: want('the game port has no remote console'));
      expect(c.statusBad, isTrue);

      c.rconPort = '$rconPort';
      final from = c.console.lines.length;
      await c.connect();
      expect(c.state, RconState.connected, reason: want(c.status));
      expect(opened, [gamePort, rconPort]);
      final sent = [for (final l in c.console.lines.skip(from)) if (l.startsWith('> ')) l];
      expect(sent, [want('> game.listPlayers')]);
      expect(store.data, {'rconport.${host.toLowerCase()}_$gamePort': '$rconPort', 'rconuser.${host.toLowerCase()}_$gamePort': want('admin')});
      await c.send('echo rehlsw');
      expect(c.console.lines.last.trim(), want('rehlsw'));
    } finally {
      c.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));
}
