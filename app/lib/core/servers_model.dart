import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:rehlsw_core/rehlsw_core.dart' hide internetList, sourcesOff;
import 'package:rehlsw_platform/pure.dart' as plat;

import 'cache_io.dart' if (dart.library.js_interop) 'cache_web.dart';
import 'found_server.dart';
import 'geo_service.dart';
import 'host_caps.dart';
import 'lang.dart' show trLimits;
import 'letter_jump.dart';
import 'queries_adapter.dart';
import 'rows.dart';
import 'server_net.dart';

part 'servers_model_filter.dart';
part 'servers_model_lists.dart';
part 'servers_model_scan.dart';

/// Tabs of the Servers window (L24) with their setting ids.
enum ServersTab {
  internet('Internet', 0),
  lists('Lists', 1),
  history('History', 4),
  lan('LAN', 2);

  const ServersTab(this.label, this.id);
  final String label;
  final int id;
}

/// The line shown while the port of [host] is looked for (05 L18b, L18c).
String lookingLine(String host) => 'Looking for the port of $host ...';

/// The Internet list of one game.
class GameList {
  GameList(this.game);
  final String game;
  final List<ListRow> rows = <ListRow>[];
  DateTime? at;
  int leftOut = 0;
  List<FakeEntry> log = const [];
  String note = '';
  bool scanning = false;
  bool quickScanning = false;
  bool incomplete = false;
  String status = '';
  DateTime? lastAuto;

  /// Each source of the last scan (03 rule 65).
  List<SourceSeen> sources = const [];

  /// Servers asked and answered so far in this scan (L23 "A of L servers answered"); 0 asked = no count yet.
  int asked = 0, answered = 0;

  /// Rows the sources listed in this scan (05 L0 streaming); 0 = none streamed.
  int listed = 0;

  /// Actual probe target for progress display (mega-feed, quickRefresh, or shared-carrier scan); 0 falls back to [listed].
  int probeTarget = 0;

  /// True while scanning shared-carrier masters (e.g. Doom / Doom II) where carrier answers are filtered by IWAD.
  bool sharedCarrierScan = false;

  /// Denominator for scan progress status and progress bar.
  int get scanTotal => probeTarget > 0
      ? math.max(probeTarget, math.max(asked, answered))
      : (listed > 0 || sharedCarrierScan ? math.max(listed, math.max(asked, answered)) : 0);

  /// Monotonic token incremented on each scan start or stop to invalidate cancelled scans.
  int scanGen = 0;

  /// Active streaming buffer while an Internet scan is running; null when idle.
  _ScanStream? _stream;

  /// Last static feed snapshot `updated` timestamp and the monotonic clock when it was first seen.
  DateTime? _feedSnapshotStamp;
  Duration? _feedSnapshotMono;

  /// Monotonic generation bumped when [rows] or their fake status changes.
  int version = 0;
  int _statsVersion = -1;
  int _statsLen = -1;
  int _statsCatalogGen = -1;
  ListRow? _statsLast;
  int _fakeCountCache = 0;
  Map<String, (int, int)> _folderStats = const <String, (int, int)>{};
  List<MapEntry<String, int>> _modsCache = const <MapEntry<String, int>>[];
  Map<String, (int, int)> _wardogsTierStats = const <String, (int, int)>{};
  Map<String, Map<String, (int, int)>> _wardogsRegionStats = const <String, Map<String, (int, int)>>{};
  Set<String> _valveClusterIps = const <String>{};
  int _valveClusterVersion = 0;

  static const Set<String> _standaloneSteamModGuard = <String>{
    'counterstrike_go',
    'garrysmod',
    'blackmesa',
    'spaceengineers',
  };

  static bool _isKnownOwnMod(JoinTemplates? jt, GameDef? d, String fl) {
    if (jt == null || d == null) return false;
    final table = jt.mods[d.key];
    if (table is Map && table[fl] is String && (table[fl] as String).isNotEmpty) return true;
    final rk = jt.rawKey(d);
    if (rk.isNotEmpty && rk != d.key) {
      final rawTable = jt.mods[rk];
      if (rawTable is Map && rawTable[fl] is String && (rawTable[fl] as String).isNotEmpty) {
        if (rk != 'HL' && rk != 'HLWON' && rk != 'HL2') return true;
        final folders = d.folders;
        if (folders != null && folders.any((x) => x.toLowerCase() == fl)) return true;
      }
    }
    return false;
  }

  static List<MapEntry<String, int>> _finalizeModEntries(
    String game,
    GameDef? d,
    Catalog? catalog,
    JoinTemplates? jt,
    Map<String, int>? modCounts,
    int totalGameRows,
  ) {
    if (modCounts == null || modCounts.isEmpty) {
      return const <MapEntry<String, int>>[];
    }
    final hasOwnMods = jt != null && d != null && jt.mods[d.key] is Map && (jt.mods[d.key] as Map).isNotEmpty;
    final fixedFolderStandalone = d != null &&
        (_standaloneSteamModGuard.contains(d.key) ||
            (d.folders != null && d.folders!.isNotEmpty && !hasOwnMods));
    if (fixedFolderStandalone) {
      final minCount = math.max(2, (totalGameRows * 0.02).ceil());
      final foreignFolders = catalog == null
          ? const <String>{}
          : <String>{
              for (final other in catalog.games)
                if (other.key != d.key && other.folders != null)
                  for (final f in other.folders!) f.toLowerCase(),
            };
      modCounts.removeWhere(
        (fl, count) => !_isKnownOwnMod(jt, d, fl) && (foreignFolders.contains(fl) || count < minCount),
      );
    }
    if (modCounts.isEmpty) {
      return const <MapEntry<String, int>>[];
    }
    if (modCounts.length == 1 && modCounts.values.single >= totalGameRows) {
      return const <MapEntry<String, int>>[];
    }
    final top = modCounts.entries.toList()
      ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    return <MapEntry<String, int>>[
      for (final e in top.take(20)) MapEntry<String, int>('$game${_ServersModelBase.modSep}${e.key}', e.value),
    ];
  }

  void bump() {
    version++;
    _statsVersion = -1;
  }

  void _ensureStats({Catalog? catalog, JoinTemplates? templates}) {
    final len = rows.length;
    final last = len == 0 ? null : rows[len - 1];
    final catGen = catalog?.generation ?? -1;
    if (_statsVersion == version && _statsLen == len && _statsCatalogGen == catGen && identical(_statsLast, last)) {
      return;
    }
    _statsVersion = version;
    _statsLen = len;
    _statsCatalogGen = catGen;
    _statsLast = last;
    final d = catalog?.byName(game);
    final jt = templates ?? (catalog == null ? null : JoinTemplates(catalog));
    var fakes = 0;
    var totalGameRows = 0;
    Map<String, (int, int)>? folderStats;
    Map<String, int>? modCounts;
    Map<String, (int, int)>? wdTiers;
    Map<String, Map<String, (int, int)>>? wdRegions;
    Map<String, Set<int>>? valveIpPorts;
    Map<String, Set<String>>? valveIpNames;
    final isWardogs = game.toLowerCase() == 'wardogs';
    final isL4d2 = isL4d2GameName(game);
    for (var i = 0; i < len; i++) {
      final r = rows[i];
      if (r.rec.game == game) {
        totalGameRows++;
      }
      final isFake = r.fake != null;
      if (isFake) fakes++;
      if (isL4d2 && !isFake) {
        final mx = r.rec.max;
        final validMax = r.asked ? (mx == 4 || mx == 8) : (mx == 0 || mx == 4 || mx == 8);
        if (validMax && r.rec.host.isNotEmpty && r.rec.port > 0 && isL4d2OfficialValveName(r.rec.name)) {
          valveIpPorts ??= <String, Set<int>>{};
          valveIpNames ??= <String, Set<String>>{};
          (valveIpPorts[r.rec.host] ??= <int>{}).add(r.rec.port);
          (valveIpNames[r.rec.host] ??= <String>{}).add(r.rec.name.trim());
        }
      }
      if (isWardogs) {
        final tier = r.row.wardogsTier;
        if (tier.isNotEmpty) {
          wdTiers ??= <String, (int, int)>{};
          final prevT = wdTiers[tier];
          wdTiers[tier] = prevT == null ? (1, isFake ? 1 : 0) : (prevT.$1 + 1, prevT.$2 + (isFake ? 1 : 0));
          final region = r.row.wardogsRegionKey;
          if (region.isNotEmpty) {
            wdRegions ??= <String, Map<String, (int, int)>>{};
            final byReg = wdRegions[tier] ??= <String, (int, int)>{};
            final prevR = byReg[region];
            byReg[region] = prevR == null ? (1, isFake ? 1 : 0) : (prevR.$1 + 1, prevR.$2 + (isFake ? 1 : 0));
          }
        }
      }
      final folder = r.rec.folder.trim();
      if (folder.isNotEmpty) {
        final fl = folder.toLowerCase();
        folderStats ??= <String, (int, int)>{};
        final prev = folderStats[fl];
        folderStats[fl] = prev == null ? (1, isFake ? 1 : 0) : (prev.$1 + 1, prev.$2 + (isFake ? 1 : 0));
        if (r.rec.game == game) {
          modCounts ??= <String, int>{};
          modCounts[fl] = (modCounts[fl] ?? 0) + 1;
        }
      }
    }
    if (modCounts != null && jt != null && d != null) {
      modCounts.removeWhere((fl, _) => jt.isBaseFolder(d, fl));
    }
    _fakeCountCache = fakes;
    _folderStats = folderStats ?? const <String, (int, int)>{};
    _wardogsTierStats = wdTiers ?? const <String, (int, int)>{};
    _wardogsRegionStats = wdRegions ?? const <String, Map<String, (int, int)>>{};
    final prevClusters = _valveClusterIps;
    if (valveIpPorts == null || valveIpNames == null) {
      _valveClusterIps = const <String>{};
    } else {
      final clusters = <String>{
        for (final e in valveIpPorts.entries)
          if (e.value.length >= l4d2ValveClusterMinCount &&
              (valveIpNames[e.key]?.length ?? 0) >= l4d2ValveClusterMinCount)
            e.key,
      };
      _valveClusterIps = clusters.isEmpty ? const <String>{} : clusters;
    }
    if (prevClusters.length != _valveClusterIps.length || !prevClusters.containsAll(_valveClusterIps)) {
      _valveClusterVersion++;
    }
    _modsCache = _finalizeModEntries(game, d, catalog, jt, modCounts, totalGameRows);
  }

  /// The status line while scanning: "Scanning: N of M servers" while rows stream or quickRefresh runs, else what is asked, then
  /// "A of L servers answered".
  String get statusLine {
    final total = scanTotal;
    if (total > 0) {
      return scanStatus(sharedCarrierScan ? asked : answered, total);
    }
    if (asked > 0) {
      return '$status   ${ServersModel.formatCount(answered)} of ${ServersModel.formatCount(asked)} servers answered';
    }
    return status;
  }
}

/// One row of the Server sources window: name, Listed, Fake, Provided by (03 rule 65).
class SourceRow {
  const SourceRow(this.name, this.listed, this.fakes, this.by);
  final String name, listed, fakes, by;
}

/// Latency choices of the filter (L5): label and the highest ping.
const List<(String, int)> latencyChoices = [('All', 0), ('< 50', 50), ('< 100', 100), ('< 150', 150), ('< 250', 250)];

/// Sort columns of the core (L15) plus optional metadata columns.
const List<String> sortColumns = [
  '#',
  'servers',
  'game',
  'mode',
  'players',
  'map',
  'latency',
  'version',
  'ip',
  'country',
  'anticheat',
  'addons',
  'limits',
];

/// Base state and core operations of [ServersModel]; scan, filter, and list operations live in mixin parts.
abstract class _ServersModelBase extends ChangeNotifier {
  _ServersModelBase({
    required this.catalog,
    required ServerNet net,
    required this.settings,
    required this.fs,
    required this.userDir,
    VoidCallback? save,
    DateTime Function()? now,
    Duration Function()? mono,
    this.queryResolve,
  }) : _save = save ?? (() {}),
       _mono = mono ?? _monoOf(now),
       now = now ?? DateTime.now,
       icons = GameIcons(catalog) {
    this.net = net.queries != null
        ? ChallengeReusingServerNet(net, adapter: queryAdapter, isTrafficPaused: () => isTrafficPaused)
        : net;
  }

  final Catalog catalog;
  late final JoinTemplates _joinTemplates = JoinTemplates(catalog);
  final GoldsrcQueryAdapter queryAdapter = GoldsrcQueryAdapter();
  late final ServerNet net;
  final plat.Settings settings;
  final plat.Fs fs;
  final String userDir;
  final VoidCallback _save;
  final DateTime Function() now;

  /// Time that only runs forward, for how long something lasts (a notice, a redraw gap): the system clock can be set
  /// back or forward while the program runs (05 L32a). [now] is for times of day and stored dates only.
  final Duration Function() _mono;

  /// The running time, for the parts of the window that stamp an answer or ask how old one is.
  Duration mono() => _mono();

  /// The running time: a stopwatch; under a test's own clock the time since the model was made.
  static Duration Function() _monoOf(DateTime Function()? now) {
    if (now == null) {
      final sw = Stopwatch()..start();
      return () => sw.elapsed;
    }
    final from = now();
    return () => now().difference(from);
  }

  final GameIcons icons;

  /// Host name to IPv4 for Steam joins (07 J5); null in tests.
  final Future<String?> Function(String host, int timeoutMs)? queryResolve;

  /// A server named by a link (J11): asked once (the game from the link or from its answer), shown selected in the
  /// Internet list of its game; null when it does not answer.
  Future<ListRow?> showServer(String host, int port, String gameKey) async {
    final d = gameKey.isEmpty ? null : catalog.byKey(GameKeys.norm(gameKey));
    ServerRecord? f;
    try {
      f = await net.probe(d, host, port, 0);
    } on Object {
      f = null;
    }
    if (_disposed) {
      return null;
    }
    final found = d?.name ?? (f == null ? null : catalog.byName(f.game)?.name);
    // a Doom carrier's answer shows under Doom or Doom II (03 rule 20a)
    final game = found == null ? null : shownGameName(catalog, found, f?.map ?? '', iwad: f?.raw?['iwad'] ?? '');
    if (f == null || game == null) {
      note = 'The server $host:$port did not answer.';
      _changed(view: false);
      return null;
    }
    setTab(ServersTab.internet);
    if (realOf(this.game).$1 != game) {
      chooseGame(game);
    }
    _loadDeferredGame(game);
    final g = _ensureInternet(game);
    final rec = f.copyWith(host: host, port: port, game: game);
    var row = g.rows.where((r) => r.key == rowKey(host, port)).firstOrNull;
    if (row == null) {
      row = ListRow(rec, query: queryOf(_families, catalog, rec), no: g.rows.length)
        ..answeredAt = now()
        ..answeredMono = _mono();
      if (rec.pingMs > 0) {
        row.pings.add(rec.pingMs);
      }
      g.rows.add(row);
      g.at ??= now();
    } else {
      row.answer(rec, at: now(), mono: _mono());
    }
    g._stream?.directRows.add(row);
    g.bump();
    _changed();
    select(row);
    return row;
  }

  // Sources (03 rule 65).

