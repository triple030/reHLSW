import 'dart:math' as math;

import 'package:rehlsw_core/rehlsw_core.dart';

/// Mutually exclusive fake-player status shown in Players headers across Preview, Info, 2003 Info, and Mobile.
enum FakePlayerStatusKind { none, checking, filtering, detected }

/// Computes the calm, mutually exclusive fake-player header status, spinner state, and optional hover tooltip.
({FakePlayerStatusKind kind, String label, String tooltip, int count, bool spinning}) fakePlayerHeaderStatus({
  required FilteredPlayers filtered,
  required bool hideFakePlayers,
  bool fading = false,
}) {
  if (hideFakePlayers) {
    if (filtered.bridging) {
      return (
        kind: FakePlayerStatusKind.checking,
        label: 'Checking players...',
        tooltip: '',
        count: 0,
        spinning: true,
      );
    }
    if (filtered.phase == VerificationPhase.filtering || fading) {
      return (
        kind: FakePlayerStatusKind.filtering,
        label: 'Fake players detected, filtering...',
        tooltip: '',
        count: filtered.hidden,
        spinning: true,
      );
    }
    if (filtered.hidden > 0) {
      return (
        kind: FakePlayerStatusKind.none,
        label: '',
        tooltip: '',
        count: filtered.hidden,
        spinning: false,
      );
    }
    if (filtered.checking || filtered.phase == VerificationPhase.checking) {
      return (
        kind: FakePlayerStatusKind.checking,
        label: 'Checking players...',
        tooltip: '',
        count: 0,
        spinning: true,
      );
    }
    return const (kind: FakePlayerStatusKind.none, label: '', tooltip: '', count: 0, spinning: false);
  }
  if (filtered.detected > 0) {
    final n = filtered.detected;
    return (
      kind: FakePlayerStatusKind.detected,
      label: 'Fake players detected',
      tooltip: n == 1 ? '1 fake player detected' : '$n fake players detected',
      count: n,
      spinning: false,
    );
  }
  return const (kind: FakePlayerStatusKind.none, label: '', tooltip: '', count: 0, spinning: false);
}

/// Computes the settled bottom summary footer inside the Players pane (suppressed while [spinning]).
({String label, String tooltip}) fakePlayerFooterSummary({
  required FilteredPlayers filtered,
  required bool hideFakePlayers,
  required bool hasVisiblePlayers,
  bool spinning = false,
}) {
  if (spinning) {
    return const (label: '', tooltip: '');
  }
  final mapSpoof = filtered.mapSpoofing;
  final rotating = filtered.rotatingMaps;
  final hiddenCount = hideFakePlayers ? filtered.hidden : 0;
  if (hideFakePlayers && hiddenCount > 0) {
    final isEmptyServer = !hasVisiblePlayers && filtered.provisionalHidden == 0;
    final variable = filtered.variableFakeCount;
    final String label;
    if (variable) {
      if (isEmptyServer) {
        if (rotating) {
          label = 'Server is actually empty - fake players hidden, rotating fake maps';
        } else if (mapSpoof) {
          label = 'Server is actually empty - fake players hidden, fake maps detected';
        } else {
          label = 'Server is actually empty - fake players hidden';
        }
      } else if (rotating) {
        label = 'Fake players hidden, rotating fake maps (spoofed by server)';
      } else if (mapSpoof) {
        label = 'Fake players hidden, fake maps detected (spoofed by server)';
      } else {
        label = 'Fake players hidden (spoofed by server)';
      }
    } else if (isEmptyServer) {
      if (rotating) {
        label = hiddenCount == 1
            ? 'Server is actually empty - 1 fake player hidden, rotating fake maps'
            : 'Server is actually empty - $hiddenCount fake players hidden, rotating fake maps';
      } else if (mapSpoof) {
        label = hiddenCount == 1
            ? 'Server is actually empty - 1 fake player hidden, fake maps detected'
            : 'Server is actually empty - $hiddenCount fake players hidden, fake maps detected';
      } else {
        label = hiddenCount == 1
            ? 'Server is actually empty - 1 fake player hidden'
            : 'Server is actually empty - $hiddenCount fake players hidden';
      }
    } else if (rotating) {
      label = hiddenCount == 1
          ? '1 fake player hidden, rotating fake maps (spoofed by server)'
          : '$hiddenCount fake players hidden, rotating fake maps (spoofed by server)';
    } else if (mapSpoof) {
      label = hiddenCount == 1
          ? '1 fake player hidden, fake maps detected (spoofed by server)'
          : '$hiddenCount fake players hidden, fake maps detected (spoofed by server)';
    } else {
      label = hiddenCount == 1
          ? '1 fake player hidden (spoofed by server)'
          : '$hiddenCount fake players hidden (spoofed by server)';
    }
    final String tip;
    if (filtered.phase == VerificationPhase.inconclusive) {
      tip = 'Fake players hidden. Remaining players could not be verified.';
    } else if (variable) {
      final lo = filtered.hiddenMin > 0 ? filtered.hiddenMin : hiddenCount;
      final hi = filtered.hiddenMax > 0 ? filtered.hiddenMax : hiddenCount;
      if (hi > lo) {
        tip = hiddenCount == 1
            ? '1 fake player hidden now (recent range: $lo-$hi)'
            : '$hiddenCount fake players hidden now (recent range: $lo-$hi)';
      } else {
        tip = hiddenCount == 1
            ? '1 fake player hidden (spoofed by server)'
            : '$hiddenCount fake players hidden (spoofed by server)';
      }
    } else {
      tip = label;
    }
    return (label: label, tooltip: tip);
  }
  if (rotating) {
    const label = 'Rotating fake maps detected (spoofed by server)';
    return const (label: label, tooltip: label);
  }
  if (mapSpoof) {
    const label = 'Fake maps detected (spoofed by server)';
    return const (label: label, tooltip: label);
  }
  return const (label: '', tooltip: '');
}

