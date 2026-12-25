/// The Steam list of a game (03-masters rules 7, 9 to 11): Web API rows (own key or the backend) plus the community masters, fakes kept out.
library;

import 'dart:async';
import 'dart:math';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../catalog/master_entries.dart';
import '../filter/ban_list.dart';
import '../filter/fake_rules.dart';
import '../query/bulk.dart' show ProbeProgress, bulkProbe;
import '../query/family.dart';
import '../query/list_filter.dart';
import '../query/queries.dart';
import '../query/record.dart';
import 'https_masters.dart';
import 'lists.dart';
import 'master_cache.dart';
import 'quake_masters.dart';
import 'static_feed.dart';
import 'steam_api.dart';

/// What the master readers share in one program (or one backend round): the cache, the API, the backend answers, the lists.
class MasterContext {
  MasterContext(this.env,
      {MasterCache? cache,
      this.steam,
      this.steamKey = '',
      this.feed,
      this.feedUrl = '',
      Blacklists? blacklists,
      this.bans,
      this.dropFakes = true,
      this.slotEntries,
      this.prefilled,
      this.prefilledRows,
      this.mirrors,
      this.onFakes,
      this.onFakeRows,
      this.onDiscardTargets,
      FarmNotes? farms,
      Random? random})
      : cache = cache ?? MasterCache(env.clock),
        blacklists = blacklists ?? Blacklists(const []),
        farms = farms ?? mirrors?.farms ?? FarmNotes(clock: env.clock),
        random = random ?? Random();
  final QueryEnv env;
  final MasterCache cache;
  final SteamApi? steam;
  final String steamKey;
  final StaticFeed? feed;
  final String feedUrl;
  final Blacklists blacklists;

  /// Local observer ban/allow list (04-fake-filter F17/F18); null = disabled.
  final BanList? bans;

  /// Steam Web API player counts per "host:port" captured before direct probing (for P4/P6 observer passes).
  final Map<String, int> steamPlayers = {};

  /// "Hide fake servers": fakes are not kept at all, only counted.
  final bool dropFakes;

  /// The entries of a slot (the backend's overrides); null = the user's slot, else the built-in list.
  final List<String> Function(String slot, List<String> defaults)? slotEntries;

  /// Backend answers of this scan: key to addresses, key to Steam rows.
  final Map<String, List<Endpoint>>? prefilled;
  final Map<String, List<ServerRecord>>? prefilledRows;
  final MirrorNotes? mirrors;

  /// F1a: farm verdicts of sampled addresses (the window's notes when it gave its mirrors).
  final FarmNotes farms;
  final Random random;

  /// A Valve master answered in this scan (or its answer came from the cache or the backend), even with no server.
  bool heard = false;

  /// True when the static CDN feed delivered the server list for this scan (false on Web API or community fallback).
  bool feedUsed = false;

  /// Fakes left out in this scan (only counted when dropped).
  final List<FakeEntry> fakeLog = [];

  /// Live callback for pre-probe fakes attributed to a named source (e.g. Steam Web API).
  final void Function(String source, int count)? onFakes;

  /// Live callback for dropped fake rows so they can be attributed to whichever source(s) listed them.
  final void Function(List<ServerRecord> rows)? onFakeRows;

  /// Callback invoked when a general list from community masters is discarded by `steamSample`.
  final void Function(Iterable<Endpoint> discarded)? onDiscardTargets;

  List<String> entries(String slot, List<String> defaults) {
    final f = slotEntries;
    if (f != null) return f(slot, defaults);
    final own = cleanMasterEntries(env.catalog.userMasters[slot] ?? const []);
    // 03 rule 61a: an address the user entered keeps the packet budget of a server
    for (final e in own) {
      env.masters.own(e.split('/').first);
    }
    return own.isNotEmpty ? own : defaults;
  }

  /// An address list: from the backend when it has it, else the cache (asked when needed); [keepEmpty]: an empty answer that is kept.
  Future<List<Endpoint>> list(String key, Future<List<Endpoint>> Function() ask, {bool Function()? keepEmpty}) async {
    final have = prefilled?[key];
    if (have != null && have.isNotEmpty) return List.of(have);
    return cache.get<List<Endpoint>>(key, ask, (l) => l.isNotEmpty || (keepEmpty?.call() ?? false));
  }
}

List<String> _valveParts(String source) {
  final parts = <String>[
    for (final p in splitSource(source))
      if (p == 'valve' || p.startsWith('valve:')) p,
  ];
  return parts.isEmpty ? <String>[source] : parts;
}

List<String> _singleValveFilters(String part) {
  final arg = sourceArg(part);
  final i = arg.indexOf('=');
  final k = i < 0 ? arg : arg.substring(0, i), v = i < 0 ? '' : arg.substring(i + 1);
  if (k == 'goldsrc') {
    return [
      for (final x in const ['cstrike', 'valve', 'czero', 'dod', 'tfc', 'dmc', 'ricochet', 'gearbox', 'ns', 'svencoop']) '\\gamedir\\$x',
      '',
    ];
  }
  if (k == 'mod') return [for (final a in const [215, 218, 243750]) '\\appid\\$a\\gamedir\\$v'];
  return ['\\$k\\$v'];
}

/// The filters of a valve source: gamedir=X, appid=N, mod=X (Source SDK bases), goldsrc (every GoldSrc folder, cstrike first: most
/// servers, the empty filter last: the mods no folder names, measured on gs4u: ag, esf, ts, vs, action, wantedsp).
/// Supports semicolon-separated combined valve parts (e.g. `valve:appid=10;valve:gamedir=cstrike`).
List<String> valveFilters(String source) {
  final parts = _valveParts(source);
  if (parts.length == 1) return _singleValveFilters(parts.first);
  return <String>{
    for (final p in parts) ..._singleValveFilters(p),
  }.toList();
}