  bool _eligibleForNonSteamFeed(GameDef d) {
    if (d.key == 'wardogs' || !hasFeedUrl()) {
      return false;
    }
    final source = scanSource(catalog, d);
    if (source != d.onlineSource) {
      return false;
    }
    final parts = sourceParts(source);
    if (parts.isEmpty || parts.any((p) => p == 'valve' || p.startsWith('valve:'))) {
      return false;
    }
    for (final part in parts) {
      final kind = part.split(':').first;
      if (kind == 'ddnet' || kind == 'openmp') {
        return false;
      }
      final slot = scanSlot(kind, d.key);
      if (slot != null && userSlotEntries(catalog, slot).isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  bool _usesNonSteamFeed(GameDef d) => _eligibleForNonSteamFeed(d) && net.hasFeedGame(d.key);

  /// The sources of a game: master hosts of its source parts (the shared lists for dpmaster, won2, GameSpy,
  /// UT2004 and Steam), at most 50; "Steam" for a Valve source. Master servers of the user (03 rule 61a) stand in
  /// place of the built-in ones of their slot, as the scan asks them.
  List<String> sourcesOf(String game) {
    final d = catalog.byName(realOf(game).$1);
    if (d == null) {
      return const [];
    }
    final out = <String>[];
    void add(String h) {
      final n = masterSlash(h.trim()).split('/').first;
      if (n.isNotEmpty && out.length < 50 && !out.any((x) => x.toLowerCase() == n.toLowerCase())) {
        out.add(n);
      }
    }

    if (_usesNonSteamFeed(d)) {
      add('reHLSW Master');
    }
    // 03 rule 63a: a game without a built-in source shows the source its own slot gives
    final source = scanSource(catalog, d);
    final ownSlot = source != d.onlineSource;
    for (final part in sourceParts(source)) {
      final kind = part.split(':').first;
      final shared = const {
        'dpmaster': 'dpmaster',
        'won2': 'won2',
        'gs1': 'gamespy',
        'gsm': 'gamespy',
        'ut2k4': 'ut2k4',
        'valve': 'steam',
        'steam': 'steam',
      }[kind];
      if (kind == 'valve' || kind == 'steam') {
        add('Steam');
      }
      final slot = ownSlot ? 'game:${d.key}' : scanSlot(kind, d.key);
      final own = slot == null ? const <String>[] : userSlotEntries(catalog, slot);
      if (own.isNotEmpty) {
        own.forEach(add);
      } else if (shared != null) {
        (catalog.masterLists[shared] ?? const <String>[]).forEach(add);
      } else {
        sourceHosts(part).forEach(add);
      }
    }
    return out;
  }

  /// True when an enabled source [name] will actually be queried during an active scan of [d].
  bool _isQueriedSource(GameDef? d, String name) {
    if (d == null) {
      return true;
    }
    final k = name.toLowerCase();
    if (k == 'rehlsw master') {
      return _usesNonSteamFeed(d);
    }
    final source = scanSource(catalog, d);
    final parts = sourceParts(source);
    final hasValve = parts.any((p) => p.startsWith('valve:'));
    if (k == 'steam') {
      return hasValve && (hasSteamKey() || hasFeedUrl());
    }
    if (!hasValve && _usesNonSteamFeed(d) && !sourcesOff(d.name).contains('rehlsw master')) {
      return false;
    }
    if (!hasValve || parts.any((p) => !p.startsWith('valve:') && !p.startsWith('steam:'))) {
      return true;
    }
    final filters = [
      for (final p in parts)
        if (p.startsWith('valve:')) ...valveFilters(p),
    ];
    if (filters.isEmpty) {
      return true;
    }
    final own = userSlotEntries(catalog, source != d.onlineSource ? 'game:${d.key}' : 'valve');
    final entries = own.isNotEmpty ? own : cleanMasterEntries(catalog.masterLists['steam'] ?? const <String>[]);
    final matching = [
      for (final e in entries)
        if (e.split('/').first.toLowerCase() == k) e,
    ];
    if (matching.isEmpty) {
      return true;
    }
    for (final e in matching) {
      for (final fl in filters) {
        if (valvePortFor(e, fl) != null) {
          return true;
        }
      }
    }
    return false;
  }

  /// The rows of the Server sources window: before a scan the names in catalog order; during or after it Listed, Fake
  /// and Provided by of each source, most servers first, then querying or silent ones, then the switched off ones.
  List<SourceRow> sourceRows(String game) {
    final real = realOf(game).$1;
    final names = sourcesOf(game);
    final off = sourcesOff(game);
    final g = _internet[real];
    final scanning = g?.scanning ?? false;
    final seen = {for (final x in g?.sources ?? const <SourceSeen>[]) x.name.toLowerCase(): x};
    if (seen.isEmpty && !scanning) {
      return [for (final n in names) SourceRow(n, off.contains(n.toLowerCase()) ? '-' : '', '', off.contains(n.toLowerCase()) ? 'Off' : '')];
    }
    final d = scanning ? catalog.byName(real) : null;
    final all = <String>[
      ...names,
      for (final x in seen.values)
        if (!names.any((n) => n.toLowerCase() == x.name.toLowerCase())) x.name,
    ];
    int rank(String n) {
      final k = n.toLowerCase();
      final x = seen[k];
      if (off.contains(k) || x?.provider == 'off') {
        return 2;
      }
      if (x == null || x.provider == 'querying' || x.provider == 'no answer' || x.provider == 'refused') {
        return 1;
      }
      return 0;
    }

    final rows = [
      for (final n in all)
        if (off.contains(n.toLowerCase()) || seen[n.toLowerCase()]?.provider == 'off')
          SourceRow(n, '-', '', 'Off')
        else if (seen[n.toLowerCase()] case final x? when x.provider == 'querying')
          SourceRow(n, '...', '', 'Querying...')
        else if (seen[n.toLowerCase()] case final x?)
          SourceRow(n, '${x.count}', x.fakes > 0 ? '${x.fakes}' : '', switch (x.provider) {
            'backend' => 'reHLSW Master',
            'both' => 'Both',
            'no answer' => 'No answer',
            'refused' => 'Key refused',
            _ => 'Master',
          })
        else if (scanning && _isQueriedSource(d, n))
          SourceRow(n, '...', '', 'Querying...')
        else
          SourceRow(n, '', '', ''),
    ];
    final order = {for (var i = 0; i < all.length; i++) all[i]: i};
    rows.sort((a, b) {
      final ra = rank(a.name), rb = rank(b.name);
      if (ra != rb) {
        return ra.compareTo(rb);
      }
      final ca = int.tryParse(a.listed) ?? -1, cb = int.tryParse(b.listed) ?? -1;
      return ca != cb ? cb.compareTo(ca) : order[a.name]!.compareTo(order[b.name]!);
    });
    return rows;
  }

  /// Sources switched off for a game (`lists.off.GAME`, at most 50 names).
  Set<String> sourcesOff(String game) => {
    for (final x in settings.get('lists.off.${realOf(game).$1}').split(','))
      if (x.trim().isNotEmpty) x.trim().toLowerCase(),
  };

  void setSourceOn(String game, String source, bool on) {
    final off = sourcesOff(game);
    on ? off.remove(source.toLowerCase()) : off.add(source.toLowerCase());
    _setting('lists.off.${realOf(game).$1}', off.take(50).join(','));
    _changed(view: false);
  }

  /// 05 L24c: whether a Steam Web API key is saved (the app reads its protected store).
  bool Function() hasSteamKey = () => false;

  /// Whether a static Steam server list feed URL is active (built-in default or user setting).
  bool Function() hasFeedUrl = () => false;

  /// Re-evaluates fake verdicts across all loaded Internet lists (e.g. after remote banlist toggle or refresh).
  void rejudgeInternet() {
    if (_disposed) return;
    var any = false;
    for (final g in _internet.values) {
      if (g.scanning || g.rows.isEmpty) continue;
      final d = catalog.byName(g.game);
      final key = d?.key ?? '';
      judgeRows(g.rows, g.game, mirrors, bans: net.bans, gameKey: key, family: d?.family ?? '', persistFarms: false);
      g.bump();
      any = true;
    }
    if (any) {
      _changed();
    }
  }

  /// 05 L24c: the Steam key hint to show (game key, servers found); the window takes it once.
  (String, int)? steamKeyHint;

  /// The note line of the sources window: live scan progress while scanning, else "A asked, B answered, F fake, N in
  /// the list" of the last scan, or "Not listed yet." when never scanned.
  String sourcesNote(String game) {
    final g = _internet[realOf(game).$1];
    if (g != null && g.scanning) {
      final line = g.statusLine;
      return line.isNotEmpty ? line : 'Asking the master servers';
    }
    if (g == null || g.at == null) {
      return 'Not listed yet.';
    }
    final fakes = g.rows.where((r) => r.fake != null).length + g.leftOut;
    final asked = g.asked > 0 ? g.asked : g.rows.length;
    final answered = g.asked > 0 ? g.answered : g.rows.length;
    return '$asked asked, $answered answered, $fakes fake, ${g.rows.length - g.rows.where((r) => r.fake != null).length} in the list';
  }

  /// The game started from here while it runs ("Quake 3 Arena on 1.2.3.4:27960"); empty when none (J12).
  String playing = '';

  /// True when "Minimize (no traffic)" (`Ctrl+M`) paused all live tracking and auto-refresh.
  bool _minimizedNoTraffic = false;
  bool _appHidden = false;
  bool _appInactive = false;
  bool _unfocusedPaused = false;
  Timer? _unfocusPauseTimer;
  bool _autoRefreshWanted = false;
  bool _autoRefreshActive = false;

  bool get minimizedNoTraffic => _minimizedNoTraffic;

  /// True while all background traffic is suspended (minimized no-traffic mode, OS minimize, or while playing unfocused).
  bool get isTrafficPaused => _minimizedNoTraffic || _appHidden || (playing.isNotEmpty && _appInactive);

  /// True while background viewport refresh is paused (minimized, unfocused for > 15 s, or playing unfocused).
  bool get isViewportRefreshPaused => isTrafficPaused || _unfocusedPaused;

  static const Duration unfocusPauseDelay = Duration(seconds: 15);
  static const Duration viewportScrollDebounce = Duration(milliseconds: 500);
  static const Duration viewportStaleAge = Duration(seconds: 60);
  static const Duration viewportDeadBackoff = Duration(seconds: 120);
  static const Duration viewportCacheFlushEvery = Duration(minutes: 5);
  static const Duration lanRediscoveryEmptyInterval = Duration(seconds: 15);
  static const Duration lanRediscoveryPopulatedInterval = Duration(seconds: 60);
  static const Duration lanBackgroundFullSweepInterval = Duration(seconds: 120);
  static const Duration lanResumeCooldown = Duration(seconds: 3);
  static const int viewportPerIpMax = 16;
  static const List<int> autoRefreshChoices = <int>[0, 30, 60, 120, 300];

  int _viewportFirst = 0;
  int _viewportVisible = 40;
  bool _viewportSet = false;
  Timer? _scrollViewportTimer;
  Timer? _periodicViewportTimer;
  bool _viewportRefreshing = false;
  int _viewportGen = 0;
  Duration? _reanchorGuardMono;
  final Map<String, int> _viewportIpOffset = <String, int>{};
  bool _viewportCacheDirty = false;
  Duration? _lastCacheSaveMono;
  Timer? _lanRediscoveryTimer;
  bool _lanBgScanning = false;
  int _lanBgGen = 0;
  bool _lanDiscoveryPending = false;
  bool _lanForcePending = false;
  bool _lanForegroundForced = false;
  Duration? _lastLanScanMono;
  Duration? _lastLanFullSweepMono;
  int _lastLanFullSweepEpoch = -1;
  Duration? _lastLanResumeMono;
  Future<void>? _lanSearchInFlight;
  bool _wasHiddenBeforeResume = false;

  @visibleForTesting
  bool get lanBackgroundScanning => _lanBgScanning;

  /// Optional periodic viewport auto-refresh interval in seconds (0 = Off, 30, 60, 120, 300).
  int get autoRefreshSeconds {
    final v = settings.getInt('srv.autoRefreshSeconds', 0);
    if (v > 0 && v < 30) {
      return 30;
    }
    return autoRefreshChoices.contains(v) ? v : 0;
  }

  void setAutoRefreshSeconds(int seconds) {
    final clamped = (seconds > 0 && seconds < 30) ? 30 : seconds;
    final next = autoRefreshChoices.contains(clamped) ? clamped : 0;
    if (autoRefreshSeconds == next && settings.ini.containsKey('srv.autoRefreshSeconds')) {
      return;
    }
    _setting('srv.autoRefreshSeconds', '$next');
    _syncPeriodicViewportTimer();
    _changed(view: false);
  }

  /// Updates the current non-persisted visible row range from the server list widget.
  void setViewport(int first, int visible, {bool userScroll = true}) {
    final f = first < 0 ? 0 : first;
    final v = visible < 1 ? 40 : visible;
    if (_viewportSet && _viewportFirst == f && _viewportVisible == v) {
      return;
    }
    final scrolled = _viewportSet && _viewportFirst != f;
    final autoReanchor = !userScroll ||
        (scrolled &&
            scroll[tab] != f &&
            (_viewportRefreshing ||
                _viewportVisible != v ||
                (_reanchorGuardMono != null &&
                    (_mono() - _reanchorGuardMono!) < const Duration(milliseconds: 1500))));
    _viewportFirst = f;
    _viewportVisible = v;
    _viewportSet = true;
    if (scrolled && !autoReanchor && !_disposed && hostHasQueries && tab == ServersTab.internet && !isViewportRefreshPaused) {
      _scheduleScrollViewportRefresh();
    }
  }

  /// Diagnostic game key for `--debug-log` lines (`counterstrike16`, `all`, etc.).
  String get debugGameKey {
    final real = realOf(game).$1;
    if (real.isEmpty) return 'all';
    return catalog.byName(real)?.key ?? real;
  }

  /// Updates OS window lifecycle state (hidden/paused/inactive/resumed) for background refresh pausing.
  void setAppLifecycle({required bool hidden, required bool inactive, String stateName = ''}) {
    if (_disposed) {
      return;
    }
    final prevHidden = _appHidden;
    final prevPaused = isTrafficPaused;
    if (hidden) {
      _unfocusPauseTimer?.cancel();
      _unfocusPauseTimer = null;
      _appInactive = false;
      _wasHiddenBeforeResume = true;
      if (!_appHidden) {
        _appHidden = true;
        if (_auto != null) {
          _autoRefreshWanted = true;
          _auto?.cancel();
          _auto = null;
        }
        _cancelViewportRefresh();
        stopAllRefreshes();
      }
      if (DebugLog.enabled && (!prevHidden || prevPaused != isTrafficPaused)) {
        DebugLog.log(
          'app',
          'lifecycle state=${stateName.isNotEmpty ? stateName : 'hidden'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
        );
      }
      if (prevPaused != isTrafficPaused) {
        _changed(view: false);
      }
      return;
    }
    if (inactive) {
      _appHidden = false;
      _appInactive = true;
      if (!prevPaused && isTrafficPaused) {
        if (_auto != null) {
          _autoRefreshWanted = true;
          _auto?.cancel();
          _auto = null;
        }
        _cancelViewportRefresh();
        stopAllRefreshes();
      }
      if (!_unfocusedPaused && _unfocusPauseTimer == null) {
        _unfocusPauseTimer = Timer(unfocusPauseDelay, () {
          _unfocusPauseTimer = null;
          if (_disposed) {
            return;
          }
          _unfocusedPaused = true;
          _cancelViewportRefresh();
          _cancelLanRediscovery(markPending: _lanBgScanning);
          if (DebugLog.enabled) {
            DebugLog.log('app', 'lifecycle state=unfocused_timeout trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused');
          }
        });
      }
      if (DebugLog.enabled && (prevHidden || prevPaused != isTrafficPaused)) {
        DebugLog.log(
          'app',
          'lifecycle state=${stateName.isNotEmpty ? stateName : 'inactive'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
        );
      }
      if (prevPaused != isTrafficPaused) {
        _changed(view: false);
      }
      return;
    }
    _unfocusPauseTimer?.cancel();
    _unfocusPauseTimer = null;
    final wasPaused = prevPaused || _appHidden || _wasHiddenBeforeResume || _unfocusedPaused || _minimizedNoTraffic;
    _appHidden = false;
    _wasHiddenBeforeResume = false;
    _appInactive = false;
    _unfocusedPaused = false;
    if (_minimizedNoTraffic) {
      _minimizedNoTraffic = false;
      if (_note == 'Minimized (no traffic).') {
        _note = '';
        _noteAt = null;
      }
    }
    if (!isTrafficPaused && _autoRefreshWanted && !_disposed) {
      _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
    }
    if (DebugLog.enabled && (wasPaused || prevPaused != isTrafficPaused)) {
      DebugLog.log(
        'app',
        'lifecycle state=${stateName.isNotEmpty ? stateName : 'resumed'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
      );
    }
    if (_periodicViewportTimer == null) {
      _syncPeriodicViewportTimer();
    }
    if (wasPaused && hostHasQueries && tab == ServersTab.internet && !isViewportRefreshPaused) {
      unawaited(refreshViewportIfStale(trigger: 'resume'));
    }
    if (tab == ServersTab.lan && !isViewportRefreshPaused && !isTrafficPaused) {
      if (wasPaused || _lanDiscoveryPending) {
        _maybeResumeLanDiscovery();
      } else if (_lanRediscoveryTimer == null) {
        _scheduleLanRediscovery();
      }
    }
    if (prevPaused != isTrafficPaused) {
      _changed(view: false);
    }
  }

  void _cancelLanRediscovery({bool markPending = false, bool markForcePending = false}) {
    _lanRediscoveryTimer?.cancel();
    _lanRediscoveryTimer = null;
    _lanBgGen++;
    _lanBgScanning = false;
    if (markPending) {
      _lanDiscoveryPending = true;
    }
    if (markForcePending) {
      _lanForcePending = true;
    }
  }

  Duration _lanRediscoveryInterval() =>
      lan.rows.isEmpty ? lanRediscoveryEmptyInterval : lanRediscoveryPopulatedInterval;

  bool _isLanScanStale(Duration monoNow) {
    final last = _lastLanScanMono;
    if (last == null) {
      return true;
    }
    return (monoNow - last) >= _lanRediscoveryInterval();
  }

  void _scheduleLanRediscovery() {
    _lanRediscoveryTimer?.cancel();
    _lanRediscoveryTimer = null;
    if (_disposed ||
        !_autoRefreshActive ||
        tab != ServersTab.lan ||
        isViewportRefreshPaused ||
        isTrafficPaused ||
        lan.scanning ||
        _lanBgScanning) {
      return;
    }
    final interval = _lanRediscoveryInterval();
    var delay = interval;
    final last = _lastLanScanMono;
    if (last != null) {
      final elapsed = _mono() - last;
      if (elapsed > Duration.zero && elapsed < interval) {
        delay = interval - elapsed;
      }
    }
    _lanRediscoveryTimer = Timer(delay, () {
      _lanRediscoveryTimer = null;
      unawaited(_backgroundLanRediscovery());
    });
  }

  void _maybeResumeLanDiscovery() {
    if (_disposed || !_autoRefreshActive || tab != ServersTab.lan || isViewportRefreshPaused || isTrafficPaused) {
      return;
    }
    if (lan.scanning || _lanBgScanning) {
      return;
    }
    final monoNow = _mono();
    final lastResume = _lastLanResumeMono;
    if (lastResume != null && (monoNow - lastResume) < lanResumeCooldown) {
      if (_lanDiscoveryPending) {
        final remaining = lanResumeCooldown - (monoNow - lastResume);
        _lanRediscoveryTimer?.cancel();
        _lanRediscoveryTimer = Timer(remaining, () {
          _lanRediscoveryTimer = null;
          _maybeResumeLanDiscovery();
        });
      } else if (_lanRediscoveryTimer == null) {
        _scheduleLanRediscovery();
      }
      return;
    }
    if (_lanDiscoveryPending || _isLanScanStale(monoNow)) {
      _lastLanResumeMono = monoNow;
      unawaited(_backgroundLanRediscovery());
      return;
    }
    _scheduleLanRediscovery();
  }

  void _cancelViewportRefresh() {
    _viewportGen++;
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = null;
    _periodicViewportTimer?.cancel();
    _periodicViewportTimer = null;
  }

  void _scheduleScrollViewportRefresh() {
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = Timer(viewportScrollDebounce, () {
      _scrollViewportTimer = null;
      if (!_disposed && !isViewportRefreshPaused && tab == ServersTab.internet) {
        if (DebugLog.enabled) {
          DebugLog.log('ui', 'viewport game=$debugGameKey first=$_viewportFirst visible=$_viewportVisible');
        }
        unawaited(refreshViewportIfStale(trigger: 'scroll'));
      }
    });
  }

  void _syncPeriodicViewportTimer() {
    _periodicViewportTimer?.cancel();
    _periodicViewportTimer = null;
    final secs = autoRefreshSeconds;
    if (_disposed || !hostHasQueries || secs <= 0 || isViewportRefreshPaused || !_autoRefreshActive) {
      return;
    }
    _periodicViewportTimer = Timer(Duration(seconds: secs), _onPeriodicViewportTick);
  }

  Future<void> _onPeriodicViewportTick() async {
    _periodicViewportTimer = null;
    if (_disposed || !hostHasQueries || autoRefreshSeconds <= 0 || !_autoRefreshActive) {
      return;
    }
    if (!isViewportRefreshPaused && tab == ServersTab.internet) {
      await refreshViewport(periodic: true, trigger: 'timer');
    }
    // Fixed-delay: start the next countdown only after the current wave finishes.
    _syncPeriodicViewportTimer();
  }

  void _markViewportCacheDirty() {
    _viewportCacheDirty = true;
    final m = _mono();
    final last = _lastCacheSaveMono;
    if (last == null) {
      _lastCacheSaveMono = m;
      return;
    }
    if (m - last >= viewportCacheFlushEvery) {
      saveCache();
    }
  }

  int _rowRefreshGen = 0;

  /// Minimum interval between automatic click-triggered single-row pings.
  static const Duration rowRefreshCooldown = Duration(seconds: 5);

  /// Active single-row refresh refcounts by [ListRow.key] to prevent overlapping auto pings.
  final Map<String, int> _rowRefreshInFlight = <String, int>{};

  /// Stops active refreshes and background scans across every tab (Internet games, LAN, Lists, History).
  void stopAllRefreshes() {
    final hadLanScan = lan.scanning || _lanBgScanning;
    final hadForcedLan = lan.scanning && _lanForegroundForced;
    _cancelViewportRefresh();
    _cancelLanRediscovery(markPending: hadLanScan, markForcePending: hadForcedLan);
    _rowRefreshGen++;
    _wakeWardogsWaiters();
    _stopRefresh(rearmLan: false);
    var stoppedAny = false;
    final stopAt = now();
    final stopMono = _mono();
    for (final g in _internet.values) {
      if (!g.scanning) {
        // Also bump scanGen so post-scan follow-ups / observers cancel immediately.
        g.scanGen++;
        continue;
      }
      g.scanGen++;
      final wasQuick = g.quickScanning;
      final s = g._stream;
      g._stream = null;
      s?.timer?.cancel();
      if (!wasQuick) {
        g.rows.removeWhere((r) => r.pending && !r.asked);
        for (var i = 0; i < g.rows.length; i++) {
          final row = g.rows[i];
          if (row.pending && row.rec.pingMs <= 0) {
            row.silent(at: stopAt, mono: stopMono);
          } else {
            row.pending = false;
          }
          row.no = i;
        }
        if (g.rows.isNotEmpty) {
          g.at ??= stopAt;
        }
        g.incomplete = true;
      }
      g
        ..scanning = false
        ..quickScanning = false
        ..status = ''
        ..listed = 0
        ..probeTarget = 0
        ..sharedCarrierScan = false
        ..sources = [for (final src in g.sources) if (src.provider != 'querying') src]
        ..bump();
      stoppedAny = true;
    }
    if (lan.scanning) {
      lan.scanGen++;
      for (final r in lan.rows) {
        r.pending = false;
      }
      if (lan.rows.isNotEmpty) {
        lan.at = stopAt;
      }
      lan
        ..scanning = false
        ..status = ''
        ..listed = 0
        ..probeTarget = 0
        ..bump();
      stoppedAny = true;
    } else {
      lan.scanGen++;
    }
    for (final run in _entryRuns.values) {
      if (!run.running) {
        continue;
      }
      run.running = false;
      for (final r in run.pending) {
        r.pending = false;
      }
      stoppedAny = true;
    }
    if (stoppedAny) {
      _changed();
    }
  }

  void setMinimizedNoTraffic(bool paused) {
    if (_minimizedNoTraffic == paused) {
      return;
    }
    _minimizedNoTraffic = paused;
    if (paused) {
      if (_auto != null) {
        _autoRefreshWanted = true;
        _auto?.cancel();
        _auto = null;
      }
      _cancelViewportRefresh();
      stopAllRefreshes();
    } else {
      if (_note == 'Minimized (no traffic).') {
        _note = '';
        _noteAt = null;
      }
      if (!isTrafficPaused && _autoRefreshWanted && !_disposed) {
        _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
      }
      _syncPeriodicViewportTimer();
      if (!isTrafficPaused && !isViewportRefreshPaused && tab == ServersTab.lan) {
        _maybeResumeLanDiscovery();
      }
    }
    if (DebugLog.enabled) {
      DebugLog.log(
        'app',
        'lifecycle state=${paused ? 'minimized_no_traffic' : 'restored_traffic'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
      );
    }
    _changed(view: false);
  }

  void setPlaying(String v) {
    final wasPlaying = playing.isNotEmpty;
    final wasPaused = isTrafficPaused;
    playing = v;
    final nowPlaying = v.isNotEmpty;
    final nowPaused = isTrafficPaused;
    if (nowPaused && !wasPaused) {
      if (_auto != null) {
        _autoRefreshWanted = true;
        _auto?.cancel();
        _auto = null;
      }
      _cancelViewportRefresh();
      stopAllRefreshes();
    } else if (!nowPaused && wasPaused) {
      if (_autoRefreshWanted && !_disposed) {
        _auto ??= Timer.periodic(const Duration(seconds: refreshCheckSeconds), (_) => unawaited(refreshEntries()));
      }
      _syncPeriodicViewportTimer();
      if (!isViewportRefreshPaused && tab == ServersTab.lan) {
        _maybeResumeLanDiscovery();
      }
    }
    if (DebugLog.enabled && (wasPlaying != nowPlaying || wasPaused != nowPaused)) {
      DebugLog.log(
        'app',
        'lifecycle state=${nowPlaying ? 'playing' : 'stopped_playing'} trafficPaused=$isTrafficPaused viewportPaused=$isViewportRefreshPaused',
      );
    }
    _changed(view: false);
  }

  /// Settings changed outside the model (joins): saved batched.
  void settingsChanged() => _save();

  /// 14 U39: an update a look found, offered once in the Update dialog of the Servers window; null = none.
  plat.UpdateInfo? updateOffer;

  /// The offered version did not start last time (U31).
  bool updateBadBefore = false;

  /// Whether this copy can replace itself in place; false for portable ZIP / tar.gz builds.
  bool updateCanReplace = true;

  /// "Update now": the platform's install (null when the program ends, else the failure line); null in check runs.
  Future<String?> Function(plat.UpdateInfo info, void Function(String line) progress)? installUpdate;

  /// An install runs: no second offer and no second install (two would write one `.new`).
  bool updating = false;

  void offerUpdate(plat.UpdateInfo info, {bool badBefore = false, bool canReplace = true}) {
    if (updating) {
      return;
    }
    updateOffer = info;
    updateBadBefore = badBefore;
    updateCanReplace = canReplace;
    _changed(view: false);
  }

  /// The answer of the Update dialog: Later drops the offer; Update now installs, its lines go to the note.
  Future<void> answerUpdate(bool now) async {
    final info = updateOffer;
    updateOffer = null;
    final run = installUpdate;
    if (!now || info == null || run == null || updating) {
      _changed(view: false);
      return;
    }
    void line(String l) {
      note = l;
      _changed(view: false);
    }

    updating = true;
    try {
      final why = await run(info, line);
      if (why != null) {
        line(why);
      }
    } on Object catch (e) {
      line(plat.UpdateFlow.failed(plat.UpdateFlow.reasonOf(e, plat.UpdateFlow.notDone)));
    } finally {
      updating = false;
    }
  }
  /// 04 F7: the network's notes of this session (its recheck marks mirrors there); own notes without one.
  late final MirrorNotes mirrors = net.queryEnv?.mirrors ?? MirrorNotes(_WallClock());
  final Families _families = Families();

  static const int maxCachedGameLists = 24;

  final Map<String, GameList> _internet = <String, GameList>{};

  @visibleForTesting
  int get cachedGameListCount => _internet.length;

  @visibleForTesting
  bool hasCachedGameList(String game) => _internet.containsKey(game);

  @visibleForTesting
  int entryRowCountOf(String listName) => _entryRows[_listKey(listName)]?.length ?? 0;

  @visibleForTesting
  int get entryRowBucketCount => _entryRows.length;

  GameList? _touchInternet(String name) {
    final g = _internet.remove(name);
    if (g != null) {
      _internet[name] = g;
    }
    return g;
  }

  GameList _ensureInternet(String name) {
    final existing = _internet.remove(name);
    if (existing != null) {
      _internet[name] = existing;
      return existing;
    }
    final g = GameList(name);
    _internet[name] = g;
    _evictOldInternetLists();
    return g;
  }

  void _putInternet(String name, GameList g) {
    _internet.remove(name);
    _internet[name] = g;
    _evictOldInternetLists();
  }

  void _evictOldInternetLists() {
    if (_internet.length <= maxCachedGameLists) {
      return;
    }
    final keep = <String>{
      for (final v in _game.values)
        if (v.isNotEmpty) realOf(v).$1,
    };
    final cur = realOf(game).$1;
    if (cur.isNotEmpty) {
      keep.add(cur);
    }
    final victims = <String>[];
    var excess = _internet.length - maxCachedGameLists;
    for (final entry in _internet.entries) {
      if (excess <= 0) {
        break;
      }
      final name = entry.key;
      final g = entry.value;
      if (g.scanning || keep.contains(name)) {
        continue;
      }
      victims.add(name);
      excess--;
    }
    for (final name in victims) {
      _serializedCacheSlices.remove(name);
      final g = _internet.remove(name);
      if (g != null) {
        g.scanGen++;
        final s = g._stream;
        if (s != null) {
          s.timer?.cancel();
          s.timer = null;
          g._stream = null;
        }
      }
    }
  }
  late NamedLists lists;

  /// Servers the user ignores (05 L36): never shown on Internet, Lan and History.
  IgnoredServers ignored = IgnoredServers();
  late History history;

  /// The rows of History and of every list ([_entryKey]), by address, query port and game of their entry.
  final Map<String, Map<String, ListRow>> _entryRows = <String, Map<String, ListRow>>{};

  /// The queries of a row: the number of the last one sent and of the last one whose result it took.
  final Expando<(int, int)> _rowAsks = Expando<(int, int)>();

  int _askSent(ListRow r) {
    final (sent, taken) = _rowAsks[r] ?? (0, 0);
    _rowAsks[r] = (sent + 1, taken);
    return sent + 1;
  }

  /// Whether the row takes the result of its query [n]: not when a later query already gave one.
  bool _askTaken(ListRow r, int n) {
    final (sent, taken) = _rowAsks[r] ?? (0, 0);
    if (n < taken) {
      return false;
    }
    _rowAsks[r] = (sent, n);
    return true;
  }

  ServersTab tab = ServersTab.internet;
  final Map<ServersTab, String> _game = <ServersTab, String>{};
  final Map<ServersTab, String?> _sel = <ServersTab, String?>{};
  final Map<ServersTab, int> scroll = <ServersTab, int>{};

  /// Incremented on game switch and filter changes so the server list resets its scroll offset to 0.
  int scrollResetGen = 0;

  // Filters (L2 to L11) plus global offline GeoIP region/country filter and WARDOGS modifier filters.
  String fName = '', fMap = '', fVersion = '', fMode = '', fGeoRegion = '', fGeoCountry = '';

  /// Counts the times the filters were emptied (another game, Reset): a text still being typed goes with them.
  int filterClears = 0;

  /// The rows the filters choose from.
  int get sourceLength => _source.length;
  int fLatency = 0;
  bool fNotFull = false, fHasPlayers = false, fNoPassword = false, fNoBots = false, hideDead = false, hideFake = true;
  bool fWdLimitedGear = false, fWdInfantryOnly = false, fWdHardcore = false;
  bool fL4d2Official = false;
  int _lastValveClusterVersion = -1;

  /// Cached live metadata (`Anti-Cheat`, `AddOns`, `Limits`) keyed by `ListRow.key`.
  final Map<String, ({String antiCheat, String addons, String limits, bool hasLive})> _liveMeta =
      <String, ({String antiCheat, String addons, String limits, bool hasLive})>{};

  /// Updates cached Anti-Cheat, AddOns, and Limits table values from a live detail query (consistent with DetailsBand).
  void updateLiveMeta(ListRow r, LiveResult live, {bool queries = hostHasQueries}) {
    if (live.info == null) {
      return;
    }
    if (!queries && !isWardogsRow(r)) {
      return;
    }
    final d = catalog.byName(r.rec.game) ?? (r.rec.gameKey.isNotEmpty ? catalog.byKey(r.rec.gameKey) : null);
    if (d == null) {
      return;
    }
    final lines = detailLines(catalog, d, live);
    String pick(String key) => lines.where((x) => x.$1 == key).map((x) => x.$2).firstOrNull ?? '';
    final acRaw = pick('Anticheat');
    final ac = _shortAntiCheat(acRaw);
    final addonsRaw = pick('AddOns');
    final addons = addonsRaw == 'None' ? '' : addonsRaw;
    final limitsRaw = pick('Limits');
    final limits = limitsRaw == 'None' ? '' : limitsRaw;
    final hasLive = addonsRaw.isNotEmpty || limitsRaw.isNotEmpty || acRaw.isNotEmpty;
    final prev = _liveMeta[r.key];
    final next = (antiCheat: ac, addons: addons, limits: limits, hasLive: hasLive);
    if (prev == next) {
      return;
    }
    if (_liveMeta.length >= 2048) {
      _liveMeta.remove(_liveMeta.keys.first);
    }
    _liveMeta[r.key] = next;
    rowTouched(r);
  }

  static String _shortAntiCheat(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t.toLowerCase() == 'none') {
      return t.isEmpty ? '' : 'None';
    }
    return t
        .replaceAll('Valve Anti-Cheat', 'VAC')
        .replaceAll('Easy Anti-Cheat', 'EAC')
        .replaceAll('PunkBuster', 'PB');
  }

  /// Country flag or region badge code (ISO-3166-1 alpha-2 or `REG:<code>`) for [r]: WARDOGS region or offline GeoIP.
  String countryCodeOf(ListRow r) {
    if (isWardogsRow(r)) {
      final wd = wardogsRegionFlagCode(r.rec.region.isNotEmpty ? r.rec.region : r.row.wardogsRegionKey);
      if (wd.isNotEmpty) {
        return wd;
      }
    }
    final c = r.row.effectiveCountryCode;
    if (c.isNotEmpty) {
      return c;
    }
    return GeoService.instance.lookup(r.rec.host)?.countryCode ?? '';
  }

  /// Country or WARDOGS region display name for [r], or empty string when unknown/disabled.
  String countryNameOf(ListRow r) {
    if (isWardogsRow(r)) {
      final wd = r.row.effectiveWardogsRegion;
      if (wd.isNotEmpty) {
        return wd;
      }
    }
    final n = r.row.effectiveCountryName;
    if (n.isNotEmpty) {
      return n;
    }
    return GeoService.instance.lookup(r.rec.host)?.countryName ?? '';
  }

  /// Country column text for [r] (country name or WARDOGS region, falling back to plain code without `REG:` prefix).
  String countryCellOf(ListRow r) {
    final n = countryNameOf(r);
    if (n.isNotEmpty) {
      return n;
    }
    final cc = countryCodeOf(r);
    return isRegionBadgeCode(cc) ? regionBadgeLabelOf(cc) : cc;
  }

  /// Anti-Cheat column text for [r] (`VAC`, `PB`, `BattlEye`, `EAC`, `Yes`, `None`, or empty).
  String antiCheatCellOf(ListRow r) {
    final live = _liveMeta[r.key];
    if (live != null && live.hasLive) {
      return live.antiCheat;
    }
    if (r.row.antiCheat.isNotEmpty) {
      return _shortAntiCheat(r.row.antiCheat);
    }
    return _baselineAntiCheat(r.rec);
  }

  /// AddOns column text for [r] (e.g. `AMX Mod X`, `SourceMod`, `MetaMod`).
  String addonsCellOf(ListRow r) {
    final live = _liveMeta[r.key];
    if (live != null && live.hasLive) {
      return live.addons;
    }
    if (r.row.addons.isNotEmpty) {
      return r.row.addons;
    }
    return _baselineAddons(r.rec);
  }

  /// Limits column text for [r] (e.g. `30 min, 30 rounds`).
  String limitsCellOf(ListRow r) {
    final live = _liveMeta[r.key];
    final raw = live != null && live.hasLive
        ? live.limits
        : (r.row.limits.isNotEmpty ? r.row.limits : _baselineLimits(r.rec));
    return raw.isEmpty ? '' : trLimits(raw);
  }

  final Expando<String> _baselineAntiCheatCache = Expando<String>();
  Expando<String> _baselineAddonsCache = Expando<String>();
  final Expando<String> _baselineLimitsCache = Expando<String>();

  String _baselineAntiCheat(ServerRecord f) {
    final raw = f.raw;
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final hit = _baselineAntiCheatCache[f];
    if (hit != null) {
      return hit;
    }
    final d = (f.gameKey.isNotEmpty ? catalog.byKey(f.gameKey) : null) ?? catalog.byName(f.game);
    final out = _shortAntiCheat(antiCheatOf(d, info: f));
    return _baselineAntiCheatCache[f] = out;
  }

  String _baselineAddons(ServerRecord f) {
    final raw = f.raw;
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final hit = _baselineAddonsCache[f];
    if (hit != null) {
      return hit;
    }
    final d = (f.gameKey.isNotEmpty ? catalog.byKey(f.gameKey) : null) ?? catalog.byName(f.game);
    if (d != null) {
      final live = LiveResult()
        ..info = f
        ..protocol = f.proto
        ..rules = <(String, String)>[for (final e in raw.entries) (e.key, e.value)];
      final found = addOnsOf(catalog, d, live)['Plugin'];
      if (found != null && found.isNotEmpty) {
        return _baselineAddonsCache[f] = found.join(', ');
      }
    }
    final out = <String>[];
    void check(String key, String label) {
      final v = raw[key]?.trim() ?? '';
      if (v.isNotEmpty && v != '0' && v.toLowerCase() != 'false') {
        out.add(label);
      }
    }
    check('amxmodx_version', 'AMX Mod X');
    check('amx_version', 'AMX Mod');
    check('sourcemod_version', 'SourceMod');
    check('metamod_version', 'MetaMod');
    check('rehlds_version', 'ReHLDS');
    return _baselineAddonsCache[f] = out.join(', ');
  }

  String _baselineLimits(ServerRecord f) {
    final raw = f.raw;
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final hit = _baselineLimitsCache[f];
    if (hit != null) {
      return hit;
    }
    final d = (f.gameKey.isNotEmpty ? catalog.byKey(f.gameKey) : null) ?? catalog.byName(f.game);
    return _baselineLimitsCache[f] = baselineLimitsOf(d, f);
  }

  /// The sort of the open tab (L15, L15d): every tab keeps its own. Internet `srv.sort`; Lists `srv.sort.1`, # ascending
  /// until chosen (the list's own order); Lan `srv.sort.2`, the Internet sort until chosen; History `srv.sort.4`,
  /// Last connected, newest first (L15c). WARDOGS defaults to Region (`mode`) ascending until the user picks a column.
  String get sortColumn => _sortOfTab(tab).$1;
  bool get sortAsc => _sortOfTab(tab).$2;
  (String, bool) _sort = sortDefault;
  (String, bool) _historySort = historySortDefault;
  (String, bool)? _listsSort, _lanSort, _wardogsSort;

  /// True when WARDOGS is the active game on the current tab.
  bool get isWardogsGame {
    final real = realOf(game).$1;
    return real.isNotEmpty && catalog.byName(real)?.key == 'wardogs';
  }

  /// True when Left 4 Dead 2 is the active game on the current tab.
  bool get isL4d2Game {
    final real = realOf(game).$1;
    return real.isNotEmpty && isL4d2Server(game: catalog.byName(real)?.key ?? real);
  }

  /// True when Hell Let Loose is the active game on the current tab.
  bool get isHllGame {
    final real = realOf(game).$1;
    return real.isNotEmpty && isHllServer(catalog.byName(real)?.key ?? real);
  }

  /// True when the `Official Valve servers` filter applies and is shown (never on LAN).
  bool get l4d2OfficialFilterAvailable => tab != ServersTab.lan && isL4d2Game;

  /// Effective official Valve L4D2 cluster count for [host] from the active Internet list (0 when unknown).
  int l4d2ValveClusterCount(String host) {
    if (host.isEmpty) return 0;
    final inet = tab == ServersTab.internet ? internetList : _internet['Left 4 Dead 2'];
    return inet != null && inet._valveClusterIps.contains(host) ? l4d2ValveClusterMinCount : 0;
  }

  /// True when the region filter dropdown is active and visible on the current tab/game.
  bool get geoRegionFilterAvailable => isWardogsGame || (tab != ServersTab.lan && GeoService.instance.enabled);

  /// True when non-WARDOGS Region filter splits `EU` into `EU West`, `EU Central`, `EU East`, `EU North`, `EU South`.
  bool get splitEuRegions => settings.getBool(GeoService.splitEuRegionsSettingKey, false);

  /// True when non-WARDOGS Region filter filters by individual country instead of region.
  bool get filterByCountry => settings.getBool(GeoService.filterByCountrySettingKey, false);

  /// Setting key controlling whether fake/spoofed players are hidden across the list, details, and preview (`1` on by default).
  static const String hideFakePlayersKey = 'srv.hideFakePlayers';

  /// True when fake/spoofed players are hidden in occupancy and live preview rosters.
  bool hideFakePlayers = true;

  /// Narrow tick fired when [hideFakePlayers] changes so DetailsController and open info windows rebuild immediately.
  final ValueNotifier<int> hideFakePlayersTick = ValueNotifier<int>(0);

  final Set<ListRow> _liveOverlayRows = Set<ListRow>.identity();
  Timer? _liveOverlayTimer;
  String? _anchoredOccupancyKey;

  /// Updates `srv.hideFakePlayers` (`1` / `0`), persists it immediately, and updates all list and preview views.
  void setHideFakePlayers(bool value) {
    if (_disposed) {
      return;
    }
    final changed = hideFakePlayers != value || ListRow.hideFakePlayersGlobal != value;
    hideFakePlayers = value;
    ListRow.setHideFakePlayersGlobal(value);
    _setting(hideFakePlayersKey, value ? '1' : '0');
    if (!changed) {
      return;
    }
    hideFakePlayersTick.value++;
    _anchoredOccupancyKey = null;
    _viewRebuildReason = 'hideFakePlayers';
    _changed(rows: false);
  }

  /// Re-syncs [hideFakePlayers] from [settings] (used after global reset-to-defaults).
  void syncHideFakePlayers({bool persist = false}) {
    if (_disposed) {
      return;
    }
    final next = settings.getBool(hideFakePlayersKey, true);
    final changed = hideFakePlayers != next || ListRow.hideFakePlayersGlobal != next;
    hideFakePlayers = next;
    ListRow.setHideFakePlayersGlobal(next);
    if (persist) {
      _setting(hideFakePlayersKey, next ? '1' : '0');
    }
    if (!changed) {
      return;
    }
    hideFakePlayersTick.value++;
    _anchoredOccupancyKey = null;
    _viewRebuildReason = 'hideFakePlayers';
    _changed(rows: false);
  }

  /// Registers or unregisters [r] for shared 60s transient live fake-bot overlay expiry.
  void trackLiveOverlayRow(ListRow r) {
    if (_disposed) {
      return;
    }
    if (r.liveRosterHidden > 0 && r.liveRosterMono != null) {
      _liveOverlayRows.add(r);
      _scheduleLiveOverlayExpiry();
    } else {
      _liveOverlayRows.remove(r);
      if (_liveOverlayRows.isEmpty) {
        _liveOverlayTimer?.cancel();
        _liveOverlayTimer = null;
      }
    }
  }

  void _scheduleLiveOverlayExpiry() {
    _liveOverlayTimer?.cancel();
    _liveOverlayTimer = null;
    if (_disposed || _liveOverlayRows.isEmpty) {
      return;
    }
    final now = _mono();
    Duration? soonest;
    final expired = <ListRow>[];
    for (final r in _liveOverlayRows) {
      final at = r.liveRosterMono;
      if (r.liveRosterHidden <= 0 || at == null) {
        expired.add(r);
        continue;
      }
      final rem = ListRow.liveRosterHiddenTtl - (now - at);
      if (rem <= Duration.zero) {
        expired.add(r);
      } else if (soonest == null || rem < soonest) {
        soonest = rem;
      }
    }
    for (final r in expired) {
      _liveOverlayRows.remove(r);
      if (r.clearLiveRosterHidden()) {
        rowTouched(r, occupancyChanged: true);
      }
    }
    if (soonest != null && _liveOverlayRows.isNotEmpty) {
      _liveOverlayTimer = Timer(soonest + const Duration(milliseconds: 50), _scheduleLiveOverlayExpiry);
    }
  }

  /// Setting key controlling whether switching games resets all filters back to defaults (`0` off by default).
  static const String resetFiltersOnGameSwitchKey = 'srv.resetFiltersOnGameSwitch';

  /// True when switching to another game resets all server list filters back to defaults.
  bool get resetFiltersOnGameSwitch => settings.getBool(resetFiltersOnGameSwitchKey, false);

  /// Updates `srv.resetFiltersOnGameSwitch` and persists it immediately.
  void setResetFiltersOnGameSwitch(bool enabled) {
    if (resetFiltersOnGameSwitch == enabled && settings.ini.containsKey(resetFiltersOnGameSwitchKey)) {
      return;
    }
    _setting(resetFiltersOnGameSwitchKey, enabled ? '1' : '0');
    _changed(view: false);
  }

  /// True when the active tab/game uses individual country filtering (never active for WARDOGS or LAN).
  bool get geoCountryFilterActive => geoRegionFilterAvailable && !isWardogsGame && filterByCountry;

  /// Optional GeoIP lookup override for tests; production uses [GeoService.instance].
  @visibleForTesting
  GeoLocation? Function(String host)? geoLookupOverride;

  GeoLocation? _lookupGeoHost(String host) {
    final override = geoLookupOverride;
    if (override != null) {
      return override(host);
    }
    return GeoService.instance.lookup(host);
  }

  bool get _hasGeoLookup => geoLookupOverride != null || GeoService.instance.hasDatabase;

  /// Returns a local GeoIP host predicate when a specific region or country filter is active, else null.
  bool Function(String host)? _activeGeoProbeFilter(GameDef d) {
    if (d.key == 'wardogs' || !geoRegionFilterAvailable || !_hasGeoLookup) {
      return null;
    }
    if (geoCountryFilterActive) {
      final want = fGeoCountry.trim().toLowerCase();
      if (want.isEmpty) {
        return null;
      }
      return (String host) {
        if (host.isEmpty) return false;
        final loc = _lookupGeoHost(host);
        if (loc == null) return false;
        return loc.countryName.toLowerCase() == want || loc.countryCode.toLowerCase() == want;
      };
    }
    final reg = fGeoRegion.trim();
    if (reg.isEmpty) {
      return null;
    }
    final euSubKey = euSubRegionKeyOf(reg);
    final regionKey = geoRegionKeyOf(reg);
    final regionLower = reg.toLowerCase();
    return (String host) {
      if (host.isEmpty) return false;
      final loc = _lookupGeoHost(host);
      if (loc == null) return false;
      if (euSubKey.isNotEmpty) {
        return loc.subRegionKey == euSubKey;
      }
      return (regionKey.isNotEmpty && loc.regionKey == regionKey) ||
          (loc.regionLabel.isNotEmpty && loc.regionLabel.toLowerCase() == regionLower);
    };
  }

  /// Updates `srv.splitEuRegions`, normalizes the active region filter cleanly, and refreshes listeners live.
  void setSplitEuRegions(bool enabled) {
    if (splitEuRegions == enabled && settings.ini.containsKey(GeoService.splitEuRegionsSettingKey)) {
      return;
    }
    settings.setBool(GeoService.splitEuRegionsSettingKey, enabled);
    final norm = _normalizeGeoRegion(fGeoRegion);
    final geoChanged = norm != fGeoRegion;
    if (geoChanged) {
      fGeoRegion = norm;
      _saveFilters();
    } else {
      _save();
    }
    _changed();
    if (geoChanged) {
      _triggerGeoFilterViewportRefresh();
    }
  }

  /// Updates `srv.filterByCountry`, clears the stale filter of the previous mode, and refreshes listeners live.
  void setFilterByCountry(bool enabled) {
    if (filterByCountry == enabled && settings.ini.containsKey(GeoService.filterByCountrySettingKey)) {
      return;
    }
    settings.setBool(GeoService.filterByCountrySettingKey, enabled);
    var filtersChanged = false;
    if (enabled) {
      if (fGeoRegion.isNotEmpty) {
        fGeoRegion = '';
        filtersChanged = true;
      }
    } else {
      if (fGeoCountry.isNotEmpty) {
        fGeoCountry = '';
        filtersChanged = true;
      }
      final norm = _normalizeGeoRegion(fGeoRegion);
      if (norm != fGeoRegion) {
        fGeoRegion = norm;
        filtersChanged = true;
      }
    }
    _geoCountries = null;
    if (filtersChanged) {
      _saveFilters();
    } else {
      _save();
    }
    _changed();
    if (filtersChanged) {
      _triggerGeoFilterViewportRefresh();
    }
  }

  void _triggerGeoFilterViewportRefresh() {
    if (_disposed || !hostHasQueries || tab != ServersTab.internet || isViewportRefreshPaused) {
      return;
    }
    final g = internetList;
    if (g == null || g.scanning || g.rows.isEmpty) {
      return;
    }
    final d = catalog.byName(g.game);
    if (!supportsViewportRefresh(d)) {
      return;
    }
    _viewportFirst = 0;
    unawaited(refreshViewport(trigger: 'filter'));
  }

  /// Re-normalizes the active region/country filter after external GeoIP setting changes (such as Reset to defaults).
  void syncGeoSettings({bool persist = true}) {
    var filtersChanged = false;
    if (filterByCountry && !isWardogsGame) {
      if (fGeoRegion.isNotEmpty) {
        fGeoRegion = '';
        filtersChanged = true;
      }
    } else {
      if (fGeoCountry.isNotEmpty) {
        fGeoCountry = '';
        filtersChanged = true;
      }
      final norm = _normalizeGeoRegion(fGeoRegion);
      if (norm != fGeoRegion) {
        fGeoRegion = norm;
        filtersChanged = true;
      }
    }
    _geoCountries = null;
    if (filtersChanged) {
      if (persist) {
        _saveFilters();
      } else {
        _filtersKept = _filterValues();
      }
    }
    _changed();
  }

  /// Normalizes a region filter value for the active game/tab.
  /// On non-WARDOGS tabs:
  /// - When [splitEuRegions] is false, legacy or WARDOGS EU sub-regions map to `EU`.
  /// - When [splitEuRegions] is true, EU sub-regions stay intact and broad `EU` / `Europe` falls back to `''` (`All`).
  String _normalizeGeoRegion(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || isWardogsGame) {
      return trimmed;
    }
    if (splitEuRegions) {
      final sub = euSubRegionLabelOf(trimmed);
      if (sub.isNotEmpty) return sub;
      final broad = geoRegionLabelOf(trimmed);
      if (broad == GeoRegion.eu.label) return '';
      return broad;
    }
    return geoRegionLabelOf(trimmed);
  }

  (String, bool) _sortOfTab(ServersTab t) => switch (t) {
    ServersTab.history => _historySort,
    ServersTab.lists => _listsSort ?? ('#', true),
    ServersTab.lan => _lanSort ?? _sort,
    ServersTab.internet => isWardogsGame ? (_wardogsSort ?? wardogsSortDefault) : _sort,
  };

  /// Most players first, fastest latency breaks ties.
  static const (String, bool) sortDefault = ('players', false);

  /// 05 L15c, L22d: the Last connected column (the Version column of History), descending.
  static const (String, bool) historySortDefault = ('version', false);

  /// Default sort for WARDOGS (no UDP latency): Region (`country`) ascending, populated servers first within each region.
  static const (String, bool) wardogsSortDefault = ('country', true);

  static String _sortKey(ServersTab t) => t == ServersTab.internet ? 'srv.sort' : 'srv.sort.${t.id}';

  void _setSort(String column, bool asc) {
    switch (tab) {
      case ServersTab.history:
        _historySort = (column, asc);
      case ServersTab.lists:
        _listsSort = (column, asc);
      case ServersTab.lan:
        _lanSort = (column, asc);
      case ServersTab.internet:
        if (isWardogsGame) {
          _wardogsSort = (column, asc);
          _setting('srv.sort.wardogs', '$column|${asc ? 1 : 0}');
          return;
        }
        _sort = (column, asc);
    }
    _setting(_sortKey(tab), '$column|${asc ? 1 : 0}');
  }

  static (String, bool) _sortOf(String text, (String, bool) or) {
    final p = text.split('|');
    return sortColumns.contains(p.first) ? (p.first, p.length < 2 || p[1] != '0') : or;
  }

  /// Games used, newest first (L28): name and time.
  final List<(String, DateTime)> _used = <(String, DateTime)>[];
  static const int _maxMruSeconds = 8640000000000;

  /// A short notice for the footer (paste results, copies, errors). L32: it goes after [noticeFor] of running time
  /// (L32a: never by the system clock); a new one starts the time again. The footer wakes itself when the time is over
  /// ([noteLeft]).
  String get note => noteLeft == null ? '' : _note;
  set note(String v) {
    if (_warning && noteLeft != null) {
      // a warning keeps its time: the result line of the action that met it must not hide it (13 S6b)
      return;
    }
    _warning = false;
    _note = v;
    _noteAt = _mono();
  }

  /// A notice no other notice replaces or clears while it shows (13 S6b); the window is redrawn.
  void warn(String v) {
    _warning = false;
    note = v;
    _warning = true;
    _changed(view: false);
  }

  bool _warning = false;

  static const Duration noticeFor = Duration(seconds: 4);
  String _note = '';
  Duration? _noteAt;

  /// Time the notice still shows; null: none.
  Duration? get noteLeft {
    if (_note.isEmpty || _noteAt == null) {
      return null;
    }
    final left = noticeFor - (_mono() - _noteAt!);
    return left > Duration.zero ? left : null;
  }

  List<ListRow> _view = const [];
  bool _viewDirty = true;

  /// 05 L0: rows a stream flush changed while the view was otherwise current; null: the next view is a whole build.
  Set<ListRow>? _patch;

  /// Checks (`stream_work_test`): rows the view builds and stream flushes filtered, keyed, indexed or compared.
  static int viewWork = 0;
  Timer? _auto;
  bool _disposed = false;
  int _enterAddressGen = 0;
  int _navRev = 0;

  /// True after [dispose] has been called.
  bool get isDisposed => _disposed;

  /// Files that were there but could not be read: moved to NAME.bad before the first save over them (05 L27a).
  final Set<String> _unreadable = <String>{};

  String _read(String name, int max, {bool Function(String text)? readable}) {
    final b = _readBytes(name, max);
    final text = b == null ? '' : utf8.decode(b, allowMalformed: true);
    if (b != null && readable != null && !readable(text) && (fs.size(plat.joinPath(userDir, name)) ?? 0) > 0) {
      _unreadable.add(name);
    }
    return text;
  }

  /// The bytes of a file; a file that is there but over [max] counts as unreadable (L27a).
  Uint8List? _readBytes(String name, int max) {
    final path = plat.joinPath(userDir, name);
    final b = fs.read(path, max: max);
    final size = fs.size(path) ?? 0;
    if (b == null && size > max) {
      _unreadable.add(name);
    } else if (b == null && size > 0) {
      // L27b: there and not too big, yet not read: another program holds it; never written over this run
      _held.add(name);
    }
    return b;
  }

  /// Files another program held at load (L27b): not written this run.
  final Set<String> _held = <String>{};
  bool get heldAny => _held.isNotEmpty;

  void _write(String name, String text) => _writeBytes(name, utf8.encode(text));

  bool _writeBytes(String name, List<int> bytes) {
    if (_held.contains(name)) {
      return false;
    }
    var ok = true;
    try {
      fs.mkdirs(userDir);
      final path = plat.joinPath(userDir, name);
      if (_unreadable.contains(name) && fs.exists(path)) {
        // not kept aside (the move throws): never written over
        fs.move(path, '$path.bad', overwrite: true);
      }
      _unreadable.remove(name);
      fs.writeAtomic(path, bytes);
    } on Object {
      // a folder that takes no file keeps the data for this run; said once (13 S6b)
      ok = false;
    }
    saved(name, ok);
    return ok;
  }

  /// The sentence of 13 S6a and S6b.
  static const String notKept = 'The data folder cannot be written: changes are not kept.';

  /// Files of the data folder whose last save was refused (13 S6b).
  final Set<String> _refused = <String>{};
  bool _startRefused = false;
  bool _retrying = false;

  /// A save into the data folder was refused and not taken since.
  bool get saveRefused => _refused.isNotEmpty;

  /// 13 S6a: the start found the folder unwritable and says so itself; refused saves then say nothing more.
  void refusedAtStart() => _startRefused = true;

  /// 13 S6b: every save into the data folder ends here (the model's files, settings, the library): [name] was written
  /// ([ok]) or refused (full disk, folder read only, file locked). Said once, by [warn], when the first file is refused;
  /// nothing more until every refused file was taken again. A file taken again writes the refused files again.
  void saved(String name, bool ok) {
    if (!ok) {
      final first = _refused.isEmpty;
      _refused.add(name);
      if (first && !_startRefused && !_disposed) {
        warn(notKept);
      }
      return;
    }
    _refused.remove(name);
    _startRefused = false;
    if (_refused.isNotEmpty && !_disposed) {
      retrySaves();
    }
  }

  /// How a refused file is written again: the model's own files, and what the program adds (settings, the library).
  late final Map<String, void Function()> _again = <String, void Function()>{
    'favorites.json': saveLists,
    'history.json': saveHistory,
    'ignored.txt': _saveIgnored,
    'servers.cache.json': () {
      _saveCacheNow(syncWrite: true);
    },
  };

  /// [save] writes the file [name] again after a refused save of it.
  void retryWith(String name, void Function() save) => _again[name] = save;

  /// Every file a save was refused for is written again (a file taken again, the program's end).
  void retrySaves() {
    if (_retrying) {
      return;
    }
    _retrying = true;
    try {
      for (final name in _refused.toList()) {
        _again[name]?.call();
      }
    } finally {
      _retrying = false;
    }
  }

  void _load() {
    final t = settings.getInt('srv.tab', -1);
    tab = ServersTab.values.firstWhere((x) => x.id == t && (hostHasLan || x != ServersTab.lan), orElse: () => ServersTab.internet);
    for (final x in ServersTab.values) {
      final g = shownGameName(catalog, settings.get('srv.game.${x.id}'), '');
      // 08 G57a: a start never opens on a game the catalog does not know
      final chosen = g.isEmpty ? null : chosenNameOf(g);
      if (chosen != null && chosen.isNotEmpty) {
        _game[x] = chosen;
      }
      final s = settings.get('srv.sel.${x.id}');
      _sel[x] = s.isEmpty ? null : s;
      scroll[x] = int.tryParse(settings.get('srv.scroll.${x.id}')) ?? 0;
    }
    // Hide fake servers and hide fake players default to on; other server-list filter checkboxes default to off.
    hideDead = settings.getBool('srv.hideDead', false);
    hideFake = settings.getBool('srv.hideFake', true);
    hideFakePlayers = settings.getBool(hideFakePlayersKey, true);
    ListRow.setHideFakePlayersGlobal(hideFakePlayers);
    fName = settings.get('srv.f.name');
    fMap = settings.get('srv.f.map');
    final savedVer = settings.get('srv.f.version');
    if (savedVer.isEmpty) {
      fVersion = '';
    } else {
      final selectedGame = realOf(_game[tab] ?? '').$1;
      final effSavedVer = effectiveServerVersion('', savedVer, game: selectedGame);
      fVersion = effSavedVer.isEmpty ? '' : normalizeFilterVersion(effSavedVer, catalog, game: selectedGame);
    }
    fMode = settings.get('srv.f.mode');
    fGeoRegion = settings.get('srv.f.geoRegion');
    fGeoCountry = settings.get('srv.f.geoCountry').trim();
    fLatency = settings.getInt('srv.f.latency', 0).clamp(0, 250);
    fNotFull = settings.getBool('srv.f.notFull', false);
    fHasPlayers = settings.getBool('srv.f.players', false);
    fNoPassword = settings.getBool('srv.f.noPass', false);
    fNoBots = settings.getBool('srv.f.noBots', false);
    fWdLimitedGear = settings.getBool('srv.f.wdLimitedGear', false);
    fWdInfantryOnly = settings.getBool('srv.f.wdInfantryOnly', false);
    fWdHardcore = settings.getBool('srv.f.wdHardcore', false);
    fL4d2Official = settings.getBool('srv.f.l4d2Official', false);
    _filtersKept = _filterValues();
    _sort = _sortOf(settings.get('srv.sort'), _sort);
    final (wc, wa) = _sortOf(settings.get('srv.sort.wardogs'), ('', true));
    if (wc.isNotEmpty) {
      _wardogsSort = (wc, wa);
    }
    _historySort = _sortOf(settings.get(_sortKey(ServersTab.history)), _historySort);
    for (final t in const [ServersTab.lists, ServersTab.lan]) {
      final (c, a) = _sortOf(settings.get(_sortKey(t)), ('', true));
      if (c.isNotEmpty) {
        t == ServersTab.lists ? _listsSort = (c, a) : _lanSort = (c, a);
      }
    }
    for (final line in settings.get('srv.mru').split('\n')) {
      final p = line.split('\t');
      // 13 S15b: seconds a date can hold (8.64e12 either side of 1970); out of it the line is left out
      final at = p.length == 2 ? int.tryParse(p[1]) : null;
      if (at != null && (at > _maxMruSeconds || at < -_maxMruSeconds)) {
        continue;
      }
      final used = catalog.byName(realOf(p[0]).$1);
      if (at != null && p[0].isNotEmpty && used != null && isListedGame(used) && _used.length < 50) {
        _used.add((p[0], DateTime.fromMillisecondsSinceEpoch(at * 1000)));
      }
    }
    final favPath = plat.joinPath(userDir, 'favorites.json');
    final listFile = fs.exists(favPath) || !fs.exists(plat.joinPath(userDir, 'lists.json')) ? 'favorites.json' : 'lists.json';
    lists = NamedLists.fromText(_read(listFile, maxListFile, readable: NamedLists.readable))
      ..changed = _invalidateListKeys
      ..refused = () => warn(listsFull);
    _invalidateListKeys();
    ignored = IgnoredServers.fromText(_read('ignored.txt', IgnoredServers.maxFile));
    history = History.fromText(_read('history.json', historyFileMax, readable: History.readable), now: now);
    _invalidateHistoryCache();
    if (filterByCountry && !isWardogsGame) {
      fGeoRegion = '';
    } else {
      fGeoCountry = '';
      fGeoRegion = _normalizeGeoRegion(fGeoRegion);
    }
    _filtersKept = _filterValues();
    _loadCache();
  }

  void _setting(String key, String value) {
    final prev = settings.ini[key];
    settings.set(key, value);
    if (DebugLog.enabled &&
        prev != value &&
        !key.startsWith('srv.scroll.') &&
        !key.startsWith('srv.sel.') &&
        key != 'srv.mru') {
      DebugLog.log('cfg', 'set key=$key val=${DebugLog.safeVal(key, value)}');
    }
    _save();
  }

  void _saveMru() => _setting('srv.mru', [for (final (g, at) in _used) '$g\t${at.millisecondsSinceEpoch ~/ 1000}'].join('\n'));

  Map<String, String> _filterValues() {
    String on(bool v) => v ? '1' : '0';
    return <String, String>{
      'srv.f.name': fName,
      'srv.f.map': fMap,
      'srv.f.version': fVersion,
      'srv.f.mode': fMode,
      'srv.f.geoRegion': fGeoRegion,
      'srv.f.geoCountry': fGeoCountry,
      'srv.f.latency': '$fLatency',
      'srv.f.notFull': on(fNotFull),
      'srv.f.players': on(fHasPlayers),
      'srv.f.noPass': on(fNoPassword),
      'srv.f.noBots': on(fNoBots),
      'srv.f.wdLimitedGear': on(fWdLimitedGear),
      'srv.f.wdInfantryOnly': on(fWdInfantryOnly),
      'srv.f.wdHardcore': on(fWdHardcore),
      'srv.f.l4d2Official': on(fL4d2Official),
      'srv.hideDead': on(hideDead),
      'srv.hideFake': on(hideFake),
    };
  }

  /// [_filterValues] as last read or written here.
  Map<String, String> _filtersKept = const <String, String>{};

  /// Writes the filters that changed here. The others stay as they are: another tab of the web version can have set them.
  void _saveFilters() {
    final values = _filterValues();
    for (final e in values.entries) {
      if (_filtersKept[e.key] != e.value) {
        settings.set(e.key, e.value);
      }
    }
    _filtersKept = values;
    _save();
  }

  /// The notice of a change the lists have no room for.
  static const String listsFull = 'No room left in the server lists: nothing was changed.';

  void saveLists() {
    final text = netJson(lists.toJson());
    // a file over this size is not read back (L27a): the one written before stays
    if (text.length > maxListFile) {
      warn(listsFull);
      return;
    }
    _write('favorites.json', text);
  }

  /// Ignores [rows] for good (05 L36); the note says how many.
  void ignore(Iterable<ListRow> rows) {
    final n = ignored.add([for (final r in rows) r.key]);
    if (n > 0) {
      _entryMutRev++;
      _saveIgnored();
      note = n == 1 ? 'Ignored ${rows.first.address}' : 'Ignored $n servers';
      _changed();
    }
  }

  /// Shows [keys] again (Ignored servers, Stop ignoring).
  void unignore(Iterable<String> keys) {
    if (ignored.remove(keys) > 0) {
      _entryMutRev++;
      _saveIgnored();
      _changed();
    }
  }

  void _saveIgnored() => _write('ignored.txt', ignored.toText());

  bool _hidesIgnored(ListRow r) => tab != ServersTab.lists && ignored.length > 0 && ignored.contains(r.key);

  (ServersTab, List<ListRow>, int, int, int, int)? _ignoredHereKey;
  int _ignoredHereVal = 0;

  /// Ignored servers of this tab's rows (the "(N ignored)" link, 05 L36).
  int get ignoredHere {
    if (tab == ServersTab.lists || ignored.length == 0) return 0;
    final src = _source;
    final key = (tab, src, src.length, ignored.length, tab == ServersTab.lan ? lan.version : 0, _entryMutRev);
    if (_ignoredHereKey == key) return _ignoredHereVal;
    _ignoredHereKey = key;
    var count = 0;
    for (var i = 0; i < src.length; i++) {
      if (ignored.contains(src[i].key)) count++;
    }
    _ignoredHereVal = count;
    return count;
  }
  void saveHistory() => _write('history.json', netJson(history.toJson()));

  /// Reloads named server lists after another browser tab updates `favorites.json`.
  void takeOverLists() {
    if (_disposed || _held.contains('favorites.json')) {
      return;
    }
    final path = plat.joinPath(userDir, 'favorites.json');
    if (!fs.exists(path)) {
      lists = NamedLists()
        ..changed = _invalidateListKeys
        ..refused = () => warn(listsFull);
      _invalidateListKeys();
      _changed();
      return;
    }
    final b = fs.read(path, max: maxListFile);
    if (b == null) {
      return;
    }
    final text = utf8.decode(b, allowMalformed: true);
    if (!NamedLists.readable(text)) {
      return;
    }
    lists = NamedLists.fromText(text)
      ..changed = _invalidateListKeys
      ..refused = () => warn(listsFull);
    _invalidateListKeys();
    _changed();
  }

  /// Reloads join history after another browser tab updates `history.json`.
  void takeOverHistory() {
    if (_disposed || _held.contains('history.json')) {
      return;
    }
    final path = plat.joinPath(userDir, 'history.json');
    if (!fs.exists(path)) {
      history = History(now: now);
      _invalidateHistoryCache();
      _changed();
      return;
    }
    final b = fs.read(path, max: historyFileMax);
    if (b == null) {
      return;
    }
    final text = utf8.decode(b, allowMalformed: true);
    if (!History.readable(text)) {
      return;
    }
    history = History.fromText(text, now: now);
    _invalidateHistoryCache();
    _changed();
  }

  /// Reloads ignored servers after another browser tab updates `ignored.txt`.
  void takeOverIgnored() {
    if (_disposed || _held.contains('ignored.txt')) {
      return;
    }
    final path = plat.joinPath(userDir, 'ignored.txt');
    if (!fs.exists(path)) {
      ignored = IgnoredServers();
    } else {
      final b = fs.read(path, max: IgnoredServers.maxFile);
      if (b == null) {
        return;
      }
      ignored = IgnoredServers.fromText(utf8.decode(b, allowMalformed: true));
    }
    _entryMutRev++;
    _changed();
  }

  /// Default debounce for disk cache saves after scans finish, coalescing rapid browsing.
  static const Duration defaultCacheSaveDebounce = Duration(milliseconds: 2500);

  /// Longer coalesce window when a large cache (> 2 MB) receives a small game update (< 1,000 rows).
  static const Duration largeCacheSmallDeltaDebounce = Duration(seconds: 30);

  /// Optional test override for post-scan cache save debounce.
  @visibleForTesting
  Duration? cacheSaveDebounce;

  /// Number of games with pre-serialized UTF-8 cache slices currently held in memory.
  @visibleForTesting
  int get serializedCacheSliceCount => _serializedCacheSlices.length;

  /// True when a debounced cache save is waiting to flush.
  @visibleForTesting
  bool get hasPendingDebouncedCacheSave => _cacheDebounceTimer != null || _cacheDebouncePending;

  final Map<String, _SerializedGameSlice> _serializedCacheSlices = <String, _SerializedGameSlice>{};
  final Set<String> _writtenCacheGames = <String>{};
  int _lastWrittenCacheBytes = 0;
  int _dirtyCacheRows = 0;
  Timer? _cacheDebounceTimer;
  bool _cacheDebouncePending = false;

  /// Schedules a debounced cache save after a scan or refresh. Skips completely when [game] has 0 rows and was never
  /// persisted in cache, avoiding multi-megabyte no-op rewrites.
  void scheduleSaveCache({String? game, int dirtyRows = 0}) {
    if (_disposed) {
      return;
    }
    if (game != null) {
      final g = _internet[game];
      if (g != null && g.rows.isEmpty && !_writtenCacheGames.contains(game) && !_serializedCacheSlices.containsKey(game)) {
        return;
      }
      _serializedCacheSlices.remove(game);
    }
    final delta = dirtyRows > 0 ? dirtyRows : (game != null ? (_internet[game]?.rows.length ?? 0) : 0);
    _dirtyCacheRows += delta;
    final Duration delay;
    if (cacheSaveDebounce != null) {
      delay = cacheSaveDebounce!;
    } else if (!writesCacheAway(fs)) {
      delay = Duration.zero;
    } else if (_lastWrittenCacheBytes >= (2 << 20) && _dirtyCacheRows > 0 && _dirtyCacheRows < 1000) {
      delay = largeCacheSmallDeltaDebounce;
    } else {
      delay = defaultCacheSaveDebounce;
    }
    if (delay <= Duration.zero) {
      _saveCacheNow(syncWrite: false);
      return;
    }
    _cacheDebouncePending = true;
    _cacheWriteDone ??= Completer<void>();
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = Timer(delay, () {
      _cacheDebounceTimer = null;
      _cacheDebouncePending = false;
      if (!_disposed) {
        _saveCacheNow(syncWrite: false);
      }
    });
  }

  /// servers.cache.json (L27): Internet lists of up to 16 games, newest scan first; Lan rows are not kept. Written in
  /// slices of [cacheSlice] rows, one per event loop turn, so the end of a big scan never stops the window for the whole
  /// file (05 L27c); the bytes are those of one whole write. A newer save replaces one still running; [flushCache] ends it.
  void saveCache() => _saveCacheNow(syncWrite: false);

  void _saveCacheNow({required bool syncWrite}) {
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = null;
    _cacheDebouncePending = false;
    _viewportCacheDirty = false;
    _lastCacheSaveMono = _mono();
    if (_pendingCacheSlices.isNotEmpty || _inFlightCacheSlices.isNotEmpty) {
      _hydrateAllPendingCache();
    }
    final l = _internet.values.where((g) => g.at != null && !g.incomplete && g.rows.isNotEmpty).toList()..sort((a, b) => b.at!.compareTo(a.at!));
    _serializedCacheSlices.removeWhere((name, _) => !_internet.containsKey(name));
    final entries = <(String, String, int, List<ServerRecord>, Uint8List?)>[];
    var rowsToEncode = 0;
    for (final g in l.take(cacheListsMax)) {
      final atIso = g.at!.toUtc().toIso8601String();
      final cached = _serializedCacheSlices[g.game];
      final hit = cached != null && cached.matches(atIso, g.leftOut, g.rows);
      final recs = hit ? cached.recs : <ServerRecord>[for (final r in g.rows) r.rec];
      if (!hit) {
        rowsToEncode += recs.length;
      }
      entries.add((g.game, atIso, g.leftOut, recs, hit ? cached.bytes : null));
    }
    final job = _CacheJob.withSlices(entries, startMono: _mono());
    _cacheJob = job;
    if (syncWrite || rowsToEncode <= cacheSlice) {
      // a small file or exit flush in one go
      _cacheStep(job, all: true, syncWrite: syncWrite);
    } else {
      Timer.run(() => _cacheStep(job));
    }
  }

  /// Rows encoded per turn of a cache write.
  static const int cacheSlice = 2000;

  /// Checks: rows encoded by each turn of a cache write; null: not counted.
  static List<int>? cacheTurns;

  _CacheJob? _cacheJob;
  bool _cacheWriteInFlight = false;
  Uint8List? _inFlightCacheBytes;
  Uint8List? _pendingCacheBytes;
  int _cacheWriteSeq = 0;
  int _cacheGen = 0;
  Completer<void>? _cacheWriteDone;

  /// Resolves when any in-flight or debounced off-thread cache write finishes.
  @visibleForTesting
  Future<void>? get pendingCacheWrite => _cacheWriteDone?.future;

  /// A cache write still running or debounced is finished now (exit, tests); refused saves get their last try (13 S6b).
  void flushCache() {
    final hadDebounce = _cacheDebounceTimer != null || _cacheDebouncePending;
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = null;
    _cacheDebouncePending = false;
    if ((hadDebounce || _viewportCacheDirty) && _cacheJob == null) {
      _saveCacheNow(syncWrite: true);
    } else {
      final job = _cacheJob;
      if (job != null) {
        _cacheStep(job, all: true, syncWrite: true);
      } else {
        final fromPending = _pendingCacheBytes != null;
        final pending = _pendingCacheBytes ?? _inFlightCacheBytes;
        if (pending != null) {
          final gamesCount = fromPending ? _pendingCacheGames : _inFlightCacheGames;
          final rowsCount = fromPending ? _pendingCacheRows : _inFlightCacheRows;
          final startMono = fromPending ? _pendingCacheStartMono : _inFlightCacheStartMono;
          final gameNames = fromPending ? _pendingCacheGameNames : _inFlightCacheGameNames;
          _cacheGen++;
          _pendingCacheBytes = null;
          _inFlightCacheBytes = null;
          final ok = _writeBytes('servers.cache.json', pending);
          if (ok) {
            _lastWrittenCacheBytes = pending.length;
            _dirtyCacheRows = 0;
            _writtenCacheGames
              ..clear()
              ..addAll(gameNames);
          }
          if (DebugLog.enabled) {
            final ms = startMono == null ? 0 : (_mono() - startMono).inMilliseconds;
            DebugLog.log('cache', 'save games=$gamesCount rows=$rowsCount bytes=${pending.length} ms=$ms ok=$ok sync=true');
          }
        }
      }
    }
    if (!_cacheWriteInFlight) {
      final done = _cacheWriteDone;
      if (done != null) {
        _cacheWriteDone = null;
        if (!done.isCompleted) {
          done.complete();
        }
      }
    }
    retrySaves();
  }

  int _pendingCacheGames = 0;
  int _pendingCacheRows = 0;
  Duration? _pendingCacheStartMono;
  List<String> _pendingCacheGameNames = const <String>[];
  int _inFlightCacheGames = 0;
  int _inFlightCacheRows = 0;
  Duration? _inFlightCacheStartMono;
  List<String> _inFlightCacheGameNames = const <String>[];

  void _cacheStep(_CacheJob job, {bool all = false, bool syncWrite = false}) {
    if (!identical(job, _cacheJob)) {
      return;
    }
    final before = job.encoded;
    final done = job.step(all ? -1 : cacheSlice);
    cacheTurns?.add(job.encoded - before);
    if (!done) {
      Timer.run(() => _cacheStep(job));
      return;
    }
    _cacheJob = null;
    if (job.truncated) {
      BoundLog.sink?.call('servers.cache.json reached ${_CacheJob.fileMax} bytes: older rows and lists are not kept');
    } else if (job.completedSlices.isNotEmpty) {
      for (final e in job.completedSlices.entries) {
        if (_internet.containsKey(e.key)) {
          _serializedCacheSlices[e.key] = e.value;
        }
      }
    }
    final bytes = job.out.takeBytes();
    final gamesCount = job.lists.length;
    final rowsCount = job.totalRows;
    final startMono = job.startMono;
    final gameNames = job.gameNames;
    if (syncWrite || !writesCacheAway(fs)) {
      _cacheGen++;
      _pendingCacheBytes = null;
      _inFlightCacheBytes = null;
      final ok = _writeBytes('servers.cache.json', bytes);
      if (ok) {
        _lastWrittenCacheBytes = bytes.length;
        _dirtyCacheRows = 0;
        _writtenCacheGames
          ..clear()
          ..addAll(gameNames);
      }
      if (DebugLog.enabled) {
        final ms = startMono == null ? 0 : (_mono() - startMono).inMilliseconds;
        DebugLog.log('cache', 'save games=$gamesCount rows=$rowsCount bytes=${bytes.length} ms=$ms ok=$ok sync=true');
      }
      if (!_cacheWriteInFlight) {
        final doneWaiter = _cacheWriteDone;
        if (doneWaiter != null) {
          _cacheWriteDone = null;
          if (!doneWaiter.isCompleted) {
            doneWaiter.complete();
          }
        }
      }
      return;
    }
    _writeCacheAsync(bytes, games: gamesCount, rows: rowsCount, startMono: startMono, gameNames: gameNames);
  }

  void _writeCacheAsync(
    Uint8List bytes, {
    int games = 0,
    int rows = 0,
    Duration? startMono,
    List<String> gameNames = const <String>[],
  }) {
    if (_held.contains('servers.cache.json')) {
      final done = _cacheWriteDone;
      if (!_cacheWriteInFlight && done != null) {
        _cacheWriteDone = null;
        if (!done.isCompleted) {
          done.complete();
        }
      }
      return;
    }
    if (_cacheWriteInFlight) {
      _pendingCacheBytes = bytes;
      _pendingCacheGames = games;
      _pendingCacheRows = rows;
      _pendingCacheStartMono = startMono;
      _pendingCacheGameNames = gameNames;
      return;
    }
    _startCacheWrite(bytes, games: games, rows: rows, startMono: startMono, gameNames: gameNames);
  }

  void _startCacheWrite(
    Uint8List bytes, {
    int games = 0,
    int rows = 0,
    Duration? startMono,
    List<String> gameNames = const <String>[],
  }) {
    _cacheWriteInFlight = true;
    _inFlightCacheBytes = bytes;
    _inFlightCacheGames = games;
    _inFlightCacheRows = rows;
    _inFlightCacheStartMono = startMono;
    _inFlightCacheGameNames = gameNames;
    final done = _cacheWriteDone ??= Completer<void>();
    final seq = ++_cacheWriteSeq;
    final gen = ++_cacheGen;
    final dir = userDir;
    final path = plat.joinPath(dir, 'servers.cache.json');
    final moveBad = _unreadable.contains('servers.cache.json');
    unawaited(
      writeCacheTemp(dir, path, bytes, seq)
          .then<String?>((tmp) => tmp, onError: (_) => null)
          .then((tmp) {
        final stale = gen != _cacheGen || _disposed || _held.contains('servers.cache.json');
        var ok = false;
        if (tmp != null) {
          if (stale) {
            dropCacheTemp(tmp);
          } else {
            try {
              if (moveBad) {
                keepBadCache(path);
                _unreadable.remove('servers.cache.json');
              }
              commitCacheTemp(tmp, path);
              ok = true;
            } on Object {
              dropCacheTemp(tmp);
            }
          }
        }
        final loggedGames = _inFlightCacheGames;
        final loggedRows = _inFlightCacheRows;
        final loggedStart = _inFlightCacheStartMono;
        final loggedNames = _inFlightCacheGameNames;
        _cacheWriteInFlight = false;
        _inFlightCacheBytes = null;
        if (!stale && ok) {
          _lastWrittenCacheBytes = bytes.length;
          _dirtyCacheRows = 0;
          _writtenCacheGames
            ..clear()
            ..addAll(loggedNames);
        }
        if (!stale && DebugLog.enabled) {
          final ms = loggedStart == null ? 0 : (_mono() - loggedStart).inMilliseconds;
          DebugLog.log('cache', 'save games=$loggedGames rows=$loggedRows bytes=${bytes.length} ms=$ms ok=$ok');
        }
        final next = _pendingCacheBytes;
        final nextGames = _pendingCacheGames;
        final nextRows = _pendingCacheRows;
        final nextStart = _pendingCacheStartMono;
        final nextNames = _pendingCacheGameNames;
        _pendingCacheBytes = null;
        if (next != null && !_disposed && !_held.contains('servers.cache.json')) {
          _startCacheWrite(next, games: nextGames, rows: nextRows, startMono: nextStart, gameNames: nextNames);
          return;
        }
        if (!stale) {
          saved('servers.cache.json', ok);
        }
        if (identical(_cacheWriteDone, done)) {
          _cacheWriteDone = null;
        }
        if (!done.isCompleted) {
          done.complete();
        }
      }),
    );
  }

  /// The cache file of the lists in one go (the bytes the slices give).
  @visibleForTesting
  static List<int> cacheBytes(List<(String, String, int, List<ServerRecord>)> lists) {
    final job = _CacheJob(lists)..step(-1);
    return job.out.takeBytes();
  }

  static Object? _recordJson(Object? o) {
    if (o is! ServerRecord) {
      return o;
    }
    final m = o.toCacheJson();
    if (o.listed >= 0 && !m.containsKey('listed')) {
      return <String, Object?>{...m, 'listed': o.listed};
    }
    return m;
  }

  final Map<String, Uint8List> _pendingCacheSlices = <String, Uint8List>{};
  final Map<String, Uint8List> _inFlightCacheSlices = <String, Uint8List>{};
  Timer? _deferredCacheTimer;
  bool _deferredCacheScheduled = false;
  Completer<void>? _deferredCacheDone;

  /// Resolves when all deferred background cache slices finish loading (or on dispose).
  Future<void>? get pendingCacheLoad => _deferredCacheDone?.future;

  /// Number of cached games still queued for deferred background hydration.
  @visibleForTesting
  int get pendingCacheGames => _pendingCacheSlices.length + _inFlightCacheSlices.length;

  /// A row of the cache file becomes its record while the file is parsed (list items without "Rows"; broken rows null).
  static Object? _cacheRow(Object? key, Object? value) => key is int && value is Map && !value.containsKey('Rows') ? recordFromJson(value) : value;

  static const int _isolateCacheSliceMinBytes = 16384;

  Duration? _cacheLoadStartMono;

  void _loadCache() {
    final startMono = _mono();
    _cacheLoadStartMono = startMono;
    _lastCacheSaveMono = startMono;
    final b = _readBytes('servers.cache.json', _CacheJob.fileMax);
    if (b == null || b.isEmpty) {
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    final slices = _splitCacheLists(b);
    if (slices == null) {
      _unreadable.add('servers.cache.json');
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    if (slices.isEmpty) {
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    _lastWrittenCacheBytes = b.length;
    for (final (rawGame, slice) in slices) {
      final d = catalog.byName(rawGame);
      if (d != null) {
        _pendingCacheSlices[d.name] = slice;
        _writtenCacheGames.add(d.name);
      }
    }
    if (_pendingCacheSlices.isEmpty) {
      if (DebugLog.enabled) {
        DebugLog.log('cache', 'load games=0 rows=0 ms=${(_mono() - startMono).inMilliseconds}');
      }
      return;
    }
    final active = realOf(_game[ServersTab.internet] ?? '').$1;
    if (active.isNotEmpty) {
      _loadDeferredGame(active);
    }
    if (DebugLog.enabled) {
      var rows = 0;
      for (final g in _internet.values) {
        rows += g.rows.length;
      }
      DebugLog.log(
        'cache',
        'load games=${_internet.length} pending=${_pendingCacheSlices.length} rows=$rows ms=${(_mono() - startMono).inMilliseconds}',
      );
    }
    if (_pendingCacheSlices.isNotEmpty) {
      _scheduleDeferredCacheLoad();
    }
  }

  bool _applyParsedCache(String name, DateTime at, int leftOut, List<ServerRecord> recs, {Uint8List? rawSlice}) {
    if (_internet.containsKey(name)) {
      return false;
    }
    final d = catalog.byName(name);
    if (d == null) {
      return false;
    }
    final g = GameList(d.name)
      ..at = at
      ..leftOut = leftOut;
    final q = _families;
    final fam = q.of(d);
    var sliceClean = rawSlice != null;
    for (var i = 0; i < recs.length; i++) {
      final rawRec = recs[i];
      final cleanMode = rawRec.mode.isEmpty ? '' : sanitizeMode(d, rawRec.mode);
      if (cleanMode != rawRec.mode || rawRec.game != d.name) {
        sliceClean = false;
      }
      final x = rawRec.copyWith(game: d.name, mode: cleanMode);
      g.rows.add(ListRow(x, query: queryOfFor(d, fam, x), no: g.rows.length));
    }
    judgeRows(g.rows, d.name, null, bans: net.bans, gameKey: d.key, family: d.family);
    g.bump();
    _putInternet(d.name, g);
    if (sliceClean && g.rows.isNotEmpty) {
      _serializedCacheSlices[d.name] = _SerializedGameSlice(
        at.toUtc().toIso8601String(),
        leftOut,
        <ServerRecord>[for (final r in g.rows) r.rec],
        Uint8List.fromList(rawSlice!),
      );
    }
    return true;
  }

  bool _hydrateCacheSlice(String name, Uint8List slice) {
    if (_internet.containsKey(name)) {
      return false;
    }
    if (catalog.byName(name) == null) {
      return false;
    }
    final parsed = _parseCacheSliceSync(slice);
    if (parsed == null) {
      return false;
    }
    return _applyParsedCache(name, parsed.$1, parsed.$2, parsed.$3, rawSlice: slice);
  }

  bool _loadDeferredGame(String name) {
    if (name.isEmpty) {
      return false;
    }
    final slice = _pendingCacheSlices.remove(name) ?? _inFlightCacheSlices.remove(name);
    if (slice == null) {
      return false;
    }
    final loaded = _hydrateCacheSlice(name, slice);
    if (_pendingCacheSlices.isEmpty && _inFlightCacheSlices.isEmpty) {
      _completeDeferredCacheLoad();
    }
    return loaded;
  }

  void _hydrateAllPendingCache() {
    while (_pendingCacheSlices.isNotEmpty) {
      final key = _pendingCacheSlices.keys.first;
      final slice = _pendingCacheSlices.remove(key)!;
      _hydrateCacheSlice(key, slice);
    }
    while (_inFlightCacheSlices.isNotEmpty) {
      final key = _inFlightCacheSlices.keys.first;
      final slice = _inFlightCacheSlices.remove(key)!;
      _hydrateCacheSlice(key, slice);
    }
    _completeDeferredCacheLoad();
  }

  static SchedulerBinding? _schedulerBindingOrNull() {
    try {
      return SchedulerBinding.instance;
    } on Object {
      return null;
    }
  }

  static bool _isSameOrChildZone(Zone current, Zone ancestor) {
    Zone? z = current;
    while (z != null) {
      if (identical(z, ancestor)) {
        return true;
      }
      z = z.parent;
    }
    return false;
  }

  void _scheduleDeferredCacheLoad() {
    if (_disposed || _deferredCacheScheduled || _pendingCacheSlices.isEmpty) {
      return;
    }
    _deferredCacheScheduled = true;
    _deferredCacheDone ??= Completer<void>();
    final zone = Zone.current;
    var started = false;
    void begin({required bool fromFrame}) {
      if (started) {
        return;
      }
      started = true;
      _deferredCacheTimer?.cancel();
      _deferredCacheTimer = null;
      if (_disposed) {
        _pendingCacheSlices.clear();
        _inFlightCacheSlices.clear();
        _completeDeferredCacheLoad();
        return;
      }
      _stepDeferredCache(zone: zone, fromFrame: fromFrame);
    }

    final binding = _schedulerBindingOrNull();
    if (binding != null) {
      binding.addPostFrameCallback((_) {
        // Keep deferred hydration inside the model's creation zone so a frame pumped
        // by a later widget test never creates timers in that test's FakeAsync zone.
        final sameZone = _isSameOrChildZone(Zone.current, zone);
        zone.run(() => begin(fromFrame: sameZone));
      });
      // Fallback for headless tests or tray-hidden starts where no frame is pumped,
      // cancelled immediately when Frame 1 finishes or on dispose().
      _deferredCacheTimer = Timer(const Duration(milliseconds: 50), () => begin(fromFrame: false));
    } else {
      _deferredCacheTimer = Timer(Duration.zero, () => begin(fromFrame: false));
    }
  }

  void _scheduleNextDeferredCache({required Zone zone, required bool fromFrame}) {
    if (_pendingCacheSlices.isNotEmpty && !_disposed) {
      final binding = fromFrame ? _schedulerBindingOrNull() : null;
      if (binding != null) {
        binding.addPostFrameCallback((_) {
          final sameZone = _isSameOrChildZone(Zone.current, zone);
          zone.run(() => _stepDeferredCache(zone: zone, fromFrame: sameZone));
        });
        binding.scheduleFrame();
      } else {
        _deferredCacheTimer = Timer(Duration.zero, () => _stepDeferredCache(zone: zone, fromFrame: false));
      }
    } else if (_inFlightCacheSlices.isEmpty) {
      _completeDeferredCacheLoad();
    }
  }

  void _stepDeferredCache({required Zone zone, required bool fromFrame}) {
    _deferredCacheTimer = null;
    if (_disposed) {
      _pendingCacheSlices.clear();
      _inFlightCacheSlices.clear();
      _completeDeferredCacheLoad();
      return;
    }
    String? loadedName;
    while (_pendingCacheSlices.isNotEmpty) {
      final key = _pendingCacheSlices.keys.first;
      final slice = _pendingCacheSlices.remove(key)!;
      if (_internet.containsKey(key) || catalog.byName(key) == null) {
        continue;
      }
      if (slice.length > _isolateCacheSliceMinBytes) {
        _inFlightCacheSlices[key] = slice;
        unawaited(
          parseCacheAway(slice, _parseCacheSliceSync)
              .then<(DateTime, int, List<ServerRecord>)?>(
                (v) => v,
                onError: (Object err, StackTrace st) {
                  assert(false, 'Off-thread cache slice parse failed for $key: $err\n$st');
                  BoundLog.sink?.call('servers.cache.json off-thread parse failed for $key: $err');
                  if (_disposed) {
                    return null;
                  }
                  try {
                    return _parseCacheSliceSync(slice);
                  } on Object {
                    return null;
                  }
                },
              )
              .then((parsed) {
            _inFlightCacheSlices.remove(key);
            if (_disposed) {
              _pendingCacheSlices.clear();
              _inFlightCacheSlices.clear();
              _completeDeferredCacheLoad();
              return;
            }
            if (parsed != null && _applyParsedCache(key, parsed.$1, parsed.$2, parsed.$3, rawSlice: slice)) {
              if (tab == ServersTab.internet && realOf(game).$1 == key) {
                _changed();
              } else {
                notifyListeners();
              }
            }
            _scheduleNextDeferredCache(zone: zone, fromFrame: fromFrame);
          }),
        );
        return;
      }
      if (_hydrateCacheSlice(key, slice)) {
        loadedName = key;
        break;
      }
    }
    if (loadedName != null && !_disposed) {
      if (tab == ServersTab.internet && realOf(game).$1 == loadedName) {
        _changed();
      } else {
        notifyListeners();
      }
    }
    _scheduleNextDeferredCache(zone: zone, fromFrame: fromFrame);
  }

  void _completeDeferredCacheLoad() {
    final wasScheduled = _deferredCacheScheduled;
    _deferredCacheScheduled = false;
    _deferredCacheTimer?.cancel();
    _deferredCacheTimer = null;
    if (wasScheduled && !_disposed && DebugLog.enabled) {
      var rows = 0;
      for (final g in _internet.values) {
        rows += g.rows.length;
      }
      final ms = _cacheLoadStartMono == null ? 0 : (_mono() - _cacheLoadStartMono!).inMilliseconds;
      DebugLog.log('cache', 'load_done games=${_internet.length} rows=$rows ms=$ms');
    }
    final done = _deferredCacheDone;
    _deferredCacheDone = null;
    if (done != null && !done.isCompleted) {
      done.complete();
    }
  }

  void setTab(ServersTab t) {
    if (t == tab) {
      return;
    }
    _navRev++;
    if (tab == ServersTab.lan && t != ServersTab.lan) {
      _cancelLanRediscovery(markPending: false);
    }
    _viewportGen++;
    _scrollViewportTimer?.cancel();
    _scrollViewportTimer = null;
    _multi.remove(tab);
    _anchor.remove(tab);
    tab = t;
    _viewportFirst = scroll[t] ?? 0;
    _wakeWardogsWaiters();
    _multi.remove(t);
    _anchor.remove(t);
    _setting('srv.tab', '${t.id}');
    if (t == ServersTab.internet) {
      final active = realOf(game).$1;
      _loadDeferredGame(active);
      if (active.isNotEmpty) {
        _touchInternet(active);
      }
    } else {
      // Lists, History, and Lan open on All games: a game left chosen there would hide entries
      _allGamesOn(t);
    }
    if (filterByCountry && !isWardogsGame) {
      if (fGeoRegion.isNotEmpty) {
        fGeoRegion = '';
        _saveFilters();
      }
    } else {
      final normGeo = _normalizeGeoRegion(fGeoRegion);
      if (normGeo != fGeoRegion || fGeoCountry.isNotEmpty) {
        fGeoRegion = normGeo;
        fGeoCountry = '';
        _saveFilters();
      }
    }
    _geoCountries = null;
    _viewRebuildReason = 'tab';
    _changed();
    if (DebugLog.enabled) {
      DebugLog.log('ui', 'tab tab=${t.label.toLowerCase()} game=$debugGameKey');
    }
    if (t == ServersTab.internet) {
      _showInternet(realOf(game).$1);
    } else if (t == ServersTab.lists || t == ServersTab.history) {
      unawaited(refreshEntries());
    } else if (t == ServersTab.lan) {
      unawaited(searchLan(purge: false));
    }
  }

  /// The game of the current tab as chosen ("" = all games, not on Internet); may be a virtual entry (L14). On Lists
  /// and History a game without entries counts as All games (05 L24).
  String get game {
    final g = _game[tab] ?? '';
    if (g.isNotEmpty && (tab == ServersTab.lists || tab == ServersTab.history) && !listGames.contains(g)) {
      return '';
    }
    return g;
  }

  /// The catalog game and the mod filter of a chosen name: Counter-Strike 1.5 and 1.6 are Half-Life with a mod (L14).
  static (String, String) realOf(String name) {
    // a mod entry of the game list (L14c): "GAME<modSep>folder"
    final at = name.indexOf(modSep);
    if (at > 0) {
      return (name.substring(0, at), name.substring(at + 1));
    }
    for (final (v, g, mod) in virtualGames) {
      if (v.length == name.length && v.toLowerCase() == name.toLowerCase()) {
        return (g, mod);
      }
    }
    return (name, '');
  }

  /// Between the game and the mod folder in the name of a mod entry (L14c); never part of a game name.
  static const String modSep = '\u001f';

  static const List<String> _wardogsTierOrder = <String>['official', 'community'];

  /// Parses a WARDOGS sidebar path (`WARDOGS`, `WARDOGS\u001ftier`, `WARDOGS\u001ftier\u001fregion`)
  /// into `(tier, regionKey)`. Returns null for non-WARDOGS entries or invalid paths.
  (String tier, String region)? _wardogsPathOf(String entry) {
    final parts = entry.split(modSep);
    if (parts.isEmpty) return null;
    final d = catalog.byName(parts[0]);
    if (d == null || d.key != 'wardogs') return null;
    if (parts.length == 1) return ('', '');
    if (parts.length > 3) return null;
    final tier = parts[1].trim().toLowerCase();
    if (tier != 'official' && tier != 'community') return null;
    if (parts.length == 2) return (tier, '');
    final region = wardogsRegionKeyOf(parts[2]);
    if (region.isEmpty) return null;
    return (tier, region);
  }

  /// What a game choice shows: a mod entry as "Mod name (folder)", WARDOGS paths as "WARDOGS - Tier - Region".
  String gameLabel(String name) {
    final wd = _wardogsPathOf(name);
    if (wd != null) {
      final real = realOf(name).$1;
      if (wd.$1.isEmpty) return real;
      final tier = wd.$1 == 'official' ? 'Official' : 'Community';
      if (wd.$2.isEmpty) return '$real - $tier';
      return '$real - $tier - ${formatWardogsRegion(wd.$2)}';
    }
    final at = name.indexOf(modSep);
    if (at <= 0) {
      return name;
    }
    final folder = name.substring(at + 1);
    final shown = JoinTemplates(catalog).modNameFor(catalog.byName(name.substring(0, at)), folder);
    // a name that is its folder shows as the name ("Heretic", not "heretic")
    return shown.isEmpty ? folder : (shown.toLowerCase() == folder.toLowerCase() ? shown : '$shown ($folder)');
  }

  /// A row of the open game list: a mod entry with its servers in square brackets (L14c).
  String gameChoiceLabel(String name) {
    final n = _modCounts[name];
    return n == null ? gameLabel(name) : '${gameLabel(name)}  [$n]';
  }

  Map<String, int> _modCounts = const <String, int>{};

  /// The catalog name of a sidebar entry (Counter-Strike 1.6 is Half-Life (Steam)).
  String realName(String name) => realOf(name).$1;

  GameList? get internetList => _internet[realOf(_game[ServersTab.internet] ?? '').$1];

  /// The name [chooseGame] keeps for [name] (a virtual entry, a mod entry, a WARDOGS tier/region path, Doom for a Doom carrier); null: no such game.
  String? chosenNameOf(String name) {
    final v = virtualGames.where((x) => x.$1.toLowerCase() == name.toLowerCase()).firstOrNull;
    final isMod = name.indexOf(modSep) > 0;
    var d = catalog.byName(isMod ? realOf(name).$1 : (v?.$2 ?? name));
    if (name.isNotEmpty && d == null) {
      return null;
    }
    if (isMod && d != null) {
      if (d.key == 'wardogs') {
        final wd = _wardogsPathOf(name);
        if (wd == null) {
          return null;
        }
        if (wd.$1.isEmpty) return d.name;
        return wd.$2.isEmpty ? '${d.name}$modSep${wd.$1}' : '${d.name}$modSep${wd.$1}$modSep${wd.$2}';
      }
      final seg = name.substring(name.indexOf(modSep) + 1);
      if (seg.isEmpty || seg.contains(modSep)) {
        return null;
      }
      return '${d.name}$modSep$seg';
    }
    // a Doom carrier (Find servers of an Odamex entry) chooses Doom (03 rule 20a)
    if (d != null && !isMod && v == null && !isListedGame(d)) {
      d = catalog.byName(shownGameName(catalog, d.name, ''));
    }
    return v?.$1 ?? d?.name ?? '';
  }

  /// Chooses a game (L14): another game clears Version, Mode, Map and Name; Internet shows the cache or scans.
  void chooseGame(String name) {
    final real = chosenNameOf(name);
    if (real == null) {
      return;
    }
    final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    final isMod = name.indexOf(modSep) > 0;
    if (real != game) {
      _navRev++;
      _viewportGen++;
      _scrollViewportTimer?.cancel();
      _scrollViewportTimer = null;
      scroll[tab] = 0;
      settings.set('srv.scroll.${tab.id}', '0');
      _viewportFirst = 0;
      scrollResetGen++;
      _multi.remove(tab);
      _anchor.remove(tab);
      final prevReal = realOf(game).$1;
      final nextReal = realOf(real).$1;
      final switchedGame = nextReal != prevReal;
      if (tab == ServersTab.internet && switchedGame) {
        final stopAt = now();
        final stopMono = _mono();
        final dropEmpty = <String>[];
        for (final entry in _internet.entries) {
          final other = entry.value;
          if (entry.key == nextReal || !other.scanning) {
            continue;
          }
          other.scanGen++;
          final wasQuick = other.quickScanning;
          final s = other._stream;
          other._stream = null;
          s?.timer?.cancel();
          if (!wasQuick) {
            other.rows.removeWhere((r) => r.pending && !r.asked);
            for (var i = 0; i < other.rows.length; i++) {
              final row = other.rows[i];
              if (row.pending && row.rec.pingMs <= 0) {
                row.silent(at: stopAt, mono: stopMono);
              } else {
                row.pending = false;
              }
              row.no = i;
            }
            if (other.rows.isNotEmpty) {
              other.at ??= stopAt;
              other.incomplete = true;
            } else {
              dropEmpty.add(entry.key);
            }
          }
          other
            ..scanning = false
            ..quickScanning = false
            ..status = ''
            ..listed = 0
            ..probeTarget = 0
            ..sharedCarrierScan = false
            ..sources = [for (final src in other.sources) if (src.provider != 'querying') src]
            ..bump();
        }
        for (final key in dropEmpty) {
          _internet.remove(key);
        }
      }
      fVersion = '';
      fMode = '';
      fMap = '';
      fName = '';
      filterClears++;
      if (resetFiltersOnGameSwitch) {
        fGeoRegion = '';
        fGeoCountry = '';
        fLatency = 0;
        fNotFull = false;
        fHasPlayers = false;
        fNoPassword = false;
        fNoBots = false;
        fWdLimitedGear = false;
        fWdInfantryOnly = false;
        fWdHardcore = false;
        fL4d2Official = false;
        hideDead = false;
        if (tab == ServersTab.internet) {
          hideFake = true;
        } else if (scanInstalledOnly) {
          settings.setBool('lan.installedOnly', false);
        }
      } else {
        final prevWardogs = prevReal.isNotEmpty && catalog.byName(prevReal)?.key == 'wardogs';
        final nextWardogs = nextReal.isNotEmpty && catalog.byName(nextReal)?.key == 'wardogs';
        if (switchedGame) {
          if (prevWardogs || nextWardogs) {
            fGeoRegion = '';
            fGeoCountry = '';
          }
          fWdLimitedGear = false;
          fWdInfantryOnly = false;
          fWdHardcore = false;
          if (!(prevReal.isEmpty && isL4d2GameName(nextReal))) {
            fL4d2Official = false;
          }
        }
      }
      _saveFilters();
    }
    _game[tab] = real;
    _setting('srv.game.${tab.id}', real);
    if (real.isNotEmpty) {
      // a mod entry counts as its game in the recent games
      used(isMod ? realOf(real).$1 : real);
      if (tab == ServersTab.internet) {
        final realGame = realOf(real).$1;
        _loadDeferredGame(realGame);
        _touchInternet(realGame);
      }
    }
    _viewRebuildReason = 'game';
    _changed();
    if (DebugLog.enabled && sw != null) {
      final (catGame, mod) = realOf(real);
      final d = catalog.byName(catGame);
      final cachedRows = tab == ServersTab.internet ? (_internet[catGame]?.rows.length ?? 0) : _source.length;
      final viewRows = view.length;
      DebugLog.log(
        'ui',
        'game name=${catGame.isEmpty ? 'all' : catGame} key=${d?.key ?? 'all'} mod=$mod cachedRows=$cachedRows viewRows=$viewRows loadMs=${sw.elapsedMilliseconds}',
      );
      if (tab == ServersTab.internet) {
        DebugLog.log('ui', 'viewport game=${d?.key ?? 'all'} first=$_viewportFirst visible=$_viewportVisible');
      }
    }
    if (tab == ServersTab.internet && real.isNotEmpty) {
      _showInternet(realOf(real).$1);
    }
  }

  /// 08 G57a: the game files were read again (01 rule 11c): a tab whose chosen game is gone shows All games (Internet:
  /// no game) and the kept lists of games that left go; the other settings stay for a block put back.
  void catalogChanged() {
    _catalogSeen = catalog.generation;
    for (final t in ServersTab.values) {
      final g = _game[t] ?? '';
      if (g.isNotEmpty && chosenNameOf(g) == null) {
        _game[t] = '';
        settings.set('srv.game.${t.id}', '');
        if (t == tab) {
          fVersion = '';
          fMode = '';
          fMap = '';
          fName = '';
          filterClears++;
          fGeoRegion = '';
          fGeoCountry = '';
          fWdLimitedGear = false;
          fWdInfantryOnly = false;
          fWdHardcore = false;
          fL4d2Official = false;
          _saveFilters();
        }
      }
    }
    _pendingCacheSlices.removeWhere((g, _) => catalog.byName(g) == null);
    _inFlightCacheSlices.removeWhere((g, _) => catalog.byName(g) == null);
    if (_pendingCacheSlices.isEmpty && _inFlightCacheSlices.isEmpty) {
      _completeDeferredCacheLoad();
    }
    _entryMutRev++;
    final gone = [
      for (final g in _internet.keys)
        if (catalog.byName(g) == null) g,
    ];
    if (gone.isNotEmpty) {
      for (final name in gone) {
        _serializedCacheSlices.remove(name);
        final g = _internet.remove(name);
        if (g != null) {
          g.scanGen++;
          final s = g._stream;
          if (s != null) {
            s.timer?.cancel();
            s.timer = null;
            g._stream = null;
          }
        }
      }
      saveCache();
    }
    _modCounts = const <String, int>{};
    _allGamesGen = -1;
    _gameCellKind.clear();
    _baselineAddonsCache = Expando<String>();
    _clearIconCaches();
    _save();
    _changed();
  }

  int _catalogSeen = 0;

  /// 08 G57a: Remove game took [key] (shown as [name]) out of the game files: no setting, list or row names it any
  /// more. [entries]: the ids of its library entries that went. Nothing for a game the catalog still has (a shipped
  /// game whose own block went).
  void forgetGame(String key, String name, {Iterable<String> entries = const <String>[]}) {
    for (final id in entries) {
      settings.ini.remove('redist.skip.$id');
    }
    if (key.isEmpty || catalog.byKey(key) != null) {
      catalogChanged();
      return;
    }
    bool named(String g) => realOf(g).$1.toLowerCase() == name.toLowerCase();
    for (final list in const ['games.pinned', 'games.recent']) {
      final keys = _keys(list);
      if (keys.remove(key)) {
        settings.set(list, keys.join(','));
      }
    }
    _used.removeWhere((x) => named(x.$1));
    _saveMru();
    settings.ini.remove('join.mode.$key');
    if (name.isNotEmpty) {
      settings.ini
        ..remove('join.pick.$name')
        ..remove('lists.off.$name');
      // saved servers stay, without the game: they take the game of their next answer (05 L26)
      var inLists = false, inHistory = false;
      for (final l in lists.names) {
        for (final e in lists.entries(l)) {
          if (e.game.toLowerCase() == name.toLowerCase()) {
            e.game = '';
            inLists = true;
          }
        }
      }
      for (final h in history.all) {
        if (h.game.toLowerCase() == name.toLowerCase()) {
          h.game = '';
          inHistory = true;
        }
      }
      if (inLists) {
        saveLists();
      }
      if (inHistory) {
        saveHistory();
      }
      for (final rows in _entryRows.values) {
        rows.removeWhere((_, r) => named(r.rec.game));
      }
      _entryMutRev++;
      final n = lan.rows.length;
      lan.rows.removeWhere((r) => named(r.rec.game));
      if (lan.rows.length != n) {
        for (final (i, x) in lan.rows.indexed) {
          x.no = i;
        }
      }
    }
    catalogChanged();
  }

  /// A game chosen or joined (L28).
  void used(String game) {
    _used.removeWhere((x) => x.$1 == game);
    _used.insert(0, (game, now()));
    if (_used.length > 50) {
      _used.removeRange(50, _used.length);
    }
    _saveMru();
  }

  /// Installed games (the library); null: not known.
  Set<String>? Function()? installedGames;

  /// The sidebar Servers list (L28): pinned games in their own order (`games.pinned`), then the recent
  /// games newest first (`games.recent`, at most 10). A game enters only when picked in the footer game picker.
  static const int recentMax = 10;

  List<String> _keys(String setting) => settings.get(setting).split(',').where((k) => k.isNotEmpty).toList();

  // a Doom carrier of an old setting is no game of its own (03 rule 20a)
  String? _nameOfKey(String k) {
    final d = catalog.byKey(k);
    return d != null ? (isListedGame(d) ? d.name : null) : (virtualGames.any((v) => v.$1 == k) ? k : null);
  }

  /// A game of the tab's game list (L14): Internet only games with an online source.
  bool _inTab(String game) {
    if (tab != ServersTab.internet) {
      return true;
    }
    final d = catalog.byName(realOf(game).$1);
    return d != null && net.hasSource(d);
  }

  String? _keyOf(String game) {
    final k = virtualGames.any((v) => v.$1 == game) ? game : catalog.byName(game)?.key;
    return k == null || k.contains(',') ? null : k;
  }

  List<String> _names(String setting) => [
    for (final k in _keys(setting))
      ?_nameOfKey(k),
  ];

  String? _pinnedRaw;
  int _pinnedGen = -1;
  List<String> _pinnedList = const <String>[];
  Set<String> _pinnedSet = const <String>{};

  void _ensurePinned() {
    final raw = settings.get('games.pinned');
    final gen = catalog.generation;
    if (_pinnedRaw == raw && _pinnedGen == gen) {
      return;
    }
    _pinnedRaw = raw;
    _pinnedGen = gen;
    final list = List<String>.unmodifiable(_names('games.pinned'));
    _pinnedList = list;
    _pinnedSet = Set<String>.unmodifiable(list);
  }

  List<String> get pinned {
    _ensurePinned();
    return _pinnedList;
  }

  Set<String> get _pinnedNames {
    _ensurePinned();
    return _pinnedSet;
  }

  List<String> get recentGames {
    final p = _pinnedNames;
    return [
      for (final g in _names('games.recent'))
        if (!p.contains(g)) g,
    ];
  }

  /// The sidebar Servers list: pinned, then recent; on Internet only games with an online source (the settings keep the
  /// others for the Lists tab).
  List<String> get sidebarGames => [...pinned, ...recentGames].where(_inTab).toList();

  bool isPinned(String game) => _pinnedNames.contains(game);

  void _saveLists(List<String> pin, List<String> recent) {
    final r = [
      for (final k in recent)
        if (!pin.contains(k)) k,
    ];
    _setting('games.pinned', pin.join(','));
    _setting('games.recent', r.take(recentMax).join(','));
    _changed(view: false);
  }

  /// A game picked in the sidebar game picker: chosen, expanded for its mods (collapsing others), and at the top of the recent part unless pinned.
  void pickGame(String game) {
    chooseGame(game);
    openOnly(game);
    final k = _keyOf(game);
    if (k == null) {
      return;
    }
    final pin = _keys('games.pinned');
    if (pin.contains(k)) {
      return;
    }
    final recent = _keys('games.recent')..remove(k);
    _saveLists(pin, [k, ...recent]);
  }

  /// Pins a game (end of the pinned part) or unpins it (top of the recent part).
  void togglePin(String game) {
    final k = _keyOf(game);
    if (k == null) {
      return;
    }
    final pin = _keys('games.pinned');
    final recent = _keys('games.recent')..remove(k);
    if (pin.remove(k)) {
      _saveLists(pin, [k, ...recent]);
    } else {
      _saveLists([...pin, k], recent);
    }
  }

  /// "Remove from list": the game leaves the pinned and the recent part.
  void removeFromSidebar(String game) {
    final k = _keyOf(game);
    if (k == null) {
      return;
    }
    _saveLists(_keys('games.pinned')..remove(k), _keys('games.recent')..remove(k));
  }

  /// Moves a pinned game to [index] of the pinned part (drag).
  void movePinned(String game, int index) {
    final k = _keyOf(game);
    final pin = _keys('games.pinned');
    if (k == null || !pin.remove(k)) {
      return;
    }
    // [index] counts the pinned rows shown (Internet hides games without an online source)
    final shown = [for (final g in sidebarGames) if (g != game && isPinned(g)) ?_keyOf(g)];
    final i = index.clamp(0, shown.length);
    final at = i < shown.length ? pin.indexOf(shown[i]) : (shown.isEmpty ? pin.length : pin.indexOf(shown.last) + 1);
    pin.insert(at < 0 ? pin.length : at, k);
    _saveLists(pin, _keys('games.recent'));
  }

  /// The games a single server can be looked up in here: in a browser those with a feed, and WARDOGS with its own service.
  List<String> get askableGames => <String>[
    for (final g in catalog.games)
      if (isListedGame(g) && (net.canAsk(g) || g.key == 'wardogs')) g.name,
  ];

  /// The servers of [game] are listed by the desktop app only: a page has no UDP and there is no feed of them.
  bool desktopOnly(String game) => game.isNotEmpty && net.desktopOnly(catalog.byName(realOf(game).$1));

  /// The Internet list in front stays empty here because its game needs the desktop app.
  bool get listNeedsDesktop =>
      tab == ServersTab.internet && game.isNotEmpty && (desktopOnly(game) || internetList?.note == needsDesktopNote);

  /// Whether the sidebar game picker lists only installed games (05 L28, `games.picker.installedOnly`).
  bool get pickerInstalledOnly => hostHasGames && settings.getBool('games.picker.installedOnly', false);

  void setPickerInstalledOnly(bool on) {
    if (pickerInstalledOnly == on) {
      return;
    }
    _setting('games.picker.installedOnly', on ? '1' : '0');
    _changed(view: false);
  }

  /// The game picker's parts (05 L28): without a filter and with `Installed only` off, "Pinned" and
  /// "All games" (all non-pinned games together in alphabetical order, installed games not pulled into a separate group
  /// at the top); with `Installed only` on, only installed games ("Pinned" for installed pinned games and "Installed");
  /// with a filter one flat list by match (starts, word start, inside), then by name, heading "".
  List<(String, List<String>)> pickerSections(String filter, {bool? installedOnly}) {
    final f = filter.trim().toLowerCase();
    final only = installedOnly ?? pickerInstalledOnly;
    final pins = pinned.where(_inTab).toList();
    final inst = installedGames?.call() ?? const <String>{};
    bool installed(String g) => inst.contains(realOf(g).$1);
    if (f.isEmpty) {
      if (only) {
        final shownPins = pins.where(installed).toList();
        final rest = orderGames(allGames.where((g) => !shownPins.contains(g) && installed(g)));
        return [
          if (shownPins.isNotEmpty) ('Pinned', shownPins),
          if (rest.isNotEmpty) ('Installed', rest),
        ];
      }
      final rest = orderGames(allGames.where((g) => !pins.contains(g)));
      return [
        if (pins.isNotEmpty) ('Pinned', pins),
        ('All games', rest),
      ];
    }
    final wordStart = RegExp(r'[\s:(\-]' + RegExp.escape(f));
    int quality(String g) {
      final n = g.toLowerCase();
      if (n.startsWith(f)) return 0;
      if (wordStart.hasMatch(n)) return 1;
      return n.contains(f) ? 2 : 3;
    }

    final pool = [...pins, ...allGames.where((g) => !pins.contains(g))];
    final scores = <String, int>{};
    final hits = <String>[];
    for (final g in pool) {
      if (only && !installed(g)) continue;
      final q = quality(g);
      if (q < 3) {
        scores[g] = q;
        hits.add(g);
      }
    }
    final byName = orderGames(hits);
    final at = {for (var i = 0; i < byName.length; i++) byName[i]: i};
    byName.sort((a, b) => scores[a]! != scores[b]! ? scores[a]!.compareTo(scores[b]!) : at[a]!.compareTo(at[b]!));
    return [('', byName)];
  }

  /// "Scan only installed games" (05 L24, `lan.installedOnly`): Lists, History and Lan show only servers of
  /// installed games.
  bool get scanInstalledOnly => settings.getBool('lan.installedOnly', false);

  void setScanInstalledOnly(bool on) {
    _setting('lan.installedOnly', on ? '1' : '0');
    _changed();
  }

  /// A game that is not installed (dim in the long list and the popup); false while the library is not known.
  bool notInstalled(String g) {
    final inst = installedGames?.call();
    return inst != null && !inst.contains(realOf(g).$1);
  }

  int _allGamesGen = -1;
  List<String>? _allGamesInternet;
  List<String>? _allGamesOther;

  /// Every game with an online source (Internet) or every game (other tabs), in list order (L14).
  List<String> get allGames {
    if (_allGamesGen != catalog.generation) {
      _allGamesGen = catalog.generation;
      _allGamesInternet = null;
      _allGamesOther = null;
    }
    if (tab == ServersTab.internet) {
      return _allGamesInternet ??= orderGames([
        ...catalog.games.where((g) => isListedGame(g) && net.hasSource(g)).map((g) => g.name),
        for (final v in virtualGames) v.$1,
      ]);
    }
    return _allGamesOther ??= orderGames([
      ...catalog.games.where(isListedGame).map((g) => g.name),
      for (final v in virtualGames) v.$1,
    ]);
  }

  /// The games of the filter's Game box (05 L14b): the games of the tab's list in list order (Internet: only games
  /// with an online source).
  /// Under the chosen game, whatever game it is, while its rows hold 2 or more mod folders: its 20 biggest mods (L14c).
  List<String> get gameChoices {
    final all = allGames;
    final real = realOf(game).$1;
    final at = all.indexOf(real);
    final top = at < 0 ? const <MapEntry<String, int>>[] : _modsOf(real);
    _modCounts = top.isEmpty ? const <String, int>{} : <String, int>{for (final e in top) e.key: e.value};
    return top.isEmpty ? all : <String>[...all.sublist(0, at + 1), for (final e in top) e.key, ...all.sublist(at + 1)];
  }

  /// The first entry of the classic 2003 Game box (05 L14e).
  static const String allGamesChoice = 'All games';

  /// The Game box of the classic 2003 filter (05 L14e): All games first, then [gameChoices].
  List<String> get boxChoices => <String>[allGamesChoice, ...gameChoices];

  /// What the Game box shows: the chosen game, else All games (never the first game of the list).
  String get boxGame => game.isEmpty ? allGamesChoice : game;

  /// A choice of the Game box: All games clears the game.
  void chooseBoxGame(String g) => chooseGame(g == allGamesChoice ? '' : g);

  /// The icon of a Game box entry; none for All games.
  String boxIconOf(String g) => g == allGamesChoice ? '' : iconOf(g);

  /// The mod entries of a catalog game with their server counts, biggest first, at most 20; excludes base folders.
  /// Internet: from the game's own list, so a game that is not the chosen one has them too.
  List<MapEntry<String, int>> _modsOf(String real) {
    final d = catalog.byName(real);
    if (d == null) {
      return const <MapEntry<String, int>>[];
    }
    if (tab == ServersTab.internet) {
      final g = _internet[real];
      if (g == null || g.rows.isEmpty) {
        return const <MapEntry<String, int>>[];
      }
      g._ensureStats(catalog: catalog, templates: _joinTemplates);
      if (!hideFake) {
        return g._modsCache;
      }
      return <MapEntry<String, int>>[
        for (final e in g._modsCache)
          if (_visibleModCount(g, e.key) > 0) e,
      ];
    }
    final rows = _source;
    final counts = <String, int>{};
    var totalGameRows = 0;
    for (final r in rows) {
      if (r.rec.game != real) {
        continue;
      }
      totalGameRows++;
      final f = r.rec.folder.trim();
      if (f.isNotEmpty) {
        final fl = f.toLowerCase();
        counts[fl] = (counts[fl] ?? 0) + 1;
      }
    }
    counts.removeWhere((fl, _) => _joinTemplates.isBaseFolder(d, fl));
    return GameList._finalizeModEntries(real, d, catalog, _joinTemplates, counts, totalGameRows);
  }

  int _visibleModCount(GameList g, String entry) {
    final fl = realOf(entry).$2.toLowerCase();
    final st = g._folderStats[fl];
    return st == null ? 0 : st.$1 - st.$2;
  }

  /// The mod entries under a sidebar game (L28a); a virtual entry (Counter-Strike 1.6) is a mod itself and has none.
  List<String> modsOf(String game) {
    if (game.contains(modSep) || virtualGames.any((v) => v.$1 == game)) {
      return const <String>[];
    }
    final top = _modsOf(game);
    return top.isEmpty ? const <String>[] : <String>[for (final e in top) e.key];
  }

  /// Child sidebar entries under [entry]:
  /// normal games delegate to [modsOf]; `WARDOGS` lists available tiers (`official`, `community`);
  /// `WARDOGS\u001f<tier>` lists available regions (count desc, then label asc); leaf nodes return empty.
  List<String> childrenOf(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      if (wd.$2.isNotEmpty || tab != ServersTab.internet) {
        return const <String>[];
      }
      final real = realOf(entry).$1;
      final g = _internet[real];
      if (g == null || g.rows.isEmpty) {
        return const <String>[];
      }
      g._ensureStats(catalog: catalog, templates: _joinTemplates);
      int shownCount((int, int) st) => hideFake ? (st.$1 - st.$2).clamp(0, st.$1) : st.$1;
      if (wd.$1.isEmpty) {
        return <String>[
          for (final tier in _wardogsTierOrder)
            if (g._wardogsTierStats[tier] case final st? when shownCount(st) > 0) '$real$modSep$tier',
        ];
      }
      final regions = g._wardogsRegionStats[wd.$1];
      if (regions == null || regions.isEmpty) {
        return const <String>[];
      }
      final list = regions.entries.where((e) => shownCount(e.value) > 0).toList()
        ..sort((a, b) {
          final ca = shownCount(a.value), cb = shownCount(b.value);
          if (ca != cb) return cb.compareTo(ca);
          return formatWardogsRegion(a.key).toLowerCase().compareTo(formatWardogsRegion(b.key).toLowerCase());
        });
      return <String>[
        for (final e in list) '$real$modSep${wd.$1}$modSep${e.key}',
      ];
    }
    return modsOf(entry);
  }

  /// The display label of a sidebar sub-node (mod name, WARDOGS tier, or formatted WARDOGS region).
  String modName(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null && wd.$1.isNotEmpty) {
      if (wd.$2.isEmpty) {
        return wd.$1 == 'official' ? 'Official' : 'Community';
      }
      return formatWardogsRegion(wd.$2);
    }
    final (real, folder) = realOf(entry);
    final shown = _joinTemplates.modNameFor(catalog.byName(real), folder);
    return shown.isEmpty ? folder : shown;
  }

  /// Returns the synthetic region badge token (`REG:<code>`) for a depth-2 WARDOGS region sidebar node
  /// (`WARDOGS\u001f<tier>\u001f<region>`), or `''` for other nodes.
  String wardogsRegionFlagOf(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd == null || wd.$2.isEmpty) {
      return '';
    }
    return wardogsRegionFlagCode(wd.$2);
  }

  /// Setting token stored in `games.open` for an expandable sidebar node.
  String? _openKeyOf(String entry) {
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      if (wd.$1.isEmpty) return 'wardogs';
      if (wd.$2.isEmpty) return 'wardogs/${wd.$1}';
      return null;
    }
    if (entry.contains(modSep) || virtualGames.any((v) => v.$1 == entry)) {
      return null;
    }
    return _keyOf(entry);
  }

