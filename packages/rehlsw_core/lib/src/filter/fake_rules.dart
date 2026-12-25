/// The fake rules (04-fake-filter F1 to F11): items, list judge, mirror notes, player count check, curated blacklists.
library;

import 'dart:typed_data';

import '../common/text.dart';
import '../masters/lists.dart' show randomToken;
import '../query/q3.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'farm_check.dart';

export 'farm_check.dart';

/// What the rules see of one server (F10). Players count bots too, and bots is the part of them that are bots.
class FakeItem {
  const FakeItem(this.host, this.port, this.name, this.players, this.max, this.bots, this.goldSrc, this.noEngine,
      {this.answered = false,
      this.tv = false,
      this.map = '',
      this.infoOnly = false,
      this.rosterHash = '',
      this.pingMs = 0,
      this.protocol = '',
      this.sourceCs = false,
      this.csgo = false,
      this.cs2 = false,
      this.dayz = false,
      this.hlMod = false,
      this.softMax = false,
      this.version = ''});
  final String host;

  /// The numbers come from the server's own answer (F1a: they judge a farm-size address without a further packet).
  final bool answered;
  final int port;
  final String name;
  final int players, max, bots;
  final bool goldSrc, noEngine;

  /// A TV relay by its server type (04 F3a). The name pattern counts too.
  final bool tv;

  /// Normalized map name (trimmed, lower case) for clone-flood and mirror deduplication.
  final String map;

  /// True when a Quake 3 family server answered only via getinfo without an engine version cvar.
  final bool infoOnly;

  /// Deterministic hash of sorted normalized player names from statusResponse (when at least 2 players exist).
  final String rosterHash;

  /// Measured ping in milliseconds (0 when unknown); used to pick the lowest-ping cross-IP mirror.
  final int pingMs;

  /// Protocol identifier (e.g. "43", "68", "71") used to preserve dual-protocol entrypoints on non-flood IPs.
  final String protocol;

  /// True for Counter-Strike: Source (240), CS:GO (4465480), and Counter-Strike 2 (730).
  final bool sourceCs;

  /// True for Counter-Strike: Global Offensive Legacy (4465480).
  final bool csgo;

  /// True for Counter-Strike 2 (730).
  final bool cs2;

  /// True for DayZ (221100).
  final bool dayz;

  /// True for GoldSrc Half-Life / Opposing Force / mod servers outside the 32-slot games (cstrike/czero/dod/tfc).
  final bool hlMod;

  /// True for games whose reported max is a soft cap that real servers routinely exceed (e.g. Space Station 14).
  final bool softMax;

  /// Server version string trimmed for spoofed-version checks (e.g. "9.99.9.9").
  final String version;

  Map<String, Object?> toJson() => {
        'host': host, 'port': port, 'name': name, 'players': players, 'max': max, 'bots': bots, 'goldsrc': goldSrc,
        'noEngine': noEngine,
      };
}

/// A server that was left out, with the numbers seen and the reason.
class FakeEntry {
  const FakeEntry(this.item, this.reason);
  final FakeItem item;
  final String reason;
}

const Set<int> _goldApps = {10, 20, 30, 40, 50, 60, 70, 80, 100, 130};
const Set<String> _goldSrc32Folders = {'cstrike', 'czero', 'dod', 'tfc'};
const Set<int> _goldSrc32Apps = {10, 80, 30, 20};
const Set<int> _sourceCsApps = {240, 730, 4465480};
const Set<String> _sourceCsGames = {'Counter-Strike: Source', 'Counter-Strike: Global Offensive', 'Counter-Strike 2'};
const int _csgoApp = 4465480;
const int _cs2App = 730;
const int _dayzApp = 221100;
final RegExp _bareProtoVersionRx = RegExp(r'^P[1-9]\d*$');
final RegExp _versionProtoRx = RegExp(r'(?:^|\()P(\d+)\)?$');
final RegExp _verSuffixRx = RegExp(r'\s*\(P\d+\)\s*$');
final RegExp _dotted4VerRx = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)$');

String _bareVersion(String version) => version.trim().replaceFirst(_verSuffixRx, '').trim();

bool _isSourceCs(String game, int appId) => _sourceCsApps.contains(appId) || _sourceCsGames.contains(game);
bool _isCsgo(String game, int appId) => appId == _csgoApp || game == 'Counter-Strike: Global Offensive';
bool _isCs2(String game, int appId) => appId == _cs2App || game == 'Counter-Strike 2';
bool _isDayz(String game, int appId) => appId == _dayzApp || game == 'DayZ';

/// True when [ver] is a spoofed CS:GO Legacy (AppID 4465480) version string:
/// `9.99.9.9` or any CS2 version (`1.39.x.x`..`1.98.x.x`, `1.100+.x.x`, `2+.x.x`).
/// Returns false for real CS:GO (`<= 1.38.x.x`), `1.99.*` (NoLobbyReservation), and empty/invalid strings.
bool isCsgoSpoofedVersion(String ver) {
  final v = _bareVersion(ver);
  if (v.isEmpty) return false;
  if (v == '9.99.9.9') return true;
  final m = _dotted4VerRx.firstMatch(v);
  if (m == null) return false;
  final major = int.tryParse(m.group(1)!);
  final minor = int.tryParse(m.group(2)!);
  if (major == null || minor == null) return false;
  if (major >= 2) return true;
  if (major == 1) {
    return minor >= 39 && minor != 99;
  }
  return false;
}

/// True when [ver] is a spoofed CS2 (AppID 730) version string such as `9.99.9.9` or `major >= 9`
/// (e.g. `30.00.0.0`). Never flags real `1.4x.x.x`, `1.35.3.104`, or `1.99.9.9` (NoLobbyReservation).
bool isCs2SpoofedVersion(String ver) {
  final v = _bareVersion(ver);
  if (v.isEmpty) return false;
  if (v == '9.99.9.9') return true;
  final m = _dotted4VerRx.firstMatch(v);
  if (m == null) return false;
  final major = int.tryParse(m.group(1)!);
  if (major == null) return false;
  return major >= 9;
}

bool _isSpoofedSourceCsVersion(FakeItem it) {
  if (it.version.isEmpty) return false;
  if (it.csgo) return isCsgoSpoofedVersion(it.version);
  if (it.cs2 || it.sourceCs) return isCs2SpoofedVersion(it.version);
  return false;
}

