/// rehlsw:// links (07-join-launch J11, 16-security X70, X71): read strictly, written back canonical, never acting by themselves.
library;

import '../catalog/catalog.dart';
import '../catalog/fields.dart';
import '../common/ip.dart';
import '../masters/lists.dart' show shownGameName;

const String deepLinkScheme = 'rehlsw';
const int deepLinkMax = 300, deepLinksPerMinute = 6;

final RegExp _hostRx = RegExp(r'^(?=.{1,253}$)([A-Za-z0-9]([A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)(\.[A-Za-z0-9]([A-Za-z0-9\-]{0,61}[A-Za-z0-9])?)*$');
final RegExp _keyRx = RegExp(r'^[a-z0-9_]{2,16}$');

class DeepLink {
  const DeepLink(this.action, this.host, this.port, this.game);
  final String action, host, game;
  final int port;

  String get canonical => action == 'install'
      ? '$deepLinkScheme://install/$game'
      : '$deepLinkScheme://$action/${host.contains(':') ? '[$host]' : host}:$port${game.isNotEmpty ? '?game=$game' : ''}';

  Map<String, Object?> toJson() => {'action': action, 'host': host, 'port': port, 'game': game, 'canonical': canonical};

  static bool looks(String? s) => s != null && s.toLowerCase().startsWith('$deepLinkScheme:');

  static bool _badV4(List<int> v4) =>
      v4.every((x) => x == 0) || v4.every((x) => x == 255) || (v4[0] >= 224 && v4[0] <= 239);

  static bool _isMappedV4(List<int> v6) {
    for (var i = 0; i < 10; i++) {
      if (v6[i] != 0) return false;
    }
    return v6[10] == 0xff && v6[11] == 0xff;
  }