  /// Sidebar nodes whose children are shown (L28a, setting `games.open`).
  bool isOpen(String entry) {
    final k = _openKeyOf(entry);
    return k != null && _keys('games.open').contains(k);
  }

  /// Collapses any other open sidebar nodes and opens [entry]'s ancestor chain so restarts restore the exact branch.
  void openOnly(String entry) {
    final List<String> next;
    final wd = _wardogsPathOf(entry);
    if (wd != null) {
      next = wd.$1.isEmpty ? const <String>['wardogs'] : <String>['wardogs', 'wardogs/${wd.$1}'];
    } else {
      final target = entry.contains(modSep) ? realOf(entry).$1 : entry;
      final k = virtualGames.any((v) => v.$1 == target) ? null : _keyOf(target);
      next = k == null ? const <String>[] : <String>[k];
    }
    final cur = _keys('games.open');
    if (cur.length == next.length) {
      var same = true;
      for (var i = 0; i < cur.length; i++) {
        if (cur[i] != next[i]) {
          same = false;
          break;
        }
      }
      if (same) {
        return;
      }
    }
    _setting('games.open', next.join(','));
    _changed(view: false);
  }

  void toggleOpen(String entry) {
    final k = _openKeyOf(entry);
    if (k == null || childrenOf(entry).isEmpty) {
      return;
    }
    final open = _keys('games.open');
    open.contains(k) ? open.remove(k) : open.add(k);
    _setting('games.open', open.join(','));
    _changed(view: false);
  }

