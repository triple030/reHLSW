import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  test('ListRow.answer does not overwrite a real version with degraded P0 or marker-only reHLDSWON', () {
    final row = ListRow(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 5,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        version: '1.1.2.x (P48)',
      ),
      query: const Endpoint('192.168.0.101', 27015),
    );

    row.answer(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 1,
        max: 12,
        map: 'de_dust2',
        pingMs: 4,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 0,
        version: 'P0',
      ),
    );

    expect(row.rec.version, '1.1.2.x (P48)');
    expect(row.rec.proto, 48);
    expect(row.rec.players, 1);

    row.answer(
      const ServerRecord(
        name: 'CS 1.5 Matchmaking Test',
        game: 'Counter-Strike 1.6',
        players: 2,
        max: 12,
        map: 'de_dust2',
        pingMs: 4,
        host: '192.168.0.101',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        version: '(reHLDSWON)',
      ),
    );
    expect(row.rec.version, '1.1.2.x (P48)');

    // An empty version still accepts P0, and a subsequent real version upgrades P0.
    final emptyRow = ListRow(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: '',
        pingMs: 0,
        host: '192.168.0.101',
        port: 27016,
      ),
      query: const Endpoint('192.168.0.101', 27016),
    );
    emptyRow.answer(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 3,
        host: '192.168.0.101',
        port: 27016,
        proto: 0,
        version: 'P0',
      ),
    );
    expect(emptyRow.rec.version, 'P0');

    emptyRow.answer(
      const ServerRecord(
        name: 'Pending',
        game: 'Counter-Strike 1.6',
        players: 0,
        max: 12,
        map: 'de_dust2',
        pingMs: 3,
        host: '192.168.0.101',
        port: 27016,
        proto: 48,
        version: '1.1.2.x (P48)',
      ),
    );
    expect(emptyRow.rec.version, '1.1.2.x (P48)');
    expect(emptyRow.rec.proto, 48);
  });

  test('listVersionFor always shows announced version, adds (WON/Steam) only on crossplay, and never shows reHLDSWON', () {
    const berlinCs13Won = ServerRecord(
      name: 'Berlin CS 1.3',
      game: 'Half-Life (WON)',
      players: 2,
      max: 16,
      map: 'de_dust',
      pingMs: 12,
      host: '198.51.100.10',
      port: 27013,
      folder: 'cstrike',
      proto: 45,
      version: '1.1.0.8 (reHLDSWON) (P45)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[45],
        clients: <String>['cs13'],
        baseVersion: 'Counter-Strike 1.3',
      ),
    );
    const berlinBeta61Won = ServerRecord(
      name: 'Berlin CS Beta 6.1',
      game: 'Half-Life (WON)',
      players: 4,
      max: 16,
      map: 'cs_militia',
      pingMs: 14,
      host: '198.51.100.10',
      port: 27016,
      folder: 'cstrk61',
      proto: 40,
      version: '1.0.1.6 (reHLDSWON) (P40)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[40, 39, 38],
        clients: <String>['b61'],
        baseVersion: 'Counter-Strike Beta 6.1',
      ),
    );
    const berlinCs15CrossWon = ServerRecord(
      name: 'Berlin CS 1.5 | WON/Steam Crossplay',
      game: 'Half-Life (WON)',
      players: 6,
      max: 20,
      map: 'de_dust2',
      pingMs: 11,
      host: '198.51.100.10',
      port: 27020,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[48, 46],
        clients: <String>['cs16', 'cs15'],
        baseVersion: 'Counter-Strike 1.5',
      ),
    );
    const berlinCs15CrossSteam = ServerRecord(
      name: 'Berlin CS 1.5 | WON/Steam Crossplay',
      game: 'Half-Life (Steam)',
      players: 6,
      max: 20,
      map: 'de_dust2',
      pingMs: 11,
      host: '198.51.100.10',
      port: 27020,
      folder: 'cstrike',
      proto: 48,
      version: '1.1.2.x (reHLDSWON) (P48)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0 (57361e7)',
        protocols: <int>[48, 46],
        clients: <String>['cs16', 'cs15'],
        baseVersion: 'Counter-Strike 1.5',
      ),
    );
    const steamOnlyRehldsWon = ServerRecord(
      name: 'Steam Only reHLDSWON',
      game: 'Half-Life (Steam)',
      players: 0,
      max: 16,
      map: 'de_nuke',
      pingMs: 15,
      host: '198.51.100.10',
      port: 27021,
      folder: 'cstrike',
      proto: 48,
      version: '1.1.2.x (reHLDSWON) (P48)',
      rehldsWon: RehldsWonInfo(
        engineVersion: '1.0',
        protocols: <int>[48],
        clients: <String>['cs16'],
        baseVersion: 'Counter-Strike 1.6',
      ),
    );
    const rulesTimedOut = ServerRecord(
      name: 'No Rules Yet',
      game: 'Half-Life (WON)',
      players: 0,
      max: 16,
      map: 'de_inferno',
      pingMs: 18,
      host: '198.51.100.10',
      port: 27022,
      folder: 'cstrike',
      proto: 46,
      version: '1.1.1.0 (reHLDSWON) (P46)',
    );

    expect(listVersionFor(berlinCs13Won), '1.1.0.8');
    expect(listVersionFor(berlinBeta61Won), '1.0.1.6');
    expect(listVersionFor(berlinCs15CrossWon), '1.1.1.0 (WON/Steam)');
    expect(listVersionFor(berlinCs15CrossSteam), '1.1.2.x (WON/Steam)');
    expect(listVersionFor(steamOnlyRehldsWon), '1.1.2.x');
    expect(listVersionFor(rulesTimedOut), '1.1.1.0');

    for (final rec in const <ServerRecord>[
      berlinCs13Won,
      berlinBeta61Won,
      berlinCs15CrossWon,
      berlinCs15CrossSteam,
      steamOnlyRehldsWon,
      rulesTimedOut,
    ]) {
      final shown = listVersionFor(rec);
      expect(shown.toLowerCase(), isNot(contains('rehldswon')), reason: '${rec.name} showed "$shown"');
    }
  });
}
