/// Per-source master scan tracking (03 rule 65): listed counts, providers, and live fake attribution.
library;

import '../query/record.dart';
import 'tcp_masters.dart' show UtRecord;

final RegExp _sourceSepRx = RegExp('[:/]');

/// Live per-source status snapshot emitted as masters reply and servers are classified (03 rule 65).
typedef SourcesSink = void Function(List<SourceSeen> sources);

/// One source of a scan (03 rule 65): the master host or "Steam", servers it gave, where they came from, fakes left out before asking.
class SourceSeen {
  const SourceSeen(this.name, this.count, this.provider, [this.fakes = 0]);
  final String name;
  final int count, fakes;

  /// backend, direct, both, no answer, refused (Steam key), off, querying.
  final String provider;
  Map<String, Object?> toJson() => {'name': name, 'count': count, 'provider': provider, 'fakes': fakes};
}

/// The source name of a list key: "Steam" for the Steam Web API or static Steam feed, "reHLSW Master" for non-Steam static feeds, else the host after the kind.
String sourceNameOf(String key) {
  if (key.startsWith('api:') || key.startsWith('feed:')) return 'Steam';
  if (key.startsWith('nfeed:')) return 'reHLSW Master';
  final c = key.indexOf(':');
  final rest = c >= 0 ? key.substring(c + 1) : key;
  final end = rest.indexOf(_sourceSepRx);
  return end > 0 ? rest.substring(0, end) : rest;
}

/// The sources of one scan, added up per name.
class SourceBook {
  SourceBook(Iterable<String> off, {this.onChange}) : off = {for (final o in off.take(50)) o.toLowerCase()};
  final Set<String> off;
  final SourcesSink? onChange;
  final Map<String, SourceSeen> seen = {};
  final Map<String, Set<String>> _sourcesByKey = {};
  final Set<String> _countedFakeKeys = {};
  final Set<String> _interim = {};

  bool isOff(String name) => off.contains(name.toLowerCase());

  void _emit() {
    onChange?.call(list);
  }

  /// Marks [name] as actively being queried if it has not answered yet.
  void begin(String name) {
    final k = name.toLowerCase();
    if (off.contains(k) || seen.containsKey(k)) return;
    seen[k] = SourceSeen(name, 0, 'querying');
    _emit();
  }

  /// Records interim listed count while a combined fetch+probe reader is still probing servers.
  void noteInterim(String name, int count, String provider) {
    final k = name.toLowerCase();
    if (off.contains(k)) return;
    final o = seen[k];
    if (o != null && o.provider != 'querying' && !_interim.contains(k)) return;
    _interim.add(k);
    seen[k] = SourceSeen(o?.name ?? name, count, provider, o?.fakes ?? 0);
    _emit();
  }

  /// Finalizes a source that previously reported an interim count (or notes it normally if not).
  void noteFinal(String name, int count, String provider, {bool answered = false}) {
    final k = name.toLowerCase();
    if (_interim.remove(k)) {
      final o = seen[k];
      final silent = count == 0 && provider == 'direct' && !answered;
      seen[k] = SourceSeen(o?.name ?? name, count, silent ? 'no answer' : provider, o?.fakes ?? 0);
      _emit();
      return;
    }
    note(name, count, provider, answered: answered);
  }

  /// [answered]: the master sent something (an empty list is then 0 from it, not no answer).
  void note(String name, int count, String provider, {int fakes = 0, bool answered = false}) {
    final k = name.toLowerCase();
    _interim.remove(k);
    final o = seen[k];
    final silent = count == 0 && provider == 'direct' && !answered;
    if (o == null || o.provider == 'querying') {
      seen[k] = SourceSeen(o?.name ?? name, count, silent ? 'no answer' : provider, (o?.fakes ?? 0) + fakes);
      _emit();
      return;
    }
    var p = o.provider;
    if (provider == 'off' || p == provider) {
      // stays
    } else if (p == 'no answer' || p == 'off') {
      p = silent ? 'no answer' : provider;
    } else if (!(provider == 'direct' && count == 0)) {
      p = 'both';
    }
    seen[k] = SourceSeen(o.name, o.count + count, p, o.fakes + fakes);
    _emit();
  }