  static final List<(String, ServerFilter)> _virtualFilters = <(String, ServerFilter)>[
    for (final (v, game, mod) in virtualGames)
      (
        v,
        ServerFilter()
          ..game = game
          ..mod = mod,
      ),
  ];

  (ServersTab, List<ListRow>, int, int, int, int, int)? _tabCountsKey;
  Map<String, int> _tabCountsByGame = const <String, int>{};
  Map<String, Map<String, int>> _tabCountsByFolder = const <String, Map<String, int>>{};

  void _ensureTabCounts(ServersTab t, List<ListRow> rows) {
    final key = (t, rows, rows.length, ignored.length, t == ServersTab.lan ? lan.version : 0, _entryMutRev, catalog.generation);
    if (_tabCountsKey == key) {
      return;
    }
    _tabCountsKey = key;
    final byGame = <String, int>{};
    final byFolder = <String, Map<String, int>>{};
    final hideIgn = t != ServersTab.lists && ignored.length > 0;
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (hideIgn && ignored.contains(r.key)) {
        continue;
      }
      final g = r.rec.game;
      if (g.isEmpty) {
        continue;
      }
      final gl = g.toLowerCase();
      byGame[gl] = (byGame[gl] ?? 0) + 1;
      final fl = r.rec.folder;
      if (fl.isNotEmpty) {
        final fm = byFolder[gl] ??= <String, int>{};
        final fll = fl.toLowerCase();
        fm[fll] = (fm[fll] ?? 0) + 1;
      }
    }
    _tabCountsByGame = byGame;
    _tabCountsByFolder = byFolder;
  }

  int _cachedTabCount(ServersTab t, List<ListRow> rows, String real, String mod) {
    _ensureTabCounts(t, rows);
    final gl = real.toLowerCase();
    if (mod.isEmpty) {
      return _tabCountsByGame[gl] ?? 0;
    }
    final fm = _tabCountsByFolder[gl];
    if (fm == null || fm.isEmpty) {
      return 0;
    }
    if (!mod.contains('|') && !mod.contains('*')) {
      return fm[mod.toLowerCase()] ?? 0;
    }
    var total = 0;
    final parts = <(String, bool)>[
      for (final part in mod.split('|'))
        if (part.isNotEmpty)
          part.endsWith('*') ? (part.substring(0, part.length - 1).toLowerCase(), true) : (part.toLowerCase(), false),
    ];
    for (final e in fm.entries) {
      final fl = e.key;
      for (var i = 0; i < parts.length; i++) {
        final (p, prefix) = parts[i];
        if (prefix ? fl.startsWith(p) : fl == p) {
          total += e.value;
          break;
        }
      }
    }
    return total;
  }

  /// Count pill of a game (L29): rows its list shows, fakes hidden; null until listed. On Lan the servers of that game
  /// found on the LAN (the Internet count there would mislead); on Lists and History its entries.
  String? countOf(String game) {
    final wd = _wardogsPathOf(game);
    if (wd != null && wd.$1.isNotEmpty) {
      if (tab != ServersTab.internet) {
        return null;
      }
      final g = _internet[realOf(game).$1];
      if (g == null || g.at == null) {
        return null;
      }
      g._ensureStats(catalog: catalog, templates: _joinTemplates);
      final st = wd.$2.isEmpty ? g._wardogsTierStats[wd.$1] : g._wardogsRegionStats[wd.$1]?[wd.$2];
      if (st == null) {
        return countPill(0, 0);
      }
      return countPill(st.$1, hideFake ? st.$2 : 0);
    }
    final (real, mod) = realOf(game);
    if (tab == ServersTab.lan) {
      final n = _cachedTabCount(ServersTab.lan, lan.rows, real, mod);
      return n == 0 ? null : countPill(n, 0);
    }
    if (tab == ServersTab.lists || tab == ServersTab.history) {
      // 05 L24: the entries of that game
      final n = _cachedTabCount(tab, _source, real, mod);
      return n == 0 ? null : countPill(n, 0);
    }
    if (tab != ServersTab.internet) {
      return null;
    }
    final g = _internet[real];
    if (g == null || g.at == null) {
      return null;
    }
    g._ensureStats(catalog: catalog, templates: _joinTemplates);
    if (mod.isEmpty) {
      return countPill(g.rows.length, hideFake ? g._fakeCountCache : 0);
    }
    if (!mod.contains('|') && !mod.contains('*')) {
      final st = g._folderStats[mod.toLowerCase()];
      if (st == null) {
        return countPill(0, 0);
      }
      return countPill(st.$1, hideFake ? st.$2 : 0);
    }
    var total = 0;
    var fakes = 0;
    final parts = <(String, bool)>[
      for (final part in mod.split('|'))
        if (part.isNotEmpty)
          part.endsWith('*') ? (part.substring(0, part.length - 1).toLowerCase(), true) : (part.toLowerCase(), false),
    ];
    for (final e in g._folderStats.entries) {
      final fl = e.key;
      var matched = false;
      for (var i = 0; i < parts.length; i++) {
        final (p, prefix) = parts[i];
        if (prefix ? fl.startsWith(p) : fl == p) {
          matched = true;
          break;
        }
      }
      if (matched) {
        total += e.value.$1;
        if (hideFake) fakes += e.value.$2;
      }
    }
    return countPill(total, fakes);
  }

  int _iconCacheGen = -1;
  bool Function(String name)? _iconCacheExists;
  final Map<String, (String own, bool isBase, String shipped, String parent)> _shippedIconCache =
      <String, (String, bool, String, String)>{};
  final Map<String, String> _turnIconCache = <String, String>{};
  bool _turnIconClearScheduled = false;

  void _clearIconCaches() {
    _shippedIconCache.clear();
    _turnIconCache.clear();
  }

  void _clearTurnIconCache() {
    _turnIconCache.clear();
  }

  void _scheduleTurnIconClear() {
    if (_turnIconClearScheduled) return;
    _turnIconClearScheduled = true;
    scheduleMicrotask(() {
      _turnIconClearScheduled = false;
      _turnIconCache.clear();
    });
  }

  (String own, bool isBase, String shipped, String parent) _shippedIconEntry(String real, String f, bool Function(String name)? exists) {
    if (_iconCacheGen != catalog.generation || !identical(_iconCacheExists, exists)) {
      _iconCacheGen = catalog.generation;
      _iconCacheExists = exists;
      _shippedIconCache.clear();
      _turnIconCache.clear();
    }
    final key = f.isEmpty ? real : '$real\u0000$f';
    final cached = _shippedIconCache[key];
    if (cached != null) {
      return cached;
    }
    final own = icons.of(real, f);
    final baseOwn = f.isEmpty ? own : icons.of(real, '');
    final isBase = f.isEmpty || own == baseOwn;
    var shipped = '';
    var parent = '';
    if (exists != null) {
      if (f.isNotEmpty && own.isNotEmpty && exists(own)) {
        shipped = own;
      } else if (baseOwn.isNotEmpty && exists(baseOwn)) {
        shipped = baseOwn;
      } else {
        parent = icons.parentOf(real, exists);
      }
    }
    final entry = (own, isBase, shipped, parent);
    if (_shippedIconCache.length < 4096) {
      _shippedIconCache[key] = entry;
    }
    return entry;
  }

  /// Icon of a game (a virtual entry by its first mod folder) or of a row's mod; with [entry] (a library entry's id) the
  /// pictures of that install only (08 G19e).
  String iconOf(String game, [String folder = '', String entry = '']) {
    final (real, mod) = realOf(game);
    final isWd = _wardogsPathOf(game) != null;
    final f = folder.isNotEmpty ? folder : (isWd || mod.isEmpty ? '' : mod.split('|').first.replaceAll('*', ''));
    final exists = iconExists;
    if (entry.isEmpty) {
      if (_iconCacheGen != catalog.generation || !identical(_iconCacheExists, exists)) {
        _iconCacheGen = catalog.generation;
        _iconCacheExists = exists;
        _shippedIconCache.clear();
        _turnIconCache.clear();
      }
      final key = f.isEmpty ? real : '$real\u0000$f';
      final hit = _turnIconCache[key];
      if (hit != null) {
        return hit;
      }
      final resolved = _resolveIcon(real, f, '', exists);
      if (_turnIconCache.length < 2048) {
        _turnIconCache[key] = resolved;
        _scheduleTurnIconClear();
      }
      return resolved;
    }
    return _resolveIcon(real, f, entry, exists);
  }

  String _resolveIcon(String real, String f, String entry, bool Function(String name)? exists) {
    final (own, isBase, shipped, parent) = _shippedIconEntry(real, f, exists);
    // the user's picture of the game (Change icon, 08 G19): its mod's entry, else the base entry where the mod shows
    // the game's own icon
    final userCb = _userIconOf;
    if (userCb != null) {
      final user = userCb(real, f, isBase, entry);
      if (user.isNotEmpty) {
        return user;
      }
    }
    // a shipped picture: the mod's, the game's; then the installed program's own icon (08 G19c); else the parent, the
    // same in every list and window
    if (exists == null) {
      return own;
    }
    if (shipped.isNotEmpty) {
      return shipped;
    }
    final program = _programIconOf?.call(real, entry) ?? '';
    return program.isNotEmpty ? program : parent;
  }

  /// The game shows a shipped picture of its own (not a parent's): its program icon is not needed (08 G19c).
  bool ownIconShipped(String game) {
    final exists = iconExists;
    final n = icons.of(game);
    return exists != null && n.isNotEmpty && exists(n);
  }

  String Function(String game, String entry)? _programIconOf;

  /// The icon of the installed program of a game (08 G19c), of the library entry [entry] when not '' (G19e), set by
  /// the window from the library; '' when none.
  String Function(String game, String entry)? get programIconOf => _programIconOf;
  set programIconOf(String Function(String game, String entry)? v) {
    _programIconOf = v;
    _clearTurnIconCache();
  }

  String Function(String game, String folder, bool base, String entry)? _userIconOf;

  /// The GameIcon name of the user's picture of (game, mod folder); [base]: the base entry's picture counts; [entry]:
  /// that library entry's only when not '' (G19e). Set by the window from the library; '' when none.
  String Function(String game, String folder, bool base, String entry)? get userIconOf => _userIconOf;
  set userIconOf(String Function(String game, String folder, bool base, String entry)? v) {
    _userIconOf = v;
    _clearTurnIconCache();
  }

  /// 08 G62, 05 L17c: every answer of one address with its family (the detection's one pass); null: no network.
  Future<List<(ServerRecord, String)>> Function(String host, int port)? askAll;

  /// 08 G62: the window offers to add an answer no known game claims as a new game (set by the Servers window).
  void Function(FoundServer server, String address, String name)? onUnknownGame;

  /// 05 L17c: Add a server with one address: its answer when it answers and no known game claims it; else null.
  Future<FoundServer?> unknownGameAt(String text) async {
    final a = parseServerAddress(text);
    final ask = askAll;
    if (a == null || ask == null) {
      return null;
    }
    List<(ServerRecord, String)> got;
    try {
      got = await ask(a.$1, a.$2);
    } on Object {
      return null;
    }
    if (got.isEmpty || got.any((x) => catalog.byName(x.$1.game) != null)) {
      return null;
    }
    return FoundServer(got.first.$1, got.first.$2, null);
  }

  /// The name an unknown answer proposes for its game (08 G62): its game text unless it is only the engine's.
  static String proposedName(ServerRecord r) {
    const generic = {'Quake 3 engine', 'GameSpy 3 game', 'id Tech 4', 'Unreal engine', 'All-Seeing Eye game'};
    final g = r.game.trim();
    return g.length < 2 || g.length > 60 || generic.contains(g) ? '' : g;
  }

  /// Which game pictures ship (set at start from the icon folder); null: names as the icon table gives them.
  static bool Function(String name)? iconExists;

  static final RegExp _oldCsCellRx = RegExp(r'^Counter-?Strike\s+(?:Beta|1\.[0123]\b)', caseSensitive: false);

  /// Icon of a server list row: Counter-Strike versions up to 1.3 (including betas, even when their folder is `cstrike`)
  /// use the old red-black-green CS icon (`hl_csbeta`).
  String iconOfRow(ListRow r) {
    final cell = gameCellOf(r);
    if (cell.length >= 16) {
      final c0 = cell.codeUnitAt(0);
      if ((c0 == 0x43 || c0 == 0x63) && _oldCsCellRx.hasMatch(cell)) {
        return iconOf(r.rec.game, 'cstrike_beta');
      }
    }
    return iconOf(r.rec.game, r.rec.folder);
  }

  // 0 = always plain game name, 1 = mod expansion when folder is non-empty (Half-Life, q3, q2, cs_source), 2 = ase name rules.
  final Map<String, int> _gameCellKind = <String, int>{};

  int _cellKindOf(String game) => _gameCellKind.putIfAbsent(game, () {
    if (game.startsWith('Half-Life (')) return 1;
    final d = catalog.byName(game);
    if (d == null) return 0;
    if (d.family == 'q3' || d.family == 'q2' || d.key == 'cs_source') return 1;
    if (d.family == 'ase' && d.names != null) return 2;
    return 0;
  });

  /// The Game column (L13); worked out once per row state (a row's [ListRow.row] is new after every answer).
  String gameCellOf(ListRow r) {
    final wonBase = r.rec.rehldsWon?.baseVersionNormalized ?? '';
    if (wonBase.isNotEmpty) return wonBase;
    final g = r.rec.game;
    if (g.isEmpty) return '';
    final kind = _cellKindOf(g);
    if (kind == 0 || (kind == 1 && r.rec.folder.isEmpty)) return g;
    return _cellOf(r.row);
  }

  String _cellOf(ServerRow row) {
    final wonBase = row.rehldsWon?.baseVersionNormalized ?? '';
    if (wonBase.isNotEmpty) return wonBase;
    final kind = _cellKindOf(row.game);
    if (kind == 0 || (kind == 1 && row.folder.isEmpty)) {
      return row.game;
    }
    return _cells[row] ??= gameCell(row, catalog);
  }
  final Expando<String> _cells = Expando<String>();

  void _showInternet(String name) {
    if (name.isEmpty) {
      return;
    }
    _loadDeferredGame(name);
    final g = _touchInternet(name);
    if (g == null || (!g.scanning && g.incomplete)) {
      unawaited(refreshAll());
      return;
    }
    final d = catalog.byName(name);
    if (!g.scanning && g.rows.isNotEmpty && supportsViewportRefresh(d)) {
      unawaited(refreshViewportIfStale(trigger: 'open'));
      return;
    }
    final since = g.lastAuto ?? g.at;
    final maxRows = hostHasQueries && d != null && _hasUdpCarrier(d) && !supportsViewportRefresh(d)
        ? autoQuickNonViewportRowsMax
        : autoQuickRowsMax;
    if (!g.scanning && since != null && autoQuickRefresh(g.rows.length, _age(since), maxRows: maxRows)) {
      g.lastAuto = now();
      unawaited(quickRefresh(auto: true));
    }
  }

  bool get scanning => switch (tab) {
    ServersTab.internet => internetList?.scanning ?? false,
    ServersTab.lists || ServersTab.history => _entryRuns[_entryKey(tab)]?.running ?? false,
    ServersTab.lan => lan.scanning,
  };

  // Lan (area 09).

  /// Rows of the LAN search (not cached, L27).
  final GameList lan = GameList('');

  /// The status of every LAN search step: one short text.
  static const String lanScanStatus = 'Scanning LAN network';

  /// LAN rows the list can show (ignored servers left out, 05 L36).
  Iterable<ListRow> get _lanShown => lan.rows.where((r) => !ignored.contains(r.key));

  /// LAN rows of All games (L24).
  int get lanCount => _lanShown.length;

  /// The sidebar games on Lan (L24): each game of a LAN row once, L14 order; a row an L14 mod entry
  /// takes (Counter-Strike 1.6 = Half-Life (Steam) `cstrike`) is listed under that entry.
  List<String> get lanGames => orderGames({
    for (final r in _lanShown)
      if (r.rec.game.isNotEmpty) entryOf(r),
  });

  /// The game choice entry of a row (L14): the first virtual entry whose game and mod filter take it, else its game.
  String entryOf(ListRow r) {
    for (var i = 0; i < _virtualFilters.length; i++) {
      final (v, f) = _virtualFilters[i];
      if (f.match(r.row, catalog)) {
        return v;
      }
    }
    return r.rec.game;
  }

  /// Lists and History (05 L24): the entries All games shows (ignored servers left out on History).
  Iterable<ListRow> get _entriesShown => tab == ServersTab.lists || tab == ServersTab.history ? _source.where((r) => !_hidesIgnored(r)) : const [];

  /// The entries of All games on Lists and History.
  int get entryCount => _entriesShown.length;

  /// The sidebar games on Lists and History: each game of an entry once, L14 order, mod entries as on Lan.
  List<String> get listGames => _listGames ??= orderGames({
    for (final r in _entriesShown)
      if (r.rec.game.isNotEmpty) entryOf(r),
  });
  List<String>? _listGames;

  /// Sets All games on [t] (Lan, Lists, History open on it).
  void _allGamesOn(ServersTab t) {
    if ((_game[t] ?? '').isNotEmpty) {
      _game[t] = '';
      _setting('srv.game.${t.id}', '');
    }
  }


  // State fields used by scan, filter, and lists mixins.
  Duration? _lastProgress;
  /// The refresh of each entries view: History, and every list of Lists by its name (05 L26).
  final Map<String, _EntryRun> _entryRuns = <String, _EntryRun>{};
  final Map<String, DateTime> _entryRefreshed = <String, DateTime>{};

  static const String _historyKey = 'history';
  static String _listKey(String list) => 'lists:$list';
  static String _entryRowKey(String host, int port, int qport, String game, {String invite = ''}) {
    final inv = canonicalInviteKey(invite);
    if (inv.isNotEmpty) {
      return 'inv:$inv|${game.toLowerCase()}';
    }
    return '${rowKey(host, port)}|$qport|${game.toLowerCase()}';
  }
  String _entryKey(ServersTab t) => t == ServersTab.lists ? _listKey(lists.current) : _historyKey;
  List<String>? _versions;
  List<String>? _modes;
  List<String>? _geoCountries;
  int _geoCountriesLookupGen = -1;
  (int, int)? _counts;
  int? _fakeMatchesCache;
  Set<ListRow>? _fakeMatchRows;
  final Set<ListRow> _touchedRows = Set<ListRow>.identity();
  static int _nextViewEpoch = 1;
  int _viewEpoch = 0;
  int _visibleLiveCount = 0;
  int _visiblePlayerCount = 0;
  int _visibleQueueCount = 0;
  bool _visibleStatsDirty = false;
  bool _sortOnly = false;
  bool _flipOnly = false;
  bool _orderDirty = false;
  String _viewRebuildReason = 'init';
  int _lastFilterMs = 0;
  int _lastSortMs = 0;

  int _bumpViewEpoch() => _viewEpoch = _nextViewEpoch++;

  void _stampRowStats(ListRow r, int epoch) {
    r
      ..statsEpoch = epoch
      ..countedLive = !r.pending
      ..countedPlayers = r.rec.players
      ..countedQueued = r.rec.queue > 0;
  }

  /// Updates cached visible totals in O(1) after an in-place row update.
  void _syncRowVisibleStats(ListRow r) {
    if (_visibleStatsDirty || r.statsEpoch != _viewEpoch) {
      return;
    }
    final nextLive = !r.pending;
    final nextPlayers = r.rec.players;
    final nextQueued = r.rec.queue > 0;
    if (nextLive != r.countedLive) {
      _visibleLiveCount += nextLive ? 1 : -1;
      r.countedLive = nextLive;
    }
    if (nextPlayers != r.countedPlayers) {
      _visiblePlayerCount += nextPlayers - r.countedPlayers;
      r.countedPlayers = nextPlayers;
    }
    if (nextQueued != r.countedQueued) {
      _visibleQueueCount += nextQueued ? 1 : -1;
      r.countedQueued = nextQueued;
    }
  }

  void _recomputeVisibleStats() {
    final epoch = _bumpViewEpoch();
    var live = 0;
    var players = 0;
    var queued = 0;
    for (var i = 0; i < _view.length; i++) {
      final r = _view[i];
      if (!r.pending) live++;
      players += r.rec.players;
      if (r.rec.queue > 0) queued++;
      _stampRowStats(r, epoch);
    }
    _visibleLiveCount = live;
    _visiblePlayerCount = players;
    _visibleQueueCount = queued;
    _visibleStatsDirty = false;
  }

  /// Number of answered (non-pending) rows in [view], cached alongside [view] in O(1).
  int get visibleLiveCount {
    view;
    if (_visibleStatsDirty) _recomputeVisibleStats();
    return _visibleLiveCount;
  }

  /// Sum of reported players across rows in [view], cached alongside [view] in O(1).
  int get visiblePlayerCount {
    view;
    if (_visibleStatsDirty) _recomputeVisibleStats();
    return _visiblePlayerCount;
  }

  /// True when at least one row in [view] reports a player queue (`queue > 0`).
  bool get visibleHasQueue {
    view;
    if (_visibleStatsDirty) _recomputeVisibleStats();
    return _visibleQueueCount > 0;
  }

  /// Only the typed name or map got longer since the view was built: the next view is chosen from the one shown.
  bool _narrowOnly = false;
  Set<String>? _listKeysCache;
  String? _listKeysName;
  Set<String>? _favKeysCache;
  Map<String, HistoryItem>? _historyByKey;
  int _historyCacheLen = -1;
  HistoryItem? _historyCacheFirst;
  HistoryItem? _historyCacheLast;
  final List<(String, List<(int, ListEntry)>)> _undo = <(String, List<(int, ListEntry)>)>[];
  bool _classicBar = true;
  final List<List<(int, HistoryItem)>> _historyUndo = <List<(int, HistoryItem)>>[];

  int _listsRev = 0;
  int _entryMutRev = 0;

  void _invalidateListKeys() {
    _listsRev++;
    _listKeysCache = null;
    _listKeysName = null;
    _favKeysCache = null;
  }

  void _invalidateHistoryCache() {
    _historyByKey = null;
    _historyCacheLen = -1;
    _historyCacheFirst = null;
    _historyCacheLast = null;
  }

  /// Clears undo stacks, cached list/history rows, and history lookup state.
  void resetSessionState() {
    _undo.clear();
    _historyUndo.clear();
    _entryRows.clear();
    _invalidateHistoryCache();
    _invalidateListKeys();
    _entryMutRev++;
  }

  // Cross-mixin signatures implemented in the part mixins.
  ServerFilter get filter;
  List<ListRow> get _source;
  List<ListRow> get view;
  (int, int) get counts;
  ListRow _entryRow(String of, String host, int port, int qport, String game, String title, {String invite = '', String joinCode = ''});
  List<ListRow> _entriesOf(ServersTab t);
  Future<void> refreshAll({bool purge = true});
  Future<void> quickRefresh({bool auto = false});
  Future<void> refreshRow(ListRow r, {bool force = false});
  bool supportsViewportRefresh(GameDef? d);
  Future<void> refreshViewport({bool periodic = false, String trigger = 'manual'});
  Future<void> refreshViewportIfStale({String trigger = 'open'});
  bool _hasUdpCarrier(GameDef d);

  /// True when [d] (or one of its shared carriers) supports direct query protocols rather than HTTPS-list-only.
  bool hasUdpQuery(GameDef? d) => d != null && _hasUdpCarrier(d);

  void stopRefresh();
  void _stopRefresh({bool rearmLan = true});
  Future<void> refreshEntries({bool all = false});
  Future<void> searchLan({bool purge = true, bool includePingSweep = true, bool forcePingSweep = false});
  Future<void> _backgroundLanRediscovery();
  bool get quickAdd;
  bool get classicBar;

  /// Seconds since the stored time [then]. A time ahead of the clock (the system clock was set back, L32a) counts as
  /// long ago: a refresh is then due once, never held back for the size of the correction.
  int _age(DateTime then, {DateTime? at}) {
    final s = (at ?? now()).difference(then).inSeconds;
    return s < 0 ? 1 << 31 : s;
  }

  ListRow? get selected {
    final k = _sel[tab];
    if (k == null) {
      return null;
    }
    final v = view;
    final c = _selCache;
    if (c != null && identical(c.$1, v) && c.$2 == k) {
      return c.$3;
    }
    ListRow? out;
    for (final r in v) {
      if (r.key == k) {
        out = r;
        break;
      }
    }
    _selCache = (v, k, out);
    return out;
  }

  /// The selected row of a view, looked up once per view and key.
  (List<ListRow>, String, ListRow?)? _selCache;

  static const Duration _wardogsDetailCacheTtl = Duration(seconds: 120);
  static const int _wardogsDetailCacheCap = 256;
  static const Duration wardogsRateLimitCooldown = Duration(seconds: 60);
  static const int wardogsMaxConcurrentFetches = 4;
  /// Delay between batches during manual WARDOGS Quick refresh weather enrichment.
  Duration wardogsQuickRefreshBatchGap = const Duration(milliseconds: 250);
  final LinkedHashMap<String, (WardogsDetail, Duration)> _wardogsDetailCache =
      LinkedHashMap<String, (WardogsDetail, Duration)>();
  /// The detail lookups under way, each with the cancel checks of everyone who waits for it.
  final Map<String, _WardogsModelFlight> _wardogsDetailInFlight = <String, _WardogsModelFlight>{};
  Duration? _wardogsBlockedUntil;
  int _wardogsActiveFetches = 0;
  final Queue<Completer<void>> _wardogsFetchWaiters = Queue<Completer<void>>();

  bool get _isWardogsRateLimited => _wardogsBlockedUntil != null && _mono() < _wardogsBlockedUntil!;

  void _noteWardogsHttpStatus(int status, {int? retryAfterSeconds}) {
    if (status != 429 && status != 403 && status != 503) {
      return;
    }
    final minSecs = wardogsRateLimitCooldown.inSeconds;
    final secs = retryAfterSeconds != null && retryAfterSeconds > minSecs
        ? retryAfterSeconds.clamp(minSecs, 600)
        : minSecs;
    final until = _mono() + Duration(seconds: secs);
    if (_wardogsBlockedUntil == null || until > _wardogsBlockedUntil!) {
      _wardogsBlockedUntil = until;
    }
    _wakeWardogsWaiters();
  }

  Future<bool> _acquireWardogsSlot(bool Function() cancelled) async {
    while (_wardogsActiveFetches >= wardogsMaxConcurrentFetches) {
      if (_disposed || cancelled() || _isWardogsRateLimited) {
        return false;
      }
      final waiter = Completer<void>();
      _wardogsFetchWaiters.addLast(waiter);
      await waiter.future;
    }
    if (_disposed || cancelled() || _isWardogsRateLimited) {
      _wakeWardogsWaiters();
      return false;
    }
    _wardogsActiveFetches++;
    return true;
  }

  void _releaseWardogsSlot() {
    if (_wardogsActiveFetches > 0) {
      _wardogsActiveFetches--;
    }
    _wakeWardogsWaiters();
  }

  void _wakeWardogsWaiters() {
    if (_wardogsFetchWaiters.isEmpty) {
      return;
    }
    if (_disposed || _isWardogsRateLimited) {
      while (_wardogsFetchWaiters.isNotEmpty) {
        final w = _wardogsFetchWaiters.removeFirst();
        if (!w.isCompleted) {
          w.complete();
        }
      }
      return;
    }
    final available = wardogsMaxConcurrentFetches - _wardogsActiveFetches;
    if (available > 0) {
      for (var i = 0; i < available && _wardogsFetchWaiters.isNotEmpty; i++) {
        final w = _wardogsFetchWaiters.removeFirst();
        if (!w.isCompleted) {
          w.complete();
        }
      }
      return;
    }
    // Also wake any waiter once on cancel/tab-switch so cancelled callers exit immediately.
    final count = _wardogsFetchWaiters.length;
    for (var i = 0; i < count; i++) {
      final w = _wardogsFetchWaiters.removeFirst();
      if (!w.isCompleted) {
        w.complete();
      }
    }
  }

  static String _wardogsBaseMap(String map) {
    final m = map.trim();
    final i = m.indexOf(' (');
    return (i > 0 && m.endsWith(')') ? m.substring(0, i) : m).trim().toLowerCase();
  }

  /// Preserves cached WARDOGS weather suffix and detail cvars across snapshot refreshes while
  /// `(invite, joinCode, baseMap)` match and detail cache age is under 120 s; resets to bare snapshot map otherwise.
  /// When [f.map] is empty (as in unasked Favorites/History rows), seeds from the valid cached entry instead of evicting it.
  ServerRecord _mergeWardogsCachedDetail(ServerRecord f) {
    if (f.invite.isEmpty || (f.gameKey != 'wardogs' && f.game.toLowerCase() != 'wardogs')) {
      return f;
    }
    final key = recKey(f);
    final cached = _cachedWardogsDetail(key);
    if (cached == null) {
      return f;
    }
    final cachedRec = cached.record;
    final sameInvite = cachedRec.invite.isEmpty || canonicalInviteKey(cachedRec.invite) == canonicalInviteKey(f.invite);
    final fJoin = wardogsJoinCodeOf(f.joinCode, f.invite);
    final cJoin = wardogsJoinCodeOf(cachedRec.joinCode, cachedRec.invite.isNotEmpty ? cachedRec.invite : f.invite);
    final sameJoin = fJoin.isEmpty || cJoin.isEmpty || fJoin == cJoin;
    final fBase = _wardogsBaseMap(f.map);
    final cBase = _wardogsBaseMap(cachedRec.map);
    final mapRotated = fBase.isNotEmpty && cBase.isNotEmpty && fBase != cBase;
    if (!sameInvite || !sameJoin || mapRotated) {
      _wardogsDetailCache.remove(key);
      net.evictWardogsDetail(f.invite);
      return f;
    }
    final cachedRaw = (cachedRec.raw != null && cachedRec.raw!.isNotEmpty) ? cachedRec.raw : cached.rules;
    if (fBase.isEmpty && f.max == 0) {
      return f.copyWith(
        name: f.name.isEmpty && cachedRec.name.isNotEmpty ? cachedRec.name : f.name,
        map: cachedRec.map.isNotEmpty ? cachedRec.map : f.map,
        players: cachedRec.players,
        max: cachedRec.max > 0 ? cachedRec.max : f.max,
        password: cachedRec.password,
        mode: f.mode.isEmpty && cachedRec.mode.isNotEmpty ? cachedRec.mode : f.mode,
        region: f.region.isEmpty && cachedRec.region.isNotEmpty ? cachedRec.region : f.region,
        queue: cachedRec.queue,
        version: f.version.isEmpty && cachedRec.version.isNotEmpty ? cachedRec.version : f.version,
        joinCode: f.joinCode.isEmpty && cachedRec.joinCode.isNotEmpty ? cachedRec.joinCode : f.joinCode,
        raw: (f.raw == null || f.raw!.isEmpty) && cachedRaw != null && cachedRaw.isNotEmpty ? cachedRaw : f.raw,
      );
    }
    final nextMap = (fBase.isEmpty || (!f.map.contains(' (') && cachedRec.map.contains(' ('))) && cachedRec.map.isNotEmpty
        ? cachedRec.map
        : f.map;
    final nextRaw = (f.raw == null || f.raw!.isEmpty) && cachedRaw != null && cachedRaw.isNotEmpty ? cachedRaw : f.raw;
    if (nextMap == f.map && identical(nextRaw, f.raw)) {
      return f;
    }
    return f.copyWith(map: nextMap, raw: nextRaw);
  }

  /// True when [r] is a WARDOGS invite-only row eligible for on-click HTTPS detail lookup.
  bool isWardogsRow(ListRow r) {
    final invite = r.rec.invite;
    if (invite.isEmpty || !validWardogsJoinUrl(invite)) {
      return false;
    }
    if (r.rec.gameKey == 'wardogs') {
      return true;
    }
    return catalog.byName(r.rec.game)?.key == 'wardogs';
  }

  WardogsDetail? _cachedWardogsDetail(String key) {
    final hit = _wardogsDetailCache[key];
    if (hit == null) {
      return null;
    }
    final age = _mono() - hit.$2;
    if (age < Duration.zero || age >= _wardogsDetailCacheTtl) {
      _wardogsDetailCache.remove(key);
      net.evictWardogsDetail(key);
      return null;
    }
    _wardogsDetailCache.remove(key);
    _wardogsDetailCache[key] = hit;
    return hit.$1;
  }

  /// Fetches live WARDOGS details once for [r] via HTTPS (cached for 120 s in memory), updates the row in place
  /// so the table Map column shows weather/time-of-day, and notifies row listeners. Silent fallback on error/404.
  /// An answer that comes after everyone who waits for it is [cancelled] changes neither the row nor the cache.
  Future<WardogsDetail?> fetchWardogsDetail(
    ListRow r, {
    bool forceRefresh = false,
    void Function(int status)? onStatus,
    bool Function()? cancelled,
  }) async {
    final gone = cancelled ?? () => false;
    if (_disposed || gone() || !isWardogsRow(r)) {
      return null;
    }
    final d = catalog.byKey('wardogs') ?? catalog.byName(r.rec.game);
    if (d == null) {
      return null;
    }
    final key = r.key;

    void apply(WardogsDetail detail) {
      final incoming = detail.record;
      final prevMode = r.rec.mode;
      final prevRegion = r.rec.region;
      final prevVersion = r.rec.version;
      final nextRaw = incoming.raw != null && incoming.raw!.isNotEmpty
          ? incoming.raw
          : (detail.rules.isNotEmpty ? detail.rules : r.rec.raw);
      final updated = r.rec.copyWith(
        name: incoming.name.isNotEmpty ? incoming.name : r.rec.name,
        game: d.name,
        gameKey: d.key,
        map: incoming.map.isNotEmpty ? incoming.map : r.rec.map,
        players: incoming.players,
        max: incoming.max > 0 ? incoming.max : r.rec.max,
        password: incoming.password,
        mode: incoming.mode.isNotEmpty ? incoming.mode : r.rec.mode,
        region: incoming.region.isNotEmpty ? incoming.region : r.rec.region,
        queue: incoming.queue,
        version: incoming.version.isNotEmpty ? incoming.version : r.rec.version,
        joinCode: incoming.joinCode.isNotEmpty ? incoming.joinCode : r.rec.joinCode,
        raw: nextRaw,
      );
      final at = now();
      final monoAt = _mono();
      r.rec = updated;
      r.asked = true;
      r.online = true;
      r.pending = false;
      r.consecutiveSilent = 0;
      r.askedAt = at;
      r.askedMono = monoAt;
      r.answeredAt = at;
      r.answeredMono = monoAt;
      if (updated.mode != prevMode || updated.region != prevRegion || updated.version != prevVersion) {
        _internet[d.name]?.bump();
      }
      rowTouched(r);
    }

    if (!forceRefresh) {
      final cached = _cachedWardogsDetail(key);
      if (cached != null) {
        final cur = r.rec;
        final inc = cached.record;
        final nextRaw = inc.raw != null && inc.raw!.isNotEmpty
            ? inc.raw
            : (cached.rules.isNotEmpty ? cached.rules : cur.raw);
        final needsApply = !r.asked ||
            r.pending ||
            (inc.map.isNotEmpty && cur.map != inc.map) ||
            cur.players != inc.players ||
            (inc.max > 0 && cur.max != inc.max) ||
            cur.queue != inc.queue ||
            cur.password != inc.password ||
            (inc.mode.isNotEmpty && cur.mode != inc.mode) ||
            (inc.region.isNotEmpty && cur.region != inc.region) ||
            (inc.joinCode.isNotEmpty && cur.joinCode != inc.joinCode) ||
            ((cur.raw == null || cur.raw!.isEmpty) && nextRaw != null && nextRaw.isNotEmpty);
        if (needsApply) {
          apply(cached);
        } else {
          r.askedAt = now();
          r.askedMono = _mono();
        }
        return cached;
      }
    }

    WardogsDetail? finishCaller(({WardogsDetail? detail, int? status, int? retryAfterSec}) result) {
      if (result.status != null) {
        onStatus?.call(result.status!);
      }
      if (_disposed || gone()) {
        return null;
      }
      if (result.detail == null) {
        r.pending = false;
        r.askedAt = now();
        r.askedMono = _mono();
        return null;
      }
      apply(result.detail!);
      return result.detail;
    }

    final existing = _wardogsDetailInFlight[key];
    if (existing != null) {
      existing.cancelledChecks.add(gone);
      return finishCaller(await existing.done.future);
    }

    if (_isWardogsRateLimited) {
      onStatus?.call(429);
      r.pending = false;
      r.askedAt = now();
      r.askedMono = _mono();
      return null;
    }

    final flight = _WardogsModelFlight()..cancelledChecks.add(gone);
    Future<({WardogsDetail? detail, int? status, int? retryAfterSec})> load() async {
      bool allGone() => _disposed || flight.cancelledChecks.every((c) => c());
      if (_wardogsActiveFetches < wardogsMaxConcurrentFetches) {
        _wardogsActiveFetches++;
      } else {
        final acquired = await _acquireWardogsSlot(allGone);
        if (!acquired) {
          return _isWardogsRateLimited
              ? const (detail: null, status: 429, retryAfterSec: null)
              : const (detail: null, status: null, retryAfterSec: null);
        }
      }
      int? seenStatus;
      int? seenRetryAfter;
      WardogsDetail? detail;
      try {
        // ServersModel is the single TTL authority on app/web: clear core cache before fetching to avoid
        // double-TTL stacking and stale map-rotation rollbacks.
        net.evictWardogsDetail(r.rec.invite);
        detail = await net.wardogsDetail(
          d,
          r.rec.invite,
          forceRefresh: forceRefresh,
          onStatus: (code) => seenStatus = code,
          onRetryAfter: (secs) => seenRetryAfter = secs,
        );
      } on Object {
        detail = null;
      } finally {
        _releaseWardogsSlot();
      }
      if (seenStatus != null) {
        _noteWardogsHttpStatus(seenStatus!, retryAfterSeconds: seenRetryAfter);
      }
      if (allGone()) {
        return (detail: null, status: seenStatus, retryAfterSec: seenRetryAfter);
      }
      if (detail != null) {
        _wardogsDetailCache.remove(key);
        _wardogsDetailCache[key] = (detail, _mono());
        while (_wardogsDetailCache.length > _wardogsDetailCacheCap) {
          _wardogsDetailCache.remove(_wardogsDetailCache.keys.first);
        }
      }
      return (detail: detail, status: seenStatus, retryAfterSec: seenRetryAfter);
    }

    _wardogsDetailInFlight[key] = flight;
    ({WardogsDetail? detail, int? status, int? retryAfterSec}) result =
        const (detail: null, status: null, retryAfterSec: null);
    try {
      result = await load();
      flight.done.complete(result);
    } on Object {
      if (!flight.done.isCompleted) {
        flight.done.complete(const (detail: null, status: null, retryAfterSec: null));
      }
    } finally {
      if (identical(_wardogsDetailInFlight[key], flight)) {
        _wardogsDetailInFlight.remove(key);
      }
    }
    return finishCaller(result);
  }

  void select(ListRow? r) {
    final prevAnchored = _anchoredOccupancyKey;
    final releaseAnchored = prevAnchored != null && prevAnchored != r?.key;
    if (releaseAnchored) {
      _anchoredOccupancyKey = null;
    }
    _sel[tab] = r?.key;
    _multi[tab] = {?r?.key};
    _anchor[tab] = r?.key;
    _setting('srv.sel.${tab.id}', r?.key ?? '');
    if (releaseAnchored) {
      _viewRebuildReason = 'occupancy';
      _changed(rows: false);
    } else {
      _changed(view: false);
    }
    if (r != null && isWardogsRow(r)) {
      unawaited(fetchWardogsDetail(r));
    }
  }

  // L31: several rows. The focused row ([selected]) is the one the details and rcon follow; the selection holds it and the rest.
  final Map<ServersTab, Set<String>> _multi = {};
  final Map<ServersTab, String?> _anchor = {};

  /// Every selected row of the tab, in the order shown.
  List<ListRow> get selection {
    final m = _multi[tab];
    final f = _sel[tab];
    if (m == null || m.length <= 1) {
      final s = selected;
      return s == null ? const [] : [s];
    }
    return [
      for (final r in view)
        if (m.contains(r.key) || r.key == f) r,
    ];
  }

  bool isSelected(ListRow r) => r.key == _sel[tab] || (_multi[tab]?.contains(r.key) ?? false);

  void _focusOnly(ListRow? r) {
    _sel[tab] = r?.key;
    _setting('srv.sel.${tab.id}', r?.key ?? '');
  }

  /// Ctrl+click: the row in or out of the selection; in, it gets the focus.
  void toggleSelect(ListRow r) {
    final m = _multi[tab] ??= {?_sel[tab]};
    if (m.contains(r.key)) {
      m.remove(r.key);
      if (_sel[tab] == r.key) {
        _focusOnly(m.isEmpty ? null : view.where((x) => m.contains(x.key)).firstOrNull);
      }
    } else {
      m.add(r.key);
      _focusOnly(r);
    }
    _anchor[tab] = r.key;
    _changed(view: false);
  }

  /// Shift+click, Shift+arrows: every row from the anchor to [r] (the order shown); [r] gets the focus.
  void selectRange(ListRow r) {
    final v = view;
    final a = _anchor[tab] ?? _sel[tab];
    final i = a == null ? -1 : v.indexWhere((x) => x.key == a);
    final j = v.indexOf(r);
    if (i < 0 || j < 0) {
      select(r);
      return;
    }
    final lo = i < j ? i : j, hi = i < j ? j : i;
    _multi[tab] = {for (var k = lo; k <= hi; k++) v[k].key};
    _focusOnly(r);
    _changed(view: false);
  }

  /// Ctrl+A: every row shown; the focus stays (else the first row).
  void selectAll() {
    final v = view;
    if (v.isEmpty) {
      return;
    }
    _multi[tab] = {for (final r in v) r.key};
    if (selected == null) {
      _focusOnly(v.first);
      _anchor[tab] = v.first.key;
    }
    _changed(view: false);
  }

  /// Esc (L31a): a selection of several rows drops to the focused row.
  void clearMulti() {
    if ((_multi[tab]?.length ?? 0) <= 1) {
      return;
    }
    _multi[tab] = {?_sel[tab]};
    _anchor[tab] = _sel[tab];
    _changed(view: false);
  }

  /// Drops multi-selection keys that are no longer present in [view].
  void _pruneMulti() {
    final m = _multi[tab];
    if (m == null || m.isEmpty) {
      return;
    }
    final v = view;
    final visible = <String>{for (final r in v) r.key};
    m.removeWhere((k) => !visible.contains(k));
    final f = _sel[tab];
    if (f != null && !visible.contains(f) && m.isNotEmpty) {
      final next = v.where((r) => m.contains(r.key)).firstOrNull;
      if (next != null) {
        _focusOnly(next);
      }
    }
    final a = _anchor[tab];
    if (a != null && !visible.contains(a)) {
      final cur = _sel[tab];
      _anchor[tab] = cur != null && visible.contains(cur) ? cur : (m.isEmpty ? null : m.first);
    }
  }

  /// A typed letter or digit (L31a): the next row after the focused one whose plain name starts with it, or null.
  ListRow? nextByLetter(String ch) {
    final v = view;
    if (v.isEmpty || ch.isEmpty) {
      return null;
    }
    final s = selected;
    // one rule with menus and the Games list
    final i = letterJump(v.length, s == null ? -1 : v.indexOf(s), ch, (i) => plainText(v[i].rec.name).trimLeft());
    return i == null ? null : v[i];
  }

  static const int wardogsBatchMaxRows = 60;
  static const int wardogsBatchConcurrency = 4;

  Future<void> _delayWardogsBatch(bool Function() cancelled) async {
    final totalMs = wardogsQuickRefreshBatchGap.inMilliseconds;
    if (totalMs <= 0) return;
    var left = totalMs;
    while (left > 0 && !cancelled()) {
      final step = left > 50 ? 50 : left;
      await Future<void>.delayed(Duration(milliseconds: step));
      left -= step;
    }
  }

  /// Rate-limited WARDOGS detail batch helper shared by Quick refresh, Lists/History refresh, and row-menu multi-refresh.
  /// Caps network lookups at 60 rows, concurrency at 4, batch spacing at [wardogsQuickRefreshBatchGap], and aborts
  /// immediately on HTTP 429/403/503.
  Future<({int asked, int answered, bool rateLimited})> _runWardogsDetailBatch(
    Iterable<ListRow> rows, {
    required bool forceRefresh,
    bool Function(ListRow r)? forceRefreshFor,
    required bool Function() cancelled,
    void Function(int asked, int answered)? onProgress,
    void Function(ListRow r, WardogsDetail? detail)? onRowDone,
    bool setRateLimitNote = true,
  }) async {
    final unique = <ListRow>[];
    final seen = <String>{};
    for (final r in rows) {
      if (isWardogsRow(r) && seen.add(r.key)) {
        unique.add(r);
      }
    }
    if (unique.isEmpty) {
      return (asked: 0, answered: 0, rateLimited: false);
    }

    var askedCount = 0;
    var answeredCount = 0;
    final networkTargets = <ListRow>[];

    for (final r in unique) {
      if (cancelled()) {
        return (asked: askedCount, answered: answeredCount, rateLimited: false);
      }
      final wantForce = forceRefreshFor != null ? forceRefreshFor(r) : forceRefresh;
      if (!wantForce) {
        final cached = _cachedWardogsDetail(r.key);
        if (cached != null) {
          final detail = await fetchWardogsDetail(r, forceRefresh: false, cancelled: cancelled);
          if (cancelled()) {
            return (asked: askedCount, answered: answeredCount, rateLimited: false);
          }
          askedCount++;
          if (detail != null) answeredCount++;
          onRowDone?.call(r, detail);
          onProgress?.call(askedCount, answeredCount);
          continue;
        }
      }
      if (networkTargets.length < wardogsBatchMaxRows) {
        networkTargets.add(r);
      }
    }

    var rateLimited = false;
    if (networkTargets.isNotEmpty && _isWardogsRateLimited) {
      rateLimited = true;
      final at = now();
      final monoAt = _mono();
      for (final r in networkTargets) {
        r.pending = false;
        r.askedAt = at;
        r.askedMono = monoAt;
      }
    }
    for (var i = 0; i < networkTargets.length && !cancelled() && !rateLimited && !_isWardogsRateLimited; i += wardogsBatchConcurrency) {
      if (i > 0) {
        await _delayWardogsBatch(cancelled);
        if (cancelled() || rateLimited || _isWardogsRateLimited) break;
      }
      final batch = networkTargets.skip(i).take(wardogsBatchConcurrency).toList();
      await Future.wait(<Future<void>>[
        for (final r in batch)
          () async {
            if (cancelled() || rateLimited || _isWardogsRateLimited) return;
            final wantForce = forceRefreshFor != null ? forceRefreshFor(r) : forceRefresh;
            final detail = await fetchWardogsDetail(
              r,
              forceRefresh: wantForce,
              onStatus: (code) {
                if (code == 429 || code == 403 || code == 503) {
                  rateLimited = true;
                }
              },
              cancelled: cancelled,
            );
            if (cancelled()) return;
            askedCount++;
            if (detail != null) answeredCount++;
            onRowDone?.call(r, detail);
            onProgress?.call(askedCount, answeredCount);
          }(),
      ]);
      if (_isWardogsRateLimited) {
        rateLimited = true;
      }
    }

    if (rateLimited && !cancelled() && setRateLimitNote) {
      note = 'Weather lookup paused (rate limit).';
      _changed(view: false);
    }
    return (asked: askedCount, answered: answeredCount, rateLimited: rateLimited);
  }

  /// Refresh of the selected rows (L31): one list pass per game through the core's gates, the rows' answers kept.
  Future<void> refreshRows(List<ListRow> rows) async {
    if (!hostHasDesktop || _disposed || rows.isEmpty) {
      return;
    }
    final gen = _rowRefreshGen;
    bool cancelled() => _disposed || _rowRefreshGen != gen;
    final byGame = <String, List<ListRow>>{};
    final wardogsRows = <ListRow>[];
    for (final r in rows.take(quickRefreshMax)) {
      if (isWardogsRow(r)) {
        wardogsRows.add(r);
        continue;
      }
      if (r.rec.invite.isNotEmpty || r.rec.host.isEmpty || r.rec.port <= 0) {
        continue;
      }
      (byGame[r.rec.game] ??= []).add(r);
    }
    if (byGame.isEmpty && wardogsRows.isEmpty) {
      return;
    }
    Future<void> runGame(String game, List<ListRow> l) async {
      if (cancelled()) {
        return;
      }
      final d = catalog.byName(game);
      if (d == null || !_hasUdpCarrier(d) || !net.canAsk(d)) {
        return;
      }
      final byQuery = <Endpoint, List<ListRow>>{};
      for (final r in l) {
        (byQuery[r.query] ??= <ListRow>[]).add(r);
      }
      final asks = <(ListRow, int)>[
        for (final group in byQuery.values)
          for (final r in group) (r, _askSent(r)),
      ];
      final List<ServerRecord> got;
      try {
        got = await net.requery(d, byQuery.keys.toList(), cancelled: cancelled);
      } on Object {
        return;
      }
      if (cancelled()) {
        return;
      }
      final at = now();
      final monoAt = _mono();
      final byKey = {for (final f in got) rowKey(f.host, f.port): f};
      final byQ = <Endpoint, ServerRecord>{for (final f in got) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port): f};
      for (final (r, ask) in asks) {
        if (!_askTaken(r, ask)) {
          continue;
        }
        final f = byKey[r.key] ?? byQ[r.query];
        if (f != null) {
          r.answer(f.copyWith(game: d.name), at: at, mono: monoAt);
        } else {
          r.silent(at: at, mono: monoAt);
        }
        r.modeDirty = false;
        r.versionDirty = false;
      }
    }

    final tasks = <Future<void>>[
      for (final e in byGame.entries) runGame(e.key, e.value),
      if (wardogsRows.isNotEmpty)
        _runWardogsDetailBatch(wardogsRows, forceRefresh: true, cancelled: cancelled).then((_) {}),
    ];
    if (tasks.length == 1) {
      await tasks.first;
    } else {
      await Future.wait(tasks);
    }
    if (cancelled()) {
      return;
    }
    _entryMutRev++;
    _changed();
  }

  /// The first row the list shows on this tab (L24). The list tells every move: the wheel, the keys, the scroll bar, and
  /// when it follows the chosen row through a new sort, a filter or streaming rows. Saved with the next batch, so the next
  /// start shows the list where it stood, also after an end that was not clean.
  void setScroll(int first) {
    if (scroll[tab] == first) {
      return;
    }
    scroll[tab] = first;
    settings.set('srv.scroll.${tab.id}', '$first');
    _save();
  }

  void _changed({bool view = true, bool rows = true, bool sortOnly = false, bool flipOnly = false, bool narrow = false}) {
    if (_disposed) {
      return;
    }
    if (view) {
      _viewStructureGen++;
      _narrowOnly = narrow;
      if (sortOnly && !_viewDirty) {
        _sortOnly = true;
        _flipOnly = flipOnly;
        _viewDirty = true;
      } else {
        _sortOnly = false;
        _flipOnly = false;
        _viewDirty = true;
        _patch = null;
        _touchedRows.clear();
        _counts = null;
        _fakeMatchesCache = null;
        _fakeMatchRows = null;
        // the choices come from the rows alone (and the chosen version): a new sort or filter keeps them
        if (rows) {
          _versions = null;
          _modes = null;
          _geoCountries = null;
          _listGames = null;
        }
      }
      // the sorted view, counts and choices before the next frame, once per burst of changes (L0: a frame only draws)
      if (!_prepare) {
        _prepare = true;
        scheduleMicrotask(() {
          _prepare = false;
          if (!_disposed) {
            counts;
            _noteGames();
          }
        });
      }
    }
    notifyListeners();
  }

  bool _prepare = false;

  /// Redraws footer notices without rebuilding or re-sorting the server list view.
  void noteOnly({bool notify = true}) {
    if (_disposed) {
      return;
    }
    progressTick.value++;
    if (notify) {
      _changed(view: false);
    }
  }

  /// Rows changed in place (details answers).
  void touched() {
    _entryMutRev++;
    _clearTurnIconCache();
    // 08 G57a: the game files read again in place (01 rule 11c) are followed by whoever tells the model
    if (_catalogSeen != catalog.generation) {
      catalogChanged();
      return;
    }
    _viewRebuildReason = 'touched';
    _changed();
  }

  /// L0: the rows changed (stream flush, tracking answers): only the parts that show rows listen ([rowsTick]): the list,
  /// the count line, the nav count. The rest of the window is not rebuilt.
  final ValueNotifier<int> rowsTick = ValueNotifier<int>(0);

  /// L0: scan status, source progress, and probe progress ticks (decoupled from [rowsTick] so [ServerList] does not rebuild on progress updates).
  final ValueNotifier<int> progressTick = ValueNotifier<int>(0);

  int _viewStructureGen = 0;

  /// Monotonic counter bumped whenever view membership, ordering, or counts may have changed (not on pure in-place [rowTouched]).
  int get viewStructureGen => _viewStructureGen;

  int _touchGen = 0;

  /// Monotonic counter stamped onto [ListRow.touchGen] by [rowTouched].
  int get touchGen => _touchGen;

  void rowsTouched() => _rowsChanged(null);

  /// A single row changed in place (details tracker tick): when the active view already holds [r], updates it in place
  /// without re-sorting, moving, or evicting the selected row under the cursor.
  void rowTouched(ListRow r, {bool fakeChanged = false, bool occupancyChanged = false}) {
    if (_disposed) {
      return;
    }
    if (tab == ServersTab.internet) {
      final rows = internetList?.rows;
      if (rows == null) {
        return;
      }
      final at = r.no;
      final inList = (at >= 0 && at < rows.length && identical(rows[at], r)) || rows.any((x) => identical(x, r));
      if (!inList) {
        return;
      }
      if (fakeChanged) {
        internetList?.bump();
      }
    }
    final modeChanged = r.modeDirty;
    if (modeChanged) {
      r.modeDirty = false;
      _modes = null;
    }
    final versionChanged = r.versionDirty;
    if (versionChanged) {
      r.versionDirty = false;
      _versions = null;
    }
    final isSelectedRow = r.key == _sel[tab];
    if (occupancyChanged && isSelectedRow) {
      _anchoredOccupancyKey = r.key;
    }
    final reevalUnselectedOccupancy = occupancyChanged &&
        !isSelectedRow &&
        (fHasPlayers || fNoBots || fNotFull || sortColumn == 'players');
    if (!fakeChanged && !reevalUnselectedOccupancy && !_viewDirty) {
      if (_visibleStatsDirty) {
        _recomputeVisibleStats();
      }
      if (r.statsEpoch == _viewEpoch) {
        _touchedRows.add(r);
        _syncRowVisibleStats(r);
        r.touchGen = ++_touchGen;
        rowsTick.value++;
        if (modeChanged || versionChanged) {
          notifyListeners();
        }
        return;
      }
    }
    _rowsChanged(<ListRow>[r]);
    if (modeChanged || versionChanged || fakeChanged) {
      notifyListeners();
    }
  }

  /// [changed]: the only rows that changed since the view was built (a stream flush); null: any row may have.
  void _rowsChanged(Iterable<ListRow>? changed, {String reason = 'scan'}) {
    if (_disposed) {
      return;
    }
    if (reason == 'viewport' || reason == 'scan' || reason == 'quickRefresh') {
      _reanchorGuardMono = _mono();
    }
    _viewRebuildReason = reason;
    _narrowOnly = false;
    _sortOnly = false;
    _flipOnly = false;
    if (changed == null) {
      _patch = null;
      _touchedRows.clear();
      _fakeMatchesCache = null;
      _fakeMatchRows = null;
    } else if (!_viewDirty) {
      _patch = Set<ListRow>.identity()..addAll(changed);
    } else {
      _patch?.addAll(changed);
    }
    _viewDirty = true;
    _viewStructureGen++;
    _counts = null;
    // the choices are made when a filter box asks (not per flush: rowsTick redraws no filter box)
    _versions = null;
    _modes = null;
    _geoCountries = null;
    // 05 L29c: an answer can move an entry to another game entry
    _listGames = null;
    if (tab == ServersTab.lists || tab == ServersTab.history) {
      _entryMutRev++;
    }
    if (!_prepare) {
      _prepare = true;
      scheduleMicrotask(() {
        _prepare = false;
        if (!_disposed) {
          counts;
        }
      });
    }
    rowsTick.value++;
    // 05 L29c: the sidebar listens to the whole model, not to rowsTick: tell it when its games or counts moved
    if (_gamesSig != null && _noteGames()) {
      notifyListeners();
    }
  }

  /// The sidebar games of Lists and History with their counts as one text; true when it changed since the last call.
  bool _noteGames() {
    if (tab != ServersTab.lists && tab != ServersTab.history) {
      _gamesSig = null;
      return false;
    }
    final sig = [for (final g in listGames) '$g=${countOf(g)}'].join('|');
    final changed = _gamesSig != null && sig != _gamesSig;
    _gamesSig = sig;
    return changed;
  }

  String? _gamesSig;

  @override
  void dispose() {
    flushCache();
    _cacheDebounceTimer?.cancel();
    _cacheDebounceTimer = null;
    _cacheDebouncePending = false;
    _disposed = true;
    _rowRefreshGen++;
    _rowRefreshInFlight.clear();
    _pendingCacheSlices.clear();
    _inFlightCacheSlices.clear();
    _serializedCacheSlices.clear();
    _wardogsDetailCache.clear();
    _wardogsDetailInFlight.clear();
    _wardogsBlockedUntil = null;
    _wakeWardogsWaiters();
    _completeDeferredCacheLoad();
    _auto?.cancel();
    _auto = null;
    _autoRefreshActive = false;
    _cancelViewportRefresh();
    _cancelLanRediscovery(markPending: false);
    _unfocusPauseTimer?.cancel();
    _unfocusPauseTimer = null;
    _viewportIpOffset.clear();
    for (final g in _internet.values) {
      final s = g._stream;
      if (s != null) {
        s.timer?.cancel();
        s.timer = null;
        g._stream = null;
      }
    }
    final ls = lan._stream;
    if (ls != null) {
      ls.timer?.cancel();
      ls.timer = null;
      lan._stream = null;
    }
    _liveOverlayTimer?.cancel();
    _liveOverlayTimer = null;
    _liveOverlayRows.clear();
    hideFakePlayersTick.dispose();
    rowsTick.dispose();
    progressTick.dispose();
    super.dispose();
  }
}

