import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ban_store.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  test('FsTextStore persists BanList across restarts and honors manual allowlist', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_ban_test_');
    try {
      final store = FsTextStore(const plat.IoFs(), tmp.path);
      final now = DateTime.utc(2026, 12, 14, 20, 0);
      final bans1 = BanList(store, now: () => now);
      bans1.record(const Look('198.51.100.12', 27015, mirrorBan, '3/3 changed', false, 3, 0, 0), now);
      bans1.save();

      final bans2 = BanList(store, now: () => now);
      expect(bans2.isBanned('198.51.100.12', 27015), isTrue);
      expect(bans2.why('198.51.100.12', 27015), mirrorBan);

      expect(bans2.unban('198.51.100.12', 27015), isTrue);
      final bans3 = BanList(store, now: () => now);
      expect(bans3.isBanned('198.51.100.12', 27015), isFalse);
      expect(bans3.isAllowed('198.51.100.12', 27015), isTrue);

      // observer-state.tsv is allowed in FsTextStore and preserves cooldowns across restarts.
      bans3.seen('198.51.100.55', 27015, now);
      bans3.save();
      final bans4 = BanList(store, now: () => now.add(const Duration(hours: 1)));
      expect(bans4.due('198.51.100.55', 27015), isFalse);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('SteamFarmStore saves and reloads farm IPs per filter', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_farms_test_');
    try {
      final store = SteamFarmStore(const plat.IoFs(), tmp.path);
      const filter = r'\appid\10';
      const payload = '2026-12-14T20:00:00Z\n198.51.100.1\n198.51.100.2\n';
      expect(store.load(filter), isNull);
      store.save(filter, payload);
      expect(store.load(filter), payload);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('judgeRows enforces BanList, manual allowlist, and F9 playersNotBelievable', () {
    final store = MemoryTextStore()..files['banlist-allow.txt'] = '203.0.113.5:27015 ok\n';
    final now = DateTime.utc(2026, 12, 14, 20, 0);
    final bans = BanList(store, now: () => now);
    bans.record(const Look('198.51.100.40', 27015, cloneBan, 'clone', false, 1, -1, 12), now);

    final bannedRow = ListRow(
      const ServerRecord(name: 'Clone', game: 'Counter-Strike 1.6', players: 12, max: 16, map: 'de_dust2', pingMs: 20, host: '198.51.100.40', port: 27015, proto: 48),
      query: const Endpoint('198.51.100.40', 27015),
    );
    final f9Row = ListRow(
      const ServerRecord(name: 'Fake Count', game: 'Counter-Strike 1.6', players: 28, max: 32, map: 'de_dust2', pingMs: 25, host: '198.51.100.41', port: 27015, proto: 48, listed: 4),
      query: const Endpoint('198.51.100.41', 27015),
    );
    final allowedRow = ListRow(
      const ServerRecord(name: 'Allowed', game: 'Counter-Strike 1.6', players: 28, max: 32, map: 'de_dust2', pingMs: 18, host: '203.0.113.5', port: 27015, proto: 48, listed: 4),
      query: const Endpoint('203.0.113.5', 27015),
    );
    final normalRow = ListRow(
      const ServerRecord(name: 'Normal', game: 'Counter-Strike 1.6', players: 14, max: 16, map: 'de_dust2', pingMs: 15, host: '8.8.4.42', port: 27015, proto: 48, listed: 14),
      query: const Endpoint('8.8.4.42', 27015),
    );

    judgeRows([bannedRow, f9Row, allowedRow, normalRow], 'Counter-Strike 1.6', null, bans: bans);

    expect(bannedRow.fake, cloneBan);
    expect(f9Row.fake, contains('claims 28 players'));
    expect(allowedRow.fake, isNull);
    expect(normalRow.fake, isNull);

    // Per-game v3 remote ban only affects the matching gameKey.
    bans.loadRemoteText('$banListV3Version\n'
        'counterstrike16\t8.8.4.42\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
    judgeRows([normalRow], 'Counter-Strike 1.6', null, bans: bans, gameKey: 'counterstrike16');
    expect(normalRow.fake, 'shared: 3 ports proven fake');
    judgeRows([normalRow], 'Half-Life (Steam)', null, bans: bans, gameKey: 'halflife_steam');
    expect(normalRow.fake, isNull);
  });

  test('RemoteBanStore caches banlist-remote.tsv separately from banlist.tsv', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_remote_ban_test_');
    try {
      const fs = plat.IoFs();
      final localStore = FsTextStore(fs, tmp.path);
      final remoteStore = RemoteBanStore(fs, tmp.path);
      final now = DateTime.utc(2026, 12, 22, 12, 0);
      const tsv = '$banListVersion\n'
          '8.8.4.88\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n';

      expect(remoteStore.load(), isNull);
      remoteStore.save(tsv);
      expect(remoteStore.load(), tsv);

      final bans = BanList(localStore, now: () => now)..loadRemoteText(remoteStore.load()!);
      expect(bans.remoteCount, 1);
      expect(bans.isBanned('8.8.4.88', 27015), isTrue);
      expect(bans.why('8.8.4.88', 27015), 'shared: $mirrorBan');
      bans.save();
      expect(localStore.read('banlist.tsv', banFileMax), isNot(contains('8.8.4.88')));

      // Meta round-trip for ETag and last-checked UTC timestamp.
      expect(remoteStore.loadMeta(), isNull);
      final meta = RemoteBanMeta(
        url: 'https://lists.example.org/v1',
        etag: '"ban-etag-1"',
        checkedAtUtc: now,
      );
      remoteStore.saveMeta(meta);
      final loadedMeta = remoteStore.loadMeta();
      expect(loadedMeta, isNotNull);
      expect(loadedMeta!.url, meta.url);
      expect(loadedMeta.etag, meta.etag);
      expect(loadedMeta.checkedAtUtc, now);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('CoreNet persists remote banlist ETag and skips immediate re-fetch across restarts (15m interval)', () async {
    expect(CoreNet.remoteBanRefreshIntervalMs, 15 * 60 * 1000);
    final tmp = Directory.systemTemp.createTempSync('rehlsw_corenet_rban_test_');
    try {
      const fs = plat.IoFs();
      const feedBase = 'https://lists.example.org/v1';
      const tsv = '$banListVersion\n'
          '8.8.4.99\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n';
      final gz = Uint8List.fromList(GZipCodec(level: 6).encode(utf8.encode(tsv)));
      final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../data'));
      var wall = DateTime.utc(2026, 12, 22, 12, 0, 0);

      // Run 1: fetches 200 OK with ETag and persists TSV + meta.
      final clock1 = FakeClock();
      final net1 = FakeNetwork(clock1);
      final headers1 = <Map<String, String>>[];
      net1.webAll = (url, headers) {
        if (url != '$feedBase/banlist.tsv.gz') return HttpAnswer(404, Uint8List(0));
        headers1.add(Map.of(headers));
        return HttpAnswer(200, gz, headers: const {'etag': '"v1-etag"', 'content-encoding': 'gzip'});
      };
      final bans1 = BanList(FsTextStore(fs, tmp.path), now: () => wall);
      final core1 = CoreNet(
        QueryEnv(catalog: cat, net: net1, clock: clock1),
        bans: bans1,
        remoteBanStore: RemoteBanStore(fs, tmp.path),
        feedUrl: () => feedBase,
        wallNow: () => wall,
      );
      expect(await core1.refreshRemoteBanlist(), isTrue);
      expect(headers1.length, 1);
      expect(bans1.isBanned('8.8.4.99', 27015), isTrue);

      // Run 2 (restart 5 min later): skips HTTP request completely because checkedAtUtc < 15 minutes.
      wall = wall.add(const Duration(minutes: 5));
      final clock2 = FakeClock();
      final net2 = FakeNetwork(clock2);
      var httpCalls2 = 0;
      net2.webAll = (_, _) {
        httpCalls2++;
        return HttpAnswer(500, Uint8List(0));
      };
      final bans2 = BanList(FsTextStore(fs, tmp.path), now: () => wall);
      final core2 = CoreNet(
        QueryEnv(catalog: cat, net: net2, clock: clock2),
        bans: bans2,
        remoteBanStore: RemoteBanStore(fs, tmp.path),
        feedUrl: () => feedBase,
        wallNow: () => wall,
      );
      expect(bans2.isBanned('8.8.4.99', 27015), isTrue, reason: 'loaded from disk cache on restart');
      expect(await core2.refreshRemoteBanlist(), isFalse);
      expect(httpCalls2, 0, reason: 'skipped HTTP re-fetch within 15-minute persisted interval');

      // Run 3 (restart 20 min later): sends persisted ETag in If-None-Match and handles 304 cleanly.
      wall = wall.add(const Duration(minutes: 20));
      final clock3 = FakeClock();
      final net3 = FakeNetwork(clock3);
      final headers3 = <Map<String, String>>[];
      net3.webAll = (url, headers) {
        if (url != '$feedBase/banlist.tsv.gz') return HttpAnswer(404, Uint8List(0));
        headers3.add(Map.of(headers));
        if (headers['if-none-match'] == '"v1-etag"') {
          return HttpAnswer(304, Uint8List(0), headers: const {'etag': '"v1-etag"'});
        }
        return HttpAnswer(200, gz, headers: const {'etag': '"v1-etag"', 'content-encoding': 'gzip'});
      };
      final bans3 = BanList(FsTextStore(fs, tmp.path), now: () => wall);
      final core3 = CoreNet(
        QueryEnv(catalog: cat, net: net3, clock: clock3),
        bans: bans3,
        remoteBanStore: RemoteBanStore(fs, tmp.path),
        feedUrl: () => feedBase,
        wallNow: () => wall,
      );
      expect(await core3.refreshRemoteBanlist(), isFalse, reason: '304 Not Modified reports no change');
      expect(headers3.length, 1);
      expect(headers3.single['if-none-match'], '"v1-etag"');
      expect(bans3.isBanned('8.8.4.99', 27015), isTrue);
      expect(RemoteBanStore(fs, tmp.path).loadMeta()?.checkedAtUtc, wall);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('CoreNet.refreshRemoteBanlist requires 2 consecutive 0-row fetches before wiping cached remote bans', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_corenet_empty_guard_');
    try {
      const fs = plat.IoFs();
      const feedBase = 'https://lists.example.org/v1';
      const populatedTsv = '$banListV3Version\n'
          'counterstrike16\t8.8.4.101\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n';
      const emptyTsv = '$banListV3Version\n# game\tip\tport\treason\tfirst\tlast\n';
      final populatedGz = Uint8List.fromList(GZipCodec(level: 6).encode(utf8.encode(populatedTsv)));
      final emptyGz = Uint8List.fromList(GZipCodec(level: 6).encode(utf8.encode(emptyTsv)));
      final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../data'));
      final wall = DateTime.utc(2026, 12, 22, 12, 0, 0);
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      var serveEmpty = false;
      net.webAll = (url, _) {
        if (url != '$feedBase/banlist.tsv.gz') return HttpAnswer(404, Uint8List(0));
        return serveEmpty
            ? HttpAnswer(200, emptyGz, headers: const {'etag': '"empty1"', 'content-encoding': 'gzip'})
            : HttpAnswer(200, populatedGz, headers: const {'etag': '"pop1"', 'content-encoding': 'gzip'});
      };
      final remoteStore = RemoteBanStore(fs, tmp.path);
      final bans = BanList(FsTextStore(fs, tmp.path), now: () => wall);
      final core = CoreNet(
        QueryEnv(catalog: cat, net: net, clock: clock),
        bans: bans,
        remoteBanStore: remoteStore,
        feedUrl: () => feedBase,
        wallNow: () => wall,
      );

      expect(await core.refreshRemoteBanlist(force: true), isTrue);
      expect(bans.remoteCount, 1);
      expect(remoteStore.load(), populatedTsv);

      // Strike 1: unexpected 0-row upload keeps existing in-memory and on-disk bans intact.
      serveEmpty = true;
      expect(await core.refreshRemoteBanlist(force: true), isFalse);
      expect(bans.remoteCount, 1);
      expect(bans.isBanned('8.8.4.101', 27015, game: 'counterstrike16'), isTrue);
      expect(remoteStore.load(), populatedTsv);

      // Recovery resets the streak so a later single 0-row fetch still does not wipe.
      serveEmpty = false;
      expect(await core.refreshRemoteBanlist(force: true), isFalse);
      expect(bans.remoteCount, 1);

      // Strike 1 again: still preserved.
      serveEmpty = true;
      expect(await core.refreshRemoteBanlist(force: true), isFalse);
      expect(bans.remoteCount, 1);
      expect(remoteStore.load(), populatedTsv);

      // Strike 2 consecutive: now wipes cleanly.
      expect(await core.refreshRemoteBanlist(force: true), isTrue);
      expect(bans.remoteCount, 0);
      expect(bans.isBanned('8.8.4.101', 27015, game: 'counterstrike16'), isFalse);
      expect(remoteStore.load(), emptyTsv);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });
}