String _itemProtocol(int proto, String version, [Map<String, String>? raw]) {
  if (raw != null) {
    final p = sOf(raw, 'protocol').isNotEmpty ? sOf(raw, 'protocol') : sOf(raw, 'com_protocol');
    if (p.isNotEmpty) return p.trim();
  }
  if (proto > 0) return '$proto';
  return _versionProtoRx.firstMatch(version.trim())?.group(1) ?? '';
}

bool _recordInfoOnly(ServerRecord f) {
  if (f.infoOnly) return true;
  if (f.raw != null) {
    return f.raw!.containsKey('clients') &&
        sOf(f.raw!, 'version').isEmpty &&
        sOf(f.raw!, 'shortversion').isEmpty &&
        sOf(f.raw!, 'qcstatus').isEmpty;
  }
  return f.proto == 0 && !f.game.startsWith('Half-Life') && _bareProtoVersionRx.hasMatch(f.version.trim());
}

bool _isGoldSrcEngine(String game, int proto, int appId, {String family = '', bool? isGoldSrc}) {
  if (isGoldSrc != null) return isGoldSrc;
  if (family.isNotEmpty) {
    if (family != 'goldsrc') return false;
    return (proto >= 40 && proto <= 48) || _goldApps.contains(appId);
  }
  if (_goldApps.contains(appId)) return true;
  if (proto < 40 || proto > 48) return false;
  final g = game.trim().toLowerCase();
  if (g.isEmpty) return true;
  return (g.contains('half-life') && !g.contains('half-life 2')) ||
      g.contains('counter-strike 1.') ||
      g.contains('condition zero') ||
      g.contains('team fortress classic') ||
      (g.contains('day of defeat') && !g.contains('source')) ||
      g.contains('deathmatch classic') ||
      g.contains('ricochet') ||
      (g.contains('natural selection') && !g.contains('2')) ||
      g.contains('sven co-op') ||
      g.contains('opposing force');
}

bool _isHlMod(bool goldSrc, String folder, int appId, String game) {
  if (!goldSrc) return false;
  final dir = folder.trim().toLowerCase();
  if (_goldSrc32Folders.contains(dir) || _goldSrc32Apps.contains(appId)) return false;
  if (dir.isEmpty && appId == 0) {
    final g = game.trim().toLowerCase();
    if (g.contains('counter-strike') ||
        g.contains('condition zero') ||
        g.contains('day of defeat') ||
        g.contains('team fortress classic')) {
      return false;
    }
  }
  return true;
}

bool _isSoftMax(String gameKey, String game) =>
    gameKey.trim().toLowerCase() == 'ss14' || game.trim() == 'Space Station 14';

/// The item of an answer or a list record (F10).
FakeItem fakeItemOf(ServerRecord f, {String family = '', bool? isGoldSrc}) {
  final goldSrc = _isGoldSrcEngine(f.game, f.proto, f.appId, family: family, isGoldSrc: isGoldSrc);
  return FakeItem(
    f.host, f.port, Q3Text.plain(f.name), f.players, f.max, f.bots,
    goldSrc,
    f.game.startsWith('Half-Life') && f.proto == 0 && f.version.trim() == 'P0',
    answered: f.pingMs > 0, tv: f.tv, map: f.map.trim().toLowerCase(),
    infoOnly: _recordInfoOnly(f), rosterHash: f.rosterHash, pingMs: f.pingMs,
    protocol: _itemProtocol(f.proto, f.version, f.raw),
    sourceCs: _isSourceCs(f.game, f.appId),
    csgo: _isCsgo(f.game, f.appId),
    cs2: _isCs2(f.game, f.appId),
    dayz: _isDayz(f.game, f.appId),
    hlMod: _isHlMod(goldSrc, f.folder, f.appId, f.game),
    softMax: _isSoftMax(f.gameKey, f.game),
    version: _bareVersion(f.version),
  );
}

final RegExp _slotsRx = RegExp(r'^\s*(-?\d+)(?:\s*\((\d+)\))?\s*/\s*(\d+)');
final RegExp _shownRx = RegExp(r'^\s*(-?\d+)\s*\((\d+)\)');

/// The item of a list row: players text "humans (total) / slots", colour codes stripped from the name (F10).
FakeItem fakeItemOfRow(
    {required String host, required int port, required String name, required String game, required String players,
    int proto = 0, String version = '', String map = '', String folder = '', bool infoOnly = false, String rosterHash = '', int pingMs = 0,
    String family = '', bool? isGoldSrc}) {
  final m = _slotsRx.firstMatch(players);
  final total = m == null ? 0 : tryInt(m.group(2) ?? m.group(1)) ?? 0;
  final max = m == null ? 0 : tryInt(m.group(3)) ?? 0;
  final s = _shownRx.firstMatch(players);
  final humans = s != null ? tryInt(s.group(1)) ?? 0 : total;
  final bots = total - humans;
  final goldSrc = _isGoldSrcEngine(game, proto, 0, family: family, isGoldSrc: isGoldSrc);
  final noEngine = game.startsWith('Half-Life') && proto == 0 && version.trim() == 'P0';
  final isInfoOnly = infoOnly ||
      (!goldSrc && !noEngine && proto == 0 && !game.startsWith('Half-Life') && _bareProtoVersionRx.hasMatch(version.trim()));
  return FakeItem(host, port, Q3Text.plain(name), total, max, bots < 0 ? 0 : bots, goldSrc, noEngine,
      map: map.trim().toLowerCase(), infoOnly: isInfoOnly, rosterHash: rosterHash, pingMs: pingMs,
      protocol: _itemProtocol(proto, version),
      sourceCs: _isSourceCs(game, 0),
      csgo: _isCsgo(game, 0),
      cs2: _isCs2(game, 0),
      dayz: _isDayz(game, 0),
      hlMod: _isHlMod(goldSrc, folder, 0, game),
      softMax: _isSoftMax('', game),
      version: _bareVersion(version));
}

const int fakeSameName = 20, fakeRandomName = 20, fakeCloneFlood = 6, fakeCloneGroupMin = 3;
const int fakeCrossIpMirrorPlayers = 3, fakeCrossIpMirrorHumans = 4;
const int fakeFarmSize = 49, fakeGoldSrcSlots = 32, fakeGoldSrcVisibleSlotsMax = 100, fakeBusySize = 30, fakeBusyAverage = 20;
const int fakeSourceCsImpossibleSlots = 128, fakeSourceCsMaxPlayers = 65;
const int fakeDayzMaxPlayers = 240, fakeGoldSrcOver32Min = 3;
const int _valveDefaultPort = 27015, _q3DefaultPort = 27960, _ephemeralPortMin = 49152;
const int fakeOverSlots = 4, fakePlayerClaim = 8, mirrorNotesMax = 50000, mirrorWindowMs = 180000;
const String mirrorReason = 'answers as other servers (name and map change at every query)';
const String emptyResponseReason = 'empty server response (no name, map, or slots)';
final RegExp _tv = RegExp(r'HLTV|\bAGTV\b|SourceTV|\bGOTV\b', caseSensitive: false);
final RegExp _dummy = RegExp(r'^\s*this is a dummy\b.{0,40}\bserver\b', caseSensitive: false);