/// State of the Servers window: tabs, lists, filters, scans, history, sidebar. No widgets.
class ServersModel extends _ServersModelBase with _ServersModelFilter, _ServersModelScan, _ServersModelLists {
  ServersModel({
    required super.catalog,
    required super.net,
    required super.settings,
    required super.fs,
    required super.userDir,
    super.save,
    super.now,
    super.mono,
    super.queryResolve,
  }) {
    _load();
  }

  static const int maxCachedGameLists = _ServersModelBase.maxCachedGameLists;
  static const (String, bool) historySortDefault = _ServersModelBase.historySortDefault;
  static const Duration rowRefreshCooldown = _ServersModelBase.rowRefreshCooldown;
  static const Duration noticeFor = _ServersModelBase.noticeFor;
  static int get viewWork => _ServersModelBase.viewWork;
  static set viewWork(int v) => _ServersModelBase.viewWork = v;
  static const String notKept = _ServersModelBase.notKept;
  static const String hideFakePlayersKey = _ServersModelBase.hideFakePlayersKey;
  static const String resetFiltersOnGameSwitchKey = _ServersModelBase.resetFiltersOnGameSwitchKey;
  static const int cacheSlice = _ServersModelBase.cacheSlice;
  static List<int>? get cacheTurns => _ServersModelBase.cacheTurns;
  static set cacheTurns(List<int>? v) => _ServersModelBase.cacheTurns = v;
  static int get cacheFileMax => _CacheJob.fileMax;
  static set cacheFileMax(int v) => _CacheJob.fileMax = v;
  static List<int> cacheBytes(List<(String, String, int, List<ServerRecord>)> lists) => _ServersModelBase.cacheBytes(lists);
  static Object? _recordJson(Object? o) => _ServersModelBase._recordJson(o);
  static (String, String) realOf(String name) => _ServersModelBase.realOf(name);
  static const String modSep = _ServersModelBase.modSep;
  static const int recentMax = _ServersModelBase.recentMax;
  static const String allGamesChoice = _ServersModelBase.allGamesChoice;
  static String proposedName(ServerRecord r) => _ServersModelBase.proposedName(r);
  static bool Function(String name)? get iconExists => _ServersModelBase.iconExists;
  static set iconExists(bool Function(String name)? v) => _ServersModelBase.iconExists = v;
  static const String lanScanStatus = _ServersModelBase.lanScanStatus;
  static const Duration streamFlushEvery = Duration(milliseconds: 250);
  static const Duration streamFlushLargeEvery = Duration(milliseconds: 500);
  static const int streamFlushLargeThreshold = 5000;
  static List<int>? flushMicros;
  static Map<String, int>? endMicros;
  static const String favorites = 'Favorites';
  static const String listsFull = _ServersModelBase.listsFull;

