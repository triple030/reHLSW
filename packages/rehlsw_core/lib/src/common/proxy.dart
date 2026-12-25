/// The system proxy for HTTP (16 X98): the Windows user setting (WinINet, as WinHTTP reports it) or the environment
/// (HTTPS_PROXY, HTTP_PROXY, NO_PROXY). Read once, bounded; a dead proxy falls back to a direct connection.
class ProxyRules {
  const ProxyRules._(this._http, this._https, this._bypass, this._local);

  /// No proxy.
  static const ProxyRules none = ProxyRules._(null, null, <String>[], false);

  static const int maxText = 2048, maxEntries = 64;

  final String? _http, _https;
  final List<String> _bypass;

  /// `<local>`: names without a dot go direct.
  final bool _local;

  bool get isNone => _http == null && _https == null;

  /// From the environment (lower or upper case names); null when no proxy variable is set.
  static ProxyRules? fromEnv(Map<String, String> env) {
    String? v(String n) => env[n] ?? env[n.toUpperCase()];
    final http = _hostPort(v('http_proxy')), https = _hostPort(v('https_proxy')) ?? http;
    if (http == null && https == null) return null;
    final no = (v('no_proxy') ?? '');
    return ProxyRules._(http, https, _list(no, ','), false);
  }

  /// From the WinINet strings: `host:port` or `http=host:port;https=host:port` and the bypass list (`;`, `*`, `<local>`).
  static ProxyRules fromWinInet(String? proxy, String? bypass) {
    final p = proxy ?? '';
    if (p.isEmpty || p.length > maxText) return none;
    String? http, https;
    if (p.contains('=')) {
      for (final part in _list(p, ';')) {
        final eq = part.indexOf('=');
        if (eq <= 0) continue;
        final k = part.substring(0, eq).trim().toLowerCase(), hp = _hostPort(part.substring(eq + 1));
        if (k == 'http') http = hp;
        if (k == 'https') https = hp;
      }
    } else {
      http = https = _hostPort(p);
    }
    final b = _list(bypass ?? '', ';');
    return ProxyRules._(http, https, [for (final x in b) if (x.toLowerCase() != '<local>') x], b.any((x) => x.toLowerCase() == '<local>'));
  }

  static List<String> _list(String s, String sep) =>
      s.length > maxText ? const [] : s.split(RegExp('[$sep ]+')).map((x) => x.trim()).where((x) => x.isNotEmpty).take(maxEntries).toList();

  /// `host:port` from `host:port`, `http://host:port/` or `host` (port 80); null when not a plain host or another
  /// scheme (file, https, socks: this client speaks plain HTTP to a proxy).
  static String? _hostPort(String? s) {
    if (s == null) return null;
    var t = s.trim();
    if (t.isEmpty || t.length > 300) return null;
    final scheme = t.indexOf('://');
    if (scheme >= 0) {
      if (t.substring(0, scheme).toLowerCase() != 'http') return null;
      t = t.substring(scheme + 3);
    }
    final slash = t.indexOf('/');
    if (slash >= 0) t = t.substring(0, slash);
    final at = t.lastIndexOf('@');
    if (at >= 0) t = t.substring(at + 1); // never send proxy credentials of the environment
    final m = RegExp(r'^(\[[0-9a-fA-F:.]+\]|[A-Za-z0-9.-]+)(?::([0-9]{1,5}))?$').firstMatch(t);
    if (m == null) return null;
    final port = m.group(2);
    if (port == null) return '$t:80';
    final p = int.parse(port);
    return p >= 1 && p <= 65535 ? t : null;
  }

  static final RegExp _loopbackV4 = RegExp(r'^127(?:\.\d{1,3}){3}$');

  bool _direct(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost' || _loopbackV4.hasMatch(h) || h == '::1' || h == '[::1]') return true;
    if (_local && !h.contains('.') && !h.contains(':')) return true;
    for (final b in _bypass) {
      final p = b.toLowerCase();
      if (p.startsWith('.') ? h.endsWith(p) || h == p.substring(1) : _glob(p, h)) return true;
    }
    return false;
  }

  /// `*` matches any run; linear in practice, never a backtracking regular expression (a hostile bypass list).
  static bool _glob(String pattern, String s) {
    if (!pattern.contains('*')) return pattern == s;
    var p = 0, i = 0, star = -1, mark = 0;
    while (i < s.length) {
      if (p < pattern.length && pattern[p] != '*' && pattern[p] == s[i]) {
        p++;
        i++;
      } else if (p < pattern.length && pattern[p] == '*') {
        star = p++;
        mark = i;
      } else if (star >= 0) {
        p = star + 1;
        i = ++mark;
      } else {
        return false;
      }
    }
    while (p < pattern.length && pattern[p] == '*') {
      p++;
    }
    return p == pattern.length;
  }

  /// For `HttpClient.findProxy`: `PROXY host:port; DIRECT` or `DIRECT`.
  String find(Uri u) {
    final p = u.scheme == 'https' ? _https : _http;
    if (p == null || _direct(u.host)) return 'DIRECT';
    return 'PROXY $p; DIRECT';
  }
}