/// F9: a claim of 8 or more with a list of entries a quarter of it or less. An empty list proves nothing.
bool playersNotBelievable(int claimed, int listed) => claimed >= fakePlayerClaim && listed >= 1 && listed * 4 <= claimed;

/// F11: light server lists skip the farm rules (one host runs 150 real servers).
bool isDoomList(String game) => const {'Doom', 'Doom II', 'Odamex', 'Zandronum', 'Cube 2: Sauerbraten', 'Teeworlds'}.contains(game);

/// Returns [s] unchanged when it is already lowercase ASCII (zero allocations for IPv4/lowercase hosts).
String _lowerHost(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if ((c >= 0x41 && c <= 0x5A) || c >= 0x80) {
      return s.toLowerCase();
    }
  }
  return s;
}

String _normName(String s) => (s.contains('^') ? Q3Text.plain(s) : s).trim().toLowerCase();

String _normMap(String s) => s.trim().toLowerCase();

bool _betterCanonical(FakeItem a, FakeItem b) {
  if (a.infoOnly != b.infoOnly) return !a.infoOnly;
  final aStd = a.port == _q3DefaultPort;
  final bStd = b.port == _q3DefaultPort;
  if (aStd != bStd) return aStd;
  return a.port < b.port;
}

int _pickCanonical(List<int> idxs, List<FakeItem> items) {
  var best = idxs.first;
  var bestItem = items[best];
  for (var k = 1; k < idxs.length; k++) {
    final i = idxs[k];
    final it = items[i];
    if (_betterCanonical(it, bestItem)) {
      best = i;
      bestItem = it;
    }
  }
  return best;
}

bool _betterSameNameCanonical(FakeItem a, FakeItem b) {
  final aOcc = a.players > 0;
  final bOcc = b.players > 0;
  if (aOcc != bOcc) return aOcc;
  if (a.answered != b.answered) return a.answered;
  if (a.infoOnly != b.infoOnly) return !a.infoOnly;
  final aValve = a.port == _valveDefaultPort;
  final bValve = b.port == _valveDefaultPort;
  if (aValve != bValve) return aValve;
  return _betterCanonical(a, b);
}

int _pickSameNameCanonical(List<int> idxs, List<FakeItem> items) {
  var best = idxs.first;
  var bestItem = items[best];
  for (var k = 1; k < idxs.length; k++) {
    final i = idxs[k];
    final it = items[i];
    if (_betterSameNameCanonical(it, bestItem)) {
      best = i;
      bestItem = it;
    }
  }
  return best;
}

bool _betterCrossIpCanonical(FakeItem a, FakeItem b) {
  final aHasPing = a.pingMs > 0;
  final bHasPing = b.pingMs > 0;
  if (aHasPing != bHasPing) return aHasPing;
  if (aHasPing && a.pingMs != b.pingMs) return a.pingMs < b.pingMs;
  if (a.infoOnly != b.infoOnly) return !a.infoOnly;
  final aStd = a.port == _q3DefaultPort;
  final bStd = b.port == _q3DefaultPort;
  if (aStd != bStd) return aStd;
  if (a.port != b.port) return a.port < b.port;
  return _lowerHost(a.host).compareTo(_lowerHost(b.host)) < 0;
}

int _pickCrossIpCanonical(List<int> idxs, List<FakeItem> items) {
  var best = idxs.first;
  var bestItem = items[best];
  for (var k = 1; k < idxs.length; k++) {
    final i = idxs[k];
    final it = items[i];
    if (_betterCrossIpCanonical(it, bestItem)) {
      best = i;
      bestItem = it;
    }
  }
  return best;
}

bool _maybeDummy(String name) {
  if (name.isEmpty) return false;
  final c = name.codeUnitAt(0);
  if (c > 0x20 && c < 0x7F && c != 0x74 && c != 0x54) return false;
  return _dummy.hasMatch(name);
}

class _Note {
  _Note(this.name, this.map, this.changes, this.at);
  String name, map;
  int changes, at;
}

class _GroupCount {
  final List<int> idxs = <int>[];
  int empty = 0;
  int get count => idxs.length;
}

/// F7: the last answer per host:port for this session; name and map changing together within 3 minutes is one change, two in
/// a row are a mirror. An answer that is no change, or 3 minutes or more after the last, counts from 0 again (I2: a real
/// server with a timer in its name changes name and map at each map change, minutes apart).
class MirrorNotes {
  MirrorNotes(this.clock);
  final Clock clock;

  /// F1a: the farm verdicts of this session's sampled addresses.
  late final FarmNotes farms = FarmNotes(clock: clock);
  final Map<String, _Note> _a = {};
  int _mirrorCount = 0;
  static String _k(String host, int port) => '${_lowerHost(host)}:$port';

  /// True when any server in this session currently has a mirror verdict.
  bool get hasAny => _mirrorCount > 0;

  void note(String host, int port, String name, String map) {
    if (host.isEmpty || port <= 0 || name.isEmpty || map.isEmpty) return;
    noteKey(_k(host, port), name, map, clock.nowMs());
  }

  /// Notes an answer using a precomputed lowercase `host:port` [key] and [nowMs] timestamp.
  void noteKey(String key, String name, String map, int nowMs) {
    if (key.isEmpty || name.isEmpty || map.isEmpty) return;
    if (_a.length > mirrorNotesMax) {
      _a.clear();
      _mirrorCount = 0;
    }
    final o = _a[key];
    if (o == null) {
      _a[key] = _Note(name, map, 0, nowMs);
      return;
    }
    final was = o.changes >= 2;
    final next = o.name != name && o.map != map && nowMs - o.at < mirrorWindowMs ? o.changes + 1 : 0;
    o
      ..name = name
      ..map = map
      ..changes = next
      ..at = nowMs;
    final isNow = next >= 2;
    if (isNow != was) {
      _mirrorCount += isNow ? 1 : -1;
    }
  }

  bool mirrors(String host, int port) => _mirrorCount > 0 && (_a[_k(host, port)]?.changes ?? 0) >= 2;

