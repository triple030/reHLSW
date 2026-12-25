// 05 L27: the cache file is never larger than the reader takes, so a big scan is not dropped whole at the next start.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const String _q3 = 'Quake 3 Arena';
const String _hl = 'Half-Life (Steam)';
const _path = '/user/servers.cache.json';

List<ServerRecord> _rows(String game, String tag, int n) => [for (var i = 0; i < n; i++) rec('$tag $i', '198.51.100.${1 + i % 200}', 27960 + i ~/ 200, game: game)];

void main() {
  test('05 L27 cache bytes never pass the read limit and keep the newest list whole', () {
    addTearDown(() => ServersModel.cacheFileMax = 64 << 20);
    final lists = [
      (_q3, DateTime.utc(2026, 6, 2).toIso8601String(), 0, _rows(_q3, 'A', 50)),
      (_hl, DateTime.utc(2026, 6, 1).toIso8601String(), 0, _rows(_hl, 'B', 4000)),
    ];
    final whole = ServersModel.cacheBytes(lists).length;
    ServersModel.cacheFileMax = 20000;
    expect(whole, greaterThan(20000));
    final cut = Uint8List.fromList(ServersModel.cacheBytes(lists));
    expect(cut.length, lessThanOrEqualTo(20000));
    // a model reads the cut file: both lists whole json, the first one complete
    final fs = plat.MemFs()..files[_path] = cut;
    final settings = plat.Settings()
      ..set('srv.tab', '0')
      ..set('srv.game.0', _q3)
      ..setBool('srv.hideDead', false);
    final m = model(fs: fs, settings: settings);
    addTearDown(m.dispose);
    expect(m.internetList?.rows.length, 50);
  });

  test('05 L27 a model over the limit writes a file it reads again and says so once', () async {
    final big = plat.MemFs()..files[_path] = Uint8List.fromList(ServersModel.cacheBytes([(_q3, DateTime.utc(2026, 6, 2).toIso8601String(), 0, _rows(_q3, 'A', 3000))]));
    final lines = <String>[];
    BoundLog.sink = lines.add;
    addTearDown(() {
      BoundLog.sink = null;
      ServersModel.cacheFileMax = 64 << 20;
    });
    final settings = plat.Settings()
      ..set('srv.tab', '0')
      ..set('srv.game.0', _q3)
      ..setBool('srv.hideDead', false);
    final m = model(fs: big, settings: settings);
    addTearDown(m.dispose);
    expect(m.internetList?.rows.length, 3000);
    ServersModel.cacheFileMax = 100000;
    m.saveCache();
    m.flushCache();
    final written = big.read(_path)!;
    expect(written.length, lessThanOrEqualTo(100000));
    expect(lines.where((l) => l.contains('servers.cache.json')), hasLength(1));
    final again = model(fs: big, settings: settings);
    addTearDown(again.dispose);
    final n = again.internetList?.rows.length ?? 0;
    expect(n, greaterThan(100));
    expect(n, lessThan(3000));
    expect(big.files.keys.where((k) => k.endsWith('.bad')), isEmpty);
  });

  test('in-memory Internet lists enforce LRU cap while keeping selected and scanning games', () async {
    final games = catalog.games.where(isListedGame).take(ServersModel.maxCachedGameLists + 6).toList();
    expect(games.length, ServersModel.maxCachedGameLists + 6);
    final scanGate = Completer<void>();
    final holdingGame = games[1].name;
    final net = _HoldingScanNet(
      internet: <String, List<ServerRecord>>{
        for (var i = 0; i < games.length; i++)
          games[i].name: <ServerRecord>[rec('S$i', '198.51.100.${1 + i % 200}', 27960 + i, game: games[i].name)],
      },
      holdGame: holdingGame,
      gate: scanGate,
    );
    final m = model(net: net);
    addTearDown(m.dispose);

    // Populate first 24 games; game[1] stays scanning until scanGate completes.
    for (var i = 0; i < ServersModel.maxCachedGameLists; i++) {
      final name = games[i].name;
      m.chooseGame(name);
      if (name != holdingGame) {
        await m.refreshAll();
      } else {
        await Future<void>.delayed(Duration.zero);
      }
    }
    expect(m.cachedGameListCount, ServersModel.maxCachedGameLists);
    expect(m.hasCachedGameList(holdingGame), isTrue);

    // Touch games[0] so games[2] becomes the oldest idle unselected entry.
    m.chooseGame(games[0].name);
    await Future<void>.delayed(Duration.zero);

    // Load 2 more games past the cap: games[0] (recently used), holdingGame (scanning),
    // and the currently selected game must stay while oldest idle entries are evicted.
    for (var i = ServersModel.maxCachedGameLists; i < ServersModel.maxCachedGameLists + 2; i++) {
      m.chooseGame(games[i].name);
      await m.refreshAll();
    }
    expect(m.cachedGameListCount, ServersModel.maxCachedGameLists);
    expect(m.hasCachedGameList(games[0].name), isTrue);
    expect(m.hasCachedGameList(holdingGame), isTrue);
    expect(m.hasCachedGameList(games[ServersModel.maxCachedGameLists + 1].name), isTrue);
    expect(m.hasCachedGameList(games[2].name), isFalse);
    expect(m.hasCachedGameList(games[3].name), isFalse);

    scanGate.complete();
    await Future<void>.delayed(Duration.zero);
  });
}

class _HoldingScanNet extends FakeNet {
  _HoldingScanNet({super.internet, required this.holdGame, required this.gate});

  final String holdGame;
  final Completer<void> gate;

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
    if (d.name == holdGame) {
      await gate.future;
    }
    return super.scan(
      d,
      status: status,
      progress: progress,
      off: off,
      listed: listed,
      found: found,
      sources: sources,
      dropFakes: dropFakes,
      cancelled: cancelled,
    );
  }
}
