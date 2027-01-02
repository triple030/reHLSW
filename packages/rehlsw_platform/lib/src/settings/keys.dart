/// Every `Ini` key of 13 with default and range. bool = "1" / "0" (only "1" is true, S9).
library;

enum KeyKind { boolean, integer, text, choice, list }

class KeyDef {
  const KeyDef(this.key, this.kind, this.def, {this.min, this.max, this.values = const [], this.maxItems, this.maxChars});
  final String key;
  final KeyKind kind;

  /// The default as stored text ("1"/"0" for bool).
  final String def;
  final int? min, max;
  final List<String> values;
  final int? maxItems, maxChars;
}

/// Default interval (seconds) for periodic visible-server auto-refresh (`srv.autoRefreshSeconds`).
const int defaultAutoRefreshSeconds = 60;

/// Allowed interval choices (seconds) for periodic visible-server auto-refresh (`0` = Off).
const List<int> autoRefreshIntervalChoices = <int>[0, 30, 60, 120, 300];

/// Parses a stored `srv.autoRefreshSeconds` value consistently across Settings UI and ServersModel.
/// Absent/empty/unrecognized values default to [defaultAutoRefreshSeconds]; `'0'` is Off; `1..29` clamps to `30`.
int parseAutoRefreshSeconds(String? raw) {
  if (raw == null) return defaultAutoRefreshSeconds;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return defaultAutoRefreshSeconds;
  final parsed = int.tryParse(trimmed);
  if (parsed == null) return defaultAutoRefreshSeconds;
  if (parsed <= 0) return 0;
  if (parsed < 30) return 30;
  return autoRefreshIntervalChoices.contains(parsed) ? parsed : defaultAutoRefreshSeconds;
}