/// Summary counts for the Preview band's Players header, keeping real bots strictly separate from
/// single-source fake-player deductions (live positive, session cache, backend `h`, or legacy `f`).
({int shownHumans, int nonHiddenBots, int hiddenFake}) playersHeaderSummary({
  required ServerRecord rec,
  required int rowHumans,
  required int rowBots,
  required int listedHumans,
  required int classifiedBotRows,
  required int hiddenFake,
  required int validLiveHidden,
  required bool hideFakePlayers,
  bool hasBackendOrSessionOverride = false,
}) {
  final base = serverOccupancy(rec);
  final declaredBots = (base.bots - rec.extraBots).clamp(0, base.bots);
  final effectiveHidden = hideFakePlayers ? hiddenFake : 0;
  if (effectiveHidden > 0) {
    // Priority 2 (conclusive live positive): single-source live human count, never cross-subtracting feed extras.
    final subtractDeclared = (classifiedBotRows > 0 || rec.playersExcludeBots) ? 0 : declaredBots;
    final shownHumans = math.max(0, listedHumans - subtractDeclared);
    return (shownHumans: shownHumans, nonHiddenBots: declaredBots, hiddenFake: effectiveHidden);
  }
  final inferredTotal = hideFakePlayers
      ? (validLiveHidden > 0 ? validLiveHidden : (hasBackendOrSessionOverride ? 1 : rec.extraBots))
      : 0;
  final shownHumans = (inferredTotal == 0 && rowBots == 0 && classifiedBotRows == 0 && listedHumans > rowHumans)
      ? listedHumans
      : rowHumans;
  return (shownHumans: shownHumans, nonHiddenBots: declaredBots, hiddenFake: 0);
}

/// Texts of the Preview band (06 S0, S8, S10, S13) without widgets.

/// h:mm:ss, or m:ss below an hour.
String playTime(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h >= 1 ? '$h:${'$m'.padLeft(2, '0')}:${'$sec'.padLeft(2, '0')}' : '$m:${'$sec'.padLeft(2, '0')}';
}

/// One row of the Players panel: Time dim with "~" when reHLSW only saw the player since then.
class PlayerCells {
  const PlayerCells(
    this.name,
    this.score,
    this.time,
    this.ping, {
    this.estimated = false,
    this.team = '',
    this.deaths = '',
    this.unnamed = false,
    this.kind = PlayerKind.human,
    this.isFake = false,
    this.stableKey = '',
  });
  final String name;
  final String score;
  final String time;
  final String ping;
  final bool estimated;

  /// Team as shown (06 S8): UT numbers named, others as the server sent them; empty without one.
  final String team;

  /// Deaths, empty when the server sends none.
  final String deaths;

  /// True when the server sent an empty/whitespace-only player name and a fallback label is shown.
  final bool unnamed;

  /// Player classification (human, bot, connecting).
  final PlayerKind kind;

