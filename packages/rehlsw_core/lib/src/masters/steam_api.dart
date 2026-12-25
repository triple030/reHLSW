/// The Steam Web API server list (03-masters rules 39 to 48): paced, split past the 10000 cap, farm IPs excluded, throttling caught by a control filter.
library;

import 'dart:async';
import 'dart:convert';

import '../catalog/game_def.dart';
import '../common/json_bounded.dart';
import '../query/family.dart';
import '../query/record.dart';
import 'lists.dart';

/// A plain async semaphore.
class Slots {
  Slots(this.n);
  int n;
  final List<Completer<void>> _wait = [];
  Future<void> take() async {
    if (n > 0) {
      n--;
      return;
    }
    final c = Completer<void>();
    _wait.add(c);
    await c.future;
  }

  void give() {
    if (_wait.isNotEmpty) {
      _wait.removeAt(0).complete();
    } else {
      n++;
    }
  }
}

/// Why a fetch stopped (403, brake, budget, a broken answer).
class SteamApiStop implements Exception {
  const SteamApiStop(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

class _Retry implements Exception {
  const _Retry(this.code, {this.retryAfterSec});
  final int? code;
  final int? retryAfterSec;
}

class _Run {
  _Run(this.key, this.make, [this.onPage, this.stopping]);
  final String key;
  final ServerRecord? Function(Object? row) make;
  final void Function(List<ServerRecord> fresh)? onPage;
  final bool Function()? stopping;
  int calls = 0, empty = 0, throttled = 0;
  final Map<String, ServerRecord> seen = {};
}

const int steamCap = 9900, steamPaceMs = 300, steamParallel = 3, steamRounds = 16, steamMaxExcluded = 240, steamBrakeAfter = 8;
const int steamMaxTotalExcluded = 200, steamMaxFilterUrlBytes = 5800;
const int steamBrakeMs = 30 * 60000, steamMaxBytes = 24000000, steamTimeoutMs = 90000, steamControlCacheMs = 60000;
final RegExp _norGameAddrClauseRx = RegExp(r'\\nor\\\d+(?:\\gameaddr\\\d{1,3}(?:\.\d{1,3}){3})+');
final RegExp _gameAddrItemRx = RegExp(r'\\gameaddr\\(\d{1,3}(?:\.\d{1,3}){3})');

/// The rows one fetch keeps (the list targets end at 150,000, 16 X90).
const int steamMaxRows = 200000;
const String steamControl = r'\appid\730';
const String steamApiUrl = 'https://api.steampowered.com/IGameServersService/GetServerList/v1/';
const String _al = 'abcdefghijklmnopqrstuvwxyz0123456789';
const List<String> _leadBools = [
  r'\empty\1', r'\linux\1', r'\secure\1',
];
const List<String> _tailBools = [
  r'\dedicated\1', r'\full\1', r'\noplayers\1', r'\proxy\1', r'\whitelisted\1',
];

/// The API fetcher with its state over fetches: pace, pause, brake, daily budget, farm IPs per filter, complete flags.
class SteamApi {
  SteamApi(this.env, {DateTime Function()? wallNow, this.timeoutMs = steamTimeoutMs, this.maxRows = steamMaxRows})
      : wallNow = wallNow ?? (() => DateTime.now().toUtc());

  /// Maximum rows per fetch: past this cap nothing is added and no further pages are requested.
  final int maxRows;
  final QueryEnv env;

  /// One call at most (rule 46): 90 s, a client 30 s (its scan waits for the API before the masters).
  final int timeoutMs;
  final DateTime Function() wallNow;

  /// Calls allowed per UTC day (the backend sets it); past it the API is not asked. No bound by default (2^53 - 1).
  int dailyBudget = 0x1FFFFFFFFFFFFF;
  int _day = -1, _callsToday = 0;
  int throttledInARow = 0, throttledTotal = 0;

  /// Clock time until which the brake keeps the API closed (0 = open).
  int brakeUntil = 0;
  int _nextStart = 0, _pausedUntil = 0;
  int _lastControlOkMs = -1;
  final Slots _gate = Slots(steamParallel);

  /// Filters whose last fetch was complete.
  final Map<String, bool> complete = {};

  /// Why the last fetch stopped ('' after one that ran to its end). Never holds the key.
  String lastStop = '';

  /// Number of excluded IPs actually active in the last completed or partial fetch.
  int lastExcludedCount = 0;
  final Map<String, (DateTime, List<String>)> _farms = {};

  /// Backend hooks to keep the farm IPs over a restart ("since\nip\nip...").
  String? Function(String filter)? loadFarms;
  void Function(String filter, String text)? saveFarms;

  int get _today {
    final u = wallNow().toUtc();
    return DateTime.utc(u.year, u.month, u.day).difference(DateTime.utc(2000)).inDays;
  }

  /// Current UTC day key (YYYY-MM-DD) used for the daily API call budget.
  String get budgetDayKey {
    final u = wallNow().toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  int get callsToday => _day == _today ? _callsToday : 0;
  bool get brakeOn => env.clock.nowMs() < brakeUntil;

  /// Clock time in ms until the emergency brake lifts, or 0 when not braking.
  int get brakeUntilMs => brakeOn ? brakeUntil : 0;

  /// Restores the daily API call counter if [dayKey] matches the current UTC day.
  void restoreDailyBudget(String dayKey, int calls) {
    if (dayKey.trim() != budgetDayKey || calls < 0) return;
    if (_day != _today) {
      _day = _today;
      _callsToday = 0;
    }
    if (calls > _callsToday) _callsToday = calls;
  }

  bool _takeCall() {
    if (_day != _today) {
      _day = _today;
      _callsToday = 0;
    }
    if (_callsToday >= dailyBudget) return false;
    _callsToday++;
    return true;
  }

  Future<void> _pace() async {
    final now = env.clock.nowMs();
    var at = now > _nextStart ? now : _nextStart;
    if (_pausedUntil > at) at = _pausedUntil;
    _nextStart = at + steamPaceMs;
    final wait = at - now;
    if (wait > 0) await env.clock.delay(wait > 130000 ? 130000 : wait);
  }

  void _pauseFor(int? seconds) {
    _lastControlOkMs = -1;
    var t = seconds ?? 30;
    if (t < 5) t = 5;
    if (t > 120) t = 120;
    final until = env.clock.nowMs() + t * 1000;
    if (until > _pausedUntil) _pausedUntil = until;
  }

  /// All servers of one base filter, or null when the API could not be asked and nothing came.
  /// [onPage] gets the new rows of each answer as it comes (03 rule 10a).
  /// [priorityExcluded] IPs are merged with disk farm seeds into a single `\nor\` clause bounded by URL length.
  Future<List<ServerRecord>?> fetch(
    String key,
    String baseFilter,
    ServerRecord? Function(Object? row) make, {
    void Function(List<ServerRecord> fresh)? onPage,
    List<String> priorityExcluded = const <String>[],
    bool Function()? stopping,
  }) async {
    final run = _Run(key, make, onPage, stopping);
    final (cleanBase, embeddedIps) = _extractEmbeddedExcluded(baseFilter);
    final priorityAll = <String>[...embeddedIps, ...priorityExcluded];
    final prioritySet = <String>{
      for (final ip in priorityAll)
        if (v4Bytes(ip) != null) ip,
    };
    var done = false;
    var capped = false;
    var alreadyCapped = false;
    var seed = _seed(cleanBase);
    final excluded = _capExcluded(cleanBase, [...priorityAll, ...seed], key: key);
    var workingExcluded = <String>[];
    var shrinks = 0;
    lastExcludedCount = 0;

    try {
      for (var round = 0; round < steamRounds && !done; round++) {
        if (stopping?.call() ?? false) throw const SteamApiStop('stopping');
        int got;
        try {
          got = await _ask(run, _withExcluded(cleanBase, excluded), check: cleanBase.isNotEmpty);
        } on _Retry catch (e) {
          if ((e.code == 414 || e.code == 400) && excluded.isNotEmpty && shrinks < 10) {
            shrinks++;
            final half = excluded.length ~/ 2;
            excluded.length = half >= 2 ? half : 0;
            round--;
            continue;
          }
          rethrow;
        }
        if (round == 0 && excluded.isNotEmpty && got == 0 && run.seen.isEmpty) {
          excluded.clear();
          seed = const [];
          _farms.remove(cleanBase);
          saveFarms?.call(cleanBase, '');
          got = await _ask(run, cleanBase, check: cleanBase.isNotEmpty);
        }
        workingExcluded = List.of(excluded);
        if (got < steamCap) {
          done = true;
          break;
        }
        capped = true;
        final room = steamMaxTotalExcluded - excluded.length;
        final add = room > 0
            ? _farmOrder(run).where((ip) => !excluded.contains(ip)).take(room).toList()
            : const <String>[];
        if (add.isEmpty) {
          alreadyCapped = true;
          break;
        }
        final next = _capExcluded(cleanBase, [...excluded, ...add], key: key);
        if (next.length <= excluded.length) {
          alreadyCapped = true;
          break;
        }
        excluded
          ..clear()
          ..addAll(next);
      }
      if (!done) {
        capped = true;
        while (true) {
          if (stopping?.call() ?? false) throw const SteamApiStop('stopping');
          final f = _withExcluded(cleanBase, excluded);
          try {
            done = await _byBools(
              run,
              f,
              0,
              bools: _leadBools,
              skipCheck: alreadyCapped,
              onLeaf: (leaf) => _byName(run, leaf, '', skipCheck: true),
            );
            workingExcluded = List.of(excluded);
            break;
          } on _Retry catch (e) {
            if ((e.code == 414 || e.code == 400) && excluded.isNotEmpty && shrinks < 10) {
              shrinks++;
              final half = excluded.length ~/ 2;
              excluded.length = half >= 2 ? half : 0;
              alreadyCapped = false;
              continue;
            }
            rethrow;
          }
        }
      }
    } on SteamApiStop catch (e) {
      lastStop = e.reason;
      if (run.seen.isEmpty) return null;
    } on _Retry catch (e) {
      lastStop = 'no answer${e.code != null ? ' (${e.code})' : ''}';
      if (run.seen.isEmpty) return null;
    }
    if (done) lastStop = '';
    lastExcludedCount = workingExcluded.length;
    if (done && capped) {
      final merged = <String>[
        ...workingExcluded.where((x) => !seed.contains(x) && !prioritySet.contains(x)),
        ..._farmOrder(run).where((x) => !prioritySet.contains(x)),
        ...seed.where((x) => !prioritySet.contains(x)),
      ];
      final toSave = _capExcluded(cleanBase, merged, key: key);
      if (toSave.isNotEmpty) {
        _remember(cleanBase, toSave);
      }
    }
    complete[cleanBase] = done;
    if (cleanBase != baseFilter) {
      complete[baseFilter] = done;
    }
    return run.seen.values.toList();
  }

  (String, List<String>) _extractEmbeddedExcluded(String filter) {
    final m = _norGameAddrClauseRx.firstMatch(filter);
    if (m == null) return (filter, const <String>[]);
    final ips = <String>[
      for (final g in _gameAddrItemRx.allMatches(m.group(0)!))
        if (v4Bytes(g.group(1)!) != null) g.group(1)!,
    ];
    final stripped = filter.replaceFirst(_norGameAddrClauseRx, '');
    return (stripped, ips);
  }

  String _requestUrl(String key, String filter, int limit) =>
      '$steamApiUrl?key=${Uri.encodeQueryComponent(key)}&limit=$limit&filter=${Uri.encodeQueryComponent(filter)}';

  List<String> _capExcluded(String cleanBase, List<String> ips, {required String key}) {
    if (ips.isEmpty) return <String>[];
    final out = <String>[];
    final seen = <String>{};
    for (final ip in ips) {
      if (v4Bytes(ip) == null || !seen.add(ip)) continue;
      if (out.length >= steamMaxTotalExcluded) break;
      out.add(ip);
      if (_requestUrl(key, _withExcluded(cleanBase, out), 20000).length > steamMaxFilterUrlBytes) {
        out.removeLast();
        break;
      }
    }
    return out;
  }

  /// Farm IPs of the rows so far, biggest first; ties in the order first seen.
  List<String> _farmOrder(_Run run) {
    final f = farmIps(run.seen.values.toList());
    final idx = List.generate(f.length, (i) => i)..sort((a, b) => f[b].$2 != f[a].$2 ? f[b].$2.compareTo(f[a].$2) : a.compareTo(b));
    return [for (final i in idx) f[i].$1];
  }

  List<String> _seed(String filter) {
    var f = _farms[filter];
    if (f == null) {
      final text = loadFarms?.call(filter);
      if (text != null && text.isNotEmpty) {
        final lines = text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
        final since = lines.length > 1 ? DateTime.tryParse(lines[0]) : null;
        if (since != null) {
          f = (since.toUtc(), [for (final x in lines.skip(1)) if (v4Bytes(x) != null) x].take(steamMaxTotalExcluded).toList());
          _farms[filter] = f;
        }
      }
    }
    return f != null && wallNow().difference(f.$1) < const Duration(days: 7) ? f.$2 : const [];
  }

  void _remember(String filter, List<String> ips) {
    final old = _farms[filter];
    final since = old != null && wallNow().difference(old.$1) < const Duration(days: 7) ? old.$1 : wallNow();
    _farms[filter] = (since, ips);
    saveFarms?.call(filter, '${since.toIso8601String()}\n${ips.join('\n')}');
  }

  String _withExcluded(String filter, List<String> ips) {
    if (ips.isEmpty) return filter;
    final unique = <String>[];
    final seen = <String>{};
    for (final ip in ips) {
      if (seen.add(ip)) unique.add(ip);
    }
    // Valve GetServerList returns empty for \nor\1\gameaddr\<ip>, so pad to 2 entries.
    if (unique.length == 1) {
      unique.add(unique.first == '0.0.0.1' ? '0.0.0.2' : '0.0.0.1');
    }
    return '$filter\\nor\\${unique.length}${unique.map((ip) => '\\gameaddr\\$ip').join()}';
  }

  static String _nor(List<String> c) => '\\nor\\${c.length}${c.join()}';

  Future<int> _ask(_Run run, String filter, {bool check = true, int limit = 20000, bool keep = true}) async {
    if (run.stopping?.call() ?? false) throw const SteamApiStop('stopping');
    if (keep && run.seen.length >= maxRows) return 0;
    if (check) return _askChecked(run, filter);
    if (brakeOn) throw const SteamApiStop('Steam keeps throttling, the API rests for a while (emergency brake)');
    for (var attempt = 0;; attempt++) {
      if (run.stopping?.call() ?? false) throw const SteamApiStop('stopping');
      await _gate.take();
      int? code;
      try {
        if (run.stopping?.call() ?? false) throw const SteamApiStop('stopping');
        if (keep && run.seen.length >= maxRows) return 0;
        await _pace();
        if (!_takeCall()) throw const SteamApiStop('the daily budget of Steam Web API calls is used up');
        run.calls++;
        return await _askOnce(run, filter, limit, keep);
      } on _Retry catch (e) {
        if (e.code == 414 || e.code == 400) rethrow;
        if (e.code == 429 || e.code == 503) {
          run.throttled++;
          throttledTotal++;
          if (++throttledInARow >= steamBrakeAfter || attempt >= 4) {
            final ra = e.retryAfterSec;
            final brakeMs = ra != null
                ? (ra < 60 ? 60 : (ra > 3600 ? 3600 : ra)) * 1000
                : steamBrakeMs;
            final until = env.clock.nowMs() + brakeMs;
            if (until > brakeUntil) brakeUntil = until;
            throttledInARow = 0;
            throw SteamApiStop('Steam rate limited (${e.code}), emergency brake active');
          }
        }
        // no answer at all (no connection, timeout): the network is gone, a further try only waits again
        if (attempt >= 4 || e.code == null) rethrow;
        code = e.code;
      } finally {
        _gate.give();
      }
      if (code == 403) throw const SteamApiStop('the key was refused (403)');
      await env.clock.delay(1500 * (attempt + 1));
    }
  }

  Future<int> _askChecked(_Run run, String filter) async {
    for (var i = 0;; i++) {
      final got = await _ask(run, filter, check: false);
      if (got > 0) {
        throttledInARow = 0;
        return got;
      }
      // the row bound reads as a last page: a full fetch, no sign of throttling
      if (run.seen.length >= maxRows) return got;
      run.empty++;
      final now = env.clock.nowMs();
      if (_lastControlOkMs >= 0 && now >= _lastControlOkMs && now - _lastControlOkMs < steamControlCacheMs) {
        throttledInARow = 0;
        return got;
      }
      if (await _ask(run, steamControl, check: false, limit: 1, keep: false) > 0) {
        _lastControlOkMs = env.clock.nowMs();
        throttledInARow = 0;
        return got;
      }
      _lastControlOkMs = -1;
      run.throttled++;
      throttledTotal++;
      if (++throttledInARow >= steamBrakeAfter || i >= 3) {
        brakeUntil = env.clock.nowMs() + steamBrakeMs;
        throttledInARow = 0;
        throw const SteamApiStop('Steam keeps throttling (emergency brake)');
      }
      _pauseFor(30 * (i + 1));
    }
  }

  Future<int> _askOnce(_Run run, String filter, int limit, bool keep) async {
    final url = _requestUrl(run.key, filter, limit);
    final a = await env.net.getUrl(url, maxBytes: steamMaxBytes, timeoutMs: timeoutMs);
    if (a == null) throw const _Retry(null);
    if (a.status == 429 || a.status == 503) {
      final ra = a.headers['retry-after'];
      final retrySec = ra != null && RegExp(r'^\d{1,6}$').hasMatch(ra.trim()) ? int.parse(ra.trim()) : null;
      _pauseFor(retrySec);
      throw _Retry(a.status, retryAfterSec: retrySec);
    }
    if (a.status < 200 || a.status > 299) throw _Retry(a.status);
    final doc = boundedJson(utf8.decode(a.body, allowMalformed: true), maxChars: steamMaxBytes, maxDepth: 16);
    if (doc is! Map) throw const SteamApiStop('not an API answer');
    final r = doc['response'];
    final arr = r is Map ? r['servers'] : null;
    var count = 0;
    final fresh = <ServerRecord>[];
    if (arr is List) {
      for (final s in arr) {
        count++;
        if (!keep || s is! Map) continue;
        final ad = s['addr'];
        if (run.seen.length >= maxRows) break;
        if (ad is! String || ad.isEmpty || ad.length >= 64 || run.seen.containsKey(ad)) continue;
        final f = run.make(s);
        if (f != null) {
          run.seen[ad] = f;
          fresh.add(f);
        }
      }
    }
    if (count > 0) throttledInARow = 0;
    if (fresh.isNotEmpty) run.onPage?.call(fresh);
    // a full fetch reads as a last page: the callers stop splitting the list
    return run.seen.length >= maxRows ? 0 : count;
  }

  Future<bool> _byName(_Run run, String baseFilter, String prefix, {bool skipCheck = false}) async {
    final f = prefix.isNotEmpty ? '$baseFilter\\name_match\\$prefix*' : baseFilter;
    if (!skipCheck && await _ask(run, f) < steamCap) return true;
    if (prefix.length >= 2) return _byBools(run, f, 0, bools: _tailBools, skipCheck: true);
    final parts = [
      for (final c in _al.split('')) _byName(run, baseFilter, '$prefix$c'),
      _byBools(run, f + _nor([for (final c in _al.split('')) '\\name_match\\$prefix$c*']), 0, bools: _tailBools),
    ];
    return (await Future.wait(parts)).every((x) => x);
  }

  Future<bool> _byBools(
    _Run run,
    String f,
    int i, {
    required List<String> bools,
    bool skipCheck = false,
    Future<bool> Function(String filter)? onLeaf,
  }) async {
    if (!skipCheck && await _ask(run, f) < steamCap) return true;
    if (i >= bools.length) {
      return onLeaf != null ? onLeaf(f) : false;
    }
    final r = await Future.wait([
      _byBools(run, f + bools[i], i + 1, bools: bools, onLeaf: onLeaf),
      _byBools(run, f + _nor([bools[i]]), i + 1, bools: bools, onLeaf: onLeaf),
    ]);
    return r.every((x) => x);
  }
}

/// One API row as a list record of the game (rule 40).
ServerRecord? Function(Object? row) steamMaker(GameDef d) => (row) => steamRow(d, row, '');
