import 'package:rehlsw_core/rehlsw_core.dart';

import '../core/server_net.dart' show isFeedDisabled;

/// Fallback same-origin API feed URL when the web page is not served from a public HTTPS origin.
const String defaultWebFeedFallbackUrl = 'https://lite.rehlsw.workers.dev/api/v1';

/// Resolves the default Web Lite feed URL as `<origin>/api/v1` for public HTTPS origins, else [defaultWebFeedFallbackUrl].
String webDefaultFeedUrl([Uri? baseUri]) {
  final uri = baseUri ?? Uri.base;
  if (uri.scheme == 'https' && uri.host.isNotEmpty) {
    final norm = normalizeFeedUrl('${uri.origin}/api/v1');
    if (norm != null) {
      return norm;
    }
  }
  return defaultWebFeedFallbackUrl;
}

/// True when [raw] resolves to the legacy desktop official feed URL (`master.rehlsw.workers.dev/v1`).
bool isLegacyOfficialFeedUrl(String? raw) {
  final norm = normalizeFeedUrl(raw ?? '');
  final official = normalizeFeedUrl(defaultSteamFeedUrl);
  return norm != null && official != null && norm.toLowerCase() == official.toLowerCase();
}

/// Resolves the active Web Lite feed URL, migrating any legacy saved `master.rehlsw.workers.dev/v1`
/// to the same-origin `/api/v1` default while keeping `off`/`none` and custom third-party URLs intact.
String webFeedUrlFrom(String? saved, {Uri? baseUri}) {
  final fallback = webDefaultFeedUrl(baseUri);
  final savedTrim = (saved ?? '').trim();
  if (savedTrim.isEmpty) {
    return fallback;
  }
  if (isFeedDisabled(savedTrim)) {
    return '';
  }
  final norm = normalizeFeedUrl(savedTrim);
  if (norm == null || isLegacyOfficialFeedUrl(norm)) {
    return fallback;
  }
  return norm;
}

/// True when any part of the online source of [d] is a Steam list, whatever stands before it (`dpmaster:x;valve:y`).
bool hasSteamFeed(GameDef? d) => d != null && d.onlineSource.split(';').any((p) => p.trim().startsWith('valve:'));

/// Classic non-Steam games published to the static feed for read-only web browsing.
const Set<String> webClassicFeeds = <String>{
  'callofduty4',
  'halflife_won',
  'netquake',
  'quakeworld',
  'quake2',
  'quake3',
  'ut99',
  'samp',
  'teeworlds',
};

/// True when the web version can load a static server list for [d] (Steam feed or a snapshot game).
bool hasWebFeed(GameDef? d, {Set<String>? feedGames}) => hasSteamFeed(d) || (d != null && (feedGames ?? webClassicFeeds).contains(d.key));

/// Where a Connect of the web version leads: the join page of the game, Steam, or the desktop app.
enum WebJoinKind { page, steam, desktop }

/// The link that joins [r]; null when its address cannot be joined.
({WebJoinKind kind, String url})? webJoinOf(Catalog catalog, ServerRecord r) {
  if (r.invite.isNotEmpty) {
    return validWardogsJoinUrl(r.invite) ? (kind: WebJoinKind.page, url: r.invite) : null;
  }
  if (!safeJoinAddress(r.host, r.port)) {
    return null;
  }
  final d = catalog.byName(r.game);
  final steam = d == null || !hasSteamFeed(d) ? null : _steamLink(catalog, d, r);
  if (steam != null) {
    return (kind: WebJoinKind.steam, url: steam);
  }
  // read back as the desktop app will read it
  final link = DeepLink.parse(DeepLink('join', r.host, r.port, d?.key ?? '').canonical);
  return link == null ? null : (kind: WebJoinKind.desktop, url: link.canonical);
}

String? _steamLink(Catalog catalog, GameDef d, ServerRecord r) {
  final app = d.steamApp;
  if (d.key == 'vrising') {
    return vrisingConnectUrl(
      ipv4: r.host,
      gamePort: r.port,
      queryPort: r.queryPort,
      expectPassword: r.password,
      appId: app > 0 ? app : vrisingSteamAppId,
    );
  }
  // these take no steam://connect: Steam starts them with the join arguments
  if (steamRuns(d) || steamNoConnect.contains(d.key)) {
    if (app <= 0) {
      return null;
    }
    final t = JoinTemplates(catalog);
    final rawArgs = joinArgsFor(t, d, r.host, r.port, mod: r.folder.isNotEmpty ? r.folder : t.defaultMod(d), qport: r.queryPort);
    return steamRunUrl(app, stripOwnSteamGameArg(app, rawArgs));
  }
  final connectPort = r.queryPort >= 1 && r.queryPort <= 65535 ? r.queryPort : r.port;
  final v6 = parseIPv6(r.host);
  final hostText = v6 != null ? '[${formatIPv6(v6)}]' : r.host;
  final url = 'steam://connect/$hostText:$connectPort';
  return steamUrlRx.hasMatch(url) ? url : null;
}