/// 03 rule 10c: an appid game with folders also asks the community masters app and folder (gs4u answers an app it does not know
/// with its general list, but filters a folder; measured: Left 4 Dead 2 199 servers). Not the Web API.
List<String> appDirFilters(GameDef d, int appid) => [
      for (final f in d.folders ?? const <String>[])
        if (RegExp(r'^[A-Za-z0-9_. \-]{1,40}$').hasMatch(f)) '\\appid\\$appid\\gamedir\\$f'
    ];

List<String> _singleApiFiltersOf(GameDef d, String part) {
  final arg = sourceArg(part);
  if (arg.startsWith('gamedir=') && d.steamApp > 0 && !goldSrcEngineApps.contains(d.steamApp)) {
    return ['\\appid\\${d.steamApp}\\gamedir\\${arg.substring(8)}'];
  }
  return apiFilters([
    ..._singleValveFilters(part),
    if (arg.startsWith('mod=') && d.steamApp > 0) '\\appid\\${d.steamApp}',
  ]);
}

/// The Web API filters of a game's valve source. A Source mod with its own Steam app asks that app too (measured:
/// Dystopia 12, Empires 13, Synergy 55 rows there, none under the SDK base filters). Not the community masters: gs4u answers
/// an app it does not know with its whole list. A folder part of a game with its own Steam app (Sven Co-op) asks that app with it.
List<String> apiFiltersOf(GameDef d, String source) {
  final parts = _valveParts(source);
  if (parts.length == 1) return _singleApiFiltersOf(d, parts.first);
  return <String>{
    for (final p in parts) ..._singleApiFiltersOf(d, p),
  }.toList();
}

/// The community entries of the valve slot.
List<String> valveEntries(MasterContext c) => c.entries('valve', cleanMasterEntries(c.env.catalog.masterLists['steam'] ?? const []));

/// The address of each entry host (rule 7a), through the master gate (kept an hour); null when it does not resolve or is off.
Future<Map<String, String?>> valveAddresses(MasterContext c) async {
  final hosts = {for (final e in valveEntries(c)) e.split('/').first};
  final ips = await Future.wait([for (final h in hosts) c.cache.isOff('valve:$h') ? Future<String?>.value() : c.env.masters.resolve(c.env.net, h)]);
  return {for (final (i, h) in hosts.indexed) h: ips[i]};
}

/// The community masters for one filter (rule 7): every master asked once (names of one address and port are one master,
/// rule 7a), each list to [onList] as it arrives, the lists joined. [ips]: the entry addresses (else looked up here).
Future<List<Endpoint>> valveCommunity(MasterContext c, String filter,
    {int max = 20000, void Function(List<Endpoint>)? onList, Map<String, String?>? ips, bool Function()? cancelled}) async {
  if (cancelled?.call() ?? false) return const [];
  final addr = ips ?? await valveAddresses(c);
  if (cancelled?.call() ?? false) return const [];
  final asked = <String>{};
  final ask = <(String, int)>[];
  for (final e in valveEntries(c)) {
    final port = valvePortFor(e, filter);
    if (port == null) continue;
    final host = e.split('/').first;
    final ip = addr[host];
    final key = 'valve:$host:$port:$filter';
    // a name switched off is noted as off; it does not stand for its address
    if (!c.cache.isOff(key) && ip != null && !asked.add('$ip:$port')) continue;
    ask.add((host, port));
  }
  final lists = await Future.wait([
    for (final (host, port) in ask)
      () async {
        if (cancelled?.call() ?? false) return const <Endpoint>[];
        var answered = false, asked = false;
        final l = await c.list('valve:$host:$port:$filter', () {
          if (cancelled?.call() ?? false) return Future.value(const <Endpoint>[]);
          asked = true;
          return valveList(c.env, host, port, filter, max: max, answered: () => answered = true, cancelled: cancelled);
        }, keepEmpty: () => answered);
        if (answered || !asked) c.heard = true;
        if (l.isNotEmpty) onList?.call(l);
        return l;
      }()
  ]);
  return {for (final l in lists) ...l}.toList();
}

/// Every filter of a source at once (rule 9a): the master gate keeps each master in sequence; each list to [onList] as it arrives.
Future<List<Endpoint>> valveCommunityAll(MasterContext c, List<String> filters,
    {int max = 20000, void Function(List<Endpoint>)? onList, bool Function()? cancelled}) async {
  if (cancelled?.call() ?? false) return const [];
  final ips = await valveAddresses(c);
  if (cancelled?.call() ?? false) return const [];
  final lists = await Future.wait([for (final fl in filters) valveCommunity(c, fl, max: max, onList: onList, ips: ips, cancelled: cancelled)]);
  return {for (final l in lists) ...l}.toList();
}

bool _isStdValvePort(ServerRecord f) =>
    (f.port >= 27015 && f.port <= 27030) || (f.queryPort >= 27015 && f.queryPort <= 27030);

/// Compares two [ServerRecord]s for scan probe priority:
/// (1) populated servers (`players > 0`) first, ordered by `players` descending,
/// (2) low-port-count hosts (`perIp <= 2`, then ascending `perIp`) before high multi-port hosts,
/// (3) standard Valve ports (`27015..27030`) preferred.
int compareScanPriority(ServerRecord a, ServerRecord b, Map<String, int> perIp) {
  final aHas = a.players > 0;
  final bHas = b.players > 0;
  if (aHas != bHas) return aHas ? -1 : 1;
  if (aHas && a.players != b.players) return b.players.compareTo(a.players);
  final pa = perIp[a.host.toLowerCase()] ?? 1;
  final pb = perIp[b.host.toLowerCase()] ?? 1;
  final aLow = pa <= 2;
  final bLow = pb <= 2;
  if (aLow != bLow) return aLow ? -1 : 1;
  if (pa != pb) return pa.compareTo(pb);
  final aStd = _isStdValvePort(a);
  final bStd = _isStdValvePort(b);
  if (aStd != bStd) return aStd ? -1 : 1;
  return 0;
}

/// Sorts [rows] in-place by [compareScanPriority] so populated, low-perIp, standard-port servers are probed first.
List<ServerRecord> prioritizeScanRows(List<ServerRecord> rows, Map<String, int> perIp) {
  if (rows.length > 1) {
    rows.sort((a, b) => compareScanPriority(a, b, perIp));
  }
  return rows;
}