  /// True when this row is a detected fake player (shown muted with ` (fake)` when Hide fake players is OFF or fading out).
  final bool isFake;

  /// Stable identity key computed before score sorting (`name#occ`).
  final String stableKey;

  /// Returns a copy marked as fake for fade-out presentation.
  PlayerCells asFake() => isFake
      ? this
      : PlayerCells(
          name,
          score,
          time,
          ping,
          estimated: estimated,
          team: team,
          deaths: deaths,
          unnamed: unnamed,
          kind: kind,
          isFake: true,
          stableKey: stableKey,
        );
}

/// The name of a team the server sent (06 S8): UT and other GameSpy 1 games count 0 Red, 1 Blue, 2 Green, 3 Gold,
/// 255 no team. SWAT 4 maps 0 SWAT and 1 Suspects. Every other text stays as sent.
String teamName(String family, String raw, {String gameKey = ''}) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  if (gameKey.trim().toLowerCase() == 'swat4') {
    return switch (t) {
      '0' => 'SWAT',
      '1' => 'Suspects',
      '255' || '-1' => '',
      _ => t,
    };
  }
  if (family == 'gs1') {
    if (t.toLowerCase() == 'none') return '';
    return switch (t) {
      '0' => 'Red',
      '1' => 'Blue',
      '2' => 'Green',
      '3' => 'Gold',
      '255' || '-1' => '',
      _ => t,
    };
  }
  return t;
}

/// Maps Battlefield 2 / 2142 team abbreviations to ISO-3166 / EU flag codes (`US`, `CN`, `EU`), or `''`.
String bf2TeamFlagCode(String gameKey, String team) {
  final g = gameKey.trim().toLowerCase();
  if (g != 'battlefield2' && g != 'battlefield2142') {
    return '';
  }
  return switch (team.trim().toUpperCase()) {
    'US' || 'USMC' => 'US',
    'CH' || 'PLA' || 'CHINA' => 'CN',
    'EU' => 'EU',
    _ => '',
  };
}

/// Team and Deaths columns only when a player has them (06 S8).
bool teamColumn(List<PlayerCells> rows) => rows.any((r) => r.team.isNotEmpty);
bool deathsColumn(List<PlayerCells> rows) => rows.any((r) => r.deaths.isNotEmpty);

final RegExp _numericTeamRx = RegExp(r'^\d+$');

