// 05 L2 to L15, L23, L29: filters, sort and counts over real Internet lists (recorded live,
// fixtures/real_rows.json: Quake 3, Half-Life (Steam), UT99, BF1942, CoD4, CS2). The oracle below is written from the
// spec text on the records, not from the app's filter code.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

final Map<String, List<ServerRecord>> real = () {
  final j = jsonDecode(File('test/fixtures/real_rows.json').readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final e in j.entries)
      catalog.byKey(e.key)!.name: [for (final r in e.value as List) recordFromJson(r)!],
  };
}();

String strip(String s) {
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (s[i] == '^' && i + 1 < s.length && s[i + 1] != '^' && s.codeUnitAt(i + 1) > 0x20) {
      i++;
      continue;
    }
    b.write(s[i]);
  }
  return b.toString();
}

/// 02 rule 37a: a doubled code (`^^11`) is cleaned once more: the shown name.
String plainName(String s) => s.contains('^^') ? strip(strip(s)) : strip(s);

/// L7: the server's own bot count (A2S of a Steam app, WON details) makes humans count; else every player counts.
bool certain(ServerRecord f) => f.bots > 0 && f.bots <= f.players && (f.botsByServer || f.appId > 0);

bool oracle(ServerRecord f, Map<String, Object> s) {
  final name = s['name'] as String, map = s['map'] as String, version = s['version'] as String, mode = s['mode'] as String;
  final lat = s['latency'] as int;
  if (name.isNotEmpty && !plainName(f.name).toLowerCase().contains(name.toLowerCase())) return false;
  if (map.isNotEmpty && !f.map.toLowerCase().contains(map.toLowerCase())) return false;
  if (lat > 0 && (f.pingMs <= 0 || f.pingMs > lat)) return false;
  final current = f.bots > f.players ? f.players + f.bots : f.players;
  if (s['notFull'] == true && f.max > 0 && current >= f.max) return false;
  final humans = certain(f) ? f.players - f.bots : current;
  if (s['hasPlayers'] == true && humans <= 0) return false;
  if (s['noPassword'] == true && f.password) return false;
  if (s['dead'] == true && f.pingMs <= 0) return false;
  if (version.isNotEmpty && f.version.toLowerCase() != version.toLowerCase()) return false;
  if (mode.isNotEmpty && f.mode.toLowerCase() != mode.toLowerCase()) return false;
  return true;
}