class _CommBg {
  _CommBg(MasterContext c, List<String> filters, bool Function()? parentCancel) {
    future = valveCommunityAll(
      c,
      filters,
      onList: collected.addAll,
      cancelled: () => stopped || (parentCancel?.call() ?? false),
    ).catchError((Object _) => <Endpoint>[]).whenComplete(() => done = true);
  }
  final Set<Endpoint> collected = <Endpoint>{};
  bool done = false;
  bool stopped = false;
  late final Future<List<Endpoint>> future;
}

/// The ports to try for a listed address that did not answer (the game's query ports): "+1" = listed + 1, "27016" = that port.
List<int> altPorts(GameDef d, int listed) => [
      for (final t in d.queryPorts ?? const <String>[])
        if (int.tryParse(t) case final n?)
          if ((t.startsWith('+') || t.startsWith('-') ? listed + n : n) case final p when p > 0 && p < 65536 && p != listed) p
    ];

/// Silent addresses asked on the query ports; an answer counts only when its extra data names the listed game port.
Future<List<ServerRecord>> altPortsProbe(MasterContext c, GameDef d, List<Endpoint> silent, MasterRun run) async {
  if ((d.queryPorts ?? const []).isEmpty || silent.isEmpty) return [];
  final ask = <Endpoint, int>{};
  for (final ep in silent.take(5000)) {
    for (final p in altPorts(d, ep.port)) {
      ask.putIfAbsent(Endpoint(ep.host, p), () => ep.port);
    }
  }
  final got = await probeListed(c.env, d, ask.keys, run);
  final res = <ServerRecord>[];
  for (final f in got) {
    final listed = ask[Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port)];
    if (listed == null || f.raw == null || f.raw!['gameport'] != '$listed') continue;
    res.add(f.copyWith(queryPort: f.queryPort > 0 ? f.queryPort : f.port, port: listed));
  }
  return res;
}

const int steamSampleSize = 40;

/// F1a: each farm-size address of the rows not judged yet (at most 600) gets 8 of its ports asked once (A2S, spread over its
/// ports); the answers give its verdict. The packets: 8 per such address. Returns the ports asked.
/// [askedEarly] (keys host:query port) and [early] (their answers, 03 rule 10a): those ports count first, asked or silent,
/// and are not asked again; the spread fills the rest up to 8. [asked] and [answers] get the ports this sample asked and their
/// answers (the last pass takes them instead of asking again). [silentMegaIps] receives `>60`-port IPs with 0/8 UDP replies
/// so the current scan skips probing their remaining ports without recording them as verified real or permanently fake.
Future<int> sampleFarms(MasterContext c, GameDef d, Iterable<ServerRecord> rows, MasterRun run,
    {List<ServerRecord> early = const [],
    Set<String> askedEarly = const {},
    Set<Endpoint>? asked,
    List<ServerRecord>? answers,
    Set<String>? silentMegaIps}) async {
  if (run.collect) return 0;
  final list = rows.toList();
  final suspects = farmSuspects([for (final f in list) fakeItemOf(f, family: d.family)]);
  if (suspects.isEmpty) return 0;
  final by = <String, List<ServerRecord>>{};
  for (final f in list) {
    final h = f.host.toLowerCase();
    if (suspects.contains(h)) (by[h] ??= []).add(f);
  }
  bool wholeIpBanned(String h, List<ServerRecord> hostRows) {
    final bans = c.bans;
    if (bans == null || bans.isAllowed(h, 0)) return false;
    if (bans.isBanned(h, 0, game: d.key)) return true;
    return hostRows.isNotEmpty && hostRows.every((f) => bans.isBanned(h, 0, game: d.key, gamedir: f.folder, appId: f.appId));
  }

  final todo = [
    for (final h in by.keys)
      if (c.farms.of(h, gameKey: d.key) == null && !wholeIpBanned(h, by[h]!)) h
  ].take(farmSampleHosts).toList();
  if (todo.isEmpty) return 0;
  final elsewhere = farmElsewhere([for (final f in list) if (!suspects.contains(f.host.toLowerCase())) (f.host, f.name)]);
  final pick = <String, List<(Endpoint, ServerRecord)>>{};
  for (final h in todo) {
    final l = by[h]!..sort((a, b) => a.port.compareTo(b.port));
    final n = l.length < farmSamplePorts ? l.length : farmSamplePorts;
    final p = [for (final f in l) if (askedEarly.contains(_key(f))) (_ep(f), f)].take(n).toList();
    // the spread first, then any port left (the early ones may sit on the spread)
    for (final f in [for (var i = 0; i < n; i++) l[i * l.length ~/ n], ...l]) {
      if (p.length >= n) break;
      if (!p.any((x) => identical(x.$2, f)) && !askedEarly.contains(_key(f))) p.add((_ep(f), f));
    }
    pick[h] = p;
  }
  final known = {for (final f in early) _ep(f): f};
  final eps = [for (final l in pick.values) for (final (e, f) in l) if (!askedEarly.contains(_key(f))) e];
  final a2s = d.family == 'goldsrc' ? d : d.copyWith(family: 'goldsrc', probe: null);
  final any = a2s.copyWith(onlineSource: '', folders: null, strict: false, minProto: 0, maxProto: 255);
  final fam = Queries(c.env).families.of(any);
  if (fam == null) return 0;
  // Fast bulk-only probe path (no 10 s _single rest pass) so sampleFarms finishes in ~1-1.5 s.
  Future<Map<Endpoint, ServerRecord>> ask(List<Endpoint> l, {int maxRounds = 2}) async {
    final clean = targets(l);
    if (clean.isEmpty) return const {};
    final res = await bulkProbe(
      c.env,
      fam,
      any,
      clean,
      cancelled: run.cancelled,
      roundWaitMs: 500,
      maxRounds: maxRounds,
      gapAfterMs: 0,
    );
    return {for (final f in res.found) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port): f};
  }
  if (run.cancelled?.call() ?? false) return 0;
  final fresh = eps.isEmpty ? const <Endpoint, ServerRecord>{} : await ask(eps, maxRounds: 2);
  asked?.addAll(eps);
  answers?.addAll(fresh.values);
  if (run.cancelled?.call() ?? false) return eps.length;
  final got = {...known, ...fresh};
  // a port that answered under another name than the list's is asked once more (a mirror changes its name at every query)
  final renamed = [
    for (final l in pick.values)
      for (final (e, f) in l)
        if (got[e] case final a? when !alikeNames(f.name, a.name)) e
  ];
  final again = renamed.isEmpty ? const <Endpoint, ServerRecord>{} : await ask(renamed, maxRounds: 1);
  pick.forEach((h, l) {
    final looks = [
      for (final (e, f) in l)
        if (got[e] case final a?)
          FarmLook(listName: f.name, answered: true, name: a.name, players: a.players, max: a.max, bots: a.bots, again: again[e]?.name ?? '')
        else
          FarmLook(listName: f.name)
    ];
    if (!looks.any((x) => x.answered) && d.family == 'goldsrc' && (by[h]?.length ?? 0) > fakeFarmSize) {
      silentMegaIps?.add(h);
      return;
    }
    final verdict = farmVerdict(looks, elsewhere);
    if (verdict != null) {
      c.farms.set(h, verdict, gameKey: d.key);
    }
  });
  return eps.length + renamed.length;
}