/// "Red 6 : 4 Blue" over the Players table (06 S8): teams by size (then name), at most 4.
/// Suppresses single-team summaries and prefixes unmapped purely numeric team IDs.
String teamLine(List<PlayerCells> rows, {String Function(String)? trTeam}) {
  final n = <String, int>{};
  for (final r in rows) {
    if (r.team.isNotEmpty) {
      n[r.team] = (n[r.team] ?? 0) + 1;
    }
  }
  if (n.length < 2) {
    return '';
  }
  String label(String k) {
    final mapped = trTeam == null ? k : trTeam(k);
    return _numericTeamRx.hasMatch(mapped) ? 'Team $mapped' : mapped;
  }
  final t = n.entries.toList()..sort((a, b) => a.value != b.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  if (t.length == 2) {
    final a = label(t[0].key);
    final b = label(t[1].key);
    if (_numericTeamRx.hasMatch(t[0].key) || _numericTeamRx.hasMatch(t[1].key)) {
      return '$a (${t[0].value}) : (${t[1].value}) $b';
    }
    return '$a ${t[0].value} : ${t[1].value} $b';
  }
  return [
    for (final e in t.take(4))
      _numericTeamRx.hasMatch(e.key) ? '${label(e.key)} (${e.value})' : '${label(e.key)} ${e.value}',
  ].join(', ');
}

/// Time header tooltip (S8).
const String timeTip = 'Time on the server';

final RegExp _unicodeWsEdgeRx = RegExp(
  r'^[\s\u00A0\u1680\u2000-\u200B\u202F\u205F\u3000\uFEFF]+|[\s\u00A0\u1680\u2000-\u200B\u202F\u205F\u3000\uFEFF]+$',
);

String _cleanPlayerName(String raw) => raw.replaceAll(_unicodeWsEdgeRx, '');

/// True when a GoldSrc/Source player entry is an empty connecting placeholder (blank name, 0 score, no play time).
bool isConnectingGhost(String family, PlayerInfo p) {
  if (family != 'goldsrc') return false;
  if (_cleanPlayerName(p.name).isNotEmpty || p.score != 0) return false;
  final pingTrim = p.ping.trim();
  return pingTrim.isEmpty || pingTrim == '0:00';
}

/// The protocol gives a play time of its own (A2S, GoldSrc: the third answer column).
bool ownPlayTime(String family) => family == 'goldsrc';

/// Ping column only when the protocol gives it (S8): not for A2S, nor when no player has a ping.
bool pingColumn(String family, List<PlayerInfo> players) =>
    !ownPlayTime(family) && (players.isEmpty || players.any((p) => p.ping.trim().isNotEmpty || p.kind != PlayerKind.human));

int _kindSortRank(PlayerKind kind) => switch (kind) {
  PlayerKind.human => 0,
  PlayerKind.bot => 1,
  PlayerKind.connecting => 2,
};

/// The rows, sorted humans first, then non-humans, by score (highest first, then as sent).
/// When [fakeIndices] is provided, matching indices into [players] are marked [PlayerCells.isFake] before sorting.
List<PlayerCells> playerCells(
  String family,
  List<PlayerInfo> players, {
  PlayerTimes? times,
  String gameKey = '',
  Set<int> fakeIndices = const <int>{},
}) {
  final out = <(int, int, PlayerCells)>[];
  final seenNames = <String, int>{};
  for (var i = 0; i < players.length; i++) {
    final p = players[i];
    if (isConnectingGhost(family, p)) {
      continue;
    }
    var time = '';
    const est = false;
    var ping = p.ping;
    if (ownPlayTime(family)) {
      time = p.ping;
      ping = '';
    } else {
      ping = switch (p.kind) {
        PlayerKind.human => p.ping,
        PlayerKind.bot => 'bot',
        PlayerKind.connecting => 'connecting',
      };
    }
    final isUnnamed = _cleanPlayerName(p.name).isEmpty;
    final displayName = isUnnamed ? (family == 'goldsrc' ? '(hidden)' : '(unnamed)') : p.name;
    final occ = (seenNames[displayName] ?? 0) + 1;
    seenNames[displayName] = occ;
    final stableKey = occ == 1 ? displayName : '$displayName\u0000$occ';
    final scoreText = (family == 'q3' && p.score == -9999) ? 'Spec' : '${p.score}';
    out.add((
      p.score,
      i,
      PlayerCells(
        displayName,
        scoreText,
        time,
        ping,
        estimated: est,
        team: teamName(family, p.team, gameKey: gameKey),
        deaths: p.deaths == null ? '' : '${p.deaths}',
        unnamed: isUnnamed,
        kind: p.kind,
        isFake: fakeIndices.contains(i),
        stableKey: stableKey,
      ),
    ));
  }
  out.sort((a, b) {
    final ar = _kindSortRank(a.$3.kind);
    final br = _kindSortRank(b.$3.kind);
    if (ar != br) {
      return ar.compareTo(br);
    }
    final au = a.$3.unnamed;
    final bu = b.$3.unnamed;
    if (au != bu) {
      return au ? 1 : -1;
    }
    return a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2);
  });
  return [for (final o in out) o.$3];
}

/// Stabilizes pre-proof player row ordering while fake-player verification is in progress:
/// surviving players keep their previous relative positions while brand-new arrivals append after them.
List<PlayerCells> stabilizePreProofOrder(List<PlayerCells> cells, Map<String, int> prevOrder) {
  if (cells.length <= 1 || prevOrder.isEmpty) {
    return cells;
  }
  final indexed = <(int, int, PlayerCells)>[
    for (var i = 0; i < cells.length; i++)
      (prevOrder[cells[i].stableKey] ?? (1000000 + i), i, cells[i]),
  ]..sort((a, b) {
      final cmp = a.$1.compareTo(b.$1);
      return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
    });
  return <PlayerCells>[for (final e in indexed) e.$3];
}

/// "N, avg A" under the band graph (S0): the latency shown (S10) and the average of the answers in the graph, one decimal;
/// empty without an answer.
String pingLine(List<int> pings) {
  final ok = [for (final p in pings) if (p > 0) p];
  if (ok.isEmpty) {
    return '';
  }
  final shown = latencyShown(pings);
  final cur = shown.isEmpty || shown.last <= 0 ? ok.last : shown.last;
  final avg = ok.reduce((a, b) => a + b) / ok.length;
  return '$cur, \u00d8 ${avg.toStringAsFixed(1)}';
}

