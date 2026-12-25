/// What the Servers window shows besides the rows (05-server-lists L14, L23 to L30): tabs, columns, count lines, sidebar, refresh numbers.
library;

import 'dart:math';

import '../common/text.dart';
import 'server_rows.dart';

/// L24: tabs in order with their setting ids.
const List<(String, int)> serverTabs = [('Internet', 0), ('Favorites', 1), ('History', 4), ('Lan', 2)];
int? tabId(String name) => serverTabs.where((t) => t.$1 == name).map((t) => t.$2).firstOrNull;

/// L25: columns, default widths; Servers takes the rest (at least 60 px).
const List<String> serverColumns = ['#', 'Servers', 'Game', 'Mode', 'Players', 'Map', 'Latency', 'Version', 'IP address'];
const Map<String, int> columnWidths = {'Mode': 102, 'Game': 95, 'Players': 75, 'Map': 110, 'Latency': 53, 'IP': 139, 'Version': 79};
const int minServersWidth = 60;

/// The width of the Servers column in a list of [total] px ([ip]: the IP column is shown); # is [numberWidth].
int serversWidth(int total, {bool ip = true, int numberWidth = 30}) {
  var rest = total - numberWidth;
  columnWidths.forEach((k, v) {
    if (k != 'IP' || ip) rest -= v;
  });
  return max(minServersWidth, rest);
}

/// L26: refresh numbers.
const int refreshDefaultSeconds = 180, refreshCheckSeconds = 10, refreshEntriesMax = 400, quickRefreshMax = 5000;
const int quickRefreshParallel = 128, autoQuickRowsMax = 50, autoQuickGapSeconds = 300, lanRepingParallel = 16, joinFirstQueryMs = 1500;

/// `servers.refreshSeconds`: 30 to 3600, default 180.
int refreshSeconds(String? setting) {
  final n = int.tryParse(setting?.trim() ?? '');
  return n == null ? refreshDefaultSeconds : n.clamp(30, 3600);
}

/// L26: an Internet list from the cache is asked again in the background (50 rows or fewer, not within 300 s).
bool autoQuickRefresh(int rows, int secondsSinceLast) => rows > 0 && rows <= autoQuickRowsMax && secondsSinceLast >= autoQuickGapSeconds;

/// L27: what is kept.
const List<String> persistedFiles = ['favorites.json', 'history.json', 'servers.cache.json'];
const int cacheSchema = 2, cacheListsMax = 16;

String _thousands(int n) {
  final s = n.abs().toString();
  final sb = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) sb.write(',');
    sb.write(s[i]);
  }
  return sb.toString();
}

/// L23: the count line of the old looks.
String countText({int shown = 0, int fakeHidden = 0, String lastUpdated = '', bool scanning = false, String master = '', int answered = 0, int listed = 0, String? tab, String lastRefresh = ''}) {
  if (tab == 'Favorites' || tab == 'Lan') return 'Last refresh: $lastRefresh';
  if (scanning) return 'Asking $master   $answered of $listed servers answered';
  return '${counted(shown, 'server')}${fakeHidden > 0 ? ' ($fakeHidden fake hidden)' : ''}   Last updated: $lastUpdated';
}

/// L23 (vector skins): one line with the time only; the Lists tab counts games; the link part when fakes were hidden.
(String, String?) countTextVector({required String tab, int shown = 0, int fakeHidden = 0, int entries = 0, int games = 0, required String at}) {
  if (tab == 'Lists') return ('${counted(entries, 'server')} in ${counted(games, 'game')}   Last updated: $at', null);
  final link = fakeHidden > 0 ? '$fakeHidden fake hidden' : null;
  return ('${counted(shown, 'server')}${link != null ? ' ($link)' : ''}   Last updated: $at', link);
}

/// L28: the games used, newest first, 8 shown (50 kept).
List<String> mruGames(Iterable<(String, DateTime)> used, {int shown = 8}) {
  final last = <String, DateTime>{};
  for (final (g, at) in used) {
    final o = last[g];
    if (o == null || at.isAfter(o)) last[g] = at;
  }
  final l = last.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return [for (final e in l.take(50).take(shown)) e.key];
}

