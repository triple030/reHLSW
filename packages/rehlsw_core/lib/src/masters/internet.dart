/// The Internet list of one game (03-masters): every source kind of the catalog to its master reader, then the listed servers asked.
library;

import 'dart:async';
import 'dart:convert';

import '../catalog/catalog.dart';
import '../common/debug_log.dart';
import '../common/plain_failure.dart';
import '../common/text.dart';
import '../catalog/game_def.dart';
import '../filter/ban_list.dart';
import '../filter/fake_rules.dart';
import '../filter/observer.dart' show Seen;
import '../query/bulk.dart';
import '../query/family.dart';
import '../query/follow_ups.dart';
import '../query/gate.dart';
import '../query/goldsrc.dart' show A2sChallengeCache;
import '../query/list_filter.dart';
import '../query/queries.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'gamespy2_masters.dart';
import 'https_live.dart';
import 'https_masters.dart';
import 'lists.dart';
import 'master_cache.dart';
import 'old_masters.dart';
import 'slots.dart';
import 'static_feed.dart';
import 'steam_api.dart';
import 'quake_masters.dart';
import 'source_book.dart';
import 'tcp_masters.dart';
import 'template_master.dart';
import 'udp_master.dart';
import 'valve_master.dart';

export 'source_book.dart';

/// What one Internet list of a game gives.
class InternetResult {
  InternetResult(
    this.rows, {
    this.note = '',
    this.leftOut = 0,
    this.fakeLog = const [],
    this.sources = const [],
    this.later,
    this.steamPlayers = const {},
    this.playerSnaps = const [],
    this.feedUsed = false,
    this.unprobedKeys = const {},
    this.incomplete = false,
  });

  /// 02 rule 11: the follow ups of the pass, started when it ended: [rows] with their results, same order; null = none.
  /// The pass does not wait for them (the list settles and the scan ends first).
  final Future<List<ServerRecord>>? later;

  /// Steam Web API player counts per "host:port" before direct probing (empty for non-Steam scans).
  final Map<String, int> steamPlayers;

  /// `A2S_PLAYER` snapshots collected while [later] runs (populated once [later] resolves; 0 extra packets for P5/P6).
  final List<Seen> playerSnaps;

  /// Each source of the scan with its count and provider (03 rule 65).
  final List<SourceSeen> sources;

  /// Answers kept for the game (rows the list rules judge as fake are still in; the window judges them).
  final List<ServerRecord> rows;
  final String note;

  /// Fakes left out before (Steam rows, curated lists): count only.
  final int leftOut;
  final List<FakeEntry> fakeLog;

  /// True when the static CDN feed delivered the list (false on Steam Web API or community master fallback).
  final bool feedUsed;

  /// Lowercased `host:port` keys of mega-feed rows intentionally skipped during the initial probe pass.
  final Set<String> unprobedKeys;

  /// True when a fallback master source was skipped or failed without cached endpoints (partial list).
  final bool incomplete;
}

/// The source kinds [internetList] reads.
const Set<String> internetKinds = {
  'won2', 'dpmaster', 'dp', 'qwm', 'q2m', 'd3m', 'odamexm', 'zanm', 'cubem', 'ottd', 'valve', 'steam', 'gs1', 'gsm', '333', 'ut2k4', //
  'mta', 'mta05', 'nwnm', 'plutonium', 'openra', 'xash', 'tpl', 'pws', 'avp2m', 'w3d', 't2m', 'crymp', 'ddnet', 'openmp', 'gs2',
  'soldat', 'quakeone', 'swat4', 'bflist', 'iw4x', 'wardogs', 'ss14', 'luanti', 'openrct2',
};

/// True when the game has an online source this core reads.
bool hasInternetSource(GameDef d) => d.onlineSource.split(';').any((p) => internetKinds.contains(p.split(':').first.trim()));

/// 03 rule 63a: the same with the user's own slot counted: a game without a built-in source that the scans ask from
/// its own master entries has an Internet list too.
bool hasScanSource(Catalog c, GameDef d) => hasInternetSource(d) || hasInternetSource(d.copyWith(onlineSource: scanSource(c, d)));

/// The parts of a source: split at ";", a "gsm:" part takes the rest of the text (rule 1).
List<String> sourceParts(String source) => splitSource(source);

/// The Internet list of [d]: each part of its source asked at once, rows joined by address, kept by the list rules and named after the game.
/// [status] gets short texts while it runs ("Asking master.example.org"); [progress] the servers asked and answered.
/// [off]: sources the user switched off for this game (setting lists.off.GAME): not asked.
Future<InternetResult> internetList(QueryEnv env, GameDef d,
    {MasterCache? cache,
    Blacklists? blacklists,
    String steamKey = '',
    String feedUrl = defaultSteamFeedUrl,
    StaticFeed? feed,
    Set<String> feedGames = const {},
    bool allowJson333Fallback = true,
    int json333FallbackCooldownMs = 0,
    void Function(String)? status,
    ProbeProgress? progress,
    void Function(int target)? probeTarget,
    SourcesSink? sources,
    Set<String> off = const {},
    bool Function(String host)? probeHost,
    bool Function()? cancelled,
    DateTime Function()? wallNow}) {
  return InternetLists(
    env,
    cache: cache,
    blacklists: blacklists,
    steamKey: steamKey,
    feedUrl: feedUrl,
    feed: feed,
    feedGames: feedGames,
    allowJson333Fallback: allowJson333Fallback,
    json333FallbackCooldownMs: json333FallbackCooldownMs,
    wallNow: wallNow,
  )
      .list(d,
          status: status,
          progress: progress,
          probeTarget: probeTarget,
          sources: sources,
          off: off,
          probeHost: probeHost,
          cancelled: cancelled);
}

/// The switched off sources of a game from its setting text (names split by commas, 50 at most).
Set<String> sourcesOff(String setting) => {for (final x in setting.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).take(50)) x};

class InternetLists {
  InternetLists(
    this.env, {
    MasterCache? cache,
    this.blacklists,
    this.bans,
    this.dropFakes = true,
    this.steamKey = '',
    this.steam,
    this.feedUrl = defaultSteamFeedUrl,
    this.feed,
    this.feedGames = const {},
    this.allowJson333Fallback = true,
    this.json333FallbackCooldownMs = 0,
    DateTime Function()? wallNow,
  })  : cache = cache ?? MasterCache(env.clock),
        wallNow = wallNow ?? (() => DateTime.now().toUtc());
  final SteamApi? steam;
  final StaticFeed? feed;
  final Set<String> feedGames;

  /// Whether GameSpy TCP scans may fall back to the 333networks HTTPS JSON API when TCP 28900 fails.
  final bool allowJson333Fallback;

  /// Optional per-gamename cooldown in ms on the 333networks JSON fallback (0 = no cooldown).
  final int json333FallbackCooldownMs;

  /// The wall clock used for follow-up timestamps.
  final DateTime Function() wallNow;
  final QueryEnv env;
  final MasterCache cache;
  final Blacklists? blacklists;
  final BanList? bans;
  final bool dropFakes;
  final String steamKey;
  final String feedUrl;
  int _scanGen = 0;
  Catalog get catalog => env.catalog;

  /// [listed] and [found] stream the rows (05 L0): the source lists as they arrive, then each answer, kept by the list rules
  /// and named after the game; the result stays the whole truth.
  Future<InternetResult> list(GameDef game,
      {void Function(String)? status,
      ProbeProgress? progress,
      void Function(int target)? probeTarget,
      Set<String> off = const {},
      ListSink? listed,
      RowSink? found,
      SourcesSink? sources,
      bool Function(String host)? probeHost,
      bool Function()? cancelled,
      bool runFollowUps = true}) async {
    final gen = ++_scanGen;
    // 03 rule 63a: a game without a built-in source is scanned from the source its own slot gives
    final source = scanSource(catalog, game);
    final ownSlot = source != game.onlineSource;
    final d = ownSlot ? game.copyWith(onlineSource: source) : game;
    final book = SourceBook(
      off,
      onChange: sources == null
          ? null
          : (s) {
              if (!(cancelled?.call() ?? false)) sources(s);
            },
    );
    final ListSink? toList = listed == null ? null : (rows) => listed([for (final f in rows) f.game == d.name ? f : f.copyWith(game: d.name)]);
    // the answered servers (the follow ups of 02 rule 11 ask only these)
    final answeredKeys = <String>{};
    final keptByRow = Set<ServerRecord>.identity();
    final droppedByRow = Set<ServerRecord>.identity();
    final farmMode = !isDoomList(d.name);
    List<String> keysOf(ServerRecord f) {
      if (f.invite.isNotEmpty) return <String>[f.invite];
      final h = f.host.toLowerCase();
      if (f.queryPort > 0 && f.queryPort != f.port) {
        return <String>['$h:${f.port}', '$h:${f.queryPort}'];
      }
      return <String>['$h:${f.port}'];
    }

    void judgeLiveRows(List<ServerRecord> rows, List<FakeItem> items) {
      if (rows.isEmpty) return;
      final why = judgeFakes(items, mirrors: env.mirrors, farm: farmMode, persistFarms: false, gameKey: d.key);
      final fakeGroups = <List<String>>[];
      for (var i = 0; i < rows.length; i++) {
        final f = rows[i];
        if (bans?.isAllowed(f.host, f.port) == true) continue;
        final isFake = why[i] != null ||
            bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId) != null ||
            blacklists?.whyRecord(f.appId, f) != null;
        if (isFake) {
          fakeGroups.add(keysOf(f));
        }
      }
      if (fakeGroups.isNotEmpty) {
        book.noteFakeKeys(fakeGroups);
      }
    }

