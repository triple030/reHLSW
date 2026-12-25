// Journeys of charter 5 (rcon): whole sessions on a fake rcon server behind the RconOpen seam, in every
// look. The single steps are in rcon_band_test and rcon_skins_test; here the state is carried from step to step: a
// wrong password, the right one remembered, a command, another server while connected, back, a restart, the live log
// and a server that stops answering. Nothing leaves the process.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_support_b.dart' show fieldText, key;
import 'rcon_band_test.dart' show FakeRcon;
import 'rcon_skins_test.dart' show connectLabel, linesOf, status;
import 'skins_support.dart';
import 'support.dart';

const String q3 = 'Quake 3 Arena';
const String hl = 'Half-Life (Steam)';

/// The fake server's link: closed like the real one (the log ends with it), and able to stop answering.
class Link extends FakeRcon {
  Link(super.password, super.protocol, this.host);
  final String host;
  bool closed = false;
  bool dead = false;

  @override
  Future<String> exec(String command) {
    if (dead) {
      throw const RconError('No answer from the server.');
    }
    return super.exec(command);
  }

  @override
  void close() {
    closed = true;
    logOn = false;
  }
}

void main() {
  late List<Link> links;
  RconLink open(String host, int port, String pw, RconSet set, {String user = ''}) {
    final l = Link(pw, set.protocol, host);
    links.add(l);
    return l;
  }

  setUp(() => links = <Link>[]);

  FakeNet servers(String game) {
    final rows = <ServerRecord>[for (var i = 1; i <= 3; i++) rec('Server $i', '198.51.100.$i', 27960, game: game)];
    return FakeNet(internet: <String, List<ServerRecord>>{game: rows}, answers: <String, ServerRecord>{for (final r in rows) '${r.host}:${r.port}': r});
  }

  for (final skin in everySkin) {
    Future<ServersModel> start(WidgetTester t, String game, MemStore store) async {
      final (m, _, _) = await pumpSkin(t, skin, size: const Size(1300, 1000), store: store, rconOpen: open, net: servers(game), game: false, setUp: (ui) => ui..setRcon(true));
      m.chooseGame(game);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump(const Duration(milliseconds: 300));
      expect(m.view.length, 3);
      return m;
    }

    Future<void> choose(WidgetTester t, int n) async {
      await t.tap(key('row:198.51.100.$n:27960'), warnIfMissed: false);
      await t.pump();
      await t.pump();
    }

    Future<void> signIn(WidgetTester t, String pw) async {
      await t.enterText(key('rcon:password'), pw);
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
    }

    Future<void> command(WidgetTester t, String c) async {
      await t.enterText(key('rcon:input'), c);
      await t.tap(key('rcon:send'));
      await t.pump();
      await t.pump();
    }

    testWidgets('12 R17 R18 R42 $skin: a wrong password, the right one remembered, a command, another server and back, a restart', (t) async {
      final store = MemStore();
      await start(t, q3, store);
      await choose(t, 1);
      await signIn(t, 'nope');
      expect(status(t), 'Wrong Rcon password.');
      expect(connectLabel(t), 'Connect');
      expect(store.data.keys.where((k) => k.startsWith('rconpw.')), isEmpty, reason: 'a wrong password is never kept');
      await t.tap(key('rcon:remember'));
      await t.pump();
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      expect(store.data['rconpw.198.51.100.1_27960'], 'secret');
      final first = links.last;
      await command(t, 'say hello');
      expect(first.sent, contains('say hello'));
      expect(linesOf(t, 'rcon:console-text').join('\n'), contains('> say hello'));
      // another server while connected (R17): the session ends, nothing of the old one is offered for the new one
      await choose(t, 2);
      expect(first.closed, isTrue, reason: '$skin: the link to the server left is closed');
      expect(connectLabel(t), 'Connect');
      expect(status(t), '');
      expect(fieldText(t, 'rcon:password'), '', reason: '$skin: the password of server 1 is not offered to server 2');
      final before = links.length;
      await command(t, 'say to the wrong server');
      expect(links.length, before);
      expect(first.sent, isNot(contains('say to the wrong server')), reason: '$skin: no command reaches the server left');
      // server 2 without Remember
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      expect(links.last.host, '198.51.100.2');
      expect(store.data.keys.where((k) => k.startsWith('rconpw.')).toList(), <String>['rconpw.198.51.100.1_27960']);
      // back: the remembered password is there, one click connects
      await choose(t, 1);
      expect(links.last.closed, isTrue);
      expect(fieldText(t, 'rcon:password'), 'secret');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      expect(status(t), 'Connected');
      expect(links.last.host, '198.51.100.1');
      // Disconnect keeps the field
      await t.tap(key('rcon:connect'));
      await t.pump();
      expect(connectLabel(t), 'Connect');
      expect(links.last.closed, isTrue);
      expect(fieldText(t, 'rcon:password'), 'secret');
      await settle(t);
      // the next start
      await t.pumpWidget(const SizedBox());
      await start(t, q3, store);
      await choose(t, 1);
      expect(fieldText(t, 'rcon:password'), 'secret', reason: '$skin: remembered over a restart');
      await choose(t, 3);
      expect(fieldText(t, 'rcon:password'), '');
      expect(t.takeException(), isNull);
      await settle(t);
    });

    testWidgets('12 R26 R17 $skin: the live log ends with the session when another server is chosen; the new server starts its own', (t) async {
      await start(t, hl, MemStore());
      await choose(t, 1);
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      await t.tap(key('rcon-tab:Log'));
      await t.pump();
      await t.pump();
      await t.tap(key('rcon:log'));
      await t.pump();
      await t.pump();
      final first = links.last;
      expect(first.logOn, isTrue);
      first.logLine('L 12/07/2026 - 20:00:00: "Ben<2><STEAM_0:1:1><CT>" say "hello log"');
      await t.pump();
      await t.pump();
      expect(linesOf(t, 'rcon:log-text').join('\n'), contains('hello log'));
      await choose(t, 2);
      expect(first.closed, isTrue);
      expect(first.logOn, isFalse, reason: '$skin: the log of the server left is stopped');
      // the new server starts its own log
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      await t.tap(key('rcon-tab:Log'));
      await t.pump();
      await t.pump();
      await t.tap(key('rcon:log'));
      await t.pump();
      await t.pump();
      expect(links.last.host, '198.51.100.2');
      expect(links.last.logOn, isTrue);
      expect(t.takeException(), isNull);
      await settle(t);
    });

    testWidgets('12 R15 $skin: a server that stops answering: the command says so, the band stays usable, Connect works again', (t) async {
      await start(t, q3, MemStore());
      await choose(t, 1);
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      links.last.dead = true;
      await command(t, 'status');
      expect(status(t), 'No answer from the server.', reason: '$skin: the reason shows');
      expect(t.takeException(), isNull);
      // the user disconnects (when the band still says Disconnect) and signs in again
      if (connectLabel(t) == 'Disconnect') {
        await t.tap(key('rcon:connect'));
        await t.pump();
      }
      expect(connectLabel(t), 'Connect');
      await t.tap(key('rcon:connect'));
      await t.pump();
      await t.pump();
      expect(status(t), 'Connected');
      await command(t, 'say back');
      expect(links.last.sent, contains('say back'));
      await settle(t);
    });

    testWidgets('12 R17 05 L26 $skin: Refresh all during a session keeps it (the same server, the same link)', (t) async {
      final m = await start(t, q3, MemStore());
      await choose(t, 1);
      await signIn(t, 'secret');
      expect(status(t), 'Connected');
      final n = links.length;
      await t.runAsync(m.refreshAll);
      await t.pump(const Duration(milliseconds: 600));
      expect(m.selected?.key, '198.51.100.1:27960');
      expect(status(t), 'Connected', reason: '$skin: the rows were asked again, the server is the same');
      expect(links.length, n);
      expect(links.last.closed, isFalse);
      await command(t, 'say still here');
      expect(links.last.sent, contains('say still here'));
      await settle(t);
    });
  }
}