  /// A recheck saw another name and map: a mirror at once.
  void markMirror(String host, int port, String name, String map) {
    final k = _k(host, port);
    final now = clock.nowMs();
    final o = _a[k];
    if (o == null) {
      _a[k] = _Note(name, map, 2, now);
      _mirrorCount++;
      return;
    }
    if (o.changes < 2) {
      o.changes = 2;
      _mirrorCount++;
    }
    o
      ..name = name
      ..map = map
      ..at = now;
  }
}

bool _isTvExempt(FakeItem it) => it.tv || (!it.answered && _tv.hasMatch(it.name));

bool _sameLiveClone(FakeItem a, FakeItem b) =>
    (a.players == b.players && a.bots == b.bots) ||
    (a.rosterHash.isNotEmpty && a.rosterHash == b.rosterHash);

bool _isEmptyResponse(FakeItem it) => it.answered && it.name.trim().isEmpty && _normMap(it.map).isEmpty && it.max <= 0;

/// The last rules of one server, the same for a live answer and a list row: DayZ with only bots or more than 240
/// players, players on zero slots (GoldSrc, Source CS, DayZ), players > max + 4. A TV relay passes.
String? _countFake(FakeItem it) {
  final botFarm = it.dayz && it.bots > 0 && it.bots >= it.players;
  final dayzOver = it.dayz && it.players > fakeDayzMaxPlayers;
  final noSlots = it.max <= 0 && it.players > 0 && (it.goldSrc || it.sourceCs || it.dayz);
  final overSlots = !it.softMax && it.max > 0 && it.players > it.max + fakeOverSlots;
  if (!botFarm && !dayzOver && !noSlots && !overSlots) return null;
  if (_isTvExempt(it)) return null;
  if (botFarm) return 'fake DayZ bot farm (${it.bots} bots on ${it.max} slots)';
  if (dayzOver) return '${it.players} players (more than DayZ can have)';
  if (noSlots) return '${it.players} players on 0 slots';
  return '${it.players} players on ${it.max} slots';
}

/// O(1) single-server fake rules (mirror, empty response, dummy name, GoldSrc > 32 slots, Source/CS2 impossible slots
/// or spoofed 9.99.9.9 version, DayZ bot farm, players on zero slots, players > max + 4); null when not fake.
String? judgeSingleFake(FakeItem it, {MirrorNotes? mirrors}) {
  if (mirrors != null && mirrors.hasAny && mirrors.mirrors(it.host, it.port)) {
    return mirrorReason;
  }
  if (_isEmptyResponse(it)) {
    return emptyResponseReason;
  }
  if (_maybeDummy(it.name)) {
    return 'calls itself a dummy server';
  }
  if (it.goldSrc &&
      ((!it.hlMod && it.players > fakeGoldSrcSlots) || it.max > fakeGoldSrcVisibleSlotsMax) &&
      !_isTvExempt(it)) {
    return it.max > fakeGoldSrcSlots
        ? '${it.max} slots (more than GoldSrc can have)'
        : '${it.players} players (more than GoldSrc can have)';
  }
  final humanPlayers = it.players - it.bots;
  if (it.sourceCs &&
      (it.max >= fakeSourceCsImpossibleSlots || humanPlayers > fakeSourceCsMaxPlayers) &&
      !_isTvExempt(it)) {
    return it.max >= fakeSourceCsImpossibleSlots
        ? '${it.max} slots (more than Source/CS2 can have)'
        : '$humanPlayers players (more than Source/CS2 can have)';
  }
  if (_isSpoofedSourceCsVersion(it)) {
    return 'spoofed server version (${it.version})';
  }
  return _countFake(it);
}