  /// Formats an integer with comma thousands separators (for example 13,862).
  static String formatCount(int n) {
    final neg = n < 0;
    final s = '${neg ? -n : n}';
    if (s.length <= 3) {
      return neg ? '-$s' : s;
    }
    final sb = StringBuffer();
    if (neg) {
      sb.write('-');
    }
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) {
        sb.write(',');
      }
      sb.write(s[i]);
    }
    return sb.toString();
  }

  static String _countedGrouped(int n, String one) => '${formatCount(n)} ${n == 1 ? one : '${one}s'}';

  @override
  (String, String?) get countLine {
    final at = switch (tab) {
      ServersTab.internet => internetList?.at,
      ServersTab.lan => lan.at,
      _ => _entryRefreshed[_entryKey(tab)],
    };
    String two(int n) => n.toString().padLeft(2, '0');
    final time = at == null ? '-' : '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    if (tab == ServersTab.lists) {
      final l = view;
      final games = {
        for (final r in l)
          if (r.rec.game.isNotEmpty) r.rec.game.toLowerCase(),
      }.length;
      return ('${_countedGrouped(l.length, 'server')} in ${_countedGrouped(games, 'game')}   Last updated: $time', null);
    }
    final (shown, fakes) = counts;
    final link = fakes > 0 ? '${formatCount(fakes)} fake hidden' : null;
    return ('${_countedGrouped(shown, 'server')}${link != null ? ' ($link)' : ''}   Last updated: $time', link);
  }
}

