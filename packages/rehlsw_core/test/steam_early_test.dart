/// 03 rule 10a: with an own key the API rows are asked while the Web API still lists. A row the fake rules already judge on
/// its own (slots, dummy name) is not asked early: its answer would show and then vanish when the whole list is judged.
/// Nothing is asked twice; the early asks stay in the packet count of a scan without streaming.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const String key = '0123456789ABCDEF0123456789ABCDEF';

Map<String, Object?> row(String addr, {String name = 'Real', int players = 3, int max = 10}) =>
    {'addr': addr, 'gameport': int.parse(addr.split(':')[1]), 'name': name, 'map': 'de_dust2', 'gamedir': 'csgo', 'appid': 730, 'players': players, 'max_players': max};

HttpAnswer page(List<Map<String, Object?>> rows) =>
    HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'response': {'servers': rows}}))));

/// A2S_INFO answer of a Source server of app 730.
List<int> info(String name, int players, int max) => [
      0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17, ...utf8.encode('$name\x00de_dust2\x00csgo\x00Counter-Strike 2\x00'), 0xDA, 0x02, players, max, 0,
      0x64, 0x77, 0, 1, ...utf8.encode('1.0.0.0\x00'),
    ];

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final cs2 = cat.byKey('counterstrike2')!;

  // real servers on their own addresses, one slot fake (40 players on 10 slots) and one that calls itself a dummy
  final rows = [
    for (var i = 1; i <= 6; i++) row('8.8.4.$i:27015'),
    row('8.8.5.1:27015', name: 'Slots', players: 40, max: 10),
    row('8.8.5.2:27015', name: 'This is a dummy server'),
  ];

  var last = (0, 0);
  Future<(InternetResult, FakeNetwork, List<String>)> scan({required bool stream}) async {
    last = (0, 0);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.webAll = (url, _) => url.startsWith(steamApiUrl) ? page(rows) : null;
    for (final r in rows) {
      final a = (r['addr'] as String).split(':');
      net.udpServer(a[0], int.parse(a[1])).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54], [info(r['name'] as String, 3, 10)]);
    }
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final shown = <String>[];
    final r = await clock.run(
        () => InternetLists(env, steamKey: key, steam: SteamApi(env)).list(cs2,
            found: stream ? (f) => shown.add('${f.host}:${f.port}') : null, progress: (a, n) => last = (a, n)),
        limitMs: 3600000);
    return (r, net, shown);
  }

  test('a row the rules judge on its own is not asked early, so it never shows and vanishes', () async {
    final (r, net, shown) = await scan(stream: true);
    final result = r.rows.map((f) => '${f.host}:${f.port}').toSet();
    expect(result, isNot(contains('8.8.5.1:27015')));
    expect(result, isNot(contains('8.8.5.2:27015')));
    // every answer that showed is in the result: nothing vanishes at the end
    expect(shown.where((a) => !result.contains(a)), isEmpty, reason: 'shown, then dropped as fake');
    expect(net.sentTo.where((e) => e.host.startsWith('8.8.5.')), isEmpty, reason: 'a fake API row is never asked');
  });

  test('I2: every real row answers, each address asked as often as without streaming', () async {
    final (a, netA, shown) = await scan(stream: true);
    // the status counts the early asks too (asked, answered)
    expect(last, (6, 6));
    final (b, netB, _) = await scan(stream: false);
    expect(last, (6, 6));
    final real = {for (var i = 1; i <= 6; i++) '8.8.4.$i:27015'};
    expect(a.rows.where((f) => f.pingMs > 0).map((f) => '${f.host}:${f.port}').toSet(), real);
    expect(b.rows.where((f) => f.pingMs > 0).map((f) => '${f.host}:${f.port}').toSet(), real);
    expect(shown.toSet(), real);
    Map<String, int> per(FakeNetwork n) {
      final m = <String, int>{};
      for (final e in n.sentTo.where((e) => e.host.startsWith('8.8.'))) {
        m['$e'] = (m['$e'] ?? 0) + 1;
      }
      return m;
    }

    expect(per(netA), per(netB));
  });

  // 04 F1a meets 10a: a farm-size address whose first rows came on an early page
  group('farm-size addresses with early asks', () {
    final hl = cat.byKey('halflife_steam')!;
    Map<String, Object?> gold(String addr, String name, String dir, int app) =>
        {'addr': addr, 'gameport': int.parse(addr.split(':')[1]), 'name': name, 'map': 'de_dust2', 'gamedir': dir, 'appid': app, 'players': 0, 'max_players': 32};
    List<int> goldInfo(String name, String dir, int app) => [
          0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48, ...utf8.encode('$name\x00de_dust2\x00$dir\x00Half-Life\x00'), app, 0, 0, 32, 0,
          0x64, 0x77, 0, 1, ...utf8.encode('1.1.2.7\x00'),
        ];
    // \appid\10 (asked first): 6 real servers, 2 ports of the farm 9.9.9.9 and 2 of the host 7.7.7.7; \appid\70: 61 more of each
    final first = [
      for (var i = 1; i <= 6; i++) gold('8.8.4.$i:27015', 'Real $i', 'cstrike', 10),
      for (var p = 27100; p < 27102; p++) ...[gold('9.9.9.9:$p', 'Real ${p % 6 + 1}', 'cstrike', 10), gold('7.7.7.7:$p', 'Host $p', 'cstrike', 10)],
    ];
    final second = [
      for (var p = 27102; p < 27163; p++) ...[gold('9.9.9.9:$p', 'Real ${p % 6 + 1}', 'valve', 70), gold('7.7.7.7:$p', 'Host $p', 'valve', 70)],
    ];

    Future<(InternetResult, FakeNetwork, List<String>)> scanHl({required bool stream}) async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.webAll = (url, _) {
        if (!url.startsWith(steamApiUrl)) return null;
        final f = Uri.parse(url).queryParameters['filter'] ?? '';
        if (f.startsWith(r'\appid\10\') || f == r'\appid\10') return page(first);
        if (f.startsWith(r'\appid\70\') || f == r'\appid\70') return page(second);
        // the throttle control (an empty answer is checked against a busy app)
        if (f == r'\appid\730') return page([row('1.2.3.4:27015')]);
        return page(const []);
      };
      for (final r in [...first, ...second]) {
        final a = (r['addr'] as String).split(':');
        net.udpServer(a[0], int.parse(a[1])).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x54],
            [goldInfo(r['name'] as String, r['gamedir'] as String, r['appid'] as int)]);
      }
      final env = QueryEnv(catalog: cat, net: net, clock: clock);
      final shown = <String>[];
      final r = await clock.run(
          () => InternetLists(env, steamKey: key, steam: SteamApi(env)).list(hl, found: stream ? (f) => shown.add('${f.host}:${f.port}') : null),
          limitMs: 3600000);
      return (r, net, shown);
    }

    Map<String, int> per(FakeNetwork n, String host) {
      final m = <String, int>{};
      for (final e in n.sentTo.where((e) => e.host == host)) {
        m['$e'] = (m['$e'] ?? 0) + 1;
      }
      return m;
    }

    test('the early asked ports count in the sample of 8; the farm goes, the host stays whole; nothing asked twice', () async {
      final (r, net, shown) = await scanHl(stream: true);
      final result = {for (final f in r.rows) '${f.host}:${f.port}'};
      final fakes = {for (final e in r.fakeLog) '${e.item.host}:${e.item.port}'};
      expect(per(net, '9.9.9.9').length, 8, reason: 'the sample: 8 ports of the farm address, the 2 early ones among them');
      expect(per(net, '9.9.9.9').keys, containsAll(['9.9.9.9:27100', '9.9.9.9:27101']));
      final once = per(net, '8.8.4.1').values.single;
      expect(per(net, '9.9.9.9').values.toSet(), {once}, reason: 'no farm port asked twice (one probe each)');
      expect(result.where((a) => a.startsWith('9.9.9.9:')), isEmpty);
      expect(fakes.where((a) => a.startsWith('9.9.9.9:')).length, 63);
      expect(result.where((a) => a.startsWith('7.7.7.7:')).length, 63, reason: 'I2: the real host keeps every row');
      expect(per(net, '7.7.7.7').length, 63);
      expect(per(net, '7.7.7.7').values.toSet(), {once}, reason: 'the sample answers are used, not asked again');
      expect(r.rows.where((f) => f.host == '7.7.7.7' && f.pingMs > 0).length, 63);
      // a row shown early vanishes only when a rule proves it fake
      expect(shown.where((a) => !result.contains(a)).every(fakes.contains), isTrue);
      expect(shown, containsAll(['7.7.7.7:27100', '7.7.7.7:27101']));
    });

    test('with and without early asks: the same packets per address and the same rows', () async {
      final (a, netA, _) = await scanHl(stream: true);
      final (b, netB, _) = await scanHl(stream: false);
      // the early ports join the sample in place of spread ones: the same number of ports and packets per address
      for (final h in ['9.9.9.9', '7.7.7.7', '8.8.4.1']) {
        final x = per(netA, h), y = per(netB, h);
        expect([x.length, x.values.fold(0, (s, n) => s + n)], [y.length, y.values.fold(0, (s, n) => s + n)], reason: h);
      }
      expect({for (final f in a.rows) '${f.host}:${f.port}'}, {for (final f in b.rows) '${f.host}:${f.port}'});
    });
  });
}
