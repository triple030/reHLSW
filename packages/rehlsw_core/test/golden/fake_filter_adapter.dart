/// Adapter of area 04-fake-filter: list rules, mirrors, items, curated lists, backend lists, ban list and observer (simulated clock).
library;

import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'runner.dart';

FakeItem _item(Map<String, Object?> j) => FakeItem(j['host']! as String, j['port']! as int, j['name']! as String, j['players']! as int,
    j['max']! as int, j['bots']! as int, j['goldsrc']! as bool, j['noEngine']! as bool);
FakeItem _it(String host, int port, String name, int players, int max, {int bots = 0, bool gold = false}) =>
    FakeItem(host, port, name, players, max, bots, gold, false);

Endpoint _ep(String s) {
  final i = s.lastIndexOf(':');
  return Endpoint(s.substring(0, i), int.parse(s.substring(i + 1)));
}

final DateTime _t0 = DateTime.utc(2026, 11, 20, 12);

ObsInfo _info(String n, String m, {int p = 20, int max = 32, String type = 'd', int bots = 0, bool old = false, String self = ''}) =>
    ObsInfo(n, m, p, max, bots, type, 48, old: old, self: self);

Look _look(String ip, int port, String? ban, bool clean, int answers, int rules, int listed, {ObsInfo? last, Roster? roster}) =>
    Look(ip, port, ban, 'e', clean, answers, rules, listed, last: last, players: roster);
Look _mirror(String ip, int port) => _look(ip, port, mirrorBan, false, 3, 0, 0);

class FakeFilterAdapter extends AreaAdapter {
  @override
  String get area => '04-fake-filter';

  late final Blacklists _sampleApp240 = Blacklists([parseBlacklist('"addr" "46.174.50.174:27015"\n', 'sample (CS:Source)', 240)]);

