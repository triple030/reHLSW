/// Servers the user ignores (05 L36): `host:port`, lower case, in the order ignored.
library;

final RegExp _host = RegExp(r'^[a-z0-9][a-z0-9.\-]{0,252}$');

class IgnoredServers {
  IgnoredServers();

  /// Addresses at most; `ignored.txt` at most [maxFile] bytes (05 limits).
  static const int max = 10000, maxFile = 500000;

  final Set<String> _keys = <String>{};

  /// One address per line; lines that are no address are dropped, the rest past [max] too.
  factory IgnoredServers.fromText(String text) {
    final s = IgnoredServers();
    for (final line in text.split('\n')) {
      if (s._keys.length >= max) break;
      final k = keyOf(line);
      if (k != null) s._keys.add(k);
    }
    return s;
  }

  /// `host:port` lower case, or null when it is no address (port 1 to 65535).
  static String? keyOf(String raw) {
    final t = raw.trim().toLowerCase();
    final i = t.lastIndexOf(':');
    if (i <= 0) return null;
    final host = t.substring(0, i);
    final port = int.tryParse(t.substring(i + 1));
    if (port == null || port < 1 || port > 65535 || !_host.hasMatch(host)) return null;
    return '$host:$port';
  }

  String toText() => _keys.isEmpty ? '' : '${_keys.join('\n')}\n';

  int get length => _keys.length;
  List<String> get all => List<String>.unmodifiable(_keys);
  bool contains(String key) => _keys.contains(key.toLowerCase());

  /// Adds addresses (no address and the ones past [max] are left out); the count added.
  int add(Iterable<String> raw) {
    var n = 0;
    for (final r in raw) {
      if (_keys.length >= max) break;
      final k = keyOf(r);
      if (k != null && _keys.add(k)) n++;
    }
    return n;
  }

  int remove(Iterable<String> raw) {
    var n = 0;
    for (final r in raw) {
      final k = keyOf(r);
      if (k != null && _keys.remove(k)) n++;
    }
    return n;
  }
}