/// An answer of the app, a legacy CS:GO AppID 730 record positively classified as `counterstrike_go`,
/// or a Source SDK Base app in one of the game's folders (old builds: CS:S v34 says 215; 01 rule 41).
bool _appOf(Catalog c, GameDef d, int app, ServerRecord f) =>
    f.appId == app ||
    isLegacyCsgo730(c, d, f) ||
    (sdkBaseApps.contains(f.appId) && (d.folders ?? const <String>[]).any((x) => folderMatches(f.folder, x)));

/// Up to 40 random servers of a list asked with the query of any game: answered, of the app, the answers.
Future<(int, int, List<ServerRecord>)> steamSample(MasterContext c, GameDef d, int appId, List<Endpoint> all, MasterRun run) async {
  final sample = List.of(all)..shuffle(c.random);
  // always A2S: a Steam list is judged by the Steam query, whatever the game's own family (AI12, 03 rule 10b: Warfork, q3)
  final a2s = d.family == 'goldsrc' ? d : d.copyWith(family: 'goldsrc', probe: null);
  final any = a2s.copyWith(onlineSource: '', folders: null, strict: false, minProto: 0, maxProto: 255);
  final got = await probeListed(c.env, any, sample.take(steamSampleSize), run);
  return (got.length, got.where((f) => _appOf(c.env.catalog, d, appId, f)).length, got);
}

String _key(ServerRecord f) => '${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}';

Endpoint _ep(ServerRecord f) => Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);

/// True when [f] is covered by a confirmed ban (local/remote banlist or curated blacklist) and not locally allowlisted.
bool _isConfirmedBan(MasterContext c, GameDef d, ServerRecord f) {
  if (c.bans?.isAllowed(f.host, f.port) == true) return false;
  return c.bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId) != null ||
      c.blacklists.whyRecord(f.appId, f) != null;
}

/// Rule 10: the API rows and the community extras; null when the API gave nothing (the community masters alone then).
/// Rule 10a: with an own key in a program scan the community masters are asked meanwhile, and each API page's servers that
/// share their address with at most one other row are asked at once (their answers show in seconds); every row is still
/// judged on the whole list at the end, and an address asked early is not asked again.
Future<MasterResult?> _webApi(MasterContext c, GameDef d, String source, List<String> filters, MasterRun run) async {
  final any = d.copyWith(folders: null, strict: false, minProto: 0, maxProto: 255);
  final streaming = c.steamKey.isNotEmpty && run.found != null && !run.collect;
  final commBg = streaming ? _CommBg(c, filters, run.cancelled) : null;
  final early = <ServerRecord>[];
  final askedEarly = <String>{};
  final perIp = <String, int>{};
  final work = <Future<void>>[];
  // the status counts every pass (early ones and the last), as one
  final p = run.progress;
  final asked = <int>[], answered = <int>[];
  ProbeProgress? slot() {
    if (p == null) return null;
    final i = asked.length;
    asked.add(0);
    answered.add(0);
    return (a, n) {
      asked[i] = a;
      answered[i] = n;
      p(asked.fold(0, (x, y) => x + y), answered.fold(0, (x, y) => x + y));
    };
  }

  MasterRun pass() => p == null ? run : MasterRun(collect: run.collect, limit: run.limit, listed: run.listed, found: run.found, progress: slot(), cancelled: run.cancelled);

  void page(List<ServerRecord> fresh) {
    if (run.cancelled?.call() ?? false) return;
    for (final f in fresh) {
      final h = f.host.toLowerCase();
      perIp[h] = (perIp[h] ?? 0) + 1;
    }
    // a row the rules judge on its own (slots, dummy name, mirror) waits for the whole list when dropFakes is on
    final alone = c.dropFakes ? judgeFakes([for (final f in fresh) fakeItemOf(f, family: d.family)], mirrors: c.mirrors, farm: false, gameKey: d.key) : const <String?>[];
    final picked = <ServerRecord>[];
    for (var i = 0; i < fresh.length; i++) {
      final f = fresh[i];
      if ((perIp[f.host.toLowerCase()] ?? 0) > 2 || askedEarly.length >= run.limit) continue;
      if (_isConfirmedBan(c, d, f)) continue;
      if (c.dropFakes && alone[i] != null) continue;
      if (askedEarly.add(_key(f))) picked.add(f);
    }
    if (picked.isEmpty) return;
    prioritizeScanRows(picked, perIp);
    final eps = [for (final f in picked) _ep(f)];
    final empty = {for (final f in picked) if (f.players <= 0) _ep(f)};
    work.add(probeListed(c.env, any, eps, MasterRun(limit: run.limit, found: run.found, progress: slot(), cancelled: run.cancelled), emptyEps: empty)
        .then(early.addAll, onError: (Object _) {}));
  }

  final lists = await Future.wait([
    for (final af in apiFiltersOf(d, source))
      () async {
        final k = 'api:$af';
        final pre = c.prefilledRows?[k];
        List<ServerRecord>? l;
        if (pre != null && pre.isNotEmpty) {
          l = List.of(pre);
        } else if (c.steamKey.isNotEmpty && c.steam != null) {
          // both ports public, as the backend's rows (rule 72): the Web API also lists Valve's relayed servers at 169.254.x.x
          l = await c.cache.get<List<ServerRecord>?>(k, () async {
            final got = await c.steam!.fetch(c.steamKey, af, steamMaker(d),
                onPage: streaming ? (fresh) => page([for (final f in fresh) if (targetOk(f.host, f.port) && targetOk(f.host, f.queryPort > 0 ? f.queryPort : f.port)) f]) : null);
            return got == null ? null : [for (final f in got) if (targetOk(f.host, f.port) && targetOk(f.host, f.queryPort > 0 ? f.queryPort : f.port)) f];
          }, (x) => x != null && x.isNotEmpty);
        }
        return l == null ? null : [for (final f in l) f.game == d.name ? f : f.copyWith(game: d.name)];
      }()
  ]);
  await Future.wait(work);
  if (run.cancelled?.call() ?? false) {
    commBg?.stopped = true;
    return MasterResult(early);
  }
  if (lists.every((l) => l == null)) {
    if (commBg != null) await commBg.future;
    return null;
  }
  final rows = <String, ServerRecord>{};
  for (final l in lists) {
    for (final f in l ?? const <ServerRecord>[]) {
      rows.putIfAbsent(_key(f), () => f);
    }
  }
  if (rows.isEmpty) {
    commBg?.stopped = true;
    return null;
  }
  return _finishSteamRows(c, d, filters, rows, early, askedEarly, commBg, run, pass, fakeSource: 'Steam');
}