/// Keys with one value; keys ending in `.` take a suffix (one key per tab, game, host ...).
const List<KeyDef> keyTable = [
  KeyDef('app.startWindow', KeyKind.choice, 'Servers', values: ['Main', 'Last', 'Servers', 'Games', 'Settings']),
  KeyDef('app.lastWindow', KeyKind.list, '', values: ['Servers', 'Games']),
  KeyDef('app.closeOnLaunch', KeyKind.boolean, '0'),
  KeyDef('ui.skin', KeyKind.text, 'reHLSW'),
  KeyDef('ui.theme', KeyKind.text, 'reHLSW Dark'),
  KeyDef('ui.opacity', KeyKind.integer, '100', min: 60, max: 100),
  KeyDef('ui.density', KeyKind.choice, 'compact', values: ['compact', 'default', 'large']),
  KeyDef('ui.smooth', KeyKind.boolean, '0'),
  KeyDef('ui.font', KeyKind.text, '', maxChars: 120),
  KeyDef('ui.toolbar.icons', KeyKind.choice, 'text', values: ['text', 'icons']),
  KeyDef('geo.enabled', KeyKind.boolean, '1'),
  KeyDef('servers.refreshSeconds', KeyKind.integer, '180', min: 30, max: 3600),
  KeyDef('srv.autoRefreshSeconds', KeyKind.choice, '60', values: ['0', '30', '60', '120', '300']),
  KeyDef('srv.hideDead', KeyKind.boolean, '0'),
  KeyDef('srv.hideFake', KeyKind.boolean, '1'),
  KeyDef('srv.hideFakePlayers', KeyKind.boolean, '1'),
  KeyDef('srv.tab', KeyKind.integer, '-1', min: -1, max: 1000),
  KeyDef('srv.game.', KeyKind.text, ''),
  KeyDef('srv.scroll.', KeyKind.text, ''), KeyDef('srv.sel.', KeyKind.text, ''),
  KeyDef('srv.quickadd.fav', KeyKind.boolean, '1'),
  KeyDef('srv.ip', KeyKind.boolean, '1'),
  KeyDef('srv.hide', KeyKind.list, '', maxItems: 20),
  KeyDef('srv.extraCols', KeyKind.list, '', maxItems: 20),
  KeyDef('srv.order.', KeyKind.list, '', maxItems: 30),
  KeyDef('srv.f.geoRegion', KeyKind.text, '', maxChars: 40),
  KeyDef('srv.f.geoCountry', KeyKind.text, '', maxChars: 64),
  KeyDef('srv.f.minPlayers', KeyKind.text, '', maxChars: 3),
  KeyDef('srv.f.maxPlayers', KeyKind.text, '', maxChars: 3),
  KeyDef('srv.splitEuRegions', KeyKind.boolean, '0'),
  KeyDef('srv.filterByCountry', KeyKind.boolean, '0'),
  KeyDef('srv.resetFiltersOnGameSwitch', KeyKind.boolean, '0'),
  KeyDef('srv.f.noBots', KeyKind.boolean, '0'),
  KeyDef('srv.f.l4d2Official', KeyKind.boolean, '0'),
  KeyDef('gi.cvars', KeyKind.boolean, '1'),
  KeyDef('gi.window.cvars', KeyKind.boolean, '0'),
  KeyDef('gi.players', KeyKind.boolean, '1'),
  KeyDef('lan.installedOnly', KeyKind.boolean, '0'),
  KeyDef('lan.knownHosts', KeyKind.list, '', maxItems: 32),
  KeyDef('lan.knownServers', KeyKind.list, '', maxItems: 200),
  KeyDef('lists.off.', KeyKind.list, '', maxItems: 50),
  KeyDef('masters.feedUrl', KeyKind.text, '', maxChars: 512),
  KeyDef('join.mode.', KeyKind.choice, '', values: ['', 'direct', 'launcher']),
  KeyDef('join.pick.', KeyKind.text, ''),
  KeyDef('redist.skip.', KeyKind.boolean, '0'),
  KeyDef('games.availableClosed', KeyKind.boolean, '0'),
  KeyDef('games.picker.installedOnly', KeyKind.boolean, '0'),
  KeyDef('games.pinned', KeyKind.list, '', maxItems: 2000),
  KeyDef('games.recent', KeyKind.list, '', maxItems: 10),
  KeyDef('win.', KeyKind.text, '', maxChars: 40),
  KeyDef('hint.steamKey', KeyKind.boolean, '0'),
  KeyDef('links.register', KeyKind.text, ''),
  KeyDef('update.url', KeyKind.text, ''),
  KeyDef('update.auto', KeyKind.text, ''),
  KeyDef('update.lastCheck', KeyKind.text, ''),
  KeyDef('update.published', KeyKind.text, ''),
  KeyDef('update.last_version', KeyKind.text, ''),
  KeyDef('update.etag', KeyKind.text, ''),
  KeyDef('secret.', KeyKind.text, ''),
];

/// Legacy keys and prefixes the program ignores: read without error and never written back (13 S10a).
const List<String> droppedKeys = [
  'classic.', 'tour.done', 'welcome.done', 'telemetry.', 'content.', 'masters.custom.', 'backend.', 'news.', 'lists.service', //
  'chat.', 'friends.', 'irc.', 'notify.', 'toast.', 'theme', 'c.', 'lan.beacon', 'srv.games', 'srv.gamesW',
];

/// Keys that hold their own value only: the switch is on unless the value is "0" (update.auto).
const List<String> onUnlessZero = ['update.auto'];

final Map<String, KeyDef> _byKey = {for (final k in keyTable) k.key: k};

/// The definition of a key (exact, else the longest prefix ending in `.`); null = unknown (kept as it is, S10).
KeyDef? keyDef(String key) {
  final d = _byKey[key];
  if (d != null) return d;
  KeyDef? best;
  for (final k in keyTable) {
    if (k.key.endsWith('.') && key.startsWith(k.key) && (best == null || k.key.length > best.key.length)) best = k;
  }
  return best;
}

bool isDroppedKey(String key) => droppedKeys.any((d) => d.endsWith('.') ? key.startsWith(d) : key == d);