void main() {
  for (final game in real.keys) {
    test('$game: every filter alone and in pairs gives the rows the spec gives, the count line counts them', () async {
      final m = model(net: FakeNet(internet: {game: real[game]!}))..setFilters(fake: false);
      m.chooseGame(game);
      await Future<void>.delayed(Duration.zero);
      final recs = real[game]!;
      expect(m.view.length, recs.length);
      final some = recs.firstWhere((f) => strip(f.name).length > 6);
      final word = strip(some.name).substring(2, 6);
      final mapPart = recs.firstWhere((f) => f.map.length > 3).map.substring(1, 4).toUpperCase();
      final ver = recs.map((f) => f.version).firstWhere((v) => v.isNotEmpty, orElse: () => '');
      final mode = recs.map((f) => f.mode).firstWhere((v) => v.isNotEmpty, orElse: () => '');
      final one = <Map<String, Object>>[
        {'name': word.toUpperCase()},
        {'map': mapPart},
        {'latency': 50},
        {'latency': 100},
        {'notFull': true},
        {'hasPlayers': true},
        {'noPassword': true},
        {'dead': true},
        if (ver.isNotEmpty) {'version': ver.toUpperCase()},
        if (mode.isNotEmpty) {'mode': mode.toLowerCase()},
      ];
      final sets = [
        ...one,
        for (var i = 0; i < one.length; i++)
          for (var k = i + 1; k < one.length; k++) {...one[i], ...one[k]},
      ];
      for (final s0 in sets) {
        final s = <String, Object>{
          'name': '', 'map': '', 'version': '', 'mode': '', 'latency': 0, 'notFull': false, 'hasPlayers': false, 'noPassword': false, 'dead': false,
          ...s0,
        };
        m.setFilters(
            name: s['name'] as String,
            map: s['map'] as String,
            version: s['version'] as String,
            mode: s['mode'] as String,
            latency: s['latency'] as int,
            notFull: s['notFull'] as bool,
            minPlayers: s['hasPlayers'] == true ? 1 : null,
            clearMinPlayers: s['hasPlayers'] != true,
            noPassword: s['noPassword'] as bool,
            dead: s['dead'] as bool);
        final want = {for (final f in recs) if (oracle(f, s)) '${f.host}:${f.port}'};
        final got = {for (final r in m.view) '${r.rec.host}:${r.rec.port}'};
        expect(got, want, reason: '$game $s0');
        expect(m.counts.$1, want.length, reason: 'count line $s0');
        expect(m.countLine.$1, startsWith('${want.length} server'), reason: 'count text $s0');
      }
      m.resetFilters();
      m.setFilters(dead: false, fake: false);
      // L29: the pill counts every row of the list, filters not applied
      m.setFilters(minPlayers: 1);
      expect(m.countOf(game), countPill(recs.length, 0));
    });

    test('$game: every column sorts both ways, ties keep the arrival order', () async {
      final m = model(net: FakeNet(internet: {game: real[game]!}))..setFilters(fake: false);
      m.chooseGame(game);
      await Future<void>.delayed(Duration.zero);
      for (final col in ['servers', 'mode', 'game', 'players', 'map', 'latency', 'version', 'ip']) {
        for (final asc in [true, false]) {
          while (m.sortColumn != col || m.sortAsc != asc) {
            m.sortBy(col);
          }
          final v = m.view;
          expect(v.length, real[game]!.length);
          // L15a: text columns with umlauts and accents as their base letter; the fold
          // itself is tested in the core (`sortFold`)
          Comparable<Object> key(ListRow r) => switch (col) {
                'servers' => sortFold(plainName(r.rec.name)),
                'mode' => sortFold(r.rec.mode),
                'map' => sortFold(r.rec.map),
                'version' => sortFold(r.rec.version),
                'latency' => r.rec.pingMs,
                'players' => r.rec.bots > r.rec.players ? r.rec.players + r.rec.bots : r.rec.players,
                'ip' => ipKey(r.row),
                _ => '',
              };
          for (var i = 1; i < v.length; i++) {
            if (col == 'game') continue;
            if (col == 'players') {
              final a = v[i - 1], b = v[i];
              final oa = serverOccupancy(a.rec), ob = serverOccupancy(b.rec);
              final hc = oa.humans.compareTo(ob.humans);
              final tc = oa.total.compareTo(ob.total);
              final c = hc != 0 ? hc : tc;
              expect(asc ? c <= 0 : c >= 0, isTrue, reason: '$col asc=$asc at $i: (${oa.humans},${oa.total}) / (${ob.humans},${ob.total})');
              if (c == 0) {
                final ra = a.row.ping >= 0 ? 0 : (a.row.online ? 2 : 1);
                final rb = b.row.ping >= 0 ? 0 : (b.row.online ? 2 : 1);
                final pc = ra != rb ? ra - rb : (ra == 0 ? a.row.ping - b.row.ping : 0);
                expect(pc <= 0, isTrue, reason: 'tie latency players asc=$asc at $i');
                if (pc == 0) expect(a.no < b.no, isTrue, reason: 'tie order players asc=$asc at $i');
              }
              continue;
            }
            final c = col == 'servers' || col == 'map'
                ? compareNatural(key(v[i - 1]) as String, key(v[i]) as String)
                : Comparable.compare(key(v[i - 1]), key(v[i]));
            expect(asc ? c <= 0 : c >= 0, isTrue, reason: '$col asc=$asc at $i: ${key(v[i - 1])} / ${key(v[i])}');
            if (c == 0) {
              expect(v[i - 1].no < v[i].no, isTrue, reason: 'tie order $col asc=$asc at $i');
            }
          }
        }
      }
    });
  }
}