  @override
  Future<Object?> run(GoldenCase c) async {
    final m = c.input is Map ? (c.input! as Map).cast<String, Object?>() : <String, Object?>{};
    if (m['items'] is List) {
      final items = [for (final j in (m['items']! as List).cast<Map<String, Object?>>()) _item(j)];
      // F1a: the oracle had no sample; every address here counts as sampled a farm (F1 and F2 by count)
      final farms = FarmNotes();
      for (final it in items) {
        farms.set(it.host, 'sample: case');
      }
      return {'reasons': judgeFakes(items, farms: farms)};
    }
    switch (c.id) {
      case 'mirror-two-changes':
        final notes = MirrorNotes(FakeClock());
        final h = m['host']! as String, p = m['port']! as int;
        final a = (m['answers']! as List).cast<Map<String, Object?>>();
        notes.note(h, p, a[0]['name']! as String, a[0]['map']! as String);
        notes.note(h, p, a[1]['name']! as String, a[1]['map']! as String);
        final after2 = notes.mirrors(h, p);
        notes.note(h, p, a[2]['name']! as String, a[2]['map']! as String);
        return {
          'mirrorAfter2': after2,
          'mirrorAfter3': notes.mirrors(h, p),
          'reason': judgeFakes([_it(h, p, 'x', 10, 32, gold: true)], mirrors: notes)[0],
        };
      case 'mirror-one-side':
        final notes = MirrorNotes(FakeClock());
        bool side(Map<String, Object?> s) {
          final h = s['host']! as String, p = s['port']! as int;
          for (final x in (s['answers']! as List).cast<String>()) {
            final i = x.lastIndexOf('/');
            notes.note(h, p, x.substring(0, i), x.substring(i + 1));
          }
          return notes.mirrors(h, p);
        }

        return {
          'mapChangesMirror': side((m['mapChanges']! as Map).cast<String, Object?>()),
          'nameChangesMirror': side((m['nameChanges']! as Map).cast<String, Object?>()),
        };
      case 'mirror-recheck-and-bad-input':
        final notes = MirrorNotes(FakeClock());
        final r = (m['recheckMark']! as Map).cast<String, Object?>();
        notes.markMirror(r['host']! as String, r['port']! as int, r['name']! as String, r['map']! as String);
        for (final (n, mp) in [('x', 'y'), ('z', 'w'), ('a', 'b')]) {
          notes.note('203.0.113.11', 0, n, mp);
        }
        for (final mp in ['m1', 'm2', 'm3']) {
          notes.note('203.0.113.12', 27015, '', mp);
        }
        return {
          'marked': notes.mirrors(r['host']! as String, r['port']! as int),
          'port0': notes.mirrors('203.0.113.11', 0),
          'emptyName': notes.mirrors('203.0.113.12', 27015),
        };
      case 'p1-player-count':
        return {
          'notBelievable': [
            for (final p in (m['pairs']! as List).cast<Map<String, Object?>>()) playersNotBelievable(p['claimed']! as int, p['listed']! as int)
          ]
        };
      case 'item-of-answer':
        return {
          'items': [
            for (final a in (m['answers']! as List).cast<Map<String, Object?>>())
              fakeItemOf(ServerRecord(
                name: a['name']! as String, game: a['game']! as String, players: a['players']! as int, max: a['max']! as int,
                map: 'de_dust2', pingMs: 0, host: '198.51.100.60', port: 27015, folder: 'cstrike', proto: a['proto']! as int,
                appId: a['appId']! as int, version: a['version']! as String, bots: a['bots']! as int,
              )).toJson()
          ]
        };
      case 'item-of-row':
        return {
          'items': [
            for (final r in (m['rows']! as List).cast<Map<String, Object?>>())
              fakeItemOfRow(
                host: '198.51.100.61', port: 27015, name: r['name']! as String, game: r['game']! as String,
                players: r['players']! as String, proto: r['proto']! as int, version: r['version']! as String,
              ).toJson()
          ]
        };
      case 'doom-lists-no-farm-rule':
        return {'skipFarm': [for (final g in (m['games']! as List).cast<String>()) isDoomList(g)]};
      case 'window-hide-fake':
        final rows = <(bool, bool)>[
          for (var i = 0; i < (m['fakeRowsMatchingFilter']! as int); i++) (true, true),
          for (var i = 0; i < (m['fakeRowsNotMatchingFilter']! as int); i++) (true, false),
          for (var i = 0; i < (m['realRowsMatchingFilter']! as int); i++) (false, true),
        ];
        while (rows.length < (m['rows']! as int)) {
          rows.add((false, false));
        }
        final left = m['leftOutByScan']! as int;
        final v = fakeView(rows, leftOut: left);
        final b = fakeView(rows, leftOut: left, backendLists: true, hideSetting: false);
        return {
          'shownRows': v.shown,
          'fakeCount': v.fakeCount,
          'boxVisible': v.boxVisible,
          'withBackendLists': {'boxVisible': b.boxVisible, 'fakesHidden': b.fakesHidden},
        };
      case 'window-untick-hide-fake':
        final left = m['leftOutByScan']! as int;
        final again = hideFakeUntickRescans(left);
        return {'newScan': again, 'leftOutAfter': again ? 0 : left};
      case 'hidden-servers-report':
        final (w, t) = hiddenReport(m['fakeCount']! as int, (m['cachedList']! as bool) ? null : const [], 'Counter-Strike');
        return {'window': w, 'text': t};
      case 'i2-real-servers-stay':
        const h = '198.51.100.99';
        final sets = <List<FakeItem>>[
          [_it(h, 27017, 'Real public', 31, 32, gold: true)],
          [_it(h, 27016, 'Reserved slots', 36, 32)],
          [_it(h, 27020, 'DomTVInet HLTV Server', 0, 255, gold: true)],
          [_it(h, 27018, 'Source server', 40, 64)],
          [for (var i = 0; i < 19; i++) _it(h, 27015 + i, 'Copied Name', 0, 32)],
          [for (var i = 0; i < 60; i++) _it(h, 27015 + i, 'Server $i', 3, 32)],
          [_it(h, 27015, 'Dummy Server', 0, 32)],
        ];
        return {'reasons': [for (final s in sets) judgeFakes(s).firstWhere((x) => x != null, orElse: () => null)]};
      case 'blacklist-parse':
        final s = parseBlacklist(m['text']! as String, 'test', 240);
        return {
          'entries': s.length,
          'ports': s.eps.toList()..sort(),
          'ips': s.ips.toList()..sort(),
          'nets': s.nets.toList()..sort(),
          'listed': [for (final p in (m['probes']! as List).cast<Map<String, Object?>>()) s.has(p['ip']! as String, p['port']! as int)],
        };
      case 'blacklist-app-of-key':
        return {
          'apps': [for (final k in (m['keys']! as List).cast<String>()) appOfKey(k)],
          'covers': {'app240': _sampleApp240.covers(240), 'app10': _sampleApp240.covers(10), 'app2400': _sampleApp240.covers(2400)},
        };
      case 'blacklist-shipped':
        final empty = Blacklists.fromTexts(const {});
        return {'knownCount': knownBlacklists.length, 'setsCount': empty.sets.length};
      case 'blacklist-limits':
        final big = List.filled(10, '"addr" "9.9.9.9:1"\n').join();
        return {
          'overLongEntries': parseBlacklist('${' ' * (blacklistMaxText + 1)}$big', 'x', 1).eps.length,
          'normalEntries': parseBlacklist(big, 'x', 1).eps.length,
        };
      case 'banlist-hand-line':
        return {
          'parsed': [
            for (final l in (m['lines']! as List).cast<String>())
              () {
                final (ok, key, reason) = parseBanLine(l);
                return {'entry': ok, 'key': key, 'reason': reason};
              }()
          ]
        };
      case 'banlist-allow-wins':
        final st = MemoryTextStore()
          ..files['banlist-manual.txt'] = m['manual']! as String
          ..files['banlist-allow.txt'] = m['allow']! as String
          ..files['banlist.tsv'] = '# reHLSW ban list v1\n203.0.113.9\t27015\tmirror\t2026-11-20T00:00:00.0000000Z\t2026-11-20T00:00:00.0000000Z\tx\n';
        final b = BanList(st);
        final probes = [for (final p in (m['probes']! as List).cast<String>()) _ep(p)];
        return {
          'banned': [for (final p in probes) b.isBanned(p.host, p.port)],
          'why': [for (final p in probes) b.why(p.host, p.port)],
        };
      case 'banlist-whole-ip':
        final now = DateTime.utc(2026, 11, 27);
        final b = BanList(null, now: () => now);
        b.record(_mirror('203.0.113.50', 1), now);
        b.record(_mirror('203.0.113.50', 2), now);
        final after2 = b.isBanned('203.0.113.50', 3);
        b.record(_mirror('203.0.113.50', 3), now);
        final after3 = b.isBanned('203.0.113.50', 4);
        final c2 = BanList(null, now: () => now);
        c2.record(_look('203.0.113.51', 9, null, true, 3, 40, 20), now);
        for (var p = 1; p <= 3; p++) {
          c2.record(_mirror('203.0.113.51', p), now);
        }
        return {
          'port3BannedAfterTwo': after2,
          'port4BannedAfterThree': after3,
          'cleanIp': {'port1': c2.isBanned('203.0.113.51', 1), 'port9': c2.isBanned('203.0.113.51', 9), 'port4': c2.isBanned('203.0.113.51', 4)},
        };
      case 'banlist-lifetimes':
        final now = DateTime.utc(2026, 11, 27, 12);
        final b = BanList(null, now: () => now);
        final newA = b.record(_mirror('203.0.113.60', 27015), now.subtract(const Duration(days: 8)));
        final newB = b.record(_mirror('203.0.113.61', 27015), now.subtract(const Duration(days: 3)));
        final s1 = {'autoA': b.isAuto('203.0.113.60', 27015), 'dueA': b.due('203.0.113.60', 27015), 'dueB': b.due('203.0.113.61', 27015)};
        final again = b.record(_mirror('203.0.113.60', 27015), now);
        final s2 = {'recordAgainIsNew': again, 'dueA': b.due('203.0.113.60', 27015), 'counts': _counts(b)};
        final lift = b.record(_look('203.0.113.61', 27015, null, true, 3, 12, 5), now);
        final s3 = {
          'recordCleanIsNew': lift, 'bBanned': b.isBanned('203.0.113.61', 27015), 'aBanned': b.isBanned('203.0.113.60', 27015),
          'counts': _counts(b),
        };
        final st = MemoryTextStore();
        final d = BanList(st, now: () => now);
        d.record(_mirror('203.0.113.62', 27015), now);
        d.record(_mirror('203.0.113.63', 27015), now.subtract(const Duration(days: 31)));
        d.record(_mirror('203.0.113.64', 27015), now.subtract(const Duration(days: 29)));
        d.save();
        final r = BanList(st, now: () => now);
        Map<String, Object?> state() => {
              'fresh': r.isBanned('203.0.113.62', 27015),
              'days31': r.isBanned('203.0.113.63', 27015),
              'days29': r.isBanned('203.0.113.64', 27015),
            };
        final before = state();
        r.prune(now);
        return {
          'recordedNew': [newA, newB], 'afterTwo': s1, 'afterProvenAgain': s2, 'afterCleanLook': s3, 'restartBeforePrune': before,
          'afterPrune': state(),
        };
      case 'banlist-clone-bans':
        final now = DateTime.utc(2026, 11, 27);
        final b = BanList(null, now: () => now);
        final added = [for (var p = 1; p <= 4; p++) b.record(_look('203.0.113.70', p, cloneBan, false, 1, -1, 24), now)];
        final s = {'port1': b.isBanned('203.0.113.70', 1), 'port9': b.isBanned('203.0.113.70', 9)};
        b.record(_look('203.0.113.70', 1, null, true, 3, 35, 24), now);
        return {'recordedNew': added, 'afterBans': s, 'port1AfterCleanLook': b.isBanned('203.0.113.70', 1)};
      case 'banlist-unban-allow':
        final now = DateTime.utc(2026, 11, 27);
        final b = BanList(MemoryTextStore(), now: () => now);
        b.record(_mirror('203.0.113.80', 27015), now);
        final before = b.isBanned('203.0.113.80', 27015);
        final unban = b.unban('203.0.113.80', 27015);
        final afterUnban = {
          'banned': b.isBanned('203.0.113.80', 27015),
          'allowed': b.isAllowed('203.0.113.80', 27015),
          'reRecordIsNew': b.record(_mirror('203.0.113.80', 27015), now),
          'allowHasKey': b.allowText.contains('203.0.113.80:27015'),
        };
        final bad = b.saveText(true, m['handText']! as String);
        final afterHand = {'port27016': b.isBanned('203.0.113.81', 27016), 'wholeIp': b.isBanned('203.0.113.82', 1)};
        b.saveText(false, '203.0.113.82 real server\n');
        return {
          'bannedBefore': before, 'unbanned': unban, 'afterUnban': afterUnban, 'badHandLines': bad, 'afterHand': afterHand,
          'wholeIpAfterAllow': b.isBanned('203.0.113.82', 1), 'tooLongResult': b.saveText(true, 'x' * (banMaxText + 1)),
        };
      case 'observer-judge':
        return {
          'results': [
            for (final l in (m['looks']! as List).cast<Map<String, Object?>>())
              () {
                final at = _ep(l['at']! as String);
                final answers = [
                  for (final a in (l['answers']! as List))
                    a == null
                        ? null
                        : () {
                            final x = (a as Map).cast<String, Object?>();
                            return _info(x['name']! as String, x['map']! as String,
                                p: x['players']! as int, max: x['max']! as int, type: x['type']! as String);
                          }()
                ];
                final r = obsJudge(at.host, at.port, answers, l['rules']! as int, l['listed']! as int);
                return {'ban': r.ban, 'clean': r.clean};
              }()
          ]
        };
      case 'observer-suspects':
        return {
          'suspect': [
            for (final r in (m['rows']! as List).cast<Map<String, Object?>>())
              obsSuspect(ServerRecord(
                  name: 'x', game: '', players: r['players']! as int, max: r['max']! as int, map: 'm', pingMs: 0, host: '203.0.113.30',
                  port: 27015, folder: 'cstrike', proto: r['proto']! as int))
          ]
        };
      case 'observer-parsers':
        final full = hex(m['players']! as String), cut = hex(m['playersCut']! as String);
        Map<String, Object?> ro(Uint8List d) {
          final r = obsParsePlayers(d);
          return {'count': r.count, 'minScore': r.minScore, 'minSeconds': r.minSeconds};
        }

        Map<String, Object?>? inf(Uint8List d) {
          final r = obsParseInfo(d);
          return r == null
              ? null
              : {'name': r.name, 'map': r.map, 'players': r.players, 'max': r.max, 'type': r.type, 'proto': r.proto, 'old': r.old, 'self': r.self};
        }

        return {
          'players': ro(full), 'playersCut': ro(cut), 'infoNew': inf(hex(m['infoNew']! as String)),
          'infoOld': inf(hex(m['infoOld']! as String)), 'infoCut': inf(hex(m['infoCut']! as String)),
          'infoHeaderOnly': inf(hex(m['infoHeaderOnly']! as String)),
        };
      case 'observer-full-farm':
        List<(int, ObsInfo?)> rows(Iterable<(int, int)> xs) => [for (final (s, p) in xs) (s, _info('x', 'de_storm', p: p))];
        final sets = [
          rows(List.filled(10, (0, 31))),
          rows(List.filled(6, (0, 31))),
          rows(List.filled(10, (25, 31))),
          rows([for (var i = 0; i < 24; i++) (0, i < 13 ? 26 : 31)]),
          rows(List.filled(24, (0, 12))),
        ];
        final full = _info('x', 'm', p: 31);
        final old = _info('x', 'de_storm', p: 31, old: true, self: '0.0.0.0:27041');
        Look l(int rules, int listed, ObsInfo last, Roster? r) => _look('203.0.113.90', 27041, null, false, 3, rules, listed, last: last, roster: r);
        final proofs = <(Look, int?)>[
          (l(0, 31, full, const Roster(31, 77, 2257)), null),
          (l(-1, -1, old, null), null),
          (l(0, 31, full, const Roster(31, 0, 60)), null),
          (l(140, 31, full, const Roster(31, 77, 2257)), null),
          (l(-1, -1, full, null), null),
          (l(-1, -1, full, null), 0),
          (l(-1, -1, full, null), 28),
          (l(-1, -1, _info('x', 'm', p: 12), null), 0),
          (l(40, -1, full, null), 0),
        ];
        return {
          'pattern': [for (final s in sets) obsFarmPattern(s)],
          'proof': [for (final (lk, st) in proofs) obsFarmProof(lk, steamPlayers: st)],
        };
      case 'observer-roster-clone':
        List<PlayerEntry> roster({int score = 0, int join = 0, String prefix = ''}) => [
              for (var i = 0; i < 24; i++) PlayerEntry('${prefix}gamer_${i}_x', i % 4 == 0 ? 0 : i + score, 600 + i * 30 + join)
            ];
        Seen s(String host, int port, DateTime at, {int bots = 0, String type = 'd', int score = 0, int join = 0, String prefix = ''}) =>
            Seen(host, port, _info('x', 'de_dust2', p: 24, type: type, bots: bots), at, roster(score: score, join: join, prefix: prefix));
        final groups = [
          [s('203.0.113.103', 27015, _t0), s('203.0.113.102', 27016, _t0.add(const Duration(seconds: 20)), join: 20), s('203.0.113.101', 27017, _t0)],
          [s('203.0.113.103', 27015, _t0), s('203.0.113.102', 27015, _t0, score: 5)],
          [s('203.0.113.103', 27015, _t0), s('203.0.113.102', 27015, _t0, join: 300)],
          [s('203.0.113.103', 27015, _t0, bots: 24), s('203.0.113.102', 27015, _t0, bots: 24)],
          [s('203.0.113.103', 27015, _t0, type: 'p'), s('203.0.113.102', 27015, _t0, type: 'p')],
          [s('203.0.113.103', 27015, _t0), s('203.0.113.102', 27015, _t0, prefix: 'other_')],
        ];
        String at(Seen x) => '${x.host}:${x.port}';
        return {
          'groups': [
            for (final g in groups)
              [for (final (keep, clones) in obsCloneGroups(g)) {'keep': at(keep), 'clones': [for (final x in clones) at(x)]}]
          ],
          'generic': [for (final n in (m['names']! as List).cast<String>()) obsGeneric(n)],
        };
      case 'observer-made-up-times':
        final proofs = [
          for (final l in (m['lists']! as List).cast<Map<String, Object?>>())
            obsClockProof([
              for (final (k, secs) in (l['connectedSeconds']! as List).indexed)
                Seen('198.51.100.194', 27791, _info('CS 1.6', 'de_dust2', p: l['claimed']! as int, type: l['type']! as String),
                    _t0.add(Duration(seconds: 60 * k)), [
                  for (final (i, t) in (secs as List).cast<int>().indexed) PlayerEntry('player${(i + 1).toString().padLeft(2, '0')}', i + 1, t)
                ])
            ], steamPlayers: l['steamPlayers'] as int?)
        ];
        return {'proven': [for (final p in proofs) p != null], 'proof': proofs};
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  @override
  Object? expectedFor(GoldenCase c) {
    // False-positive fix: small-IP GoldSrc servers with sv_visiblemaxplayers 33..100 and players <= 32 stay visible.
    if (c.id == 'goldsrc-slots-33') {
      return {'reasons': [null]};
    }
    // False-positive fix: same-name >= 20 on a non-farm host keeps one canonical port (occupied port 27025 at index 10).
    if (c.id == 'same-name-20') {
      return {
        'reasons': [
          for (var i = 0; i < 20; i++) i == 10 ? null : 'same name 20 times on one address, mostly empty',
        ],
      };
    }
    // Tightened threshold: fakeFarmSize lowered from 60 (>60) to 49 (>=50) to catch exact-60-port cloud churn farms.
    if (c.id == 'farm-size-60') {
      return {'reasons': List<String>.filled(60, 'farm: 60 servers on one address')};
    }
    // Canonical clone selection: lowest IP port density -> port 27015 -> lowest ping instead of alphabetical IP string.
    if (c.id == 'observer-roster-clone') {
      return {
        'groups': <List<Object?>>[
          <Object?>[
            {
              'keep': '203.0.113.103:27015',
              'clones': <String>['203.0.113.102:27016', '203.0.113.101:27017'],
            }
          ],
          <Object?>[],
          <Object?>[],
          <Object?>[],
          <Object?>[],
          <Object?>[],
        ],
        'generic': <bool>[true, true, true, false],
      };
    }
    // Hide fake servers is now an instant in-memory toggle without triggering a surprise rescan.
    if (c.id == 'window-untick-hide-fake') {
      return {'newScan': false, 'leftOutAfter': 40};
    }
    // Unlicensed third-party css-dennis.txt blacklist was removed.
    if (c.id == 'blacklist-shipped') {
      return {'knownCount': 0, 'setsCount': 0};
    }
    return c.expected;
  }

  static List<int> _counts(BanList b) {
    final (r, l) = b.takeCounts();
    return [r, l];
  }
}
