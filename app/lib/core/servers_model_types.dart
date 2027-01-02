part of 'servers_model.dart';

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

  /// Last static feed snapshot `updated` timestamp, monotonic clock, and generation when first seen.
  DateTime? _feedSnapshotStamp;
  Duration? _feedSnapshotMono;
  int _feedGen = 0;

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
  final cacheGame = (e['Game'] as String).trim().toLowerCase();
  final isSampCache = cacheGame == 'sa-mp' || cacheGame == 'samp' || cacheGame.startsWith('san andreas multiplayer');
  final recs = <ServerRecord>[];
  for (final r in (e['Rows'] as List).take(150000)) {
    var f = r is ServerRecord ? r : recordFromJson(r);
    if (f != null) {
      if (isSampCache && f.map.isNotEmpty) {
        f = f.copyWith(map: '');
      }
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