/// Shared post-fetch pipeline for Steam Web API rows (Tier 1) and static CDN feed rows (Tier 2):
/// immediate banlist/sync-fake filtering + `run.listed` emission, prioritized probing in parallel with
/// non-blocking `sampleFarms` and `commBg`, followed by merging community extras.
Future<MasterResult> _finishSteamRows(
  MasterContext c,
  GameDef d,
  List<String> filters,
  Map<String, ServerRecord> rows,
  List<ServerRecord> early,
  Set<String> askedEarly,
  _CommBg? commBg,
  MasterRun run,
  MasterRun Function() pass, {
  required String fakeSource,
  Future<void>? earlyWork,
  Map<String, int>? perIp,
}) async {
  commBg ??= _CommBg(c, filters, run.cancelled);
  try {
    if (run.cancelled?.call() ?? false) return MasterResult(early);
    final any = d.copyWith(folders: null, strict: false, minProto: 0, maxProto: 255);
    final ipCounts = perIp ?? <String, int>{};
    if (perIp == null) {
      for (final f in rows.values) {
        final h = f.host.toLowerCase();
        ipCounts[h] = (ipCounts[h] ?? 0) + 1;
      }
    }

    // Immediate banlist, blacklist, and synchronous fake filtering (no network waits before run.listed).
    final fakes = fakesOf(rows.values, mirrors: c.mirrors, farms: c.farms, gameKey: d.key, family: d.family);
    final confirmedBanKeys = <String>{};
    for (final f in rows.values) {
      c.steamPlayers['${f.host}:${f.port}'] = f.players;
      final key = '${f.host}:${f.port}';
      if (c.bans?.isAllowed(f.host, f.port) == true) {
        fakes.remove(key);
        continue;
      }
      final banReason = c.bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId);
      if (banReason != null) {
        fakes[key] = FakeEntry(fakeItemOf(f, family: d.family), banReason);
        confirmedBanKeys.add(_key(f));
        confirmedBanKeys.add(key);
        continue;
      }
      final listed = c.blacklists.whyRecord(f.appId, f);
      if (listed != null) {
        fakes[key] = FakeEntry(fakeItemOf(f, family: d.family), listed);
        confirmedBanKeys.add(_key(f));
        confirmedBanKeys.add(key);
      }
    }

    final droppedKeys = <String>{};
    final reportedFakes = <String>{};
    if (c.dropFakes && fakes.isNotEmpty) {
      for (final kv in rows.entries) {
        final gk = '${kv.value.host}:${kv.value.port}';
        if (fakes.containsKey(gk)) {
          droppedKeys.add(kv.key);
          droppedKeys.add(gk);
        }
      }
      rows.removeWhere((_, f) => fakes.containsKey('${f.host}:${f.port}'));
      c.fakeLog.addAll(fakes.values);
      reportedFakes.addAll(fakes.keys);
      c.onFakes?.call(fakeSource, fakes.length);
    }
    if (run.cancelled?.call() ?? false) return MasterResult(early);

    // 05 L0: fire run.listed immediately after feed parse + banlist filtering (< 1 s to usable list).
    run.listed?.call(rows.values.toList());

    // Identify unsampled farm-suspect IPs so sampleFarms runs in parallel with prioritized non-suspect probing.
    final rawSuspects = run.collect ? const <String>{} : farmSuspects([for (final f in rows.values) fakeItemOf(f, family: d.family)]);
    final unsampledSuspects = <String>{};
    if (rawSuspects.isNotEmpty) {
      final bySuspect = <String, List<ServerRecord>>{};
      for (final f in rows.values) {
        final h = f.host.toLowerCase();
        if (rawSuspects.contains(h)) (bySuspect[h] ??= []).add(f);
      }
      for (final entry in bySuspect.entries) {
        final h = entry.key;
        if (c.farms.of(h, gameKey: d.key) != null) continue;
        final bans = c.bans;
        final wholeBanned = bans != null &&
            !bans.isAllowed(h, 0) &&
            (bans.isBanned(h, 0, game: d.key) ||
                entry.value.every((f) => bans.isBanned(h, 0, game: d.key, gamedir: f.folder, appId: f.appId)));
        if (!wholeBanned) unsampledSuspects.add(h);
      }
    }

    final nonSuspectRows = <ServerRecord>[];
    final suspectRows = <ServerRecord>[];
    for (final kv in rows.entries) {
      if (askedEarly.contains(kv.key) || confirmedBanKeys.contains(kv.key)) continue;
      if (unsampledSuspects.contains(kv.value.host.toLowerCase())) {
        suspectRows.add(kv.value);
      } else {
        nonSuspectRows.add(kv.value);
      }
    }
    prioritizeScanRows(nonSuspectRows, ipCounts);

    // Run prioritized non-suspect probing and sampleFarms concurrently so neither blocks the other.
    final sampled = <Endpoint>{}, heard = <ServerRecord>[], silentMegaIps = <String>{};
    final farmFuture = unsampledSuspects.isEmpty
        ? Future<int>.value(0)
        : sampleFarms(c, d, rows.values, run,
            early: early, askedEarly: askedEarly, asked: sampled, answers: heard, silentMegaIps: silentMegaIps);
    final nonSuspectFuture = nonSuspectRows.isEmpty
        ? Future<List<ServerRecord>>.value(const <ServerRecord>[])
        : probeListed(
            c.env,
            any,
            [for (final f in nonSuspectRows) _ep(f)],
            pass(),
            emptyEps: {for (final f in nonSuspectRows) if (f.players <= 0) _ep(f)},
          );

    final remainingNonSuspect = await nonSuspectFuture;
    await farmFuture;
    if (earlyWork != null) await earlyWork;
    if (run.cancelled?.call() ?? false) return MasterResult([...early, ...heard, ...remainingNonSuspect]);

    early.addAll(heard);
    // a port silent to the sample's A2S is asked again with the game's own query, unless that is A2S too
    final spoke = {for (final f in heard) _ep(f)};
    askedEarly.addAll([for (final e in sampled) if (d.family == 'goldsrc' || spoke.contains(e)) '$e']);

    // Apply farm verdicts learned by sampleFarms before probing remaining ports of suspect IPs.
    if (unsampledSuspects.isNotEmpty) {
      final postFakes = fakesOf(rows.values, mirrors: c.mirrors, farms: c.farms, gameKey: d.key, family: d.family);
      for (final f in rows.values) {
        if (c.bans?.isAllowed(f.host, f.port) == true) {
          postFakes.remove('${f.host}:${f.port}');
        }
      }
      final newlyFake = <String, FakeEntry>{};
      postFakes.forEach((k, v) {
        if (reportedFakes.add(k)) newlyFake[k] = v;
      });
      fakes.addAll(newlyFake);
      if (c.dropFakes && newlyFake.isNotEmpty) {
        for (final kv in rows.entries) {
          final gk = '${kv.value.host}:${kv.value.port}';
          if (newlyFake.containsKey(gk)) {
            droppedKeys.add(kv.key);
            droppedKeys.add(gk);
          }
        }
        rows.removeWhere((_, f) => newlyFake.containsKey('${f.host}:${f.port}'));
        c.fakeLog.addAll(newlyFake.values);
        c.onFakes?.call(fakeSource, newlyFake.length);
      }
    }
    if (run.cancelled?.call() ?? false) return MasterResult([...early, ...remainingNonSuspect]);

    // Probe remaining non-farm ports on suspect IPs (skipping already-sampled ports and 0/8 silent mega-IPs), prioritized.
    final remainingSuspectRows = <ServerRecord>[
      for (final f in suspectRows)
        if (rows.containsKey(_key(f)) &&
            !askedEarly.contains(_key(f)) &&
            !silentMegaIps.contains(f.host.toLowerCase()))
          f,
    ];
    prioritizeScanRows(remainingSuspectRows, ipCounts);
    final remainingSuspect = remainingSuspectRows.isEmpty
        ? const <ServerRecord>[]
        : await probeListed(
            c.env,
            any,
            [for (final f in remainingSuspectRows) _ep(f)],
            pass(),
            emptyEps: {for (final f in remainingSuspectRows) if (f.players <= 0) _ep(f)},
          );

    // a row asked early and judged fake on the whole list stays out when dropFakes is on
    final probed = [
      for (final f in early)
        if (!c.dropFakes || !fakes.containsKey('${f.host}:${f.port}')) f,
      ...remainingNonSuspect,
      ...remainingSuspect,
    ];
    if (run.cancelled?.call() ?? false) return MasterResult(probed);

    // Collect community master results without blocking 50-55 s on multi-filter MasterGate schedules.
    if (!commBg.done) {
      if (run.collect) {
        await commBg.future;
      } else {
        final tailWaitMs = filters.length <= 2 ? 3000 : 1000;
        final deadline = c.env.clock.nowMs() + tailWaitMs;
        while (!commBg.done && !(run.cancelled?.call() ?? false)) {
          final left = deadline - c.env.clock.nowMs();
          if (left <= 0) break;
          await c.env.clock.delay(left < 50 ? left : 50);
        }
        commBg.stopped = true;
      }
    }
    if (run.cancelled?.call() ?? false) return MasterResult(probed);
    final comm = commBg.done ? (await commBg.future).toSet() : Set<Endpoint>.of(commBg.collected);

    final have = {...rows.keys, ...droppedKeys, for (final f in rows.values) '${f.host}:${f.port}'};
    var more = [for (final e in comm) if (!have.contains(e.toString())) e];
    final appMatch = RegExp(r'valve:appid=(\d+)').firstMatch(d.onlineSource);
    final wantApp = appMatch == null ? 0 : (int.tryParse(appMatch.group(1)!) ?? 0);
    final hasNonApp = _valveParts(d.onlineSource).any((p) => !sourceArg(p).startsWith('appid='));
    if (more.length > steamSampleSize && wantApp > 0) {
      final (answered, match, _) = await steamSample(c, d, wantApp, more, pass());
      if (answered >= 5 && match == 0) {
        c.onDiscardTargets?.call(more);
        more = [];
      }
    }
    if (more.isNotEmpty) {
      final found = await probeListed(c.env, d, more, pass());
      final answeredAt = {for (final f in found) _key(f)};
      found.addAll(await altPortsProbe(
          c, d, [for (final e in more) if (!answeredAt.contains(e.toString()) && !have.contains(e.toString())) e], pass()));
      for (final f in found) {
        if (wantApp != 0 && !_appOf(c.env.catalog, d, wantApp, f) && !(hasNonApp && f.appId == 0 && listKeeps(c.env.catalog, d, f))) continue;
        if (c.dropFakes && c.bans?.isAllowed(f.host, f.port) != true) {
          final banReason = c.bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId);
          final listReason = banReason ?? c.blacklists.whyRecord(f.appId, f);
          if (listReason != null) {
            c.fakeLog.add(FakeEntry(fakeItemOf(f, family: d.family), listReason));
            c.onFakeRows?.call(<ServerRecord>[f]);
            continue;
          }
        }
        if (!have.contains('${f.host}:${f.port}') && !rows.containsKey(_key(f))) {
          rows[_key(f)] = f;
          probed.add(f);
        }
      }
    }
    final byAddr = <String, ServerRecord>{};
    for (final f in probed) {
      byAddr.putIfAbsent(_key(f), () => f);
    }
    final res = <String, ServerRecord>{};
    for (final kv in rows.entries) {
      final f = kv.value;
      final p = byAddr[kv.key];
      final r = p == null ? f : p.copyWith(port: f.port, queryPort: f.queryPort, name: p.name.isNotEmpty ? p.name : f.name, game: d.name);
      final g = '${r.host}:${r.port}';
      final o = res[g];
      if (o == null || (o.pingMs <= 0 && r.pingMs > 0)) res[g] = r;
    }
    return MasterResult(res.values.toList());
  } finally {
    commBg.stopped = true;
    if (earlyWork != null) await earlyWork;
  }
}