    final RowSink toRow = (f) {
      if (answeredKeys.length < 200000) answeredKeys.add('${f.host.toLowerCase()}:${f.port}');
      final keeps = listKeeps(catalog, d, f);
      if (keeps) {
        if (keptByRow.length < 200000) keptByRow.add(f);
        if (found != null) {
          found(f.game == d.name ? f : f.copyWith(game: d.name));
        }
        if (bans?.isAllowed(f.host, f.port) != true) {
          final singleFake = bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId) != null ||
              blacklists?.whyRecord(f.appId, f) != null ||
              judgeSingleFake(fakeItemOf(f, family: d.family), mirrors: env.mirrors) != null;
          if (singleFake) {
            book.noteFakeKeys(<List<String>>[keysOf(f)]);
          }
        }
      } else if (droppedByRow.length < 200000) {
        droppedByRow.add(f);
      }
    };
    final scan = _ScanCache(cache, book, env.masters, d.key, cancelled: cancelled);
    final rawParts = sourceParts(d.onlineSource);
    if (rawParts.isEmpty) return InternetResult(const [], note: 'There is no online master server for this game yet (LAN only).');
    // Collapse multiple valve: parts of one game into one combined valve: pass so static feed, Web API,
    // probes, SourceBook counts, and fakeLog run once per game scan.
    final valveParts = <String>[];
    final parts = <String>[];
    var valveAt = -1;
    for (final p in rawParts) {
      final ci = p.indexOf(':');
      final k = ci < 0 ? p : p.substring(0, ci);
      if (k == 'valve') {
        valveParts.add(p);
        if (valveAt < 0) {
          valveAt = parts.length;
          parts.add(p);
        }
      } else {
        parts.add(p);
      }
    }
    if (valveParts.length > 1) {
      parts[valveAt] = valveParts.join(';');
    }
    final normFeed = normalizeFeedUrl(feedUrl, allowLocal: feed?.allowLocal ?? false) ?? '';
    if (valveParts.isEmpty &&
        d.key != 'wardogs' &&
        !_isHttpsJsonSource(parts) &&
        normFeed.isNotEmpty &&
        feedGames.contains(d.key.toLowerCase()) &&
        !_hasUserMasterOverride(catalog, d, ownSlot, parts)) {
      final feedHost = Uri.tryParse(normFeed)?.host ?? '';
      if (book.isOff('reHLSW Master') || (feedHost.isNotEmpty && book.isOff(feedHost))) {
        book.note('reHLSW Master', 0, 'off');
      } else {
        var feedAsked = 0;
        final feedRun = MasterRun(
          progress: (a, n) {
            feedAsked = a;
            progress?.call(a, n);
          },
          listed: toList,
          found: toRow,
          cancelled: cancelled,
        );
        final feedRes = await _nonSteamStaticFeed(
          d,
          normFeed,
          status,
          feedRun,
          scan,
          keptByRow: keptByRow,
          probeHost: probeHost,
        );
        if (feedRes != null) {
          final feedUnprobed = feedRes.unprobedKeys;
          final kept = [
            for (final f in feedRes.rows)
              if (keptByRow.contains(f) || (!droppedByRow.contains(f) && listKeeps(catalog, d, f)))
                f.game == d.name ? f : f.copyWith(game: d.name)
          ];
          final stopped = cancelled?.call() ?? false;
          final snaps = <Seen>[];
          if (!stopped && kept.isNotEmpty) {
            judgeLiveRows(kept, [for (final f in kept) fakeItemOf(f, family: d.family)]);
          }
          scan.closed = true;
          if (DebugLog.enabled) {
            final srcSummary = [for (final s in book.finalList) '${s.name}:${s.count}(${s.provider})'].join(',');
            final listedCount = book.listedCount > feedRes.rows.length ? book.listedCount : feedRes.rows.length;
            final summaryAnswered = answeredKeys.isNotEmpty ? answeredKeys.length : (d.family.isEmpty ? kept.length : 0);
            DebugLog.log(
              'master',
              'summary game=${d.key} sources=[$srcSummary] listed=$listedCount answered=$summaryAnswered kept=${kept.length} leftOut=${feedRes.leftOut} feedUsed=${feedRes.feedUsed}',
            );
          }
          return InternetResult(
            kept,
            later: (stopped || !runFollowUps) ? null : _followUps(d, kept, answeredKeys, feedAsked, snaps, gen, cancelled),
            note: stopped ? '' : (kept.isEmpty ? feedRes.note : ''),
            leftOut: feedRes.leftOut,
            fakeLog: feedRes.fakeLog,
            sources: book.finalList,
            playerSnaps: snaps,
            feedUsed: feedRes.feedUsed,
            unprobedKeys: feedUnprobed,
          );
        }
      }
    }
    final asked = List<int>.filled(parts.length, 0), answered = List<int>.filled(parts.length, 0);
    final carrierTargets = List<int>.filled(parts.length, 0);
    ProbeProgress per(int i) => (a, n) {
          asked[i] = a;
          answered[i] = n;
          progress?.call(asked.fold(0, (x, y) => x + y), answered.fold(0, (x, y) => x + y));
        };
    void Function(int) targetOf(int i) => (count) {
          carrierTargets[i] = count;
          final total = carrierTargets.fold(0, (x, y) => x + y);
          if (total > 0 && !(cancelled?.call() ?? false)) {
            probeTarget?.call(total);
            status?.call('Asking ${counted(total, 'server')}');
          }
        };
    void noteCarrierAnswer(ServerRecord f) {
      if (answeredKeys.length < 200000) {
        answeredKeys.add('${f.host.toLowerCase()}:${f.port}');
      }
    }

    final results = await Future.wait([
      for (var i = 0; i < parts.length; i++)
        _part(
          parts.length == 1 && parts[i] == d.onlineSource ? d : d.copyWith(onlineSource: parts[i]),
          status,
          MasterRun(progress: per(i), listed: toList, found: toRow, cancelled: cancelled),
          scan,
          ownSlot: ownSlot,
          probeHost: probeHost,
          onCarrierTarget: targetOf(i),
          onCarrierAnswer: noteCarrierAnswer,
        ).catchError((Object e) => InternetResult(const [], note: plainFailure(e))),
    ]);
    final seen = <String>{};
    final rows = <ServerRecord>[];
    for (final r in results) {
      for (final f in r.rows) {
        // rule 23a: an invite only row has no address, its invite code is its key
        if (seen.add(f.invite.isNotEmpty ? f.invite : '${f.host.toLowerCase()}:${f.port}')) rows.add(f);
      }
    }
    final unprobedKeys = <String>{for (final r in results) ...r.unprobedKeys};
    bool isBareUnprobed(ServerRecord f) =>
        unprobedKeys.isNotEmpty &&
        f.invite.isEmpty &&
        f.name.isEmpty &&
        f.folder.isEmpty &&
        f.appId == 0 &&
        f.raw == null &&
        unprobedKeys.contains('${f.host.toLowerCase()}:${f.port}');
    final kept = [
      for (final f in rows)
        if (keptByRow.contains(f) || isBareUnprobed(f) || (!droppedByRow.contains(f) && listKeeps(catalog, d, f)))
          f.game == d.name ? f : f.copyWith(game: d.name)
    ];
    final keptKeys = <String>{
      for (final f in kept)
        if (f.invite.isEmpty) '${f.host.toLowerCase()}:${f.port}',
    };
    final dedupFakes = <String, FakeEntry>{};
    var unloggedLeftOut = 0;
    for (final r in results) {
      if (r.fakeLog.isEmpty) {
        unloggedLeftOut += r.leftOut;
        continue;
      }
      for (final entry in r.fakeLog) {
        final key = '${entry.item.host.toLowerCase()}:${entry.item.port}';
        if (keptKeys.contains(key)) continue;
        dedupFakes.putIfAbsent(key, () => entry);
      }
      if (r.leftOut > r.fakeLog.length) {
        unloggedLeftOut += r.leftOut - r.fakeLog.length;
      }
    }
    final fakeLog = dedupFakes.values.toList();
    final leftOut = fakeLog.length + unloggedLeftOut;
    final steamPlayers = <String, int>{for (final r in results) ...r.steamPlayers};
    final feedUsed = results.any((r) => r.feedUsed);
    final snaps = <Seen>[];
    final stopped = cancelled?.call() ?? false;
    if (!stopped && kept.isNotEmpty) {
      judgeLiveRows(kept, [for (final f in kept) fakeItemOf(f, family: d.family)]);
    }
    scan.closed = true;
    if (DebugLog.enabled) {
      final srcSummary = [for (final s in book.finalList) '${s.name}:${s.count}(${s.provider})'].join(',');
      final listedCount = book.listedCount > rows.length ? book.listedCount : rows.length;
      final summaryAnswered = answeredKeys.isNotEmpty ? answeredKeys.length : (d.family.isEmpty ? kept.length : 0);
      DebugLog.log(
        'master',
        'summary game=${d.key} sources=[$srcSummary] listed=$listedCount answered=$summaryAnswered kept=${kept.length} leftOut=$leftOut feedUsed=$feedUsed',
      );
    }
    return InternetResult(kept,
        later: (stopped || !runFollowUps)
            ? null
            : _followUps(d, kept, answeredKeys, asked.fold(0, (x, y) => x + y), snaps, gen, cancelled),
        note: stopped ? '' : (kept.isEmpty ? results.map((r) => r.note).where((n) => n.isNotEmpty).toSet().join(' ') : ''),
        leftOut: leftOut,
        fakeLog: fakeLog,
        sources: book.finalList,
        steamPlayers: steamPlayers,
        playerSnaps: snaps,
        feedUsed: feedUsed,
        unprobedKeys: unprobedKeys,
        incomplete: results.any((r) => r.incomplete));
  }

  static bool _isHttpsJsonSource(List<String> parts) => parts.any((p) {
        final ci = p.indexOf(':');
        final kind = (ci < 0 ? p : p.substring(0, ci)).trim();
        return kind == 'ddnet' || kind == 'openmp';
      });

  static bool _hasUserMasterOverride(Catalog catalog, GameDef d, bool ownSlot, List<String> parts) {
    if (ownSlot) return true;
    for (final p in parts) {
      final ci = p.indexOf(':');
      final kind = ci < 0 ? p : p.substring(0, ci);
      final slot = scanSlot(kind, d.key);
      if (slot != null && userSlotEntries(catalog, slot).isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  Future<InternetResult?> _nonSteamStaticFeed(
    GameDef d,
    String normFeed,
    void Function(String)? status,
    MasterRun run,
    _ScanCache scan, {
    required Set<ServerRecord> keptByRow,
    bool Function(String host)? probeHost,
  }) async {
    final reader = feed ?? StaticFeed(env, wallNow: wallNow);
    final feedHost = Uri.tryParse(normFeed)?.host ?? '';
    status?.call('Asking reHLSW Master');
    final List<ServerRecord>? got;
    try {
      got = await scan.get<List<ServerRecord>?>(
        'nfeed:$feedHost:${d.key}',
        () => reader.fetch(normFeed, d, cancelled: run.cancelled),
        (x) => x != null && x.isNotEmpty,
      );
    } on Object {
      if (run.cancelled?.call() ?? false) return InternetResult(const []);
      return null;
    }
    if (run.cancelled?.call() ?? false) return InternetResult(const []);
    if (got == null || got.isEmpty) return null;

    final cleanRows = <ServerRecord>[];
    final seen = <String>{};
    final fakeLog = <FakeEntry>[];
    for (final rawRow in got) {
      final f = rawRow.game == d.name ? rawRow : rawRow.copyWith(game: d.name);
      if (!targetOk(f.host, f.port) || (f.queryPort > 0 && !targetOk(f.host, f.queryPort))) continue;
      final qp = f.queryPort > 0 ? f.queryPort : f.port;
      if (!seen.add('${f.host.toLowerCase()}:$qp')) continue;
      if (dropFakes && bans?.isAllowed(f.host, f.port) != true) {
        final why = bans?.why(f.host, f.port, game: d.key, gamedir: f.folder, appId: f.appId) ??
            blacklists?.whyRecord(f.appId, f);
        if (why != null) {
          fakeLog.add(FakeEntry(fakeItemOf(f, family: d.family), why));
          continue;
        }
      }
      cleanRows.add(f);
    }
    if (fakeLog.isNotEmpty) {
      scan.book.addFakes('reHLSW Master', fakeLog.length);
    }
    if (run.cancelled?.call() ?? false) return InternetResult(const []);
    if (cleanRows.isEmpty) {
      return InternetResult(const [], leftOut: fakeLog.length, fakeLog: fakeLog, feedUsed: true);
    }

    run.listed?.call(cleanRows);
    final List<ServerRecord> toProbe;
    final Set<String> unprobedKeys;
    if (probeHost == null) {
      toProbe = cleanRows;
      unprobedKeys = const <String>{};
    } else {
      toProbe = <ServerRecord>[];
      unprobedKeys = <String>{};
      for (final f in cleanRows) {
        if (probeHost(f.host)) {
          toProbe.add(f);
        } else {
          unprobedKeys.add('${f.host.toLowerCase()}:${f.port}');
        }
      }
    }
    status?.call('Asking ${counted(toProbe.length, 'server')}');

    final snapByQuery = <String, ServerRecord>{};
    for (final f in cleanRows) {
      final qp = f.queryPort > 0 ? f.queryPort : f.port;
      snapByQuery['${f.host.toLowerCase()}:$qp'] = f;
    }
    ServerRecord alignPorts(ServerRecord live) {
      final lqp = live.queryPort > 0 ? live.queryPort : live.port;
      final snap = snapByQuery['${live.host.toLowerCase()}:$lqp'] ?? snapByQuery['${live.host.toLowerCase()}:${live.port}'];
      if (snap == null) return live;
      final wantPort = snap.port;
      final wantQPort = snap.queryPort > 0 ? snap.queryPort : (live.queryPort != wantPort ? live.queryPort : 0);
      var out = (live.port == wantPort && live.queryPort == wantQPort)
          ? live
          : live.copyWith(port: wantPort, queryPort: wantQPort);
      final snapExtra = snap.extraBots.clamp(0, snap.bots);
      if (snapExtra > 0 && out.extraBots == 0 && !out.playersExcludeBots && out.players > 0) {
        final snapMap = snap.map.trim().toLowerCase();
        final liveMap = out.map.trim().toLowerCase();
        final mapMatches = snapMap.isEmpty || liveMap.isEmpty || snapMap == liveMap;
        final snapTotal = snap.playersExcludeBots
            ? snap.players + snap.bots
            : (snap.players >= snap.bots ? snap.players : snap.bots);
        final snapBots = snap.bots.clamp(0, snapTotal);
        final targetBots = out.bots > snapBots ? out.bots : snapBots;
        final occupancyOk = out.players >= targetBots && !(snapTotal > targetBots && out.players * 2 < snapTotal);
        if (mapMatches && out.bots <= snapBots && occupancyOk) {
          final carry = (targetBots - out.bots).clamp(0, snapExtra);
          if (carry > 0) {
            out = out.copyWith(
              bots: (out.bots + carry).clamp(0, out.players),
              extraBots: carry,
              botsByServer: out.botsByServer || carry > 0,
            );
          }
        }
      }
      return out;
    }

    final liveByQuery = <String, ServerRecord>{};
    final liveByGame = <String, ServerRecord>{};
    final probed = (d.family.isEmpty || toProbe.isEmpty)
        ? const <ServerRecord>[]
        : await probeListed(
            env,
            d,
            [for (final f in toProbe) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port)],
            MasterRun(
              collect: run.collect,
              limit: run.limit,
              progress: run.progress,
              cancelled: run.cancelled,
              found: (f) {
                final aligned = alignPorts(f);
                final lqp = aligned.queryPort > 0 ? aligned.queryPort : aligned.port;
                liveByQuery['${aligned.host.toLowerCase()}:$lqp'] = aligned;
                liveByGame['${aligned.host.toLowerCase()}:${aligned.port}'] = aligned;
                run.found?.call(aligned);
              },
            ),
            emptyEps: {for (final f in toProbe) if (f.players <= 0) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port)},
          );
    if (run.cancelled?.call() ?? false) return InternetResult(const []);

    for (final f in probed) {
      final aligned = alignPorts(f);
      final lqp = aligned.queryPort > 0 ? aligned.queryPort : aligned.port;
      liveByQuery.putIfAbsent('${aligned.host.toLowerCase()}:$lqp', () => aligned);
      liveByGame.putIfAbsent('${aligned.host.toLowerCase()}:${aligned.port}', () => aligned);
    }

    final merged = <ServerRecord>[];
    for (final snap in cleanRows) {
      final qp = snap.queryPort > 0 ? snap.queryPort : snap.port;
      final live = liveByQuery['${snap.host.toLowerCase()}:$qp'] ?? liveByGame['${snap.host.toLowerCase()}:${snap.port}'];
      if (live != null) {
        merged.add(live);
      } else {
        if ((d.family == 'nq' || d.family == 'q3') && snap.raw != null) {
          final best = catalog.byRules(snap.raw);
          if (best == null || best.key == d.key) {
            if (keptByRow.length < 200000) keptByRow.add(snap);
          }
        }
        merged.add(snap);
      }
    }
    return InternetResult(merged, leftOut: fakeLog.length, fakeLog: fakeLog, feedUsed: true, unprobedKeys: unprobedKeys);
  }

  /// Refresh all (05 L26): master answers older than a minute are asked again (rules 54, 68).
  void refreshMasters() => cache.refresh();

  /// Clears all cached master answers so the next scan fetches a fresh list from the masters.
  void clearMasters() => cache.clear();

  /// Quick refresh (05 L26): the listed servers only, at most 5000; the masters are not asked. No follow ups (02 rule 11).
  Future<List<ServerRecord>> requery(
    GameDef d,
    List<Endpoint> eps, {
    ProbeProgress? progress,
    RowSink? found,
    bool Function()? cancelled,
    A2sChallengeCache? challengeCache,
  }) async {
    final l = eps.take(5000).toList();
    if (l.isEmpty || (cancelled?.call() ?? false)) return const [];
    final q = Queries(env, challengeCache: challengeCache);
    final List<ServerRecord> probed;
    if (d.family.isNotEmpty) {
      probed = await probeList(q, d, l, progress: progress, found: found, cancelled: cancelled);
    } else {
      final carriers = [
        for (final c in askedAs(catalog, d))
          if (c.family.isNotEmpty) c,
      ];
      if (carriers.isEmpty) {
        probed = const <ServerRecord>[];
      } else {
        probed = <ServerRecord>[];
        var remaining = l;
        final answered = <Endpoint>{};
        for (final carrier in carriers) {
          if (remaining.isEmpty || (cancelled?.call() ?? false)) break;
          final got = await probeList(
            q,
            carrier,
            remaining,
            progress: progress == null ? null : (a, n) => progress(l.length, answered.length + n),
            found: (f) {
              final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
              if (answered.add(ep)) {
                final shaped = f.copyWith(game: d.name);
                probed.add(shaped);
                found?.call(shaped);
              }
            },
            cancelled: cancelled,
          );
          for (final f in got) {
            final ep = Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port);
            if (answered.add(ep)) {
              final shaped = f.copyWith(game: d.name);
              probed.add(shaped);
              found?.call(shaped);
            }
          }
          remaining = [for (final ep in remaining) if (!answered.contains(ep)) ep];
        }
      }
    }
    if ((cancelled?.call() ?? false) || !hasHttpsLiveFallback(d)) return probed;
    final snap = await httpsRequerySnapshot(env, d, l);
    if (snap == null || snap.isEmpty) return probed;
    final got = {for (final r in probed) '${r.host}:${r.port}'};
    final extra = <ServerRecord>[];
    for (final r in snap) {
      if (!got.contains('${r.host}:${r.port}')) {
        extra.add(r);
        found?.call(r);
      }
    }
    return [...probed, ...extra];
  }

  /// Rate-limit-safe single-socket UDP viewport refresh (1 round, 0 retries, paced globally and per IP).
  Future<List<ServerRecord>> viewportRequery(
    GameDef d,
    List<Endpoint> eps, {
    RowSink? found,
    bool Function()? cancelled,
    A2sChallengeCache? challengeCache,
  }) async {
    if (eps.isEmpty || (cancelled?.call() ?? false)) return const [];
    final q = Queries(env, challengeCache: challengeCache);
    if (d.family.isNotEmpty) {
      return viewportProbe(q, d, eps, found: found, cancelled: cancelled);
    }
    final carriers = [
      for (final c in askedAs(catalog, d))
        if (c.family.isNotEmpty && (q.families.of(c)?.usesUdp ?? false) && quickFamily(c.family)) c,
    ];
    if (carriers.isEmpty) return const [];
    final got = await viewportProbe(
      q,
      carriers.first,
      eps,
      found: found == null ? null : (f) => found(f.copyWith(game: d.name)),
      cancelled: cancelled,
    );
    return [for (final f in got) f.copyWith(game: d.name)];
  }

  /// 02 rule 11: the follow ups of the pass over the kept rows that answered (04 F7, F9); a failure gives the rows as they were.
  Future<List<ServerRecord>> _followUps(
      GameDef d, List<ServerRecord> kept, Set<String> answeredKeys, int asked, List<Seen> snaps, int gen, bool Function()? cancelled) async {
    final idx = [for (var i = 0; i < kept.length; i++) if (answeredKeys.contains('${kept[i].host.toLowerCase()}:${kept[i].port}')) i];
    if (idx.isEmpty) return kept;
    List<ServerRecord> got;
    try {
      got = await listFollowUps(
        Queries(env),
        d,
        [for (final i in idx) kept[i]],
        asked,
        env.mirrors,
        onPlayers: snaps.add,
        wallNow: wallNow,
        cancelled: () => _scanGen != gen || (cancelled?.call() ?? false),
      );
    } on Object {
      return kept;
    }
    final out = List.of(kept);
    for (var k = 0; k < idx.length; k++) {
      out[idx[k]] = got[k];
    }
    return out;
  }

  static List<List<String>> _entries(String arg) => [for (final e in arg.split(',')) if (e.trim().isNotEmpty) e.trim().split('/')];
  static int _port(List<String> e, int dflt) => e.length > 1 ? int.tryParse(e[1].split('+').first) ?? dflt : dflt;
  /// A reader that the cache does not hold (https and TCP lists): skipped when switched off, its count noted as direct.
  static Future<List<T>> _direct<T>(
    _ScanCache c,
    String name,
    Future<List<T>> Function() ask, {
    String? logSource,
    bool Function()? didAnswer,
  }) async {
    if (c.book.isOff(name)) {
      c.book.note(name, 0, 'off');
      return <T>[];
    }
    final startMs = c.clock.nowMs();
    c.book.begin(name);
    try {
      final r = await ask();
      c.book.recordTargets(name, r);
      final prov = c.direct(name, r.length);
      c.book.note(name, r.length, prov, answered: didAnswer?.call() ?? false);
      if (DebugLog.enabled) {
        DebugLog.log(
          'master',
          'query game=${c.gameKey} source=${logSource ?? name} provider=$prov rows=${r.length} ms=${c.clock.nowMs() - startMs}',
        );
      }
      return r;
    } on Object catch (e) {
      c.book.note(name, 0, 'direct');
      if (DebugLog.enabled) {
        DebugLog.log(
          'master',
          'query game=${c.gameKey} source=${logSource ?? name} provider=direct rows=0 ms=${c.clock.nowMs() - startMs} err=$e',
        );
      }
      rethrow;
    }
  }

  static Future<MasterResult> _directRows(_ScanCache c, String name, MasterRun run, Future<MasterResult> Function(MasterRun run) ask) async {
    if (c.book.isOff(name)) {
      c.book.note(name, 0, 'off');
      return const MasterResult([], '');
    }
    final startMs = c.clock.nowMs();
    c.book.begin(name);
    var interimCount = 0;
    final wrapped = MasterRun(
      collect: run.collect,
      limit: run.limit,
      progress: run.progress,
      found: run.found,
      cancelled: run.cancelled,
      listed: (rows) {
        interimCount += rows.length;
        c.book.recordTargets(name, rows);
        c.book.noteInterim(name, interimCount, 'direct');
        run.listed?.call(rows);
      },
    );
    try {
      final r = await ask(wrapped);
      c.book.recordTargets(name, r.rows);
      c.book.noteFinal(name, r.rows.length, c.direct(name, r.rows.length));
      if (DebugLog.enabled) {
        final notePart = r.note.isEmpty ? '' : ' err=${DebugLog.safeVal('note', r.note, maxLen: 80)}';
        DebugLog.log(
          'master',
          'query game=${c.gameKey} source=$name listed=${interimCount > 0 ? interimCount : r.rows.length} rows=${r.rows.length} ms=${c.clock.nowMs() - startMs}$notePart',
        );
      }
      return r;
    } on Object catch (e) {
      c.book.noteFinal(name, 0, 'direct');
      if (DebugLog.enabled) {
        DebugLog.log('master', 'query game=${c.gameKey} source=$name rows=0 ms=${c.clock.nowMs() - startMs} err=$e');
      }
      rethrow;
    }
  }

  Future<InternetResult> _probe(
    GameDef d,
    Iterable<Endpoint> eps,
    String none,
    void Function(String)? status,
    MasterRun run, {
    bool Function(String host)? probeHost,
    bool keepSkipped = true,
  }) async {
    if (run.cancelled?.call() ?? false) return InternetResult(const []);
    final all = targets(eps.toSet()).toList();
    if (all.isEmpty) return InternetResult(const [], note: none);
    final List<Endpoint> toProbe;
    final List<Endpoint> skipped;
    if (probeHost == null) {
      toProbe = all;
      skipped = const <Endpoint>[];
    } else {
      toProbe = <Endpoint>[];
      skipped = <Endpoint>[];
      for (final e in all) {
        if (probeHost(e.host)) {
          toProbe.add(e);
        } else {
          skipped.add(e);
        }
      }
    }
    status?.call('Asking ${counted(toProbe.length, 'server')}');
    run.listed?.call(pendingRows(d, all));
    final rows = toProbe.isEmpty
        ? <ServerRecord>[]
        : await probeList(Queries(env), d, toProbe, progress: run.progress, found: run.found, cancelled: run.cancelled);
    if (skipped.isNotEmpty && keepSkipped) {
      final unprobedKeys = <String>{};
      final haveKeys = {for (final f in rows) '${f.host.toLowerCase()}:${f.port}'};
      final out = List<ServerRecord>.of(rows);
      for (final e in skipped) {
        final k = '${e.host.toLowerCase()}:${e.port}';
        if (haveKeys.add(k)) {
          out.add(ServerRecord(name: '', game: d.name, players: 0, max: 0, map: '', pingMs: 0, host: e.host, port: e.port, queryPort: e.port));
          unprobedKeys.add(k);
        }
      }
      return InternetResult(out, unprobedKeys: unprobedKeys);
    }
    return InternetResult(rows, note: rows.isEmpty ? 'The master servers listed servers but none answered.' : '');
  }

  /// 03 rule 11b: each master answer of a source goes to the queries as it arrives (05 L0), one pass at a time as Valve
  /// lists do (rule 11a); a pass takes every address that came in meanwhile, an address listed twice is asked once.
  /// [none] is the note when nothing was listed.
  Future<InternetResult> _stream(
    GameDef d,
    List<Future<List<Endpoint>>> lists,
    String Function() none,
    void Function(String)? status,
    MasterRun run, {
    bool Function(String host)? probeHost,
  }) =>
      _streamFed(
        d,
        [
          for (final f in lists)
            (emit) async {
              emit(await f);
            },
        ],
        none,
        status,
        run,
        probeHost: probeHost,
      );

  /// Streaming master runner where each master producer may emit multiple lists incrementally (for example per protocol or per GS1 pair)
  /// while still short-circuiting dead masters within the same producer.
  Future<InternetResult> _streamFed(
    GameDef d,
    List<Future<void> Function(void Function(List<Endpoint>) emit)> producers,
    String Function() none,
    void Function(String)? status,
    MasterRun run, {
    bool Function(String host)? probeHost,
  }) async {
    final set = TargetSet();
    final pending = <Endpoint>[];
    final skipped = <Endpoint>[];
    final rows = <ServerRecord>[];
    var open = producers.length, listed = 0, probeListedCount = 0;
    Completer<void>? wake;
    void poke() {
      final w = wake;
      wake = null;
      w?.complete();
    }

    void emit(List<Endpoint> l) {
      if (run.cancelled?.call() ?? false) return;
      final fresh = set.add(l);
      if (fresh.isEmpty) return;
      listed += fresh.length;
      run.listed?.call(pendingRows(d, fresh));
      if (probeHost == null) {
        probeListedCount += fresh.length;
        pending.addAll(fresh);
        poke();
      } else {
        var added = false;
        for (final e in fresh) {
          if (probeHost(e.host)) {
            probeListedCount++;
            pending.add(e);
            added = true;
          } else {
            skipped.add(e);
          }
        }
        if (added) {
          poke();
        }
      }
    }

    for (final p in producers) {
      unawaited(p(emit).catchError((Object _) {}).whenComplete(() {
        open--;
        poke();
      }));
    }
    var asked = 0, answered = 0;
    final p = run.progress;
    while (!(run.cancelled?.call() ?? false)) {
      if (pending.isEmpty) {
        if (open <= 0) break;
        await (wake = Completer<void>()).future;
        continue;
      }
      // Coalesce fast masters for up to 250 ms before launching the first probe batch when multiple independent masters are running.
      if (asked == 0 && open > 1) {
        final coalesceUntil = env.clock.nowMs() + 250;
        while (open > 1 && !(run.cancelled?.call() ?? false)) {
          final left = coalesceUntil - env.clock.nowMs();
          if (left <= 0) break;
          await env.clock.delay(left < 50 ? left : 50);
        }
        if (run.cancelled?.call() ?? false) break;
      }
      final batch = List.of(pending);
      pending.clear();
      status?.call('Asking $probeListedCount servers');
      final a0 = asked, n0 = answered;
      final got = await probeList(Queries(env), d, batch,
          progress: p == null ? null : (a, n) => p(a0 + a, n0 + n), found: run.found, cancelled: run.cancelled);
      asked += batch.length;
      answered += got.length;
      rows.addAll(got);
    }
    if (run.cancelled?.call() ?? false) return InternetResult(rows);
    if (listed == 0) return InternetResult(const [], note: none());
    if (skipped.isNotEmpty) {
      final unprobedKeys = <String>{};
      final haveKeys = {for (final f in rows) '${f.host.toLowerCase()}:${f.port}'};
      for (final e in skipped) {
        final k = '${e.host.toLowerCase()}:${e.port}';
        if (haveKeys.add(k)) {
          rows.add(ServerRecord(name: '', game: d.name, players: 0, max: 0, map: '', pingMs: 0, host: e.host, port: e.port, queryPort: e.port));
          unprobedKeys.add(k);
        }
      }
      return InternetResult(rows, unprobedKeys: unprobedKeys);
    }
    return InternetResult(rows, note: rows.isEmpty ? 'The master servers listed servers but none answered.' : '');
  }

  Future<InternetResult> _part(
    GameDef d,
    void Function(String)? status,
    MasterRun run,
    _ScanCache scan, {
    bool ownSlot = false,
    bool Function(String host)? probeHost,
    void Function(int count)? onCarrierTarget,
    void Function(ServerRecord row)? onCarrierAnswer,
  }) async {
    if (run.cancelled?.call() ?? false) return InternetResult(const []);
    Future<List<Endpoint>> cached(String key, Future<List<Endpoint>> Function() ask) => scan.list<Endpoint>(key, ask);
    final src = d.onlineSource;
    final i = src.indexOf(':');
    final kind = i < 0 ? src : src.substring(0, i);
    final arg = i < 0 ? '' : src.substring(i + 1);
    void asking(String m) => status?.call('Asking $m');
    // 03 rule 61a: the user's entries of the part's slot in place of the built-in ones: the same readers and the master
    // gate, and their addresses keep the packet budget of a server
    // 03 rule 63a: a source made of the game's own slot asks that slot, never the shared one of its kind
    List<String> slot(List<String> builtIn, {int parts = 2}) {
      final own = userSlotEntries(catalog, ownSlot ? 'game:${d.key}' : scanSlot(kind, d.key)!, parts: parts);
      for (final e in own) {
        env.masters.own(e.split('/').first);
      }
      return own.isNotEmpty ? own : builtIn;
    }

    Future<Map<String, String?>> resolveHosts(Iterable<String> hosts) async {
      final unique = hosts.toSet();
      final ips = await Future.wait([
        for (final h in unique)
          (run.cancelled?.call() ?? false) || scan.book.isOff(h)
              ? Future<String?>.value()
              : env.masters.resolve(env.net, h),
      ]);
      return {for (final (i, h) in unique.indexed) h: ips[i]};
    }

    final deadMasters = <String>{};

    switch (kind) {
      case 'won2':
        final ms = slot(catalog.masterLists['won2'] ?? const <String>[]);
        final parsed = [for (final m in ms) (m, splitHostPort(m.replaceAll('/', ':'), 27010))];
        final ips = await resolveHosts([for (final (_, hp) in parsed) hp.$1]);
        if (run.cancelled?.call() ?? false) return InternetResult(const []);
        final seen = <String>{};
        final lists = <Future<List<Endpoint>>>[];
        for (final (m, (host, port)) in parsed) {
          final key = 'won:$m';
          final ip = ips[host];
          if (!scan.isOff(key) && ip != null && !seen.add('$ip:$port')) continue;
          asking(m);
          lists.add(cached(key, () => wonList(env, m.replaceAll('/', ':'), cancelled: run.cancelled)));
        }
        return _stream(d, lists, () => 'No WON master server answered.', status, run, probeHost: probeHost);
      case 'dpmaster':
        final ms = slot(catalog.masterLists['dpmaster'] ?? const <String>[]);
        final parsed = [for (final m in ms) (m, splitHostPort(m.replaceAll('/', ':'), 27950))];
        final ips = await resolveHosts([for (final (_, hp) in parsed) hp.$1]);
        if (run.cancelled?.call() ?? false) return InternetResult(const []);
        final seen = <String>{};
        final byMaster = <String, List<(String, String, String)>>{};
        for (final (m, (host, port)) in parsed) {
          final ip = ips[host];
          final mKey = ip != null ? '$ip:$port' : m;
          for (final pr in dpmasterProtocols) {
            final key = 'dp:$m:$pr';
            if (!scan.isOff(key) && ip != null && !seen.add('$ip:$port:$pr')) continue;
            (byMaster[mKey] ??= []).add((m, pr, key));
          }
        }
        final producers = <Future<void> Function(void Function(List<Endpoint>))>[
          for (final entry in byMaster.entries)
            (emit) async {
              for (final (m, pr, key) in entry.value) {
                if ((run.cancelled?.call() ?? false) || deadMasters.contains(entry.key)) break;
                var heard = false;
                var askedLive = false;
                final got = await cached(key, () {
                  askedLive = true;
                  asking(m);
                  return dpmasterList(env, m.replaceAll('/', ':'), pr,
                      answered: () => heard = true, cancelled: run.cancelled);
                });
                emit(got);
                if (askedLive && !heard && got.isEmpty && !(run.cancelled?.call() ?? false)) {
                  deadMasters.add(entry.key);
                }
              }
            },
        ];
        return _streamFed(d, producers, () => 'No Quake 3 master server answered.', status, run, probeHost: probeHost);
      case 'dp':
        final ms = _entries(slot([arg], parts: 3).join(',')).where((e) => e.length == 3).toList();
        final ips = await resolveHosts([for (final m in ms) m[0]]);
        if (run.cancelled?.call() ?? false) return InternetResult(const []);
        final seen = <String>{};
        final byMaster = <String, List<(List<String>, String)>>{};
        for (final m in ms) {
          final port = int.tryParse(m[1]) ?? 27950;
          final key = 'dp:${m[0]}:${m[1]}:${m[2]}';
          final ip = ips[m[0]];
          if (!scan.isOff(key) && ip != null && !seen.add('$ip:$port:${m[2].trim().toLowerCase()}')) continue;
          final mKey = ip != null ? '$ip:$port' : '${m[0]}:$port';
          (byMaster[mKey] ??= []).add((m, key));
        }
        final producers = <Future<void> Function(void Function(List<Endpoint>))>[
          for (final entry in byMaster.entries)
            (emit) async {
              for (final (m, key) in entry.value) {
                if ((run.cancelled?.call() ?? false) || deadMasters.contains(entry.key)) break;
                var heard = false;
                var askedLive = false;
                final got = await cached(key, () {
                  askedLive = true;
                  asking(m[0]);
                  return dpmasterList(env, '${m[0]}:${m[1]}', m[2],
                      answered: () => heard = true, cancelled: run.cancelled);
                });
                emit(got);
                if (askedLive && !heard && got.isEmpty && !(run.cancelled?.call() ?? false)) {
                  deadMasters.add(entry.key);
                }
              }
            },
        ];
        return _streamFed(d, producers, () => 'No master server answered.', status, run, probeHost: probeHost);
      case 'qwm' || 'q2m' || 'd3m' || 'cubem' || 'zanm' || 'odamexm':
        final dflt = const {'qwm': 27000, 'q2m': 27900, 'd3m': 27650, 'cubem': 28787, 'zanm': 15300, 'odamexm': 15000}[kind]!;
        final asks = [
          for (final m in _entries(slot([arg]).join(',')))
            cached('$kind:${m.join('/')}', () {
              asking(m[0]);
              final p = _port(m, dflt);
              return switch (kind) {
                'qwm' => qwList(env, m[0], p, cancelled: run.cancelled),
                'q2m' => q2List(env, m[0], p, cancelled: run.cancelled),
                'd3m' => d3List(env, m[0], p, cancelled: run.cancelled),
                'cubem' => cubeList(env, m[0], p, cancelled: run.cancelled),
                'zanm' => zandronumList(env, m[0], p, cancelled: run.cancelled),
                _ => odamexList(env, m[0], p, cancelled: run.cancelled),
              };
            }),
        ];
        if (kind != 'odamexm' && kind != 'zanm') {
          return _stream(d, asks, () => 'The master server did not answer.', status, run, probeHost: probeHost);
        }
        final lists = await Future.wait(asks);
        if (run.cancelled?.call() ?? false) return InternetResult(const []);
        final family = kind == 'odamexm' ? 'odamex' : 'zandronum';
        final rawEps = lists.expand((x) => x);
        final allCarrierTargets = targets(rawEps.toSet()).toList();
        if (d.family != family && allCarrierTargets.isNotEmpty) {
          final probeCount =
              probeHost == null ? allCarrierTargets.length : allCarrierTargets.where((e) => probeHost(e.host)).length;
          onCarrierTarget?.call(probeCount);
        }
        final doomRun = d.family == family
            ? run
            : MasterRun(
                collect: run.collect,
                limit: run.limit,
                progress: run.progress,
                listed: null,
                found: run.found == null
                    ? null
                    : (f) {
                        onCarrierAnswer?.call(f);
                        for (final shaped in doomShape(d, family, [f])) {
                          run.found!(shaped);
                        }
                      },
                cancelled: run.cancelled,
              );
        final r = await _probe(
          doomProbeDef(catalog, d, family),
          allCarrierTargets,
          'The master server did not answer.',
          d.family == family ? status : null,
          doomRun,
          probeHost: probeHost,
          keepSkipped: d.family == family,
        );
        return InternetResult(doomShape(d, family, r.rows), note: r.note, unprobedKeys: r.unprobedKeys);
      case 'gs1' || 'gsm':
        final pairs = kind == 'gsm' ? [for (final p in arg.split(';')) if (p.split(':').length == 2) p.split(':')] : [arg.split(':')];
        if (pairs.isEmpty || pairs.first.length < 2) return InternetResult(const [], note: 'No game key.');
        final ms = slot(catalog.masterLists['gamespy'] ?? const <String>[]);
        // rule 26a: a master that answers a name with another game's list
        final skip = {for (final s in catalog.masterLists['gamespy-skip'] ?? const <String>[]) s.toLowerCase()};
        var answered = false;
        // Unreal Engine 2 games answer on game port + 10
        final ue2 = pairs.any((p) => const {'ut2', 'ut2d', 'unreal2', 'unreal2d', 'unreal2demo'}.contains(p[0]));
        const host333 = 'master.333networks.com';
        final hasTcp333 = ms.any((m) => m.split('/').first.toLowerCase() == host333);
        var jsonFallbackIncomplete = false;
        Future<void> runJson333(void Function(List<Endpoint>) emit) async {
          if (!allowJson333Fallback) return;
          if (scan.book.isOff(host333)) {
            scan.book.note(host333, 0, 'off');
            return;
          }
          for (final pr in pairs) {
            if (run.cancelled?.call() ?? false) break;
            final cached333 = env.masters.takeJson333Slot(pr[0], json333FallbackCooldownMs);
            if (cached333 != null) {
              if (cached333.answered) {
                answered = true;
              } else {
                jsonFallbackIncomplete = true;
              }
              if (cached333.eps.isNotEmpty) {
                scan.book.recordTargets(host333, cached333.eps);
                scan.book.note(host333, cached333.eps.length, 'cache', answered: cached333.answered);
                emit(cached333.eps);
              }
              continue;
            }
            asking(host333);
            var jsonAnswered = false;
            final eps = await _direct(
              scan,
              host333,
              () async {
                final r = await json333Query(env, d, pr[0], MasterRun(collect: true, cancelled: run.cancelled));
                if (r.answered) {
                  answered = true;
                  jsonAnswered = true;
                }
                final out = [for (final f in r.rows) Endpoint(f.host, f.queryPort > 0 ? f.queryPort : f.port + 1)];
                env.masters.saveJson333Result(pr[0], out, answered: r.answered);
                return out;
              },
              logSource: '$host333(json)',
              didAnswer: () => jsonAnswered,
            ).catchError((Object _) => <Endpoint>[]);
            if (jsonAnswered) {
              emit(eps);
            } else {
              final preserved = env.masters.cachedJson333Endpoints(pr[0]);
              if (preserved != null && preserved.isNotEmpty) {
                answered = true;
                scan.book.recordTargets(host333, preserved);
                scan.book.note(host333, preserved.length, 'cache', answered: true);
                emit(preserved);
              } else {
                jsonFallbackIncomplete = true;
              }
            }
          }
        }

        final producers = <Future<void> Function(void Function(List<Endpoint>))>[
          for (final m in ms)
            (emit) async {
              final isTcp333 = m.split('/').first.toLowerCase() == host333;
              var tcp333Rows = 0;
              for (final pr in pairs) {
                if ((run.cancelled?.call() ?? false) || deadMasters.contains(m)) break;
                if (skip.contains('${m.split('/').first.toLowerCase()}/${pr[0].toLowerCase()}')) continue;
                final got = await cached('gs1:$m:${pr[0]}', () async {
                  asking(m);
                  final r = await gamespyQuery(
                    env,
                    m.replaceAll('/', ':'),
                    pr[0],
                    pr[1],
                    cancelled: run.cancelled,
                    onUnreachable: () => deadMasters.add(m),
                  );
                  if (r.answered) answered = true;
                  return r.servers;
                });
                if (isTcp333) tcp333Rows += got.length;
                emit(ue2 ? [for (final e in got) if (e.port <= 65525) Endpoint(e.host, e.port + 10)] : got);
              }
              if (allowJson333Fallback && isTcp333 && tcp333Rows == 0 && !scan.book.isOff(host333) && !(run.cancelled?.call() ?? false)) {
                await runJson333(emit);
              }
            },
          if (allowJson333Fallback && !hasTcp333) runJson333,
        ];
        final gsRes = await _streamFed(d, producers, () => answered ? noServersListedNote(d.name) : 'No master server answered.', status, run, probeHost: probeHost);
        return jsonFallbackIncomplete
            ? InternetResult(
                gsRes.rows,
                note: gsRes.note,
                leftOut: gsRes.leftOut,
                fakeLog: gsRes.fakeLog,
                sources: gsRes.sources,
                later: gsRes.later,
                steamPlayers: gsRes.steamPlayers,
                playerSnaps: gsRes.playerSnaps,
                feedUsed: gsRes.feedUsed,
                unprobedKeys: gsRes.unprobedKeys,
                incomplete: true,
              )
            : gsRes;
      case 'gs2':
        final g2 = arg.split(':');
        final bool hasHost = g2.length == 3 && g2[0].isNotEmpty && g2[1].isNotEmpty && g2[2].isNotEmpty;
        if (!hasHost && (g2.length != 2 || g2[0].isEmpty || g2[1].isEmpty)) return InternetResult(const [], note: 'No game key.');
        final g2Game = hasHost ? g2[1] : g2[0];
        final g2Key = hasHost ? g2[2] : g2[1];
        final g2Masters = hasHost ? slot([g2[0]]) : slot(catalog.masterLists['gamespy2'] ?? const <String>[]);
        var g2Answered = false;
        final g2Lists = [
          for (final m in g2Masters)
            cached('gs2:$m:$g2Game', () async {
              asking(m.split('/').first);
              final (h, p) = splitHostPort(m.replaceAll('/', ':'), 28910);
              final r = await gamespy2Query(env, h, p, g2Game, g2Key);
              if (r.answered) g2Answered = true;
              return r.servers;
            }),
        ];
        return _stream(d, g2Lists, () => g2Answered ? noServersListedNote(d.name) : 'No master server answered.', status, run, probeHost: probeHost);
      case 'pws':
        final pr = arg.split(':');
        if (pr.length != 2 || pr[0].isEmpty || pr[1].isEmpty) return InternetResult(const [], note: 'No game key.');
        final ms = catalog.masterLists['powerserver'] ?? const <String>[];
        var pwsAnswered = false;
        final pwsLists = [
          for (final m in ms)
            cached('pws:$m:${pr[0]}', () async {
              asking(m);
              final r = await powerServerQuery(env, m.replaceAll('/', ':'), pr[0], pr[1], cancelled: run.cancelled);
              if (r.answered) pwsAnswered = true;
              return r.servers;
            }),
        ];
        return _stream(d, pwsLists, () => pwsAnswered ? noServersListedNote(d.name) : 'No master server answered.', status, run, probeHost: probeHost);
      case 'avp2m':
        var avpAnswered = false;
        final avpLists = [
          for (final m in _entries(arg))
            cached('avp2:${m[0]}:${_port(m, 28900)}', () async {
              asking(m[0]);
              final r = await avp2Query(env, m[0], _port(m, 28900), cancelled: run.cancelled);
              if (r.answered) avpAnswered = true;
              return r.servers;
            }),
        ];
        return _stream(d, avpLists, () => avpAnswered ? noServersListedNote(d.name) : 'No master server answered.', status, run, probeHost: probeHost);
      case 'w3d':
        final url = (catalog.masterLists['w3dhub'] ?? const <String>[]).firstWhere((u) => u.startsWith('https://'), orElse: () => w3dUrl);
        final host = Uri.tryParse(url)?.host ?? '';
        asking(host.isEmpty ? 'the W3D Hub list' : host);
        final r = await _directRows(scan, host.isEmpty ? 'w3d' : host, run, (wr) => w3dMaster(env, d, src, wr));
        return InternetResult(r.rows, note: r.note);
      case 'crymp':
        final cu = Uri.tryParse((catalog.masterLists['crymp'] ?? const <String>[]).firstWhere((u) => u.startsWith('https://'), orElse: () => crympUrl));
        final ch = cu?.host ?? '';
        asking(ch.isEmpty ? 'the CryMP list' : ch);
        final cr = await _directRows(scan, ch.isEmpty ? 'crymp' : ch, run, (wr) => crympMaster(env, d, src, wr));
        return InternetResult(cr.rows, note: cr.note);
      case 'ddnet':
        final du = Uri.tryParse((catalog.masterLists['ddnet'] ?? const <String>[]).firstWhere((u) => u.startsWith('https://'), orElse: () => ddnetUrl));
        final dh = du?.host ?? '';
        asking(dh.isEmpty ? 'the DDNet list' : dh);
        final dr = await _directRows(scan, dh.isEmpty ? 'ddnet' : dh, run, (wr) => ddnetMaster(env, d, src, wr));
        return InternetResult(dr.rows, note: dr.note);
      case 't2m':
        asking(arg);
        final tr = await _directRows(scan, arg.isEmpty ? 't2m' : arg, run, (wr) => tribesNextMaster(env, d, src, wr));
        return InternetResult(tr.rows, note: tr.note);
      case 'ut2k4':
        final ms = slot(catalog.masterLists['ut2k4'] ?? const <String>[]);
        var answered = false;
        final lists = await Future.wait([
          for (final m in ms)
            () async {
              if (run.cancelled?.call() ?? false) return <UtRecord>[];
              asking(m);
              final (h, p) = splitHostPort(m.replaceAll('/', ':'), 28902);
              return _direct(scan, h, () async {
                final r = await ut2004Query(env, h, p, cancelled: run.cancelled);
                if (r.answered) answered = true;
                return r.servers;
              });
            }(),
        ]);
        if (run.cancelled?.call() ?? false) return InternetResult(const []);
        // rule 30a: listed with the game port, so an answer on either port lands on one row
        final byQuery = <Endpoint, UtRecord>{
          for (final r in lists.expand((x) => x))
            if (ut2004GroupKeeps(src, r.group)) Endpoint(r.ip, r.queryPort > 0 ? r.queryPort : r.port + 1): r,
        };
        final eps = targets(byQuery.keys.toSet()).toList();
        if (eps.isEmpty) return InternetResult(const [], note: answered ? noServersListedNote(d.name) : 'No UT2004 master server answered.');
        run.listed?.call([
          for (final e in eps)
            ServerRecord(name: '', game: d.name, players: 0, max: 0, map: '', pingMs: 0, host: e.host, port: byQuery[e]!.port, queryPort: e.port),
        ]);
        final List<Endpoint> utToProbe;
        final List<Endpoint> utSkipped;
        if (probeHost == null) {
          utToProbe = eps;
          utSkipped = const <Endpoint>[];
        } else {
          utToProbe = <Endpoint>[];
          utSkipped = <Endpoint>[];
          for (final e in eps) {
            if (probeHost(e.host)) {
              utToProbe.add(e);
            } else {
              utSkipped.add(e);
            }
          }
        }
        status?.call('Asking ${counted(utToProbe.length, 'server')}');
        final q = Queries(env);
        final first = utToProbe.isEmpty
            ? const <ServerRecord>[]
            : await probeList(q, d, utToProbe, progress: run.progress, found: run.found, cancelled: run.cancelled);
        if (run.cancelled?.call() ?? false) return InternetResult(first);
        final got = {for (final f in first) '${f.host}:${f.port}'};
        // answered on the query port asked: the row's own port may differ from the listed game port
        final asked = {for (final f in first) Endpoint(f.host, f.queryPort)};
        final gameOf = <Endpoint, int>{
          for (final e in utToProbe)
            if (!asked.contains(e) && !got.contains('${e.host}:${byQuery[e]!.port}') && byQuery[e]!.port > 0 && byQuery[e]!.port + 10 <= 65535 && byQuery[e]!.port + 10 != e.port)
              Endpoint(e.host, byQuery[e]!.port + 10): byQuery[e]!.port,
        };
        final second = gameOf.keys.toList();
        // rule 30a: an answer on + 10 keeps the listed game port, + 10 is its query port
        ServerRecord listedPort(ServerRecord f) {
          final gp = gameOf[Endpoint(f.host, f.queryPort)];
          return gp == null || gp == f.port ? f : f.copyWith(port: gp);
        }

        final more = second.isEmpty
            ? const <ServerRecord>[]
            : [
                for (final f in await probeList(q, d, second,
                    cancelled: run.cancelled,
                    progress: run.progress == null ? null : (a, n) => run.progress!(utToProbe.length, first.length + n),
                    found: run.found == null
                        ? null
                        : (f) {
                            final x = listedPort(f);
                            if (!got.contains('${x.host}:${x.port}')) run.found!(x);
                          }))
                  listedPort(f),
              ];
        final rows = [...first, for (final f in more) if (got.add('${f.host}:${f.port}')) f];
        if (utSkipped.isNotEmpty) {
          final unprobedKeys = <String>{};
          for (final e in utSkipped) {
            final gp = byQuery[e]!.port;
            final k = '${e.host.toLowerCase()}:$gp';
            if (got.add('${e.host}:$gp')) {
              rows.add(ServerRecord(name: '', game: d.name, players: 0, max: 0, map: '', pingMs: 0, host: e.host, port: gp, queryPort: e.port));
              unprobedKeys.add(k);
            }
          }
          return InternetResult(rows, unprobedKeys: unprobedKeys);
        }
        return InternetResult(rows, note: rows.isEmpty ? 'The master servers listed servers but none answered.' : '');
      case 'ottd':
        final out = <ServerRecord>[];
        final eps = <Endpoint>[];
        for (final m in _entries(slot([arg]).join(','))) {
          if (run.cancelled?.call() ?? false) break;
          asking(m[0]);
          if (scan.book.isOff(m[0])) {
            scan.book.note(m[0], 0, 'off');
            continue;
          }
          scan.book.begin(m[0]);
          final l = await openTtdCoordinator(env, m[0], _port(m, 3976), cancelled: run.cancelled);
          scan.book.recordTargets(m[0], l.direct);
          scan.book.recordTargets(m[0], l.invites);
          scan.book.note(m[0], l.direct.length + l.invites.length, 'direct');
          eps.addAll(l.direct);
          out.addAll(l.invites);
        }
        final r = await _probe(d, eps, 'The OpenTTD coordinator did not answer.', status, run, probeHost: probeHost);
        return InternetResult([...r.rows, ...out], note: out.isEmpty ? r.note : '', unprobedKeys: r.unprobedKeys);
      case 'valve':
        final normFeed = normalizeFeedUrl(feedUrl, allowLocal: feed?.allowLocal ?? false) ?? '';
        final feedHost = normFeed.isEmpty ? '' : (Uri.tryParse(normFeed)?.host ?? '');
        final useFeed = normFeed.isNotEmpty && !scan.book.isOff('Steam') && (feedHost.isEmpty || !scan.book.isOff(feedHost));
        if (normFeed.isNotEmpty && feedHost.isNotEmpty && scan.book.isOff(feedHost)) {
          scan.book.note(feedHost, 0, 'off');
        }
        asking(steamKey.isNotEmpty && !scan.book.isOff('Steam') ? 'the Valve master servers and the Steam Web API' : 'the Valve master servers');
        if (scan.book.isOff('Steam')) {
          scan.book.note('Steam', 0, 'off');
        }
        var notedFakes = 0;
        final ctx = MasterContext(
          env,
          cache: scan,
          blacklists: blacklists,
          bans: bans,
          dropFakes: dropFakes,
          steamKey: scan.book.isOff('Steam') ? '' : steamKey,
          steam: steam,
          feedUrl: useFeed ? normFeed : '',
          feed: feed,
          wallNow: wallNow,
          mirrors: env.mirrors,
          onFakes: (name, n) {
            notedFakes += n;
            scan.book.addFakes(name, n);
          },
          onFakeRows: (dropped) {
            notedFakes += dropped.length;
            final groups = <List<String>>[
              for (final f in dropped)
                <String>[
                  '${f.host.toLowerCase()}:${f.port}',
                  if (f.queryPort > 0 && f.queryPort != f.port) '${f.host.toLowerCase()}:${f.queryPort}',
                ],
            ];
            if (!scan.book.noteFakeKeys(groups) && dropped.isNotEmpty) {
              scan.book.addFakes('Steam', dropped.length);
            }
          },
          onDiscardTargets: scan.book.discardEndpoints,
          probeHost: probeHost,
        );
        final r = await valveMaster(ctx, d, src, run);
        // rule 65: a key the API did not take or a failed feed is said (refused key, no answer), never left blank
        if (ctx.steamKey.isNotEmpty && steam != null && (!scan.book.seen.containsKey('steam') || scan.book.seen['steam']!.provider == 'querying')) {
          scan.book.note('Steam', 0, steam!.lastStop.contains('403') ? 'refused' : 'no answer');
        } else if (ctx.feedUrl.isNotEmpty &&
            !(run.cancelled?.call() ?? false) &&
            (!scan.book.seen.containsKey('steam') || scan.book.seen['steam']!.provider == 'querying')) {
          scan.book.note('Steam', 0, 'no answer');
        }
        final extraFakes = ctx.fakeLog.length - notedFakes;
        if (extraFakes > 0) scan.book.addFakes('Steam', extraFakes);
        return InternetResult(r.rows,
            note: r.note,
            leftOut: ctx.fakeLog.length,
            fakeLog: List.of(ctx.fakeLog),
            steamPlayers: ctx.steamPlayers,
            feedUsed: ctx.feedUsed,
            unprobedKeys: r.unprobedKeys);
      case 'steam':
        return InternetResult(const [], note: 'Steam lists no servers of this game.');
      case '333':
        final g333 = sourceArg(src).split(':').first;
        if (env.masters.takeJson333Slot(g333, json333FallbackCooldownMs) != null) {
          return InternetResult(const [], note: '333networks cooldown active.', incomplete: true);
        }
        asking('master.333networks.com');
        final r = await _directRows(scan, 'master.333networks.com', run, (wr) => networks333Master(env, d, src, wr));
        return InternetResult(r.rows, note: r.note);
      case 'mta05':
        asking(arg.split('@').first);
        final r = await _directRows(scan, arg.split('@').first, run, (wr) => mta05Master(env, d, src, wr));
        return InternetResult(r.rows, note: r.note);
      case 'tpl':
        final t = d.query;
        if (t == null) return InternetResult(const [], note: 'This game has no query template.');
        asking(Uri.tryParse(t.masterUrl)?.host ?? 'the master');
        final host = Uri.tryParse(t.masterUrl)?.host ?? 'tpl';
        return _probe(d, await _direct(scan, host.isEmpty ? 'tpl' : host, () => templateMaster(env, t)), 'The master server did not answer.', status, run, probeHost: probeHost);
      case 'mta' || 'nwnm' || 'plutonium' || 'openra' || 'xash' || 'openmp' || 'soldat' || 'quakeone' || 'swat4' || 'bflist' || 'iw4x' || 'wardogs' || 'ss14' || 'luanti' || 'openrct2':
        asking(switch (kind) {
          'nwnm' => 'api.nwn.beamdog.net',
          'openmp' => 'api.open.mp',
          'soldat' => 'api.soldat.pl',
          'quakeone' => 'master.quakeone.com',
          'swat4' => 'swat4stats.com',
          'bflist' => 'api.bflist.io',
          'iw4x' => 'master.iw4x.io',
          'wardogs' => 'api.wardogservers.com',
          'ss14' => 'hub.spacestation14.com',
          'luanti' => 'servers.luanti.org',
          'openrct2' => 'servers.openrct2.io',
          _ => kind,
        });
        final read = switch (kind) {
          'mta' => mtaMaster,
          'nwnm' => nwnMaster,
          'plutonium' => plutoniumMaster,
          'openra' => openRaMaster,
          'openmp' => openMpMaster,
          'soldat' => soldatMaster,
          'quakeone' => quakeOneMaster,
          'swat4' => swat4Master,
          'bflist' => bflistMaster,
          'iw4x' => iw4xMaster,
          'wardogs' => wardogsMaster,
          'ss14' => ss14Master,
          'luanti' => luantiMaster,
          'openrct2' => openRct2Master,
          _ => xashMaster,
        };
        final hosts = sourceHosts(arg);
        final sourceName = hosts.isNotEmpty
            ? hosts.first
            : switch (kind) {
                'bflist' => 'api.bflist.io',
                'iw4x' => 'master.iw4x.io',
                'wardogs' => 'api.wardogservers.com',
                'ss14' => 'hub.spacestation14.com',
                'luanti' => 'servers.luanti.org',
                'openrct2' => 'servers.openrct2.io',
                _ => kind,
              };
        final r = await _directRows(scan, sourceName, run, (wr) => read(env, d, src, wr));
        return InternetResult(r.rows, note: r.note);
      default:
        return InternetResult(const [], note: 'This master server kind is not read yet: $kind.');
    }
  }
}

