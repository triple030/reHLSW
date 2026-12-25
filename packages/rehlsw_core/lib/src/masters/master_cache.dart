/// Master answers kept per key (03-masters rules 54, 55): 5 minutes, joined while running, empty ones not kept, 40 keys, a 30 minute limit.
library;

import 'dart:async';

import '../query/transport.dart';

final Object _answeredKey = Object();

/// A master reader calls this when the master sent anything: an empty list it gives is then an answer, not silence (rule 73a).
void noteMasterAnswered() => (Zone.current[_answeredKey] as void Function()?)?.call();

class _Item {
  _Item(this.at, this.future);
  int at;
  final Future<Object?> future;
  bool done = false, failed = false;
}

class MasterCache {
  MasterCache(this.clock);
  final Clock clock;
  static const int ttlMs = 5 * 60000, limitMs = 30 * 60000, maxItems = 40;
  final Map<String, _Item> _items = {};

  /// Backend: a refresh that must really ask (a finished answer is not used; one running is joined).
  bool fresh = false;

  void clear() => _items.clear();

  /// A source the user switched off (a scan's cache knows them): its key is not asked.
  bool isOff(String key) => false;

  /// The master of [key] sent something while it was asked (the cache keeps answered empty lists, rule 73a, so a scan shows
  /// an empty answer as 0 from the master rather than as no answer).
  void answered(String key) {
    if (_heard.length >= 400) _heard.clear();
    _heard.add(key);
  }

  final Set<String> _heard = {};
  bool heard(String key) => _heard.contains(key);

  /// Refresh all (rule 54, 68): answers older than [refreshMinAgeMs] go; newer ones and running requests serve again.
  static const int refreshMinAgeMs = 60000;
  void refresh() {
    final now = clock.nowMs();
    _items.removeWhere((_, v) => v.done && now - v.at >= refreshMinAgeMs);
  }
  int get length => _items.length;

  /// Harness: the entry of [key] [ms] older.
  void age(String key, int ms) => _items[key]?.at -= ms;

  /// The answer of [key]: from the cache, from the same request already running, or asked now.
  Future<T> get<T>(String key, Future<T> Function() ask, bool Function(T v) worthKeeping) async {
    final now = clock.nowMs();
    _items.removeWhere((_, v) => now - v.at > ttlMs || v.failed);
    if (fresh && (_items[key]?.done ?? false)) _items.remove(key);
    var it = _items[key];
    if (it == null) {
      if (_items.length >= maxItems) {
        var oldest = _items.keys.first;
        for (final kv in _items.entries) {
          if (kv.value.at < _items[oldest]!.at) oldest = kv.key;
        }
        _items.remove(oldest);
      }
      _heard.remove(key);
      final f = _limited(runZoned(ask, zoneValues: {_answeredKey: () => answered(key)}));
      final item = _Item(now, f);
      unawaited(f.then((_) => item.done = true, onError: (Object _) {
        item.done = true;
        item.failed = true;
      }));
      _items[key] = it = item;
    }
    final res = await it.future as T;
    if (!worthKeeping(res) && identical(_items[key], it)) _items.remove(key);
    return res;
  }

  /// A list answer: an empty one is not kept.
  Future<List<T>> list<T>(String key, Future<List<T>> Function() ask) => get<List<T>>(key, ask, (l) => l.isNotEmpty);

  Future<T> _limited<T>(Future<T> f) {
    final c = Completer<T>();
    void Function()? cancel;
    f.then((v) {
      if (!c.isCompleted) c.complete(v);
      cancel?.call();
    }, onError: (Object e, StackTrace s) {
      if (!c.isCompleted) c.completeError(e, s);
      cancel?.call();
    });
    final Future<void> limit;
    if (clock is CancellableClock) {
      final (d, cc) = (clock as CancellableClock).delayCancellable(limitMs);
      limit = d;
      cancel = cc;
    } else {
      limit = clock.delay(limitMs);
    }
    limit.then((_) {
      if (!c.isCompleted) c.completeError(TimeoutException('master answer over 30 minutes'));
    });
    return c.future;
  }
}
