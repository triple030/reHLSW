// Parity with the old app: model lines of docs/qa/2026-12-02/old-app-inventory.tsv without a test.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/new_game.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

void main() {
  test('line 4: History asks its servers again only after 180 s (old ServersWindow.axaml.cs:1246, RefreshSeconds)', () async {
    var t = DateTime(2026, 12, 2, 10);
    final net = q3Net();
    final m = model(net: net, now: () => t);
    m.history.record(q3, '198.51.100.10', 27960, 0, 'Frag Arena');
    m.setTab(ServersTab.history);
    await m.refreshEntries();
    final first = net.probed.length;
    expect(first, greaterThan(0));
    t = t.add(const Duration(seconds: 170));
    await m.refreshEntries();
    expect(net.probed.length, first, reason: 'within 180 s nothing is asked again');
    t = t.add(const Duration(seconds: 11));
    await m.refreshEntries();
    expect(net.probed.length, greaterThan(first), reason: 'after 180 s the server is asked again');
  });

  test('New game: protocols, master types, notes and the field label as the old window (GamesCustomGames.cs:18, GamesNewGameWindow.axaml.cs:136)', () {
    // old Families in full (GameSpy v1, v3 and the own template built by parity-servers, 08 GD3a)
    expect(newGameFamilies.map((f) => (f.$1, f.$2, f.$3)), [
      ('GoldSrc / Source (A2S, details)', 'goldsrc', 'UDP'),
      ('Quake 3 family (getstatus)', 'q3', 'UDP (dpmaster)'),
      ('Quake 2 (status)', 'q2', 'UDP'),
      ('QuakeWorld (status)', 'qw', 'UDP'),
      ('Doom 3 / id Tech 4 (getInfo)', 'd3', 'UDP'),
      (r'GameSpy v1 (\info\)', 'gs1', 'TCP 28900'),
      ('GameSpy v3 / QR2', 'gs3', 'TCP 28900'),
      ('Other game (own query template)', 'tpl', 'an HTTP JSON list (optional)'),
    ]);
    expect(masterTypes('goldsrc'), ['WON master servers (old Half-Life)', 'Steam master server by AppID', 'Steam master server by game folder']);
    expect(masterTypes('q3'), ['dpmaster (host/port/protocol)']);
    expect(masterTypes('q2'), ['Master server (host/port)']);
    expect(mastersNote('q3'), 'Entries: host/port/protocol, e.g. master.example.org/27950/68');
    expect(mastersNote('qw'), 'Entries: host/port, e.g. master.example.org/27900');
    expect([extraLabel('goldsrc', 0), extraLabel('goldsrc', 1), extraLabel('goldsrc', 2), extraLabel('q3', 0)],
        ['Game folder (optional):', 'Steam AppID:', 'Game folder:', '']);
  });

  test('join notes: MTA 0.5 server and no automatic join (ServersActions.cs:187, :283)', () {
    final mta = catalog.games.firstWhere((g) => g.family == 'ase');
    expect(mta05Note(mta, '0.5r2', '198.51.100.3', 22003),
        ['This is a Multi Theft Auto 0.5 server (GTA III / Vice City).', 'Start the MTA 0.5 client and connect to:', '198.51.100.3:22003']);
    expect(mta05Note(mta, '1.6', '198.51.100.3', 22003), isNull);
    expect(noJoinKnown('Some Game', '198.51.100.3', 1), ['No automatic join is known for Some Game.', 'Start the game and connect manually:', '198.51.100.3:1']);
  });
}