  /// The link, or null when it is not one of the three forms. The game key is checked for its form only.
  static DeepLink? parse(String? s) {
    if (s == null || !looks(s) || s.length > deepLinkMax) return null;
    for (final c in s.runes) {
      if (c <= 0x20 || (c >= 0x7F && c <= 0xA0) || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000 || c == 0x85) {
        return null;
      }
    }
    if (s.contains('..') || s.contains('%') || s.contains(r'\') || s.contains('#')) return null;
    if (!s.toLowerCase().startsWith('$deepLinkScheme://')) return null;
    final rest = s.substring(deepLinkScheme.length + 3);
    final slash = rest.indexOf('/');
    final q0 = rest.indexOf('?');
    final authEnd = slash < 0 ? (q0 < 0 ? rest.length : q0) : (q0 >= 0 && q0 < slash ? q0 : slash);
    final auth = rest.substring(0, authEnd);
    if (auth.isEmpty || auth.contains('@') || auth.contains(':')) return null;
    final action = auth.toLowerCase();
    final after = rest.substring(authEnd);
    final qi = after.indexOf('?');
    var path = qi < 0 ? after : after.substring(0, qi);
    final query = qi < 0 ? '' : after.substring(qi + 1);
    while (path.startsWith('/')) {
      path = path.substring(1);
    }
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    var game = '';
    if (qi >= 0) {
      final parts = query.split('&');
      if (parts.length != 1 || !parts[0].startsWith('game=')) return null;
      game = parts[0].substring(5);
      if (!_keyRx.hasMatch(game)) return null;
    }
    if (action == 'install') return qi < 0 && _keyRx.hasMatch(path) ? DeepLink('install', '', 0, path) : null;
    if (action != 'join' && action != 'server') return null;
    final colon = path.lastIndexOf(':');
    if (colon <= 0) return null;
    final ps = path.substring(colon + 1);
    if (ps.isEmpty || ps.length > 5 || !ps.codeUnits.every((c) => c >= 0x30 && c <= 0x39)) return null;
    final port = int.parse(ps);
    if (port < 1 || port > 65535) return null;
    var host = path.substring(0, colon);
    // X70a: IPv6 only in brackets, brackets only around IPv6; digits and dots only as a plain IPv4 (no shorthand, no 0 lead)
    final bracketed = host.startsWith('[') && host.endsWith(']');
    if (bracketed) host = host.substring(1, host.length - 1);
    if (RegExp(r'^[0-9.]+$').hasMatch(host) && (parseIPv4(host) == null || host.split('.').any((x) => x.length > 1 && x.startsWith('0')))) return null;
    final v4 = bracketed ? null : parseIPv4(host);
    final v6 = v4 == null ? parseIPv6(host) : null;
    if (bracketed != (v6 != null)) return null;
    if (v4 != null) {
      if (_badV4(v4)) return null;
      host = v4.join('.');
    } else if (v6 != null) {
      if (v6.every((x) => x == 0) || v6[0] == 0xff) return null;
      if (_isMappedV4(v6) && _badV4(v6.sublist(12))) return null;
      host = formatIPv6(v6);
    } else if (!_hostRx.hasMatch(host) || (!host.contains('.') && host.toLowerCase() != 'localhost')) {
      return null;
    }
    return DeepLink(action, host, port, game);
  }
}

/// What a link asks for (J11). [question] is the window to show; empty when nothing is asked.
class LinkDecision {
  const LinkDecision(this.kind, {this.link, this.question = '', this.text = '', this.buttons = const []});

  /// refused, dropped, install, show, ask, notFound.
  final String kind;
  final DeepLink? link;
  final String question, text;
  final List<String> buttons;

  /// The short form of the cases: "show at once", "ask: Join server? (Join, Show server, Cancel)", "refused".
  String get summary => switch (kind) {
        'show' => 'show at once',
        'ask' => 'ask: $question${buttons.length > 2 ? ' (${buttons.join(', ')})' : ''}',
        _ => kind,
      };
}

/// The gate of links: one question at a time, at most 6 links a minute, unknown game keys refused, public servers shown, the own network and joins asked.
class DeepLinkGate {
  DeepLinkGate(this.catalog, this.nowMs, {Future<String?> Function(String host)? resolve})
      : resolve = resolve ?? ((h) async => canonicalIp(h));
  final Catalog catalog;
  final int Function() nowMs;

  /// A name to its address (3 s at most); an address stays.
  final Future<String?> Function(String host) resolve;
  final List<int> _recent = [];
  bool asking = false;

  /// The question was answered: the next link may ask.
  void answered() => asking = false;

  Future<LinkDecision> handle(String text) async {
    final link = DeepLink.parse(text);
    if (link == null) return const LinkDecision('refused');
    final now = nowMs();
    _recent.removeWhere((t) => now - t > 60000);
    if (asking) return LinkDecision('dropped', link: link, text: 'Another link is waiting for your answer: this one was dropped.');
    if (_recent.length >= deepLinksPerMinute) return LinkDecision('dropped', link: link, text: 'Too many links: this one was dropped.');
    _recent.add(now);
    final def = link.game.isNotEmpty ? catalog.byKey(GameKeys.norm(link.game)) : null;
    if (link.game.isNotEmpty && def == null) return LinkDecision('refused', link: link);
    if (link.action == 'install') return LinkDecision('install', link: link);
    asking = true;
    final String? ip;
    try {
      ip = await resolve(link.host);
    } on Object {
      asking = false;
      rethrow;
    }
    if (ip == null) {
      asking = false;
      return LinkDecision('notFound', link: link, question: 'Link', text: 'The server address ${link.host} could not be found.', buttons: const ['Close']);
    }
    final where = '${link.host == ip ? ip : '${link.host} ($ip)'}:${link.port}';
    if (link.action != 'join' && !isOwnNetwork(ip)) {
      asking = false;
      return LinkDecision('show', link: link);
    }
    if (link.action != 'join') {
      return LinkDecision('ask',
          link: link,
          question: 'Show server?',
          text: 'A link asks to show the server $where (this computer or your network). It came from outside reHLSW.',
          buttons: const ['Show server', 'Cancel']);
    }
    // a Doom carrier of an old link names Doom (03 rule 20a)
    final game = def == null ? 'a game reHLSW finds out by asking the server' : shownGameName(catalog, def.name, '');
    return LinkDecision('ask',
        link: link,
        question: 'Connect to this server?',
        text: 'A link asks to join the server $where, $game. It came from outside reHLSW.',
        buttons: const ['Connect', 'Show server', 'Cancel']);
  }
}