/// Tier 2: fetches the static CDN snapshot `<feedUrl>/<gameKey>.json.gz` and runs it through [_finishSteamRows].
/// Returns null if the feed is invalid, unreachable, stale, or empty (caller falls back to community 0x31 masters).
Future<MasterResult?> _staticFeed(MasterContext c, GameDef d, List<String> filters, MasterRun run) async {
  final reader = c.feed ?? StaticFeed(c.env);
  final norm = normalizeFeedUrl(c.feedUrl, allowLocal: reader.allowLocal);
  if (norm == null) return null;
  final host = Uri.tryParse(norm)?.host ?? 'feed';
  final cacheKey = 'feed:$host:${d.key}';
  if (c.cache.isOff(cacheKey)) return null;
  final got = await c.cache.get<List<ServerRecord>?>(
    cacheKey,
    () => reader.fetch(norm, d, cancelled: run.cancelled),
    (x) => x != null && x.isNotEmpty,
  );
  if (run.cancelled?.call() ?? false) return const MasterResult([]);
  if (got == null || got.isEmpty) {
    return null;
  }
  final rows = <String, ServerRecord>{};
  for (final f in got) {
    if (!targetOk(f.host, f.port) || (f.queryPort > 0 && !targetOk(f.host, f.queryPort))) continue;
    final named = f.game == d.name ? f : f.copyWith(game: d.name);
    rows.putIfAbsent(_key(named), () => named);
  }
  if (rows.isEmpty) {
    return null;
  }
  c.feedUsed = true;
  // Start community master query in the background only after feed fetch succeeded so offline fallback queries once.
  final commBg = !run.collect ? _CommBg(c, filters, run.cancelled) : null;
  final p = run.progress;
  final asked = <int>[], answered = <int>[];
  ProbeProgress? slot() {
    if (p == null) return null;
    final i = asked.length;
    asked.add(0);
    answered.add(0);
    return (a, n) {
      asked[i] = a;
      answered[i] = n;
      p(asked.fold(0, (x, y) => x + y), answered.fold(0, (x, y) => x + y));
    };
  }

  MasterRun pass() => p == null ? run : MasterRun(collect: run.collect, limit: run.limit, listed: run.listed, found: run.found, progress: slot(), cancelled: run.cancelled);
  final perIp = <String, int>{};
  for (final f in rows.values) {
    final h = f.host.toLowerCase();
    perIp[h] = (perIp[h] ?? 0) + 1;
  }
  return _finishSteamRows(c, d, filters, rows, <ServerRecord>[], <String>{}, commBg, run, pass,
      fakeSource: 'Steam', perIp: perIp);
}