/// The reason per item (null = not fake), judged over the whole list; the first rule that fires (F8). [farm] false skips F1,
/// F2 and the same name rule F7. Set [persistFarms] false during mid-scan incremental passes to avoid saving partial verdicts.
List<String?> judgeFakes(
  List<FakeItem> items, {
  MirrorNotes? mirrors,
  bool farm = true,
  FarmNotes? farms,
  bool persistFarms = true,
  String gameKey = '',
}) {
  final nItems = items.length;
  final res = List<String?>.filled(nItems, null);
  if (nItems == 0) return res;
  final ipFirst = <String, int>{};
  final hosts = List<String>.filled(nItems, '');
  final itemIp = Int32List(nItems);
  final ipCount = Int32List(nItems);
  final ipPlayers = Int32List(nItems);
  final ipOver32 = Int32List(nItems);
  var anyMultiPortIp = false;
  var anyCloneCandidate = false;
  var anySameNameCandidate = false;
  var anyFarmCandidate = false;
  var rosterCount = 0;
  for (var i = 0; i < nItems; i++) {
    final it = items[i];
    final h = hosts[i] = _lowerHost(it.host);
    var id = ipFirst[h];
    if (id == null) {
      id = i;
      ipFirst[h] = id;
    }
    itemIp[i] = id;
    final cnt = ipCount[id] + 1;
    ipCount[id] = cnt;
    final human = it.players - it.bots;
    if (human > 0) {
      // stops at the 32 bit limit: claimed counts of 2 milliard each must not wrap below the farm size
      final sum = ipPlayers[id] + human;
      ipPlayers[id] = sum < 0x7FFFFFFF ? sum : 0x7FFFFFFF;
    }
    if (it.goldSrc && !it.hlMod && it.max > fakeGoldSrcSlots && !_isTvExempt(it)) ipOver32[id]++;
    if (cnt == 2) anyMultiPortIp = true;
    if (cnt == fakeCloneFlood) anyCloneCandidate = true;
    if (cnt == fakeSameName) anySameNameCandidate = true;
    if (cnt == fakeBusySize + 1) anyFarmCandidate = true;
    if (it.rosterHash.isNotEmpty) rosterCount++;
  }
  // Build same-name groups and detect synchronous F6 random-token farms when farm rules are on and any IP reaches 20 rows.
  Map<String, _GroupCount>? groups;
  final randomNameFarm = <String>{};
  Uint8List? isRandomRow;
  if (farm && anySameNameCandidate) {
    groups = <String, _GroupCount>{};
    isRandomRow = Uint8List(nItems);
    final randCount = Int32List(nItems);
    for (var i = 0; i < nItems; i++) {
      final h = hosts[i];
      final id = itemIp[i];
      if (h.isEmpty || ipCount[id] < fakeSameName) continue;
      final it = items[i];
      if (randomToken(it.name)) {
        isRandomRow[i] = 1;
        randCount[id]++;
      }
      final nm = _normName(it.name);
      if (nm.isEmpty) continue;
      final k = '$h\u0000$nm';
      var g = groups[k];
      if (g == null) {
        g = _GroupCount();
        groups[k] = g;
      }
      g.idxs.add(i);
      if (it.players == 0) g.empty++;
    }
    for (final e in ipFirst.entries) {
      final id = e.value;
      final cnt = ipCount[id];
      if (cnt >= fakeRandomName && randCount[id] * 2 >= cnt) {
        randomNameFarm.add(e.key);
      }
    }
  }
  // F1a: a farm-size address is a farm only by the verdict of its sample (or of its own answers); unsampled it stays
  final notes = farms ?? mirrors?.farms;
  final verdict = <String, bool>{};
  final storedCleanHost = <String>{};
  if (farm && anyFarmCandidate) {
    final suspects = <String>{
      for (final e in ipFirst.entries)
        if (ipCount[e.value] > fakeFarmSize ||
            (ipCount[e.value] > fakeBusySize && ipPlayers[e.value] >= fakeBusyAverage * ipCount[e.value]))
          e.key,
    };
    if (suspects.isNotEmpty) {
      final at = <String, List<int>>{};
      final elsewhere = farmElsewhere([
        for (var i = 0; i < nItems; i++)
          if (!suspects.contains(hosts[i])) (hosts[i], items[i].name),
      ]);
      for (var i = 0; i < nItems; i++) {
        if (suspects.contains(hosts[i])) (at[hosts[i]] ??= []).add(i);
      }
      for (final h in suspects) {
        var v = notes?.of(h, gameKey: gameKey);
        if (v != null && v.isEmpty) storedCleanHost.add(h);
        if (v == null) {
          final looks = [
            for (final i in at[h]!)
              if (items[i].answered)
                FarmLook(answered: true, name: items[i].name, players: items[i].players, max: items[i].max, bots: items[i].bots)
          ];
          if (looks.length >= farmSampleAnswers) v = farmVerdict(looks, elsewhere);
          if (v != null && persistFarms) notes?.set(h, v, gameKey: gameKey);
        }
        verdict[h] = v != null && v.isNotEmpty;
      }
    }
  }
  final checkMirrors = mirrors != null && mirrors.hasAny;
  final hasVerdict = verdict.isNotEmpty;
  final hasRandomNameFarm = randomNameFarm.isNotEmpty;
  for (var i = 0; i < nItems; i++) {
    final it = items[i];
    final h = hosts[i];
    final id = itemIp[i];
    final n = ipCount[id];
    final players = ipPlayers[id];
    final isFarm = hasVerdict && (verdict[h] ?? false);
    // 33 to 100 slots count on a busy address only when at least 3 rows and half of its rows have them
    final over32 = ipOver32[id];
    final manyOver32 = n >= fakeCloneFlood && over32 >= fakeGoldSrcOver32Min && over32 * 2 >= n;
    // the TV pattern only where a slot rule needs it
    if (checkMirrors && mirrors.mirrors(it.host, it.port)) {
      res[i] = mirrorReason;
    } else if (_isEmptyResponse(it)) {
      res[i] = emptyResponseReason;
    } else if (_maybeDummy(it.name)) {
      res[i] = 'calls itself a dummy server';
    } else if (isFarm && h.isNotEmpty && n > fakeFarmSize) {
      res[i] = 'farm: $n servers on one address';
    } else if (isFarm && h.isNotEmpty && n > fakeBusySize && players >= fakeBusyAverage * n) {
      res[i] = 'farm: $n servers with $players players on one address';
    } else if (hasRandomNameFarm && h.isNotEmpty && randomNameFarm.contains(h) && isRandomRow![i] != 0) {
      res[i] = 'farm: random names ($n servers on one address)';
    } else if (it.goldSrc &&
        ((!it.hlMod && it.players > fakeGoldSrcSlots) ||
            (it.max > fakeGoldSrcSlots &&
                (it.max > fakeGoldSrcVisibleSlotsMax || (!it.hlMod && (manyOver32 || isFarm))))) &&
        !_isTvExempt(it)) {
      res[i] = it.max > fakeGoldSrcSlots
          ? '${it.max} slots (more than GoldSrc can have)'
          : '${it.players} players (more than GoldSrc can have)';
    } else if (it.sourceCs &&
        (it.max >= fakeSourceCsImpossibleSlots || (it.players - it.bots) > fakeSourceCsMaxPlayers) &&
        !_isTvExempt(it)) {
      res[i] = it.max >= fakeSourceCsImpossibleSlots
          ? '${it.max} slots (more than Source/CS2 can have)'
          : '${it.players - it.bots} players (more than Source/CS2 can have)';
    } else if (_isSpoofedSourceCsVersion(it)) {
      res[i] = 'spoofed server version (${it.version})';
    } else {
      res[i] = _countFake(it);
    }
  }
  // F5: same name >= 20 times on one address, mostly empty. Preserve one canonical port on non-farm hosts.
  // Skip shared default names held by > farmCopyHolders other addresses and hosts verified clean ('').
  if (groups != null) {
    final sameNameHosts = <String>{};
    for (final g in groups.values) {
      if (g.count >= fakeSameName && g.empty * 2 >= g.count) {
        sameNameHosts.add(hosts[g.idxs.first]);
      }
    }
    Map<String, int>? sameNameElsewhere;
    if (sameNameHosts.isNotEmpty) {
      sameNameElsewhere = farmElsewhere([
        for (var i = 0; i < nItems; i++)
          if (!sameNameHosts.contains(hosts[i])) (hosts[i], items[i].name),
      ]);
    }
    for (final g in groups.values) {
      if (g.count < fakeSameName || g.empty * 2 < g.count) continue;
      final eligible = <int>[
        for (final i in g.idxs)
          if (res[i] == null) i,
      ];
      if (eligible.isEmpty) continue;
      final host = hosts[eligible.first];
      if (storedCleanHost.contains(host)) continue;
      if (!verdict.containsKey(host)) {
        final storedVerdict = notes?.of(host, gameKey: gameKey);
        if (storedVerdict != null && storedVerdict.isEmpty) continue;
      }
      final rawName = items[eligible.first].name.trim();
      if ((sameNameElsewhere?[rawName] ?? 0) > farmCopyHolders) continue;
      final hostIsFarm = hasVerdict && (verdict[host] ?? false);
      final keep = hostIsFarm ? -1 : _pickSameNameCanonical(eligible, items);
      final reason = 'same name ${g.count} times on one address, mostly empty';
      for (final i in eligible) {
        if (i != keep) res[i] = reason;
      }
    }
  }
  // Layer 1 and Layer 2: same-IP occupied clone-flood on multi-port flood IPs (ipCount >= 6, group >= 3),
  // plus hiding any spoofed infoOnly twin on that IP when a truthful server shares (host, map, max).
  if (farm && anyCloneCandidate) {
    final cloneGroups = <String, List<int>>{};
    final truthfulMapMax = <String>{};
    final infoOnlyCandidates = <int>[];
    for (var i = 0; i < nItems; i++) {
      if (res[i] != null) continue;
      final h = hosts[i];
      if (h.isEmpty || ipCount[itemIp[i]] < fakeCloneFlood) continue;
      final it = items[i];
      final mp = _normMap(it.map);
      if (mp.isEmpty) continue;
      if (!it.infoOnly) {
        truthfulMapMax.add('$h\u0000$mp\u0000${it.max}');
      } else {
        infoOnlyCandidates.add(i);
      }
      if (it.players <= 0) continue;
      final nm = _normName(it.name);
      if (nm.isEmpty) continue;
      (cloneGroups['$h\u0000$nm\u0000$mp\u0000${it.max}'] ??= <int>[]).add(i);
    }
    void applyCloneGroup(List<int> idxs) {
      if (idxs.length < fakeCloneGroupMin) return;
      final first = items[idxs.first];
      final h = hosts[idxs.first];
      final mp = _normMap(first.map);
      var allInfoOnly = true;
      for (final i in idxs) {
        if (!items[i].infoOnly) {
          allInfoOnly = false;
          break;
        }
      }
      if (allInfoOnly && (idxs.length >= fakeCloneFlood || truthfulMapMax.contains('$h\u0000$mp\u0000${first.max}'))) {
        final reason = 'clone flood: ${idxs.length} duplicate info-only ports on one address';
        for (final i in idxs) {
          res[i] = reason;
        }
      } else {
        final keep = _pickCanonical(idxs, items);
        final reason = 'clone flood: ${idxs.length} identical servers on one address';
        for (final i in idxs) {
          if (i != keep) res[i] = reason;
        }
      }
    }

    for (final idxs in cloneGroups.values) {
      if (idxs.length < fakeCloneGroupMin) continue;
      final liveTruthful = <int>[];
      final other = <int>[];
      for (final i in idxs) {
        final it = items[i];
        if (it.answered && !it.infoOnly) {
          liveTruthful.add(i);
        } else {
          other.add(i);
        }
      }
      if (liveTruthful.length <= 1) {
        applyCloneGroup(idxs);
        continue;
      }
      // On answered, non-infoOnly rows, require equal (players, bots) or equal non-empty rosterHash to cluster as clones.
      final firstLive = items[liveTruthful.first];
      var allLiveMatch = true;
      for (var k = 1; k < liveTruthful.length; k++) {
        if (!_sameLiveClone(firstLive, items[liveTruthful[k]])) {
          allLiveMatch = false;
          break;
        }
      }
      if (allLiveMatch) {
        applyCloneGroup(idxs);
        continue;
      }
      final m = liveTruthful.length;
      final visited = List<bool>.filled(m, false);
      for (var start = 0; start < m; start++) {
        if (visited[start]) continue;
        visited[start] = true;
        final comp = <int>[liveTruthful[start]];
        final queue = <int>[start];
        while (queue.isNotEmpty) {
          final u = queue.removeLast();
          final iu = items[liveTruthful[u]];
          for (var v = 0; v < m; v++) {
            if (visited[v]) continue;
            if (_sameLiveClone(iu, items[liveTruthful[v]])) {
              visited[v] = true;
              comp.add(liveTruthful[v]);
              queue.add(v);
            }
          }
        }
        applyCloneGroup(comp);
      }
      applyCloneGroup(other);
    }
    if (truthfulMapMax.isNotEmpty) {
      for (final i in infoOnlyCandidates) {
        if (res[i] != null) continue;
        final it = items[i];
        final mp = _normMap(it.map);
        if (truthfulMapMax.contains('${hosts[i]}\u0000$mp\u0000${it.max}')) {
          res[i] = 'clone flood: duplicate info-only port on one address';
        }
      }
    }
  }
  // Layer 3a: same-IP mirror deduplication (exact-roster >= 3 players, >= 2 players with matching
  // (name, map, max), plus 3+ port ephemeral-port mirrors sharing one (name, map, max)). Non-flood IPs
  // preserve distinct protocol entrypoints (e.g. dual-protocol P43 + P68 servers).
  if (farm && anyMultiPortIp && rosterCount >= 2) {
    final rosterGroups = <String, List<int>>{};
    for (var i = 0; i < nItems; i++) {
      if (res[i] != null) continue;
      final h = hosts[i];
      final cnt = ipCount[itemIp[i]];
      if (h.isEmpty || cnt < 2) continue;
      final it = items[i];
      if (it.rosterHash.isEmpty) continue;
      final mp = _normMap(it.map);
      if (mp.isEmpty) continue;
      final protoKey = cnt < fakeCloneFlood ? it.protocol : '';
      if (it.players >= fakeCloneGroupMin) {
        (rosterGroups['$h\u00003\u0000$protoKey\u0000$mp\u0000${it.rosterHash}'] ??= <int>[]).add(i);
      } else if (it.players == 2) {
        final nm = _normName(it.name);
        if (nm.isEmpty) continue;
        (rosterGroups['$h\u00002\u0000$protoKey\u0000$nm\u0000$mp\u0000${it.max}\u0000${it.rosterHash}'] ??= <int>[]).add(i);
      }
    }
    for (final idxs in rosterGroups.values) {
      if (idxs.length < 2) continue;
      final firstPort = items[idxs.first].port;
      var multiPort = false;
      for (var k = 1; k < idxs.length; k++) {
        if (items[idxs[k]].port != firstPort) {
          multiPort = true;
          break;
        }
      }
      if (!multiPort) continue;
      final keep = _pickCanonical(idxs, items);
      for (final i in idxs) {
        if (i != keep) res[i] = 'duplicate mirror on same address';
      }
    }
  }
  if (farm && anyMultiPortIp) {
    final byHost = <String, List<int>>{};
    for (var i = 0; i < nItems; i++) {
      if (res[i] != null) continue;
      final h = hosts[i];
      if (h.isEmpty || ipCount[itemIp[i]] < fakeCloneGroupMin) continue;
      (byHost[h] ??= <int>[]).add(i);
    }
    for (final idxs in byHost.values) {
      if (idxs.length < fakeCloneGroupMin) continue;
      final first = items[idxs.first];
      final nm = _normName(first.name);
      final mp = _normMap(first.map);
      final mx = first.max;
      if (nm.isEmpty || mp.isEmpty || mx <= 0) continue;
      final checkProto = ipCount[itemIp[idxs.first]] < fakeCloneFlood;
      final proto = first.protocol;
      var allSame = true;
      var hasEphemeral = first.port >= _ephemeralPortMin;
      var multiPort = false;
      for (var k = 1; k < idxs.length; k++) {
        final it = items[idxs[k]];
        if (_normName(it.name) != nm || _normMap(it.map) != mp || it.max != mx || (checkProto && it.protocol != proto)) {
          allSame = false;
          break;
        }
        if (first.answered && !first.infoOnly && it.answered && !it.infoOnly && !_sameLiveClone(first, it)) {
          allSame = false;
          break;
        }
        if (it.port >= _ephemeralPortMin) hasEphemeral = true;
        if (it.port != first.port) multiPort = true;
      }
      if (!allSame || !hasEphemeral || !multiPort) continue;
      final keep = _pickCanonical(idxs, items);
      for (final i in idxs) {
        if (i != keep) res[i] = 'duplicate mirror on same address';
      }
    }
  }
  // Layer 3b: cross-IP mirror deduplication when >= 3 identical players share (map, max, rosterHash)
  // across distinct hosts with alike names or >= 4 non-bot players on both servers.
  if (farm && rosterCount >= 2) {
    final crossGroups = <String, List<int>>{};
    final cachedNormNames = <int, String>{};
    for (var i = 0; i < nItems; i++) {
      if (res[i] != null) continue;
      final h = hosts[i];
      if (h.isEmpty) continue;
      final it = items[i];
      if (it.rosterHash.isEmpty || it.players < fakeCrossIpMirrorPlayers) continue;
      final nm = _normName(it.name);
      final mp = _normMap(it.map);
      if (nm.isEmpty || mp.isEmpty) continue;
      cachedNormNames[i] = nm;
      (crossGroups['$mp\u0000${it.max}\u0000${it.rosterHash}'] ??= <int>[]).add(i);
    }
    for (final idxs in crossGroups.values) {
      final m = idxs.length;
      if (m < 2) continue;
      final normNames = [for (final i in idxs) cachedNormNames[i]!];
      final humans = [for (final i in idxs) items[i].players - items[i].bots];
      final visited = List<bool>.filled(m, false);
      var remaining = m;
      for (var start = 0; start < m && remaining > 0; start++) {
        if (visited[start]) continue;
        visited[start] = true;
        remaining--;
        final comp = <int>[idxs[start]];
        final queue = <int>[start];
        while (queue.isNotEmpty && remaining > 0) {
          final u = queue.removeLast();
          final hu = hosts[idxs[u]];
          for (var v = 0; v < m; v++) {
            if (visited[v]) continue;
            if (hosts[idxs[v]] == hu) continue;
            if (alikeNames(normNames[u], normNames[v]) ||
                (humans[u] >= fakeCrossIpMirrorHumans && humans[v] >= fakeCrossIpMirrorHumans)) {
              visited[v] = true;
              remaining--;
              comp.add(idxs[v]);
              queue.add(v);
              if (remaining == 0) break;
            }
          }
        }
        if (comp.length < 2) continue;
        final keep = _pickCrossIpCanonical(comp, items);
        for (final i in comp) {
          if (i != keep) res[i] = 'duplicate mirror on another address';
        }
      }
    }
  }
  return res;
}

