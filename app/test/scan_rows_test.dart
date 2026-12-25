// Internet scans and the rows beside them (05 L0, L24h, L26a; 07 J11): a server opened by a link during a scan keeps its
// answer at the scan end, and a failed scan leaves no row waiting. Every case fails first when its rule breaks.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const String q3 = 'Quake 3 Arena';

/// A scan that lists its rows, answers the first, then fails (a master or the network gone).
class _FailingScan extends FakeNet {
  _FailingScan(List<ServerRecord> rows) : super(internet: {q3: rows});

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function()? cancelled,
  }) async {
    final rows = internet[d.name]!;
    listed?.call(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
    found?.call(rows.first);
    // past the stream flush (250 ms): the rows are in the list
    await Future<void>.delayed(const Duration(milliseconds: 400));
    throw StateError('master gone');
  }
}

class _ControlledScan extends FakeNet {
  _ControlledScan(this.rows, {this.gameName = q3, this.bans}) : super(internet: {gameName: rows});
  final List<ServerRecord> rows;
  final String gameName;
  @override
  final BanList? bans;
  ListSink? listed;
  RowSink? found;
  final Completer<void> started = Completer<void>();
  final Completer<void> done = Completer<void>();

  @override
  Future<InternetResult> scan(
    GameDef d, {
    void Function(String)? status,
    ProbeProgress? progress,
    Set<String> off = const {},
    ListSink? listed,
    RowSink? found,
    SourcesSink? sources,
    bool dropFakes = true,
    bool Function()? cancelled,
  }) async {
    this.listed = listed;
    this.found = found;
    started.complete();
    await done.future;
    return InternetResult(rows);
  }
}