final RegExp _mta05HostRx = RegExp(r'^[A-Za-z0-9.\-]{1,100}$');
final RegExp _sha256HexRx = RegExp(r'^[0-9a-f]{64}$');

/// MTA 0.5 (03 rule 34): the HTML list of `mta05:HOST[@sha256=PIN]`, the servers asked on port + 123, the silent ones kept from the list.
/// With a pin a certificate that fails the normal check is taken only when its SHA-256 is the pin (the network must offer [PinnedHttp]).
Future<MasterResult> mta05Master(QueryEnv env, GameDef d, String source, [MasterRun run = const MasterRun()]) async {
  final spec = sourceArg(source);
  final at = spec.indexOf('@sha256=');
  final host = at >= 0 ? spec.substring(0, at) : spec;
  final pin = at >= 0 ? spec.substring(at + 8).toLowerCase() : '';
  if (!_mta05HostRx.hasMatch(host)) return const MasterResult([], 'The MTA 0.5 master address is not valid.');
  if (pin.isNotEmpty && !_sha256HexRx.hasMatch(pin)) return const MasterResult([], 'The MTA 0.5 master pin is not valid.');
  final net = env.net;
  final url = 'https://$host/';
  // the pin of the source and the ones the user trusts for exactly this host (rule 35); none: the normal check only
  final pins = <String>{if (pin.isNotEmpty) pin, ...env.trustedPins(host).take(8)};
  HttpAnswer? a;
  if (pins.isEmpty || net is! PinnedHttp) {
    a = await net.getUrl(url, maxBytes: 400000, timeoutMs: 12000);
  } else {
    for (final p in pins) {
      a = await (net as PinnedHttp).getPinned(url, p, maxBytes: 400000, timeoutMs: 12000);
      if (a != null) break;
    }
  }
  if (a == null && net is PinnedHttp) {
    final seen = await (net as PinnedHttp).badCertPin(url, timeoutMs: 6000);
    if (seen != null && !pins.contains(seen)) return MasterResult([], 'The MTA 0.5 master server: ${untrustedCertNote(host, seen)}');
  }
  if (a == null || a.status < 200 || a.status > 299) return const MasterResult([], 'The MTA 0.5 master server did not answer.');
  final list = parseMta05(utf8.decode(a.body, allowMalformed: true));
  if (list.isEmpty) return const MasterResult([], 'The MTA 0.5 master list is empty.');
  final seen = <String>{};
  final validList = [
    for (final x in list)
      if (x.port + 123 < 65536 && seen.add('${x.host}:${x.port}')) x,
  ].take(run.limit).toList();
  if (validList.isEmpty) return const MasterResult([], 'The MTA 0.5 master list is empty.');
  final asked = await probeListed(env, d, [for (final x in validList) Endpoint(x.host, x.port + 123)], run);
  final have = {for (final f in asked) '${f.host}:${f.port}'};
  final haveQp = {for (final f in asked) '${f.host}:${f.queryPort > 0 ? f.queryPort : f.port}'};
  return MasterResult([
    ...asked,
    for (final x in validList)
      if (!have.contains('${x.host}:${x.port}') && !haveQp.contains('${x.host}:${x.port + 123}'))
        ServerRecord(
            name: x.name, game: d.name, players: x.players, max: x.max, map: x.map, pingMs: 0, host: x.host, port: x.port, queryPort: x.port + 123, version: '0.5'),
  ], '');
}

