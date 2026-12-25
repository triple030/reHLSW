// 04 F3a: the TV relay flag of a record comes back from the server cache (else a restart hid the relay).
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

void main() {
  test('a relay read back from the cache is still a relay and no fake', () {
    const r = ServerRecord(name: '1999-TV', game: 'Half-Life (Steam)', players: 0, max: 128, map: 'copper3', pingMs: 40, host: '198.51.100.9', port: 27019, proto: 48, tv: true);
    final back = recordFromJson(r.toJson())!;
    expect(back.tv, isTrue);
    expect(judgeFakes([fakeItemOf(back)]).single, isNull);
  });

  test('infoOnly and rosterHash survive toJson/recordFromJson round-trip for post-restart Layer 2 and Layer 3', () {
    final hash = q3RosterHash([(10, 'Alpha'), (8, 'Bravo'), (6, 'Charlie'), (4, 'Delta'), (2, 'Echo')]);
    final statusA = ServerRecord(
      name: '*A51* FFA',
      game: 'Quake 3 Arena',
      players: 5,
      max: 64,
      map: 'vdamaged',
      pingMs: 30,
      host: '172.233.19.61',
      port: 20000,
      version: '1.32e (P68)',
      rosterHash: hash,
    );
    final statusMirror = statusA.copyWith(host: '66.228.62.158', pingMs: 110);
    const infoStraggler = ServerRecord(
      name: 'A51|FFA BR',
      game: 'Quake 3 Arena',
      players: 63,
      max: 64,
      map: 'vdamaged',
      pingMs: 35,
      host: '172.233.19.61',
      port: 20022,
      version: 'P68',
      infoOnly: true,
    );

    final backA = recordFromJson(statusA.toJson())!;
    final backMirror = recordFromJson(statusMirror.toJson())!;
    final backInfo = recordFromJson(infoStraggler.toJson())!;
    expect(backA.infoOnly, isFalse);
    expect(backA.rosterHash, hash);
    expect(backInfo.infoOnly, isTrue);
    expect(backInfo.rosterHash, isEmpty);

    // Cross-IP Layer 3 still catches the mirror after cache reload.
    final whyCross = judgeFakes([fakeItemOf(backA), fakeItemOf(backMirror)]);
    expect(whyCross, [isNull, 'duplicate mirror on another address']);
  });

  test('judgeRows persistFarms: false leaves MirrorNotes.farms untouched', () {
    final mirrors = MirrorNotes(FakeClock());
    final rows = <ListRow>[
      ListRow(
        const ServerRecord(name: 'Real Pub', game: 'Counter-Strike 1.6', players: 12, max: 32, map: 'de_dust2', pingMs: 20, host: '198.51.100.1', port: 27015, proto: 48),
        query: const Endpoint('198.51.100.1', 27015),
      ),
      for (var i = 0; i < 65; i++)
        ListRow(
          ServerRecord(name: 'Real Pub', game: 'Counter-Strike 1.6', players: 10, max: 32, map: 'de_dust2', pingMs: 30, host: '203.0.113.88', port: 27000 + i, proto: 48),
          query: Endpoint('203.0.113.88', 27000 + i),
        ),
    ];
    judgeRows(rows, 'Counter-Strike 1.6', mirrors, persistFarms: false);
    expect(rows.first.fake, isNull);
    expect(rows.skip(1).every((r) => r.fake != null), isTrue);
    expect(mirrors.farms.length, 0);
  });
}