/// Milliseconds since start for the mirror notes (F7 compares answers within 3 minutes).
class _WallClock implements Clock {
  final Stopwatch _sw = Stopwatch()..start();
  @override
  int nowMs() => _sw.elapsedMilliseconds;
  @override
  Future<void> delay(int ms) => Future<void>.delayed(Duration(milliseconds: ms < 0 ? 0 : ms));
}

/// Cached UTF-8 JSON slice for one unchanged game in `servers.cache.json`.
class _SerializedGameSlice {
  const _SerializedGameSlice(this.atIso, this.leftOut, this.recs, this.bytes);

  final String atIso;
  final int leftOut;
  final List<ServerRecord> recs;
  final Uint8List bytes;

  bool matches(String nextAtIso, int nextLeftOut, List<ListRow> rows) {
    if (atIso != nextAtIso || leftOut != nextLeftOut || recs.length != rows.length) {
      return false;
    }
    for (var i = 0; i < recs.length; i++) {
      if (!identical(recs[i], rows[i].rec)) {
        return false;
      }
    }
    return true;
  }
}

/// The rows of a streaming scan waiting for the next flush (05 L0).
/// One servers.cache.json write in slices: `{"Schema":2,"Lists":[{"Game":..,"At":..,"LeftOut":..,"Rows":[..]},..]}`.
class _CacheJob {
  _CacheJob(List<(String, String, int, List<ServerRecord>)> lists)
      : startMono = null,
        lists = <(String, String, int, List<ServerRecord>, Uint8List?)>[
          for (final x in lists) (x.$1, x.$2, x.$3, x.$4, null),
        ];