/// Band graph (S10): bars that fit a width at 3 px pitch.
int bandGraphSlots(double width) => math.max(0, (width - 6) ~/ 3);

/// Maximum ceiling of the band graph (S10): 400 ms.
const int bandGraphTop = 400;

/// Dynamic vertical scale top of the band graph: at least 100 ms in 50 ms steps, capped at [bandGraphTop].
int bandGraphScale(List<int> pings) {
  var peak = 0;
  for (final p in pings) {
    if (p > peak) peak = p;
  }
  if (peak <= 100) return 100;
  final stepped = ((peak + 49) ~/ 50) * 50;
  return math.min(stepped, bandGraphTop);
}

/// Bar height of an answer in a graph area of [area] px for scale [top]: at least 3 px for positive ping, full height above [top].
double bandGraphBar(int ms, double area, {int top = bandGraphTop}) {
  final minBar = math.min(3.0, area);
  if (top <= 0) return area;
  return (ms * area / top).roundToDouble().clamp(minBar, area);
}

/// Width of the band graph (S10): the info column, at most 360 px; the bars keep their 3 px pitch.
double bandGraphWidth(double column) => math.min(column, 360);

/// The answers the graph shows: the newest that fit [width] (one bar a second).
List<int> visiblePings(List<int> pings, double width) {
  final n = bandGraphSlots(bandGraphWidth(width));
  return pings.length > n ? pings.sublist(pings.length - n) : pings;
}

final RegExp _p0TailRx = RegExp(r'\s*\(P0\)$');

/// Baseline detail lines (Difficulty, Server, Version, Clients, Anticheat) rendered immediately
/// from a list-answered row before the first live query completes.
List<(String, String)> baselineDetailLines(
  Catalog c,
  GameDef? d,
  ServerRecord f, {
  bool answered = false,
  int valveIpClusterCount = 0,
}) {
  final out = <(String, String)>[];
  final def = d ?? (f.gameKey.isNotEmpty ? c.byKey(f.gameKey) : null) ?? (f.game.isNotEmpty ? c.byName(f.game) : null);
  final gKey = def?.key ?? f.gameKey;
  final gApp = f.appId > 0 ? f.appId : (def?.steamApp ?? 0);
  final isL4d2 = isL4d2Server(game: gKey.isNotEmpty ? gKey : f.game, folder: f.folder, appId: gApp);
  final isL4d1 = isL4d1Server(game: gKey.isNotEmpty ? gKey : f.game, folder: f.folder, appId: gApp);
  if (isL4d1 || isL4d2) {
    final diff = l4dDifficultyFromRules(f.raw?['z_difficulty']);
    if (diff.isNotEmpty) {
      out.add(('Difficulty', diff));
    }
  }
  if (isL4d2 &&
      isL4d2OfficialServer(
        name: f.name,
        host: f.host,
        maxPlayers: f.max,
        answered: answered,
        valveIpClusterCount: valveIpClusterCount,
      )) {
    out.add(('Server', l4d2OfficialServerHint));
  }
  if (gKey == 'projectzomboid' || gApp == 108600) {
    out.addAll(projectZomboidDetailLines(keywords: f.raw?['keywords']));
  }
  String ver = '';
  if (def != null && def.family == 'goldsrc') {
    final base = LiveResult()
      ..info = f
      ..protocol = f.proto
      ..rehldsWon = f.rehldsWon;
    final lines = detailLines(c, def, base);
    ver = lines.where((x) => x.$1 == 'Version').map((x) => x.$2).firstOrNull ?? '';
  }
  if (ver.isEmpty) {
    ver = effectiveRecordVersion(f).trim();
  }
  if (ver == 'P0' || ver == '(P0)') {
    ver = '';
  } else if (ver.endsWith('(P0)')) {
    ver = ver.replaceFirst(_p0TailRx, '').trim();
  }
  if (ver.isNotEmpty) {
    out.add(('Version', ver));
  }
  final rw = f.rehldsWon;
  if (rw != null && rw.clients.isNotEmpty) {
    final clients = formatWonClients(rw.clients);
    if (clients.isNotEmpty) {
      out.add(('Clients', clients));
    }
  }
  final ac = antiCheatOf(def, info: f);
  if (ac.isNotEmpty) {
    out.add(('Anticheat', ac));
  }
  return out;
}