void main() {
  test('07 J11 05 L0 a server opened by a link while its game scans keeps its answer when the scan ends without it', () async {
    final net = FakeNet(
      internet: {
        q3: [rec('Listed', '198.51.100.2', 27960)],
      },
      answers: {'10.0.0.9:27960': rec('LAN party', '10.0.0.9', 27960)},
    )..hold = Completer<void>();
    final m = model(net: net);
    final row = await m.showServer('10.0.0.9', 27960, 'quake3');
    expect(row, isNotNull);
    expect(m.internetList!.scanning, isTrue);
    net.hold!.complete();
    await pumpEventQueue();
    expect(m.internetList!.scanning, isFalse);
    final kept = m.internetList!.rows.where((r) => r.key == row!.key).toList();
    expect(kept.length, 1);
    expect((kept.single.online, kept.single.rec.name), (true, 'LAN party'));
    // Hide unresponsive (on by default) keeps it in the view
    m.settings.setBool('srv.hideDead', true);
    expect(m.view.any((r) => r.key == row!.key), isTrue);
  });

  test('05 L26a a scan that fails leaves no row waiting for an answer ("..." latency)', () async {
    final net = _FailingScan([
      rec('Answered', '198.51.100.2', 27960),
      rec('Asked', '198.51.100.3', 27960),
      rec('Never', '198.51.100.4', 27960),
    ]);
    final m = model(net: net);
    m.chooseGame(q3);
    for (var i = 0; i < 50 && (m.internetList?.scanning ?? true); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final g = m.internetList!;
    expect(g.scanning, isFalse);
    expect(g.note, 'The scan stopped. Refresh to try again.');
    expect(g.rows, isNotEmpty);
    expect([for (final r in g.rows) if (r.pending) r.key], isEmpty);
  });

  test('mid-scan live judgeRows hides Q3 clone flood, infoOnly straggler, and cross-IP mirror before scan completes', () async {
    final hash = q3RosterHash([(10, 'Alpha'), (8, 'Bravo'), (6, 'Charlie'), (4, 'Delta'), (2, 'Echo')]);
    final rows = <ServerRecord>[
      for (var i = 0; i < 6; i++)
        ServerRecord(
          name: '*A51* FFA',
          game: q3,
          players: 21 + (i % 2),
          max: 64,
          map: 'vdamaged',
          pingMs: 35,
          host: '172.233.19.61',
          port: 20000 + i,
          version: '1.32e (P68)',
          rosterHash: hash,
        ),
      const ServerRecord(
        name: 'A51|FFA BR',
        game: q3,
        players: 63,
        max: 64,
        map: 'vdamaged',
        pingMs: 40,
        host: '172.233.19.61',
        port: 20022,
        version: 'P68',
        infoOnly: true,
      ),
      ServerRecord(
        name: '*A51* FFA',
        game: q3,
        players: 21,
        max: 64,
        map: 'vdamaged',
        pingMs: 140,
        host: '66.228.62.158',
        port: 20000,
        version: '1.32e (P68)',
        rosterHash: hash,
      ),
      const ServerRecord(
        name: 'Legit Duel',
        game: q3,
        players: 2,
        max: 8,
        map: 'pro-q3dm6',
        pingMs: 25,
        host: '198.51.100.50',
        port: 27960,
        version: '1.36 (P68)',
      ),
    ];
    final net = _ControlledScan(rows);
    final m = model(net: net)..setFilters(fake: true);
    m.chooseGame(q3);
    await net.started.future;
    final d = catalog.byName(q3)!;
    net.listed!(pendingRows(d, [for (final f in rows) Endpoint(f.host, f.port)]));
    for (final f in rows) {
      net.found!(f);
    }
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));

    // Scan is still running, yet the 5 same-IP clones, 1 infoOnly straggler, and 1 cross-IP mirror are already hidden.
    expect(m.scanning, isTrue);
    expect(m.view.map((r) => r.key).toSet(), {'172.233.19.61:20000', '198.51.100.50:27960'});
    expect(m.counts, (2, 7));
    expect(m.mirrors.farms.length, 0);

    net.done.complete();
    await pumpEventQueue();
    expect(m.scanning, isFalse);
    expect(m.view.map((r) => r.key).toSet(), {'172.233.19.61:20000', '198.51.100.50:27960'});
    expect(m.counts, (2, 7));
  });

  test('pending Steam feed rows with metadata stay visible during scan under hideDead and dead rows vanish when scan ends', () async {
    const cs16Name = 'Counter-Strike 1.6';
    final feedRows = <ServerRecord>[
      const ServerRecord(
        name: 'Alive Public',
        game: cs16Name,
        players: 18,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.9.1',
        port: 27015,
        folder: 'cstrike',
        appId: 10,
      ),
      const ServerRecord(
        name: 'Silent Feed Only',
        game: cs16Name,
        players: 10,
        max: 32,
        map: 'de_inferno',
        pingMs: 0,
        host: '8.8.9.2',
        port: 27015,
        folder: 'cstrike',
        appId: 10,
      ),
    ];
    final answeredRow = feedRows.first.copyWith(pingMs: 28);
    // Scan result contains both rows, the second still at pingMs: 0 (never answered UDP probe).
    final net = _ControlledScan([answeredRow, feedRows[1]], gameName: cs16Name);
    final m = model(net: net);
    m.setFilters(dead: true);
    expect(m.hideDead, isTrue);
    m.chooseGame(cs16Name);
    await net.started.future;

    // Emit feed metadata rows (pingMs == 0) right away.
    net.listed!(feedRows);
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));

    // Both feed rows are immediately usable in the view while pending during the scan.
    expect(m.scanning, isTrue);
    expect(m.view.map((r) => r.key).toSet(), {'8.8.9.1:27015', '8.8.9.2:27015'});
    expect(m.view.every((r) => r.pending), isTrue);

    // One server answers with a live ping; both still visible while scan runs.
    net.found!(answeredRow);
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));
    expect(m.view.map((r) => r.key).toSet(), {'8.8.9.1:27015', '8.8.9.2:27015'});

    // Once the scan finishes, pending clears and the unanswered pingMs == 0 row is hidden by hideDead.
    net.done.complete();
    await pumpEventQueue();
    expect(m.scanning, isFalse);
    expect(m.view.map((r) => r.key).toList(), ['8.8.9.1:27015']);
  });

  test('incremental live judging hides single-row fakes and cross-game banned rows on large (> 2,000) scans without O(N^2) full judge', () async {
    const hlName = 'Half-Life (Steam)';
    final now = DateTime.utc(2026, 12, 23, 8, 0, 0);
    final bans = BanList(null, now: () => now)
      ..loadRemoteText('$banListV3Version\n'
          'counterstrike16\t8.8.10.200\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
    final legitRows = <ServerRecord>[
      for (var i = 0; i < 2100; i++)
        ServerRecord(
          name: 'HL Server $i',
          game: hlName,
          players: 4,
          max: 16,
          map: 'crossfire',
          pingMs: 30,
          host: '8.8.${11 + i ~/ 250}.${1 + i % 250}',
          port: 27015,
          folder: 'valve',
          appId: 70,
          proto: 48,
        ),
    ];
    const dummyFake = ServerRecord(
      name: 'This is a dummy server',
      game: hlName,
      players: 2,
      max: 16,
      map: 'crossfire',
      pingMs: 25,
      host: '8.8.10.199',
      port: 27015,
      folder: 'valve',
      appId: 70,
      proto: 48,
    );
    const crossBannedCs = ServerRecord(
      name: 'Banned CS Farm Row',
      game: hlName,
      players: 20,
      max: 32,
      map: 'de_dust2',
      pingMs: 22,
      host: '8.8.10.200',
      port: 27015,
      folder: 'cstrike',
      appId: 10,
      proto: 48,
    );
    final allRows = [...legitRows, dummyFake, crossBannedCs];
    final net = _ControlledScan(allRows, gameName: hlName, bans: bans);
    final m = model(net: net);
    m.setFilters(dead: true, fake: true);
    m.chooseGame(hlName);
    await net.started.future;

    // Emit > 2,000 pending rows, then answer a small batch including the dummy fake and cross-game banned CS row.
    net.listed!([for (final f in allRows) f.copyWith(pingMs: 0)]);
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));
    net.found!(legitRows.first);
    net.found!(dummyFake);
    net.found!(crossBannedCs);
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));

    // Incremental O(batch) judging hid both the dummy server and the cross-game banned cstrike row immediately.
    expect(m.scanning, isTrue);
    final keys = m.view.map((r) => r.key).toSet();
    expect(keys.contains('8.8.11.1:27015'), isTrue);
    expect(keys.contains('8.8.10.199:27015'), isFalse, reason: 'single-row fake hidden incrementally');
    expect(keys.contains('8.8.10.200:27015'), isFalse, reason: 'cross-game cstrike ban hidden incrementally');

    net.done.complete();
    await pumpEventQueue();
    expect(m.scanning, isFalse);
    final finalKeys = m.view.map((r) => r.key).toSet();
    expect(finalKeys.contains('8.8.10.199:27015'), isFalse);
    expect(finalKeys.contains('8.8.10.200:27015'), isFalse);
    expect(finalKeys.length, legitRows.length);
  });

  test('stopRefresh marks remaining unscanned pending feed rows offline when hideDead is false and ListRow invalidates cached row on pending change', () async {
    const cs16Name = 'Counter-Strike 1.6';
    final feedRows = <ServerRecord>[
      const ServerRecord(
        name: 'Answered Server',
        game: cs16Name,
        players: 12,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.12.1',
        port: 27015,
        folder: 'cstrike',
        appId: 10,
      ),
      const ServerRecord(
        name: 'Unscanned Feed Row',
        game: cs16Name,
        players: 8,
        max: 32,
        map: 'de_inferno',
        pingMs: 0,
        host: '8.8.12.2',
        port: 27015,
        folder: 'cstrike',
        appId: 10,
      ),
    ];
    final answeredRow = feedRows.first.copyWith(pingMs: 24);
    final net = _ControlledScan([answeredRow, feedRows[1]], gameName: cs16Name);
    final m = model(net: net);
    m.setFilters(dead: false);
    m.chooseGame(cs16Name);
    await net.started.future;

    net.listed!(feedRows);
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));

    final pendingUnscanned = m.internetList!.rows.firstWhere((r) => r.key == '8.8.12.2:27015');
    expect(pendingUnscanned.pending, isTrue);
    expect(pendingUnscanned.row.pending, isTrue);

    net.found!(answeredRow);
    await Future<void>.delayed(ServersModel.streamFlushEvery + const Duration(milliseconds: 60));

    m.stopRefresh();
    expect(m.scanning, isFalse);

    final answered = m.internetList!.rows.firstWhere((r) => r.key == '8.8.12.1:27015');
    final unscanned = m.internetList!.rows.firstWhere((r) => r.key == '8.8.12.2:27015');
    expect(answered.online, isTrue);
    expect(answered.pending, isFalse);
    expect(answered.row.pending, isFalse);
    expect(unscanned.online, isFalse, reason: 'unscanned pending row with pingMs <= 0 must be marked offline');
    expect(unscanned.pending, isFalse);
    expect(unscanned.row.online, isFalse);
    expect(unscanned.row.pending, isFalse);

    // Direct pending toggle invalidates cached ServerRow.
    unscanned.pending = true;
    expect(unscanned.row.pending, isTrue);
    unscanned.pending = false;
    expect(unscanned.row.pending, isFalse);

    net.done.complete();
    await pumpEventQueue();
  });
}