String _queryTagOf(String key) {
  if (key.startsWith('valve:')) {
    final i1 = key.indexOf(':', 6);
    if (i1 < 0) return '';
    final i2 = key.indexOf(':', i1 + 1);
    if (i2 < 0) return '';
    final fl = key.substring(i2 + 1).trim();
    return fl.isEmpty ? '' : ' filter=${DebugLog.safeVal('filter', fl, maxLen: 64)}';
  }
  if (key.startsWith('api:')) {
    final fl = key.substring(4).trim();
    return fl.isEmpty ? '' : ' filter=${DebugLog.safeVal('filter', fl, maxLen: 64)}';
  }
  if (key.startsWith('dp:')) {
    final last = key.lastIndexOf(':');
    if (last <= 2) return '';
    final pr = key.substring(last + 1).trim();
    return pr.isEmpty ? '' : ' proto=${DebugLog.safeVal('proto', pr, maxLen: 48)}';
  }
  if (key.startsWith('gs1:')) {
    final last = key.lastIndexOf(':');
    if (last <= 3) return '';
    final gm = key.substring(last + 1).trim();
    return gm.isEmpty ? '' : ' filter=${DebugLog.safeVal('filter', gm, maxLen: 48)}';
  }
  return '';
}

/// The cache of one scan: switched off sources are not asked,
/// every answer is noted; the answers themselves stay in the shared [inner] cache.
class _ScanCache extends MasterCache {
  _ScanCache(this.inner, this.book, this.masters, this.gameKey, {this.cancelled}) : super(inner.clock);
  final MasterCache inner;
  final MasterGate masters;
  final String gameKey;
  final bool Function()? cancelled;