/// F1a: per name of the small addresses (host, name), how many addresses hold it.
Map<String, int> farmElsewhere(Iterable<(String, String)> rows) {
  final by = <String, Set<String>>{};
  for (final (h, n) in rows) {
    (by[n.trim()] ??= {}).add(h.toLowerCase());
  }
  return {for (final e in by.entries) e.key: e.value.length};
}

Set<String> _suspects(Map<String, (int, int)> perIp) => {
      for (final e in perIp.entries)
        if (e.value.$1 > fakeFarmSize || (e.value.$1 > fakeBusySize && e.value.$2 >= fakeBusyAverage * e.value.$1)) e.key
    };

/// F1a: the farm-size addresses of a list (F1 or F2 by count alone), lower case.
Set<String> farmSuspects(Iterable<FakeItem> items) {
  final perIp = <String, (int, int)>{};
  for (final it in items) {
    final h = it.host.toLowerCase();
    final c = perIp[h] ?? (0, 0);
    final human = it.players - it.bots;
    perIp[h] = (c.$1 + 1, c.$2 + (human < 0 ? 0 : human));
  }
  return _suspects(perIp);
}

/// F1a: the rows of farm-size addresses last (a cut for size drops them first; the backend never judges them).
List<ServerRecord> farmSizeLast(List<ServerRecord> rows) {
  final s = farmSuspects([for (final f in rows) fakeItemOf(f)]);
  if (s.isEmpty) return rows;
  return [for (final f in rows) if (!s.contains(f.host.toLowerCase())) f, for (final f in rows) if (s.contains(f.host.toLowerCase())) f];
}

