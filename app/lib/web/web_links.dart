import 'package:rehlsw_core/rehlsw_core.dart';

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
    return steamRunUrl(app, joinArgsFor(t, d, r.host, r.port, mod: r.folder.isNotEmpty ? r.folder : t.defaultMod(d), qport: r.queryPort));
  }
  final connectPort = r.queryPort >= 1 && r.queryPort <= 65535 ? r.queryPort : r.port;
  final url = 'steam://connect/${r.host}:$connectPort';
  return steamUrlRx.hasMatch(url) ? url : null;
}
