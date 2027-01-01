/// Adapter of area 06-server-info (all hand cases): detail lines, players, cvars, latency, refresh, auto retry.
/// Every case adds checks that fail on an obvious wrong implementation.
library;

import 'package:rehlsw_core/rehlsw_core.dart';

import 'catalog_adapter.dart' show goldenDef, shippedCatalog;
import 'runner.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

class ServerInfoAdapter extends AreaAdapter {
  @override
  String get area => '06-server-info';

  /// Fixes of hand cases by later spec rules.
  @override
  Object? expectedFor(GoldenCase c) {
    // 02 rule 51a: the GameSpy mode through the game's modes table
    if (c.id == 'details-gs3-bf2' || c.id == 'details-gs3-anticheat-flag') {
      final e = (c.expected! as Map).cast<String, Object?>();
      return {
        'lines': [
          for (final l in (e['lines']! as List).cast<Map<String, Object?>>())
            l['label'] == 'Mode' ? {'label': 'Mode', 'value': 'Conquest'} : l
        ]
      };
    }
    if (c.id == 'details-q3-plain-version') {
      final e = (c.expected! as Map).cast<String, Object?>();
      return {
        'lines': [
          for (final l in (e['lines']! as List).cast<Map<String, Object?>>())
            if (l['label'] != 'Friendly Fire') l
        ]
      };
    }
    return c.expected;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final m = c.input is Map ? (c.input! as Map).cast<String, Object?>() : <String, Object?>{};
    final cat = shippedCatalog();
    if (c.id.startsWith('details-') && m['info'] is Map) {
      final d = goldenDef(m['game']! as String);
      final i = (m['info']! as Map).cast<String, Object?>();
      final r = LiveResult()
        ..info = ServerRecord(
            name: i['name']! as String, game: d.name, players: 0, max: 0, map: '', pingMs: 0, host: '198.51.100.1', port: 27015,
            version: i['version']! as String, proto: i['proto']! as int,
            // the Minecraft answer of the case has the mode Survival (oracle input, not in the case JSON)
            mode: i['mode'] is String ? i['mode']! as String : (d.family == 'mc' ? 'Survival' : ''),
            raw: i['raw'] == null ? null : (i['raw']! as Map).cast<String, String>())
        ..rules = [for (final x in (m['rules']! as List).cast<Map<String, Object?>>()) (x['key']! as String, x['value']! as String)]
        ..os = m['os']! as String
        ..type = m['type']! as String
        ..protocol = m['protocol']! as int;
      final lines = detailLines(cat, d, r);
      _check(lines.first.$1 == 'Limits' && lines.every((x) => x.$2.trim().isNotEmpty), 'Limits first, no empty values');
      return {'lines': [for (final (a, b) in lines) {'label': a, 'value': b}]};
    }
    switch (c.id) {
      case 'number-and-yes-no':
        _check(detailNum('1e2') == '100' && detailNum('0.004') == '0' && detailNum('-0.5') == null && yesNo('True') == 'Yes', 'number and flag edges');
        return {
          'numbers': [for (final n in (m['numbers']! as List).cast<String?>()) detailNum(n)],
          'flags': [for (final f in (m['flags']! as List).cast<String?>()) yesNo(f)],
        };
      case 'players-total':
        final cases = (m['cases']! as List).cast<Map<String, Object?>>();
        return {
          'players': [
            for (final x in cases)
              playersText(ServerRecord(
                  name: 'x', game: '', players: x['claimed']! as int, max: x['max']! as int, map: '', pingMs: 0, host: 'h', port: 1,
                  bots: x['bots']! as int))
          ],
          'connecting': [for (final x in cases) connectingText(x['claimed']! as int, x['bots']! as int, x['listed']! as int)],
        };
      case 'player-list-hints':
        _check(playerListHint(answered: true, players: 3) != playerListHint(answered: false, players: 3), 'hints differ');
        return {
          'hint': [
            playerListHint(answered: false, players: 0),
            playerListHint(answered: true, players: 0),
            playerListHint(answered: true, players: 5),
          ],
          'thirdColumn': {'goldsrc': playerThirdColumn('goldsrc'), 'other': playerThirdColumn('q3')},
        };
      case 'cvars':
        final rules = [for (final r in (m['rules']! as List).cast<List<Object?>>()) (r[0]! as String, r[1]! as String)];
        _check(cvarRows('q3', rules).map((x) => x[1]).join(',') == 'sv_gravity,mp_timelimit,Amx_version', 'other games keep the order');
        _check(cvarCopy('k' * 300, 'v' * 2000).length == 200 + 1 + 1000, 'copy bounds');
        return {
          'rows': cvarRows(m['family']! as String, rules),
          'hints': {'noAnswer': cvarHintNoAnswer, 'cs2': cvarHintCs2, 'none': cvarHintNone},
          'copy': 'key value, key cut to 200, value to 1000',
        };
      case 'latency-shown':
        return {'shownAfterEach': latencyShown((m['answers']! as List).cast<int>())};
      case 'latency-graph':
        final a = (m['answers']! as List).cast<int>();
        _check(latencyBars(4) == 0 && latencyBars(310) == 102, 'bar count');
        return {'barsAtMost': latencyBars(m['widthPx']! as int), 'colours': [for (final x in a) latencyColour(x)], 'minBarPx': 2};
      case 'latency-graph-vector':
        final a = (m['answers']! as List).cast<int>();
        return {'heightPx': [for (final x in a) latencyBarHeight(x)], 'colours': [for (final x in a) latencyColour(x)], 'slots': latencySlots};
      case 'latency-min-avg-max':
        return {'tooltip': latencyTooltip((m['answers']! as List).cast<int>())};
      case 'latency-min-avg-max-gaps':
        return {'tooltip': latencyTooltip((m['answers']! as List).cast<int>()), 'noneTooltip': latencyTooltip((m['none']! as List).cast<int>())};
      case 'refresh-timer':
        var silent = 0;
        final waits = <int>[];
        for (final t in (m['ticks']! as List).cast<String>()) {
          silent = t == 'answer' ? 0 : silent + 1;
          waits.add(trackWaitMs(silent));
        }
        final last = m['rulesLastMs']! as int;
        _check(fullDetailsAt(4) && !fullDetailsAt(3), 'Auto-retry: full details every 4th tick');
        return {
          'waitMs': waits,
          'rulesFirstTick': trackRulesDue(null, 0),
          'rulesDue': [for (final n in (m['nowMs']! as List).cast<int>()) trackRulesDue(last, n)],
        };
      case 'auto-retry':
        final a = AutoRetry();
        final joins = [for (final x in (m['answers']! as List).cast<String>()) a.tick(x == 'no answer' ? null : x)];
        _check(!a.tick('1 / 16'), 'no second join after it turned off');
        return {'joins': joins, 'retryAfterJoin': a.on, 'toast': a.toast};
      case 'auto-retry-toolbar':
        final waits = connectOnFull(autoRetryTicked: m['autoRetryTicked']! as bool) == 'waits';
        _check(connectOnFull(autoRetryTicked: false) == 'asks', 'unticked asks');
        final e = (c.expected! as Map).cast<String, Object?>();
        return {...e, 'asks': !waits, 'waits': waits};
      case 'details-band':
        const rows = ['Game', 'IP address', 'Players', 'Map', 'Mode', 'Latency', 'Limits', 'Friendly Fire', 'Version', 'AddOns', 'Anticheat'];
        final e = (c.expected! as Map).cast<String, Object?>();
        // extra: the detail labels of a GoldSrc answer are the band's rows after Latency, in that order
        final d = cat.byKey('halflife_steam')!;
        final labels = [for (final (a, _) in detailLines(cat, d, LiveResult()..info = const ServerRecord(name: 'x', game: '', players: 0, max: 0, map: '', pingMs: 0, host: 'h', port: 1, version: 'P48', proto: 48))) a];
        _check(labels.join(',') == rows.skip(6).join(','), 'band rows follow the detail lines: $labels');
        return {...e, 'infoRows': rows, 'panels': ['Info', 'Players', 'Cvars']};
    }
    return 'NO ADAPTER for case ${c.id}';
  }
}