/// The fakes of a list of records: host:port to the entry (Steam API rows, backend lists).
Map<String, FakeEntry> fakesOf(Iterable<ServerRecord> list, {MirrorNotes? mirrors, FarmNotes? farms, String gameKey = '', String family = ''}) {
  final items = [for (final f in list) fakeItemOf(f, family: family)];
  final why = judgeFakes(items, mirrors: mirrors, farms: farms, gameKey: gameKey);
  return {
    for (var i = 0; i < items.length; i++)
      if (why[i] != null) '${items[i].host}:${items[i].port}': FakeEntry(items[i], why[i]!)
  };
}

// Curated blacklists (F12, F13).

const int blacklistMaxText = 4000000, blacklistMaxEntries = 200000;

class Blacklist {
  Blacklist(this.name, this.appId);
  final String name;
  final int appId;
  final Set<String> eps = {}, ips = {}, nets = {};
  int get length => eps.length + ips.length + nets.length;

  bool has(String ip, int port) {
    if (eps.contains('$ip:$port') || ips.contains(ip)) return true;
    final dot = ip.lastIndexOf('.');
    return dot > 0 && nets.contains(ip.substring(0, dot));
  }
}

/// A dotted IPv4 text in its plain form ("001.002.003.004" -> "1.2.3.4"); null when it is none.
String? plainV4(String s) {
  final len = s.length;
  if (len < 7 || len > 15) return null;
  var a = 0, b = 0, c = 0;
  var part = 0;
  var val = 0;
  var digits = 0;
  var leadingZero = false;
  for (var i = 0; i < len; i++) {
    final ch = s.codeUnitAt(i);
    if (ch == 0x2E) {
      if (digits == 0 || part == 3 || val > 255) return null;
      if (part == 0) {
        a = val;
      } else if (part == 1) {
        b = val;
      } else {
        c = val;
      }
      part++;
      val = 0;
      digits = 0;
    } else if (ch >= 0x30 && ch <= 0x39) {
      if (digits == 3) return null;
      if (digits > 0 && val == 0) leadingZero = true;
      val = val * 10 + (ch - 0x30);
      digits++;
    } else {
      return null;
    }
  }
  if (part != 3 || digits == 0 || val > 255) return null;
  return leadingZero ? '$a.$b.$c.$val' : s;
}