  /// Records which server addresses [name] listed so live fake verdicts can be attributed to it.
  void recordTargets(String name, Iterable<Object?> items) {
    final k = name.toLowerCase();
    if (off.contains(k)) return;
    void addKey(String addr) {
      if (_sourcesByKey.length >= 200000 && !_sourcesByKey.containsKey(addr)) return;
      (_sourcesByKey[addr] ??= <String>{}).add(k);
    }

    for (final it in items) {
      if (it is Endpoint) {
        addKey('${it.host.toLowerCase()}:${it.port}');
      } else if (it is ServerRecord) {
        if (it.invite.isNotEmpty) {
          addKey(it.invite);
        } else {
          final h = it.host.toLowerCase();
          addKey('$h:${it.port}');
          if (it.queryPort > 0 && it.queryPort != it.port) {
            addKey('$h:${it.queryPort}');
          }
        }
      } else if (it is UtRecord) {
        final h = it.ip.toLowerCase();
        addKey('$h:${it.port}');
        final qp = it.queryPort > 0 ? it.queryPort : it.port + 1;
        if (qp != it.port) addKey('$h:$qp');
      }
    }
  }

  /// Credits newly classified fake server keys to the source(s) that listed them.
  bool noteFakeKeys(Iterable<List<String>> keyGroups) {
    var changed = false;
    for (final keys in keyGroups) {
      if (keys.isEmpty) continue;
      final canonical = keys.first;
      if (_countedFakeKeys.length >= 200000 || !_countedFakeKeys.add(canonical)) continue;
      Set<String>? sources;
      for (final key in keys) {
        final found = _sourcesByKey[key];
        if (found != null) {
          sources = sources == null ? Set<String>.of(found) : (sources..addAll(found));
        }
      }
      if (sources == null) continue;
      for (final src in sources) {
        final o = seen[src];
        if (o == null || o.provider == 'off') continue;
        seen[src] = SourceSeen(o.name, o.count, o.provider, o.fakes + 1);
        changed = true;
      }
    }
    if (changed) _emit();
    return changed;
  }

  /// Fakes of a source left out here (counted apart from its servers).
  void addFakes(String name, int n) {
    if (n <= 0) return;
    final k = name.toLowerCase();
    final o = seen[k];
    seen[k] = o == null ? SourceSeen(name, 0, 'direct', n) : SourceSeen(o.name, o.count, o.provider, o.fakes + n);
    _emit();
  }

  /// Subtracts discarded endpoints (e.g. a community master's unrelated general list rejected by `steamSample`)
  /// from the listed counts of the source(s) that reported them.
  void discardEndpoints(Iterable<Endpoint> eps) {
    final removedBySource = <String, int>{};
    final seenEps = <String>{};
    for (final ep in eps) {
      final addr = '${ep.host.toLowerCase()}:${ep.port}';
      if (!seenEps.add(addr)) continue;
      final sources = _sourcesByKey.remove(addr);
      if (sources == null) continue;
      for (final src in sources) {
        removedBySource[src] = (removedBySource[src] ?? 0) + 1;
      }
    }
    if (removedBySource.isEmpty) return;
    var changed = false;
    removedBySource.forEach((src, n) {
      final o = seen[src];
      if (o == null || o.count <= 0) return;
      final next = o.count > n ? o.count - n : 0;
      if (next != o.count) {
        seen[src] = SourceSeen(o.name, next, o.provider, o.fakes);
        changed = true;
      }
    });
    if (changed) _emit();
  }

  /// Most servers first, then by name.
  List<SourceSeen> get list => seen.values.toList()
    ..sort((a, b) => a.count != b.count ? b.count.compareTo(a.count) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Final snapshot at scan end (drops any unfinished querying placeholders).
  List<SourceSeen> get finalList => [for (final s in list) if (s.provider != 'querying') s];
}