  /// 'dns blocked' for an empty answer of a master whose DNS answer was blocked (rule 67), else 'direct'.
  String direct(String name, int count) => count == 0 && masters.blockedOf(name) != null ? 'dns blocked' : 'direct';
  final SourceBook book;
  bool closed = false;

  bool _isCancelled() =>
      (cancelled?.call() ?? false) || ((Zone.current[masterCancelledKey] as bool Function()?)?.call() ?? false);

  @override
  bool isOff(String key) => book.isOff(sourceNameOf(key));

  @override
  Future<T> get<T>(String key, Future<T> Function() ask, bool Function(T v) worthKeeping) async {
    final name = sourceNameOf(key);
    final isFeed = key.startsWith('feed:') || key.startsWith('nfeed:');
    final api = key.startsWith('api:') || isFeed;
    if (closed || _isCancelled()) return (api ? null : <Never>[]) as T;
    if (book.isOff(name)) {
      book.note(name, 0, 'off');
      return (api ? null : <Never>[]) as T;
    }
    final startMs = clock.nowMs();
    book.begin(name);
    try {
      final r = await inner.get<T>(key, ask, worthKeeping);
      if (closed) return r;
      final wasCancelled = _isCancelled();
      final ms = clock.nowMs() - startMs;
      if (r is List) {
        if (wasCancelled && r.isEmpty && !inner.heard(key)) {
          return r;
        }
        book.recordTargets(name, r);
        if (isFeed) {
          if (r.isNotEmpty || inner.heard(key)) {
            book.note(name, r.length, 'backend', answered: inner.heard(key));
          } else {
            book.note(name, 0, 'no answer');
          }
        } else {
          book.note(name, r.length, direct(name, r.length), answered: inner.heard(key));
        }
        if (DebugLog.enabled) {
          final prov = isFeed ? 'feed' : direct(name, r.length);
          final tag = _queryTagOf(key);
          DebugLog.log('master', 'query game=$gameKey source=$name$tag provider=$prov rows=${r.length} ms=$ms');
        }
      } else if (isFeed) {
        if (wasCancelled) return r;
        book.note(name, 0, 'no answer');
        if (DebugLog.enabled) {
          DebugLog.log('master', 'query game=$gameKey source=$name provider=feed rows=0 ms=$ms err=no_answer');
        }
      }
      return r;
    } on Object catch (e) {
      if (!closed && !_isCancelled()) {
        book.note(name, 0, isFeed ? 'no answer' : 'direct');
        if (DebugLog.enabled) {
          final tag = _queryTagOf(key);
          DebugLog.log('master', 'query game=$gameKey source=$name$tag rows=0 ms=${clock.nowMs() - startMs} err=$e');
        }
      }
      rethrow;
    }
  }
}