/// L28: the sidebar games, 8 shown: installed games first, then the others, each part by name (L14 order); which games:
/// the installed ones, then the most recently used, then [defaults]. A click never moves a game.
List<String> sidebarOrder({Set<String> installed = const {}, Iterable<(String, DateTime)> used = const [], Iterable<String> defaults = const [], int shown = 8}) {
  final pick = <String>[];
  void add(String g) {
    if (pick.length < shown && !pick.contains(g)) pick.add(g);
  }

  orderGames(installed).forEach(add);
  mruGames(used, shown: 50).forEach(add);
  defaults.forEach(add);
  return [...orderGames(pick.where(installed.contains)), ...orderGames(pick.where((g) => !installed.contains(g)))];
}

/// L1: what a row draws dim: a server that did not answer the whole row; an empty one (asked, 0 players,
/// slots known) only its players text. Returns (whole row, players text).
(bool, bool) rowDim({required bool online, required bool asked, required int players, required int slots}) =>
    (!online, online && asked && players == 0 && slots > 0);

/// L0: the status during a streaming scan, "Scanning: 420 of 1,800 servers".
String scanStatus(int done, int total) => 'Scanning: ${_thousands(min(done, total))} of ${_thousands(total)} servers';

/// L0: the latency cell of a row: "..." pending (not asked yet), "no answer" (asked, silent), else "N ms".
String latencyCell({required bool asked, required bool online, required int ping}) =>
    !online ? 'no answer' : (ping > 0 ? '$ping ms' : (asked ? '-' : '...'));

/// L29: the count pill of a game: rows its list shows (fakes hidden), none until listed.
String? countPill(int? listed, int fakeHidden) => listed == null ? null : _thousands(max(0, listed - fakeHidden));

/// L29: a sidebar game row: text, dim, pill.
(String, bool, String?) sidebarRow(String game, {required bool installed, required bool freeClient, int? count}) =>
    (freeClient ? '$game free' : game, !installed && !freeClient, count == null ? null : _thousands(count));

/// L30: "N minutes ago", "N hours ago", "yesterday", "N days ago".
String sinceText(DateTime at, DateTime now) {
  // L30d: a time after now (the clock jumped) is no negative count
  if (at.isAfter(now)) return '0 minutes ago';
  final d = now.difference(at);
  // calendar days as UTC dates: a 23 or 25 hour day (daylight saving) still counts as one (L30e)
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  if (days == 0) {
    if (d.inMinutes < 60) return '${counted(max(0, d.inMinutes), 'minute')} ago';
    return '${counted(d.inHours, 'hour')} ago';
  }
  if (days == 1) return 'yesterday';
  return '$days days ago';
}

/// L30: the 3 newest History entries with their time.
List<String> recentRows(List<(String, DateTime)> history, DateTime now, {int shown = 3}) {
  final l = List.of(history)..sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final (n, at) in l.take(shown)) '$n  ${sinceText(at, now)}'];
}

/// L24 (D4): the Lists sidebar: every list with its count, then "+ New list".
List<String> listsSidebar(List<(String, int)> lists) => [for (final (n, c) in lists) '$n $c', '+ New list'];

/// L28 (D1): the all-games panel groups.
List<String> allGamesGroups(int installed, int catalog) => ['Installed  $installed', 'All games  $catalog'];

/// L28: games of the panel for a typed filter (ignoring case).
List<String> allGamesFilter(Iterable<String> games, String filter) =>
    [for (final g in games) if (filter.isEmpty || g.toLowerCase().contains(filter.toLowerCase())) g];

/// L14: the extra entries of the game choice.
const List<(String, String, String)> virtualGames = [
  ('Counter-Strike 1.5', 'Half-Life (WON)', 'cstrike|cstrk*'),
];
const String internetNoGameHint = 'Choose a game in the filter below to list its internet servers.';

/// L14: the mod sub entries of a GoldSrc game with 2 or more folders: the 20 biggest, "Mod name (folder)  [rows]".
List<String> modEntries(List<(String, int)> folders, String Function(String folder) display) {
  if (folders.length < 2) return const [];
  final l = List.of(folders)..sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final (f, n) in l.take(20)) '${display(f)}  [$n]'];
}

/// L14: what another game choice clears.
const List<String> gameChangeClears = ['Version', 'Mode', 'Map', 'Name'];