/// Rule 11a: each master list goes to the queries as it arrives (05 L0); one pass at a time, each takes every new address that
/// came in meanwhile, an address listed twice is asked once. The joined list and the answers.
Future<(List<Endpoint>, List<ServerRecord>)> _streamed(MasterContext c, GameDef d, List<String> filters, MasterRun run) async {
  final set = TargetSet();
  final pending = <Endpoint>[];
  final rows = <ServerRecord>[];
  var done = false, taken = 0;
  Completer<void>? wake;
  void poke() {
    final w = wake;
    wake = null;
    w?.complete();
  }

  final listing = valveCommunityAll(
    c,
    filters,
    cancelled: run.cancelled,
    onList: (l) {
      if (run.cancelled?.call() ?? false) return;
      final fresh = set.add(l).take(run.limit - taken).toList();
      if (fresh.isEmpty) return;
      taken += fresh.length;
      run.listed?.call(pendingRows(d, fresh));
      pending.addAll(fresh);
      poke();
    },
  );
  unawaited(listing.then((_) {}, onError: (Object _) {}).whenComplete(() {
    done = true;
    poke();
  }));
  var asked = 0, answered = 0;
  final p = run.progress;
  while (!(run.cancelled?.call() ?? false)) {
    if (pending.isEmpty) {
      if (done) break;
      await (wake = Completer<void>()).future;
      continue;
    }
    final batch = List.of(pending);
    pending.clear();
    final a0 = asked, n0 = answered;
    final got = await probeListed(c.env, d, batch,
        MasterRun(limit: run.limit, found: run.found, cancelled: run.cancelled, progress: p == null ? null : (a, n) => p(a0 + a, n0 + n)));
    asked += batch.length;
    answered += got.length;
    rows.addAll(got);
  }
  if (run.cancelled?.call() ?? false) return (const <Endpoint>[], rows);
  return (await listing, rows);
}