  _CacheJob.withSlices(this.lists, {this.startMono});

  final List<(String, String, int, List<ServerRecord>, Uint8List?)> lists;
  final Duration? startMono;
  final BytesBuilder out = BytesBuilder(copy: false);
  final BytesBuilder _curSlice = BytesBuilder(copy: false);
  final Map<String, _SerializedGameSlice> completedSlices = <String, _SerializedGameSlice>{};
  int _list = -1, _row = 0;

  /// Rows JSON-encoded so far (excluding pre-serialized slices copied directly).
  int encoded = 0;

  /// Total rows included in the output (both pre-serialized slices and newly encoded rows).
  int totalRows = 0;

  List<String> get gameNames => <String>[for (final x in lists) x.$1];

  static final JsonUtf8Encoder _enc = JsonUtf8Encoder(null, ServersModel._recordJson);
  static List<int> _ascii(String s) => utf8.encode(s);

  /// Largest file the reader takes; rows that would pass it stay out and the rest of the lists with them.
  static int fileMax = 64 << 20;

  /// Room kept free for the closing brackets and one list head.
  static const int _slack = 1024;

  /// Rows were left out because the file reached [fileMax].
  bool truncated = false;
  bool _headDone = false;

  /// Encodes up to [rows] rows (all when negative); true when the file is complete.
  bool step(int rows) {
    var left = rows < 0 ? 0x1FFFFFFFFFFFFF : rows;
    if (_list < 0) {
      out.add(_ascii('{"Schema":$cacheSchema,"Lists":['));
      _list = 0;
      _row = 0;
    }
    while (_list < lists.length && !truncated) {
      final (game, atIso, leftOut, r, cachedSlice) = lists[_list];
      if (!_headDone && _row == 0 && cachedSlice != null && out.length + cachedSlice.length + _slack <= fileMax) {
        if (_list > 0) {
          out.addByte(0x2c);
        }
        out.add(cachedSlice);
        totalRows += r.length;
        _list++;
        continue;
      }
      if (r.isEmpty && !_headDone) {
        _head(_list);
        _headDone = true;
      }
      while (_row < r.length) {
        if (left-- <= 0) {
          return false;
        }
        final chunk = _enc.convert(r[_row]);
        if (out.length + _curSlice.length + chunk.length + _slack > fileMax) {
          truncated = true;
          break;
        }
        if (!_headDone) {
          _head(_list);
          _headDone = true;
        } else {
          _curSlice.addByte(0x2c);
        }
        _curSlice.add(chunk);
        _row++;
        encoded++;
        totalRows++;
      }
      if (_headDone) {
        _curSlice.add(_ascii(']}'));
        final sliceBytes = _curSlice.takeBytes();
        if (_list > 0) {
          out.addByte(0x2c);
        }
        out.add(sliceBytes);
        if (!truncated) {
          completedSlices[game] = _SerializedGameSlice(atIso, leftOut, r, sliceBytes);
        }
      }
      _headDone = false;
      _list++;
      _row = 0;
    }
    out.add(_ascii(']}'));
    return true;
  }

  void _head(int i) {
    final (game, at, leftOut, _, _) = lists[i];
    final h = _enc.convert(<String, Object>{'Game': game, 'At': at, 'LeftOut': leftOut});
    // the list's head without its closing brace, then its rows
    _curSlice
      ..add(h.sublist(0, h.length - 1))
      ..add(_ascii(',"Rows":['));
  }
}

/// Parses one game slice of servers.cache.json into (at, leftOut, records); null when malformed.
(DateTime, int, List<ServerRecord>)? _parseCacheSliceSync(Uint8List slice) {
  final e = boundedJsonBytes(slice, maxBytes: 128 << 20, maxDepth: 8, reviver: _ServersModelBase._cacheRow);
  if (e is! Map || e['Game'] is! String || e['Rows'] is! List) {
    return null;
  }
  final at = e['At'] is String ? DateTime.tryParse(e['At'] as String)?.toLocal() : null;
  if (at == null) {
    return null;
  }
  final leftOut = e['LeftOut'] is int ? (e['LeftOut'] as int).clamp(0, 1000000) : 0;
  final recs = <ServerRecord>[];
  for (final r in (e['Rows'] as List).take(150000)) {
    final f = r is ServerRecord ? r : recordFromJson(r);
    if (f != null) {
      recs.add(f);
    }
  }
  return (at, leftOut, recs);
}

/// Splits the top-level `"Lists"` array of `servers.cache.json` into per-game UTF-8 byte slices
/// without decoding `"Rows"`, returning null when the file is malformed or has another schema.
List<(String, Uint8List)>? _splitCacheLists(Uint8List b) {
  final len = b.length;
  var i = 0;

  void skipWs() {
    while (i < len) {
      final c = b[i];
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        i++;
      } else {
        break;
      }
    }
  }

  bool skipString() {
    if (i >= len || b[i] != 0x22) return false;
    i++;
    while (i < len) {
      final c = b[i++];
      if (c == 0x22) return true;
      if (c == 0x5C) {
        if (i >= len) return false;
        i++;
      } else if (c < 0x20) {
        return false;
      }
    }
    return false;
  }

  String? readString() {
    final start = i;
    if (!skipString()) return null;
    final end = i;
    var hasEscape = false;
    for (var k = start + 1; k < end - 1; k++) {
      if (b[k] == 0x5C) {
        hasEscape = true;
        break;
      }
    }
    if (!hasEscape) {
      return utf8.decode(Uint8List.sublistView(b, start + 1, end - 1), allowMalformed: true);
    }
    try {
      final decoded = jsonDecode(utf8.decode(Uint8List.sublistView(b, start, end), allowMalformed: true));
      return decoded is String ? decoded : null;
    } on Object {
      return null;
    }
  }

  final stack = Uint8List(12);

  bool skipValue(int startDepth) {
    if (startDepth > 8) return false;
    skipWs();
    if (i >= len) return false;
    final first = b[i];
    if (first == 0x22) return skipString();
    if (first != 0x7B && first != 0x5B) {
      final start = i;
      while (i < len) {
        final ch = b[i];
        if (ch == 0x2C || ch == 0x7D || ch == 0x5D || ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D) {
          break;
        }
        i++;
      }
      return i > start;
    }
    var sp = 0;
    stack[sp++] = first == 0x7B ? 0x7D : 0x5D;
    i++;
    while (i < len && sp > 0) {
      final c = b[i++];
      if (c == 0x22) {
        // Fast string scan
        var closed = false;
        while (i < len) {
          final sc = b[i++];
          if (sc == 0x22) {
            closed = true;
            break;
          }
          if (sc == 0x5C) {
            if (i >= len) return false;
            i++;
          } else if (sc < 0x20) {
            return false;
          }
        }
        if (!closed) return false;
      } else if (c == 0x7B) {
        if (startDepth + sp > 8) return false;
        stack[sp++] = 0x7D;
      } else if (c == 0x5B) {
        if (startDepth + sp > 8) return false;
        stack[sp++] = 0x5D;
      } else if (c == 0x7D || c == 0x5D) {
        if (stack[--sp] != c) return false;
      }
    }
    return sp == 0;
  }

  skipWs();
  if (i >= len || b[i] != 0x7B) return null;
  i++;
  skipWs();
  if (i < len && b[i] == 0x7D) return null;

  int? schema;
  List<(String, Uint8List)>? out;

  while (true) {
    skipWs();
    final key = readString();
    if (key == null) return null;
    skipWs();
    if (i >= len || b[i] != 0x3A) return null;
    i++;
    skipWs();

    if (key == 'Schema') {
      final numStart = i;
      while (i < len && b[i] >= 0x30 && b[i] <= 0x39) {
        i++;
      }
      if (i == numStart) return null;
      schema = int.tryParse(latin1.decode(Uint8List.sublistView(b, numStart, i)));
    } else if (key == 'Lists') {
      if (i >= len || b[i] != 0x5B) return null;
      i++;
      out = <(String, Uint8List)>[];
      skipWs();
      if (i < len && b[i] == 0x5D) {
        i++;
      } else {
        while (true) {
          skipWs();
          final elemStart = i;
          if (i < len && b[i] == 0x7B && out.length < cacheListsMax) {
            i++;
            skipWs();
            String? gameName;
            if (i < len && b[i] == 0x7D) {
              i++;
            } else {
              while (true) {
                skipWs();
                final fk = readString();
                if (fk == null) return null;
                skipWs();
                if (i >= len || b[i] != 0x3A) return null;
                i++;
                skipWs();
                if (fk == 'Game' && i < len && b[i] == 0x22) {
                  gameName = readString();
                  if (gameName == null) return null;
                } else {
                  if (!skipValue(3)) return null;
                }
                skipWs();
                if (i >= len) return null;
                if (b[i] == 0x2C) {
                  i++;
                  continue;
                }
                if (b[i] == 0x7D) {
                  i++;
                  break;
                }
                return null;
              }
            }
            if (gameName != null) {
              out.add((gameName, Uint8List.sublistView(b, elemStart, i)));
            }
          } else {
            if (!skipValue(2)) return null;
          }
          skipWs();
          if (i >= len) return null;
          if (b[i] == 0x2C) {
            i++;
            continue;
          }
          if (b[i] == 0x5D) {
            i++;
            break;
          }
          return null;
        }
      }
    } else {
      if (!skipValue(1)) return null;
    }

    skipWs();
    if (i >= len) return null;
    if (b[i] == 0x2C) {
      i++;
      continue;
    }
    if (b[i] == 0x7D) {
      i++;
      break;
    }
    return null;
  }

  skipWs();
  if (i != len || schema != cacheSchema || out == null) return null;
  return out;
}

/// Shared in-flight WARDOGS detail lookup joined by concurrent callers across tabs.
class _WardogsModelFlight {
  final Completer<({WardogsDetail? detail, int? status, int? retryAfterSec})> done =
      Completer<({WardogsDetail? detail, int? status, int? retryAfterSec})>();
  final List<bool Function()> cancelledChecks = <bool Function()>[];
}

/// One refresh of Lists or History entries.
class _EntryRun {
  _EntryRun(this.pending);
  final List<ListRow> pending;
  bool running = true;
}

class _ScanStream {
  _ScanStream(this.list);
  final GameList list;
  final List<ServerRecord> listedRows = <ServerRecord>[];
  final List<ServerRecord> foundRows = <ServerRecord>[];
  final Set<ListRow> seenRows = Set<ListRow>.identity();
  final Set<ListRow> answeredRows = Set<ListRow>.identity();

  /// Rows asked directly while the scan runs (a link, J11): the scan's end never marks them silent.
  final Set<ListRow> directRows = Set<ListRow>.identity();
  Timer? timer;

  /// The list's rows by address and by query address, kept between flushes; [indexed] rows and the [last] one when made.
  Map<String, ListRow>? byKey, byQuery;
  int indexed = -1;
  ListRow? last;
  Duration? lastFullJudge;
}
