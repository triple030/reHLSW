import '../common/clock.dart';
import '../common/net.dart';

/// rehlsw:// links (16 X70): read strictly, never act by themselves.
///   rehlsw://join/HOST:PORT?game=KEY, rehlsw://server/HOST:PORT?game=KEY, rehlsw://install/KEY
class DeepLink {
  const DeepLink(this.action, this.host, this.port, this.game);
  final String action, host, game;
  final int port;

  static const String scheme = 'rehlsw';
  static const int maxLength = 300;
  static final RegExp _keyRx = RegExp(r'^[a-z0-9_]{2,16}$');
  static final RegExp _hostRx = RegExp(r'^(?=.{1,253}$)[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$');

  /// The link written back the same way (the hand over to the running program reads it again).
  String get canonical => action == 'install'
      ? '$scheme://install/$game'
      : '$scheme://$action/${host.contains(':') ? '[$host]' : host}:$port${game.isNotEmpty ? '?game=$game' : ''}';

  /// A join always asks first (X71).
  bool get asks => true;

  static bool _bad(int c) =>
      c <= 0x20 || (c >= 0x7F && c <= 0xA0) || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 ||
      c == 0x202F || c == 0x205F || c == 0x3000;

  static bool _badV4(List<int> v4) =>
      v4.every((b) => b == 0) || v4.every((b) => b == 255) || (v4[0] >= 224 && v4[0] <= 239);

  static bool _isMappedV4(List<int> v6) {
    for (var i = 0; i < 10; i++) {
      if (v6[i] != 0) return false;
    }
    return v6[10] == 0xff && v6[11] == 0xff;
  }

  static DeepLink? parse(String? s) {
    if (s == null || s.length > maxLength || !s.toLowerCase().startsWith('$scheme://')) return null;
    for (final c in s.codeUnits) {
      if (_bad(c)) return null;
    }
    if (s.contains('..') || s.contains('%') || s.contains(r'\') || s.contains('#')) return null;
    final rest = s.substring(scheme.length + 3);
    final q = rest.indexOf('?');
    final before = q < 0 ? rest : rest.substring(0, q);
    final query = q < 0 ? '' : rest.substring(q + 1);
    final slash = before.indexOf('/');
    final authority = slash < 0 ? before : before.substring(0, slash);
    if (!RegExp(r'^[A-Za-z]{1,16}$').hasMatch(authority)) return null; // no user part, no port: the action only
    final action = authority.toLowerCase();
    var path = slash < 0 ? '' : before.substring(slash + 1);
    while (path.startsWith('/')) {
      path = path.substring(1);
    }
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    var game = '';
    if (q >= 0) {
      if (query.contains('&') || !query.startsWith('game=')) return null;
      game = query.substring(5);
      if (!_keyRx.hasMatch(game)) return null;
    }
    if (action == 'install') return q < 0 && _keyRx.hasMatch(path) ? DeepLink('install', '', 0, path) : null;
    if (action != 'join' && action != 'server') return null;
    final colon = path.lastIndexOf(':');
    if (colon <= 0) return null;
    final ps = path.substring(colon + 1);
    if (!RegExp(r'^[0-9]{1,5}$').hasMatch(ps)) return null;
    final port = int.parse(ps);
    if (port < 1 || port > 65535) return null;
    var host = path.substring(0, colon);
    if (host.startsWith('[') && host.endsWith(']')) {
      final v6 = parseIPv6(host.substring(1, host.length - 1));
      if (v6 == null) return null;
      if (v6.every((b) => b == 0) || v6[0] == 0xff) return null; // any, multicast
      if (_isMappedV4(v6) && _badV4(v6.sublist(12))) return null;
      host = formatIPv6(v6);
    } else {
      final v4 = parseIPv4(host);
      if (v4 != null) {
        if (_badV4(v4)) return null;
        host = v4.join('.');
      } else if (RegExp(r'^[0-9.]+$').hasMatch(host) || !_hostRx.hasMatch(host) || (!host.contains('.') && host.toLowerCase() != 'localhost')) {
        return null;
      }
    }
    return DeepLink(action, host, port, game);
  }
}

/// At most 6 links a minute act (X71); the rest are dropped.
class LinkGate {
  LinkGate(this.clock);
  final Clock clock;
  static const int perMinute = 6;
  final List<int> _at = [];

  bool take() {
    final now = clock.ticks;
    _at.removeWhere((t) => now - t >= 60000);
    if (_at.length >= perMinute) return false;
    _at.add(now);
    return true;
  }
}