/// The "addr" values of a Steam server browser blacklist: ip:port, ip:0 the whole IP, a.b.c.0:0 the whole /24; IPv4 only.
Blacklist parseBlacklist(String text, String name, int app) {
  final s = Blacklist(name, app);
  if (text.isEmpty || text.length > blacklistMaxText) return s;
  var n = 0;
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (!line.startsWith('"addr"') || ++n > blacklistMaxEntries) continue;
    final b = line.indexOf('"', 6);
    final e = b < 0 ? -1 : line.indexOf('"', b + 1);
    if (e <= b + 1) continue;
    final addr = line.substring(b + 1, e);
    final c = addr.lastIndexOf(':');
    if (c <= 0) continue;
    final port = tryInt(addr.substring(c + 1));
    final ip = plainV4(addr.substring(0, c));
    if (port == null || port < 0 || port > 65535 || ip == null) continue;
    if (port > 0) {
      s.eps.add('$ip:$port');
    } else if (ip.endsWith('.0')) {
      s.nets.add(ip.substring(0, ip.length - 2));
    } else {
      s.ips.add(ip);
    }
  }
  return s;
}

/// The known lists: file, reason, Steam app.
const List<(String, String, int)> knownBlacklists = [];

class Blacklists {
  Blacklists(this.sets);

  /// The known lists from their texts (file name to text; the backend's edited copy wins).
  factory Blacklists.fromTexts(Map<String, String> texts) => Blacklists([
        for (final (file, name, app) in knownBlacklists)
          if (texts[file] != null) parseBlacklist(texts[file]!, name, app)
      ]);
  final List<Blacklist> sets;

  /// The list that has the server of this app (null = none).
  String? why(int app, String ip, int port) {
    if (app <= 0 || ip.isEmpty) return null;
    for (final s in sets) {
      if (s.appId == app && s.has(ip, port)) return s.name;
    }
    return null;
  }

  /// Game port or query port.
  String? whyRecord(int app, ServerRecord f) => why(app, f.host, f.port) ?? (f.queryPort > 0 ? why(app, f.host, f.queryPort) : null);
  bool covers(int app) => app > 0 && sets.any((s) => s.appId == app);
}

/// The app of a list key ("api:\appid\240"), digits only, no prefix match; 0 = none.
int appOfKey(String key) {
  final i = key.indexOf(r'\appid\');
  if (i < 0) return 0;
  var p = i + 7, v = 0, d = 0;
  while (p < key.length && d < 9 && key.codeUnitAt(p) >= 48 && key.codeUnitAt(p) <= 57) {
    v = v * 10 + key.codeUnitAt(p) - 48;
    p++;
    d++;
  }
  return d > 0 && (p >= key.length || key.codeUnitAt(p) < 48 || key.codeUnitAt(p) > 57) ? v : 0;
}

// Window (F11, F20).

/// What the Internet list shows of its fakes: rows shown, the fake count, whether the box is shown.
class FakeView {
  const FakeView(this.shown, this.fakeCount, this.boxVisible, this.fakesHidden);
  final int shown, fakeCount;
  final bool boxVisible, fakesHidden;
}

/// [rows]: per row (fake, matches the game and filters); [leftOut]: fakes the scan left out before (count only).
FakeView fakeView(List<(bool, bool)> rows,
    {required int leftOut, String tab = 'Internet', bool hideSetting = true, bool backendLists = false}) {
  final internet = tab == 'Internet';
  final hide = internet && (backendLists || hideSetting);
  var shown = 0, fakes = 0;
  for (final (fake, match) in rows) {
    if (!match) continue;
    if (fake && hide) {
      fakes++;
    } else {
      shown++;
    }
  }
  return FakeView(shown, hide ? fakes + leftOut : 0, internet && !backendLists, hide);
}

/// Toggling Hide fake servers is an instant in-memory filter without triggering a rescan.
bool hideFakeUntickRescans(int leftOut) => false;

/// The Hidden servers report: a cached list has its count only.
(String, String) hiddenReport(int fakeCount, List<FakeEntry>? log, String game) {
  if (log == null || log.isEmpty) {
    return ('Hidden servers', '$fakeCount servers were left out of this list.\nThe reasons are kept after a scan: press Refresh all, then click again.');
  }
  String kind(String r) => r.startsWith('farm')
      ? 'farm (too many servers on one address)'
      : r.startsWith('clone flood')
          ? 'clone flood (duplicate servers on one address)'
          : r.startsWith('same name')
              ? 'same name many times on one address'
              : r.contains('players on')
                  ? 'more players than slots'
                  : r;
  final counts = <String, int>{};
  for (final x in log) {
    counts[kind(x.reason)] = (counts[kind(x.reason)] ?? 0) + 1;
  }
  final perHost = <String, int>{};
  for (final x in log) {
    perHost[x.item.host] = (perHost[x.item.host] ?? 0) + 1;
  }
  final kinds = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final rows = List.of(log)
    ..sort((a, b) {
      final c = perHost[b.item.host]!.compareTo(perHost[a.item.host]!);
      if (c != 0) return c;
      final h = a.item.host.compareTo(b.item.host);
      return h != 0 ? h : a.item.port.compareTo(b.item.port);
    });
  final sb = StringBuffer('${log.length} servers hidden in $game\n');
  for (final k in kinds.take(6)) {
    sb.write('${k.value}  ${k.key}\n');
  }
  for (final x in rows.take(5000)) {
    final it = x.item;
    sb.write('${it.host}:${it.port}\t${it.players}/${it.max}\t${TextSafe.clean(Q3Text.strip(it.name), 80)}\t${x.reason}\n');
  }
  return ('Hidden servers', sb.toString());
}