/// Rules 10 and 11: the Steam list of a valve source.
/// 3-tier priority: (1) own Steam Web API key, (2) static CDN feed URL, (3) community 0x31 masters.
Future<MasterResult> valveMaster(MasterContext c, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final parts = _valveParts(source);
  final filters = valveFilters(source);
  int? appid;
  final appFilters = <String>[];
  final nonAppFilters = <String>[];
  for (final p in parts) {
    final arg = sourceArg(p);
    final parsed = arg.startsWith('appid=') ? int.tryParse(arg.substring(6)) : null;
    if (parsed != null) {
      appid ??= parsed;
      appFilters.addAll(_singleValveFilters(p));
    } else {
      nonAppFilters.addAll(_singleValveFilters(p));
    }
  }
  final fromService = apiFiltersOf(d, source).any((af) => c.prefilledRows?.containsKey('api:$af') ?? false);
  if (c.steamKey.isNotEmpty || fromService) {
    final api = await _webApi(c, d, source, filters, run);
    if (api != null || (run.cancelled?.call() ?? false)) return api ?? const MasterResult([]);
  } else if (c.feedUrl.isNotEmpty) {
    final feed = await _staticFeed(c, d, filters, run);
    if (feed != null || (run.cancelled?.call() ?? false)) return feed ?? const MasterResult([]);
  }
  final streamed = appid == null && !run.collect ? await _streamed(c, d, filters, run) : null;
  if (run.cancelled?.call() ?? false) return MasterResult(streamed?.$2 ?? const []);
  final dirFilters = appid == null ? const <String>[] : <String>{...nonAppFilters, ...appDirFilters(d, appid)}.toList();
  final mainFilters = appid == null ? filters : appFilters;
  final both = await Future.wait([
    if (streamed != null) Future.value(streamed.$1) else valveCommunityAll(c, mainFilters, cancelled: run.cancelled),
    dirFilters.isEmpty ? Future.value(<Endpoint>[]) : valveCommunityAll(c, dirFilters, cancelled: run.cancelled),
  ]);
  if (run.cancelled?.call() ?? false) return MasterResult(streamed?.$2 ?? const []);
  var list = both[0];
  final dirs = both[1];
  List<ServerRecord>? whole = streamed?.$2;
  var incomplete = false;
  String emptyNote() => c.steamKey.isEmpty && appid != null
      ? 'No servers listed for ${d.name} without a Steam Web API key. Add a free key in Settings > Master Servers > Steam (all games).'
      : 'No servers listed for ${d.name}.';
  if (appid != null && list.isNotEmpty) {
    final (answered, match, got) = await steamSample(c, d, appid, list, run);
    if (run.cancelled?.call() ?? false) return MasterResult(whole ?? const []);
    if (list.length <= steamSampleSize && d.family == 'goldsrc' && dirs.every(list.contains)) {
      final asked = targets(list).take(run.limit).toSet();
      whole = [for (final f in got) if (listKeeps(c.env.catalog, d, f) && asked.contains(Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port))) f];
    }
    // 03 rule 10c: with a folder list, an app list of mostly other apps is the master's general list, so the folder list stands alone
    if (answered >= 5 && (match == 0 || (dirs.isNotEmpty && match * 5 < answered))) {
      final keepDirs = {for (final e in dirs) '${e.host.toLowerCase()}:${e.port}'};
      final discarded = [for (final e in list) if (!keepDirs.contains('${e.host.toLowerCase()}:${e.port}')) e];
      if (discarded.isNotEmpty) c.onDiscardTargets?.call(discarded);
      if (dirs.isEmpty) return MasterResult([], emptyNote());
      list = [];
      whole = null;
    } else {
      incomplete = answered >= 5 && match * 5 < answered;
    }
  }
  if (dirs.isNotEmpty) list = {...list, ...dirs}.toList();
  if (list.isEmpty) return MasterResult([], c.heard ? emptyNote() : 'The Valve master server did not answer. Try again.');
  if (whole == null) run.listed?.call(pendingRows(d, targets(list).take(run.limit)));
  var rows = whole ?? await probeListed(c.env, d, list, run);
  final answeredAt = {for (final f in rows) _key(f)};
  rows.addAll(await altPortsProbe(c, d, [for (final e in list) if (!answeredAt.contains(e.toString())) e], run));
  final one = <String, ServerRecord>{};
  for (final f in rows) {
    one.putIfAbsent('${f.host}:${f.port}', () => f);
  }
  rows = one.values.toList();
  if (appid != null) {
    rows = [for (final f in rows) if (_appOf(c.env.catalog, d, appid, f) || (nonAppFilters.isNotEmpty && f.appId == 0)) f];
  }
  if (c.dropFakes) {
    String? blocked(ServerRecord f) {
      if (c.bans?.isAllowed(f.host, f.port) == true) return null;
      return c.bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId) ?? c.blacklists.whyRecord(f.appId, f);
    }

    final dropped = [for (final f in rows) if (blocked(f) != null) f];
    final listed = [for (final f in dropped) FakeEntry(fakeItemOf(f, family: d.family), blocked(f)!)];
    if (listed.isNotEmpty) {
      c.fakeLog.addAll(listed);
      c.onFakeRows?.call(dropped);
      rows = [for (final f in rows) if (blocked(f) == null) f];
    }
  }
  if (rows.isEmpty) {
    return MasterResult(rows, incomplete ? emptyNote() : 'The master server listed servers but none answered.');
  }
  return MasterResult(rows, incomplete ? 'Only ${rows.length} servers listed for ${d.name}.' : '');
}
