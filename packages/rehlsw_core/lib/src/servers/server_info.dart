/// The server info (06-server-info S1 to S13): detail lines, add-ons, players, cvars, latency, refresh and auto retry.
library;

import 'dart:convert';
import 'dart:math';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/text.dart' show TextSafe, compareNatural, stripRichTextTags;
import '../join/join_templates.dart';
import '../query/family.dart' show tableMode;
import '../query/l4d2.dart'
    show isL4d1Server, isL4d2OfficialServer, isL4d2Server, l4d2OfficialServerHint, l4dDifficultyFromRules;
import '../query/q3.dart' show Q3Text;
import '../query/record.dart';
import '../query/rehldswon.dart';
import 'server_rows.dart' show effectiveRecordVersion, effectiveServerVersion;

/// S7: a number above 0 with at most 2 decimals (invariant), else null.
String? detailNum(String? v) {
  if (v == null || !RegExp(r'^\s*[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?\s*$').hasMatch(v)) return null;
  final n = double.parse(v.trim());
  if (!(n > 0) || n > 1e12) return null;
  final r = (n * 100).round() / 100;
  var s = r.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

/// S7: yes, no, "Not set" when missing, else as sent.
String yesNo(String? v) {
  if (v == null) return 'Not set';
  if (const {'1', 'true', 'True', 'on'}.contains(v)) return 'Yes';
  if (const {'0', 'false', 'False', 'off'}.contains(v)) return 'No';
  return v;
}

/// The detail lines of a server (S1 to S7): Limits, the family lines, AddOns, Anticheat, Mutators; empty values left out.
/// [rconVersion]: a version read by rcon (wins for GoldSrc, its own line else).
List<(String, String)> detailLines(
  Catalog c,
  GameDef d,
  LiveResult r, {
  String rconVersion = '',
  int valveIpClusterCount = 0,
}) {
  final l = <(String, String)>[];
  String? rr(String k) => r.rule(k);
  void add(String a, String? b) {
    if (b != null && b.trim().isNotEmpty) l.add((a, b));
  }

  final lim = <String>[];
  void limit(String k, String one, [String? many]) {
    final n = detailNum(rr(k));
    if (n != null) lim.add(_formatLimit(n, one, many));
  }

  final acFlag = _ruleTruthy(rr('anticheat')) || _ruleTruthy(r.info?.raw?['anticheat']);
  if (d.key == 'wardogs') {
    add('Version', r.info?.version);
    add('Mode', r.info?.mode);
    return l;
  }
  if (d.family != 'goldsrc' && rconVersion.isNotEmpty) add('Server version', rconVersion);
  switch (d.family) {
    case 'goldsrc':
      final rawTl = detailNum(rr('mp_timelimit'));
      final tl = rawTl == null
          ? null
          : (d.key == 'blackmesa' ? detailNum('${double.parse(rawTl) / 60}') : rawTl);
      if (tl != null) {
        final left = rr('amx_timeleft');
        lim.add('$tl min${left != null && left.isNotEmpty && left != '0' ? ' ($left left)' : ''}');
      }
      limit('mp_fraglimit', 'frag');
      limit('mp_winlimit', 'win');
      limit('mp_maxrounds', 'round');
      if (d.key == 'quakelive') {
        limit('timelimit', 'min', 'min');
        final qlGt = (rr('g_gametype') ?? '').trim();
        final qlMode = (r.info?.mode ?? '').trim().toLowerCase();
        final qlFactory = (rr('g_factory') ?? '').trim().toLowerCase();
        if (_isQuakeLiveRoundBased(qlGt, qlFactory, qlMode, detailNum(rr('roundlimit')) != null)) {
          limit('roundlimit', 'round');
        } else {
          limit('fraglimit', 'frag');
          final qlFfa = qlGt == '0' || qlMode == 'free for all' || qlMode == 'ffa';
          if (!qlFfa) limit('capturelimit', 'cap');
        }
      } else if (d.key == 'arma2') {
        limit('timeleft', 'min left', 'min left');
      }
      final isPz = d.key == 'projectzomboid' || r.info?.appId == 108600;
      final isBaro = d.key == 'barotrauma' || r.info?.appId == 602960;
      if (isPz) {
        for (final pair in projectZomboidDetailLines(
          pvpRule: rr('pvp'),
          openRule: rr('open'),
          lastWipeRule: rr('lastWipe'),
          keywords: r.info?.raw?['keywords'],
        )) {
          add(pair.$1, pair.$2);
        }
      } else if (isBaro) {
        final baroFf = rr('friendlyfireenabled');
        if (_ruleTruthy(baroFf)) {
          add('Friendly Fire', 'Yes');
        } else if (_ruleExplicitFalse(baroFf)) {
          add('Friendly Fire', 'No');
        }
      } else {
        final mpFf = rr('mp_friendlyfire');
        if (mpFf != null && mpFf.trim().isNotEmpty) {
          add('Friendly Fire', yesNo(mpFf));
        } else if (d.key == 'nmrih' || r.info?.appId == 224260) {
          final kwFf = _nmrihFriendlyFire(r.info?.raw?['keywords']);
          if (kwFf != null) {
            add('Friendly Fire', kwFf);
          } else {
            add('Friendly Fire', 'Not set');
          }
        } else if (_mpFriendlyFireGameKeys.contains(d.key)) {
          add('Friendly Fire', 'Not set');
        }
      }
      final rawInfoVer = r.info?.version ?? '';
      final pzRuleVer = isPz ? (rr('version') ?? '') : '';
      final effInfoVer = r.info == null
          ? (isPz ? effectiveServerVersion('projectzomboid', '', ruleVersion: pzRuleVer) : '')
          : effectiveRecordVersion(r.info!, ruleVersion: pzRuleVer);
      final dummySuppressed = rawInfoVer.isNotEmpty && effInfoVer.isEmpty;
      final infoGv = effInfoVer.replaceAll(RegExp(r'\s*\(P\d+\)$|^P\d+$'), '').trim();
      final gp = r.protocol > 0 ? r.protocol : (r.info?.proto ?? 0);
      var gv = rconVersion.isNotEmpty ? rconVersion : infoGv;
      if (gv.isEmpty && !dummySuppressed && gp >= 35) gv = c.goldVersion(gp).replaceAll(RegExp(r'\s*\(P\d+\)$'), '');
      final rwInfo = r.rehldsWon ?? RehldsWonInfo.fromRuleLookup(rr);
      final rwon = rwInfo == null ? '' : cleanRehldsWonEngine(rwInfo.engineVersion);
      final isRwon = rwInfo != null || RegExp(r'\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false).hasMatch(infoGv);
      final cleanInfoGv = infoGv.replaceAll(RegExp(r'\s*\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false), '').trim();
      final svVer = rr('sv_version') ?? '';
      final svVerExe = _svVersionExe(svVer);
      final rehldsVer = _cleanRehldsVersion(rr('rehlds_version') ?? rr('sv_rehlds_version'));
      final rawA2sVer = (r.info?.raw?['version'] ?? '').trim();
      final realEngineVer = svVerExe.isNotEmpty
          ? svVerExe
          : (rawA2sVer.isNotEmpty
              ? rawA2sVer
              : (cleanInfoGv.isNotEmpty && !cleanInfoGv.toLowerCase().endsWith('.x') ? cleanInfoGv : ''));
      final hasWonProtos = rwInfo != null &&
          rwInfo.protocols.isNotEmpty &&
          ((rr('sv_won_protocols') ?? '').trim().isNotEmpty || r.rules.isEmpty);
      final crossSteam = !hasWonProtos && rwon.isNotEmpty && gp > 0 && gp <= 46 && svVer.contains(',48,');
      final crossWon = !hasWonProtos && r.wonProto >= 31 && r.wonProto <= 46 && gp == 48;
      if (isRwon) {
        final rwTag = rwon.isEmpty
            ? 'reHLDSWON'
            : (rwon.toLowerCase().startsWith('rehldswon') ? rwon : 'reHLDSWON $rwon');
        if (rconVersion.isNotEmpty) {
          gv = rconVersion.toLowerCase().contains('rehldswon') ? rconVersion : '$rwTag, $rconVersion';
        } else if (rehldsVer.isNotEmpty) {
          gv = '$rwTag / ReHLDS $rehldsVer';
        } else if (realEngineVer.isNotEmpty) {
          gv = '$rwTag, $realEngineVer';
        } else {
          gv = rwTag;
        }
      } else if (rehldsVer.isNotEmpty && rconVersion.isEmpty) {
        gv = realEngineVer.isNotEmpty ? 'ReHLDS $rehldsVer, $realEngineVer' : 'ReHLDS $rehldsVer';
      }
      final String protoMeta;
      if (hasWonProtos) {
        final mode = rwInfo.modeLabel;
        if (rwInfo.clients.isNotEmpty) {
          protoMeta = mode;
        } else {
          final range = formatWonProtocols(rwInfo.protocols);
          protoMeta = mode.isNotEmpty ? '$mode $range' : range;
        }
      } else if (crossWon) {
        protoMeta = 'WON/Steam P$gp + P${r.wonProto}';
      } else if (crossSteam) {
        protoMeta = 'WON/Steam P$gp + P48';
      } else {
        protoMeta = gp > 0 ? 'Protocol $gp' : '';
      }
      final displayType = _displayServerType(d, r);
      final meta = [r.os, if (!hasWonProtos) displayType, if (protoMeta.isNotEmpty) protoMeta].where((x) => x.isNotEmpty).join(', ');
      add('Version', gv.isNotEmpty ? '$gv${meta.isNotEmpty ? ' ($meta)' : ''}' : meta);
      if (rwInfo != null && rwInfo.clients.isNotEmpty) {
        add('Clients', formatWonClients(rwInfo.clients));
      }
      final info = r.info;
      final isL4d2 = isL4d2Server(game: d.key, folder: info?.folder ?? '', appId: info?.appId ?? d.steamApp);
      final isL4d1 = isL4d1Server(game: d.key, folder: info?.folder ?? '', appId: info?.appId ?? d.steamApp);
      if (isL4d1 || isL4d2) {
        final diff = l4dDifficultyFromRules(rr('z_difficulty') ?? info?.raw?['z_difficulty']);
        if (diff.isNotEmpty) add('Difficulty', diff);
      }
      if (isL4d2 &&
          info != null &&
          isL4d2OfficialServer(
            name: info.name,
            host: info.host,
            maxPlayers: info.max,
            answered: true,
            valveIpClusterCount: valveIpClusterCount,
          )) {
        add('Server', l4d2OfficialServerHint);
      }
      final infoInVersion = cleanInfoGv.isNotEmpty &&
          (gv == infoGv ||
              gv == cleanInfoGv ||
              (rconVersion.isNotEmpty && (rconVersion == infoGv || rconVersion == cleanInfoGv)) ||
              (rconVersion.isEmpty &&
                  ((isRwon && rehldsVer.isEmpty) || (!isRwon && rehldsVer.isNotEmpty)) &&
                  realEngineVer == cleanInfoGv));
      final p = r.info?.proto ?? 0;
      if (p > 0 && p < 40 && cleanInfoGv.isNotEmpty && !infoInVersion) {
        add('Server version', effInfoVer);
      }
    case 'q3':
      final q3Tl = detailNum(rr('timelimit'));
      if (q3Tl != null) {
        lim.add('$q3Tl min');
      } else {
        final mt = (rr('g_match_time') ?? '').trim();
        if (mt.isNotEmpty) {
          final mtn = detailNum(mt);
          if (mtn != null) {
            lim.add('$mtn min');
          } else if (mt != '0' && mt != '0:00' && mt != '00:00') {
            lim.add(mt);
          }
        }
      }
      limit('fraglimit', 'frag');
      final q3Gt = (rr('g_gametype') ?? '').trim();
      final q3Mode = (r.info?.mode ?? '').trim().toLowerCase();
      final q3Ffa = q3Gt == '0' || q3Mode == 'free for all';
      if (!q3Ffa) limit('capturelimit', 'cap');
      limit('roundlimit', 'round');
      // S2: Call of Duty names it scr_friendlyfire; omit when neither rule is sent
      final q3Ff = rr('g_friendlyFire') ?? rr('scr_friendlyfire');
      if (q3Ff != null && q3Ff.trim().isNotEmpty) {
        add('Friendly Fire', yesNo(q3Ff));
      }
      final fg = Q3Text.plain(rr('fs_game') ?? '').trim();
      final gn = Q3Text.plain(rr('gamename') ?? '').trim();
      final cg = Q3Text.plain(rr('com_gamename') ?? '').trim();
      final q3RawMod = fg.isNotEmpty ? fg : (gn.isNotEmpty ? gn : cg);
      if (q3RawMod.isNotEmpty) {
        final q3Jt = JoinTemplates(c);
        final mapped = q3Jt.isBaseFolder(d, q3RawMod) ? q3RawMod : q3Jt.modNameFor(d, q3RawMod);
        add('Mod', mapped);
      }
      // a shortversion without a digit (CoD4X sends -) is none
      final svr = Q3Text.plain(rr('shortversion') ?? '').trim();
      final sv = svr.contains(RegExp(r'\d')) ? svr : '';
      final pr = Q3Text.plain(rr('protocol') ?? '').trim();
      final q3Ver = Q3Text.plain(rr('version') ?? '').trim();
      final rev = Q3Text.plain(rr('revision') ?? '').trim();
      final infoVer = Q3Text.plain(r.info?.version ?? '').trim();
      final gameVer = Q3Text.plain(rr('gameversion') ?? '').trim();
      final infoIsBareProto = RegExp(r'^P\d+$').hasMatch(infoVer);
      if (sv.isNotEmpty) {
        add('Version', 'v$sv${pr.isNotEmpty ? ' (Protocol $pr)' : ''}');
      } else if (q3Ver.isNotEmpty) {
        add('Version', q3Ver);
      } else if (rev.isNotEmpty) {
        add('Version', (rev.startsWith('r') || rev.startsWith('R')) ? rev : 'r$rev');
      } else if (infoVer.isNotEmpty && !infoIsBareProto) {
        add('Version', infoVer);
      } else if (gameVer.isNotEmpty) {
        add('Version', pr.isNotEmpty ? '$gameVer (Protocol $pr)' : gameVer);
      } else if (infoVer.isNotEmpty) {
        add('Version', infoVer);
      } else if (pr.isNotEmpty) {
        add('Version', 'Protocol $pr');
      }
    case 'qw':
      limit('timelimit', 'min', 'min');
      limit('fraglimit', 'frag');
      final qwMod = (rr('*gamedir') ?? '').trim();
      if (qwMod.isNotEmpty) {
        final qwJt = JoinTemplates(c);
        add('Mod', qwJt.isBaseFolder(d, qwMod) ? qwMod : qwJt.modNameFor(d, qwMod));
      }
      final qwVer = (rr('*version') ?? '').trim();
      final qwVer2 = (rr('version') ?? '').trim();
      add('Version', qwVer.isNotEmpty ? qwVer : (qwVer2.isNotEmpty ? qwVer2 : r.info?.version));
      final qwMode = (rr('mode') ?? '').trim();
      final dm = rr('deathmatch');
      add('Mode', qwMode.isNotEmpty ? qwMode : (const {'1', '2', '3', '4', '5'}.contains(dm) ? 'Deathmatch $dm' : ''));
    case 'mc' || 'mcpe':
      add('Version', r.info?.version);
      add('Mode', r.info?.mode);
    case 'q2':
      limit('timelimit', 'min', 'min');
      limit('fraglimit', 'frag');
      final gdirRaw = (rr('gamedir') ?? '').trim();
      final gdir = gdirRaw.isNotEmpty ? gdirRaw : (rr('game') ?? '').trim();
      final gname = (rr('gamename') ?? '').trim();
      final q2Mod = gdir.isNotEmpty
          ? gdir
          : (gname.isNotEmpty && !_q2VersionLikeModRx.hasMatch(gname) ? gname : '');
      if (q2Mod.isNotEmpty) {
        final q2Jt = JoinTemplates(c);
        add('Mod', q2Jt.isBaseFolder(d, q2Mod) ? q2Mod : q2Jt.modNameFor(d, q2Mod));
      }
      add('Version', rr('version'));
    case 'd3':
      limit('si_timeLimit', 'min', 'min');
      limit('si_fragLimit', 'frag');
      limit('si_captureLimit', 'cap');
      final d3Mod = (rr('fs_game') ?? '').trim();
      if (d3Mod.isNotEmpty) {
        final d3Jt = JoinTemplates(c);
        add('Mod', d3Jt.isBaseFolder(d, d3Mod) ? d3Mod : d3Jt.modNameFor(d, d3Mod));
      }
      add('Version', rr('si_version'));
      add('Mode', tableMode(d, rr('si_gameType') ?? ''));
    case 'gs3':
      // S4a: Battlefield 2 and 2142 send seconds and rounds per map, Battlefield Vietnam minutes and its own keys
      void roundsLimit(String k) {
        final n = detailNum(rr(k));
        if (n != null) lim.add(_formatLimit(n, 'round/map', 'rounds/map'));
      }

      final bf2 = const {'battlefield2', 'battlefield2142'}.contains(d.key);
      if (bf2) {
        final s = detailNum(rr('timelimit'));
        final m = s == null ? null : detailNum('${double.parse(s) / 60}');
        if (m != null) lim.add('$m min');
        roundsLimit('roundtime');
      } else {
        limit('timelimit', 'min', 'min');
        if (d.key == 'bfvietnam') {
          roundsLimit('number_of_rounds');
        } else {
          limit('roundtime', 'min/round', 'min/round');
        }
      }
      final ff = rr('friendlyfire') ?? (bf2 ? rr('bf2_friendlyfire') : null) ?? rr('soldier_friendly_fire');
      add('Friendly Fire', yesNo(ff));
      add('Mode', tableMode(d, rr('gametype') ?? ''));
      final gs3Ver = (rr('gamever') ?? '').trim();
      add('Version', gs3Ver.isNotEmpty ? gs3Ver : r.info?.version);
      final gs3Mod = (rr('active_mods') ?? rr('gamevariant') ?? rr('game_id') ?? '').trim();
      final gs3Jt = JoinTemplates(c);
      if (gs3Mod.isNotEmpty && !gs3Jt.isBaseFolder(d, gs3Mod) && !const {'bf2', 'bf2142', 'bf1942', 'bfvietnam'}.contains(gs3Mod.toLowerCase())) {
        add('Mod', gs3Jt.modNameFor(d, gs3Mod));
      }
    case 'gs1':
      limit('timelimit', 'min', 'min');
      if (d.key == 'opflashpoint') {
        limit('timeleft', 'min left', 'min left');
      }
      final gs1Gt = (rr('gametype') ?? '').toLowerCase();
      final gs1ScoreOne = gs1Gt.contains('ctf') || gs1Gt.contains('capture the flag') ? 'capture' : 'frag';
      if (detailNum(rr('fraglimit')) != null) {
        limit('fraglimit', 'frag');
      } else if (detailNum(rr('goalscore')) != null) {
        limit('goalscore', gs1ScoreOne);
      } else {
        limit('scorelimit', gs1ScoreOne);
      }
      limit('goalteamscore', 'team score', 'team score');
      final gs1Ff = rr('friendlyfire');
      if (gs1Ff != null && gs1Ff.trim().isNotEmpty) {
        add('Friendly Fire', yesNo(gs1Ff));
      } else if (d.key != 'renegade' && !d.onlineSource.startsWith('w3d:')) {
        add('Friendly Fire', 'Not set');
      }
      // S3a: Medal of Honor answered on its game port sends its status keys
      final mohStatus = rr('gametype') == null && rr('g_gametypestring') != null;
      add('Mode', mohStatus ? rr('g_gametypestring') : tableMode(d, rr('gametype') ?? ''));
      add('Style', rr('gamestyle'));
      final bs = rr('botskill') ?? '';
      add('Bots', bs.isNotEmpty ? 'skill $bs' : '');
      final gv = [rr('gamever') ?? rr('ServerVersion'), rr('gamerevision')].where((x) => x != null && x.isNotEmpty).join(' ');
      final sm = rr('ServerMode') ?? '';
      // prepend 'v' only when the version starts with a digit (fixes e.g. Project IGI2 STR-1.6)
      var addedVer = false;
      if (gv.isNotEmpty) {
        add('Version', '${RegExp(r'^\d').hasMatch(gv) ? 'v' : ''}$gv${sm.isEmpty ? '' : ' (${sm[0].toUpperCase()}${sm.substring(1)})'}');
        addedVer = true;
      } else if (mohStatus) {
        final mv = (rr('version') ?? '').trim();
        if (mv.isNotEmpty) {
          final n = RegExp(r'\b\d+\.\d+[a-z]?\b').firstMatch(mv);
          add('Version', n != null ? 'v${n.group(0)}' : mv);
          addedVer = true;
        }
      }
      if (!addedVer) add('Version', r.info?.version);
      if (d.key == 'battlefield1942') {
        final bfMod = (rr('gameid') ?? r.info?.folder ?? '').trim();
        final bfJt = JoinTemplates(c);
        if (bfMod.isNotEmpty && !bfJt.isBaseFolder(d, bfMod)) {
          add('Mod', bfJt.modNameFor(d, bfMod));
        }
      }
      add('Admin', rr('AdminName'));
    default:
      // S6a: the other families: version and mode of the answer (plus AssaultCube minutes left)
      limit('minutes left', 'min left', 'min left');
      add('Version', r.info?.version);
      add('Mode', r.info?.mode);
  }
  l.insert(0, ('Limits', lim.isNotEmpty ? lim.join(', ') : 'None'));
  final found = addOnsOf(c, d, r);
  add('AddOns', (found['Plugin'] ?? const []).isNotEmpty ? found['Plugin']!.join(', ') : 'None');
  final ac = found['AntiCheatTool'] ?? const <String>[];
  // generic boolean anticheat rules (GameSpy 3, Soldat, CryMP, bflist) merge into the Anticheat line
  add('Anticheat', ac.isNotEmpty ? ac.join(', ') : (acFlag ? 'Yes' : 'None'));
  final mt = rr('mutators') ?? '';
  if (d.family == 'gs1' && !d.onlineSource.startsWith('ut2k4') && mt.isNotEmpty) add('Mutators', mt);
  return l;
}

String _formatLimit(String n, String one, [String? many]) => '$n ${n == '1' ? one : (many ?? '${one}s')}';

const Set<String> _listenAsDedicatedKeys = {'killingfloor2', 'redorchestra2', 'natselection2'};
const Set<int> _listenAsDedicatedAppIds = {232090, 35450, 4920};

String _displayServerType(GameDef d, LiveResult r) {
  if (r.type == 'Listen') {
    final app = r.info?.appId ?? d.steamApp;
    if (_listenAsDedicatedKeys.contains(d.key) || _listenAsDedicatedAppIds.contains(app)) {
      return 'Dedicated';
    }
  }
  return r.type;
}

/// Shared baseline limits formatter from [ServerRecord.raw] for table and snapshot views.
/// Handles seconds-to-minutes conversion for BF2, BF2142, and Black Mesa plus singular/plural grammar.
String baselineLimitsOf(GameDef? d, ServerRecord r) {
  final raw = r.raw;
  if (raw == null || raw.isEmpty) return '';
  String? rr(String key) {
    final direct = raw[key];
    if (direct != null) return direct;
    final kl = key.toLowerCase();
    for (final e in raw.entries) {
      if (e.key.toLowerCase() == kl) return e.value;
    }
    return null;
  }

  final key = (d?.key.isNotEmpty == true ? d!.key : r.gameKey).trim().toLowerCase();
  final bf2 = key == 'battlefield2' || key == 'battlefield2142';
  final secondsTl = bf2 || key == 'blackmesa';
  final lim = <String>[];

  for (final k in const <String>['mp_timelimit', 'timelimit', 'si_timeLimit']) {
    final n = detailNum(rr(k));
    if (n != null) {
      final tl = secondsTl ? detailNum('${double.parse(n) / 60}') : n;
      if (tl != null) {
        final left = k == 'mp_timelimit' ? rr('amx_timeleft') : null;
        lim.add('$tl min${left != null && left.isNotEmpty && left != '0' ? ' ($left left)' : ''}');
      }
      break;
    }
  }

  final qlOrQ3Gt = (rr('g_gametype') ?? '').trim();
  final qlFactory = (rr('g_factory') ?? '').trim().toLowerCase();
  final modeLower = r.mode.trim().toLowerCase();
  final qlRoundBased = key == 'quakelive' &&
      _isQuakeLiveRoundBased(qlOrQ3Gt, qlFactory, modeLower, detailNum(rr('roundlimit')) != null);

  if (bf2) {
    final n = detailNum(rr('roundtime'));
    if (n != null) lim.add(_formatLimit(n, 'round/map', 'rounds/map'));
  } else if (key == 'bfvietnam') {
    final n = detailNum(rr('number_of_rounds'));
    if (n != null) lim.add(_formatLimit(n, 'round/map', 'rounds/map'));
  } else if (key != 'quakelive' || qlRoundBased) {
    for (final k in const <String>['mp_maxrounds', 'roundlimit']) {
      final n = detailNum(rr(k));
      if (n != null) {
        lim.add(_formatLimit(n, 'round'));
        break;
      }
    }
  }

  final gt = (rr('gametype') ?? r.mode).toLowerCase();
  final scoreOne = gt.contains('ctf') || gt.contains('capture the flag') ? 'capture' : 'frag';
  if (!qlRoundBased) {
    for (final k in const <String>['mp_fraglimit', 'fraglimit', 'si_fragLimit', 'goalscore', 'scorelimit']) {
      final n = detailNum(rr(k));
      if (n != null) {
        final one = (k == 'goalscore' || k == 'scorelimit') ? scoreOne : 'frag';
        lim.add(_formatLimit(n, one));
        break;
      }
    }
  }

  final win = detailNum(rr('mp_winlimit'));
  if (win != null) lim.add(_formatLimit(win, 'win'));

  final ffa = qlOrQ3Gt == '0' || modeLower == 'free for all' || modeLower == 'ffa';
  if (!ffa && !qlRoundBased) {
    for (final k in const <String>['capturelimit', 'si_captureLimit']) {
      final n = detailNum(rr(k));
      if (n != null) {
        lim.add(_formatLimit(n, 'cap'));
        break;
      }
    }
  }

  final minLeft = detailNum(rr('minutes left'));
  if (minLeft != null) {
    lim.add('$minLeft min left');
  } else if (key == 'arma2' || key == 'opflashpoint') {
    final tlLeft = detailNum(rr('timeleft'));
    if (tlLeft != null) lim.add('$tlLeft min left');
  }

  return lim.join(', ');
}

String _svVersionExe(String svVersion) {
  final first = svVersion.split(',').first.trim();
  if (first.isEmpty || !RegExp(r'\d').hasMatch(first)) return '';
  return first;
}

String _cleanRehldsVersion(String? raw) {
  if (raw == null) return '';
  var s = raw.trim();
  if (s.isEmpty || s == '0') return '';
  s = s.replaceFirst(RegExp(r'^rehlds[\s/:-]+', caseSensitive: false), '').trim();
  return s;
}

bool _isQuakeLiveRoundBased(String gt, String factory, String modeLower, bool hasRoundLimit) {
  if (modeLower == 'capture the flag' || modeLower == 'ctf' || factory == 'ctf') return false;
  if (const {'ca', 'ft', 'ad', 'rr'}.contains(factory)) return true;
  if (const {
    'clan arena',
    'ca',
    'freeze tag',
    'ft',
    'attack & defend',
    'attack and defend',
    'ad',
    'red rover',
    'rr',
  }.contains(modeLower)) {
    return true;
  }
  return const {'4', '9', '11', '12'}.contains(gt) && hasRoundLimit;
}

final RegExp _q2VersionLikeModRx = RegExp(r'^v?\d+\.\d+', caseSensitive: false);
final RegExp _nmrihKwSplitRx = RegExp(r'[\s,]+');

String? _nmrihFriendlyFire(String? keywords) {
  if (keywords == null || keywords.isEmpty) return null;
  var on = false;
  var off = false;
  for (final raw in keywords.split(_nmrihKwSplitRx)) {
    final t = raw.trim().toLowerCase();
    if (t == 'ff:on') {
      on = true;
    } else if (t == 'ff:off') {
      off = true;
    }
  }
  if (on && !off) return 'Yes';
  if (off && !on) return 'No';
  return null;
}

const Set<int> _goldSrcAppIds = {10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 130, 225840};
final RegExp _valveAppIdRx = RegExp(r'^valve:appid=(\d+)');

/// Classic GoldSrc and Source games that expose `mp_friendlyfire` (so missing rules still report `Not set`).
const Set<String> _mpFriendlyFireGameKeys = {
  'counterstrike16',
  'cs_cz',
  'dod_13',
  'halflife_steam',
  'halflife_won',
  'halflife_xash3d',
  'tfc',
  'ageofchivalry',
  'blackmesa',
  'counterstrike_go',
  'cs_source',
  'dinodday',
  'dod_source',
  'dystopia',
  'empires',
  'fistfulfrags',
  'fortressforever',
  'garrysmod',
  'halflife2dm',
  'insurgency',
  'left4dead',
  'left4dead2',
  'nmrih',
  'nucleardawn',
  'piratesvikings',
  'synergy',
  'teamfortress2',
  'zombiepanic',
};

/// How a Steamworks game interprets the A2S/Steam `secure` byte.
enum SteamSecurePolicy { vac, eac, battleye, ignoreSecure }

/// Steamworks games that use Easy Anti-Cheat (EAC) rather than Valve Anti-Cheat on the A2S secure byte.
const Set<String> eacGameKeys = {
  'hellletloose',
  'rust',
  '7daystodie',
  'risingstorm2',
  'squad',
  'postscriptum',
  'sandstorm',
};

const Set<int> _eacAppIds = {
  686810, // Hell Let Loose
  252490, // Rust
  251570, // 7 Days to Die
  418460, // Rising Storm 2: Vietnam
  393380, // Squad
  736220, // Squad 44 (Post Scriptum)
  581320, // Insurgency: Sandstorm
};

const Set<String> _battlEyeGameKeys = {
  'ark_evolved',
  'dayz',
  'unturned',
  'arma3',
  'arma2',
  'conanexiles',
};

const Set<int> _battlEyeAppIds = {
  346110, // ARK: Survival Evolved
  221100, // DayZ
  304930, // Unturned
  107410, // Arma 3
  33930, // Arma 2: Operation Arrowhead
  440900, // Conan Exiles
};

const Set<String> _ignoreSecureGameKeys = {
  'killingfloor2',
  'projectzomboid',
  'spaceengineers',
  'vrising',
  'valheim',
  'barotrauma',
  'automobilista2',
  'theforest',
  'mordhau',
};

const Set<int> _ignoreSecureAppIds = {
  232090, // Killing Floor 2
  108600, // Project Zomboid
  244850, // Space Engineers
  1604030, // V Rising
  892970, // Valheim
  602960, // Barotrauma
  1066890, // Automobilista 2
  242760, // The Forest
  629760, // Mordhau
};

/// True when [gameKey] or Steam [appId] belongs to an Easy Anti-Cheat game.
bool isEacGame(String gameKey, {int appId = 0}) =>
    _eacAppIds.contains(appId) || eacGameKeys.contains(gameKey.trim().toLowerCase());

/// Returns the authoritative anti-cheat policy for interpreting Steam `secure=1` on [d].
SteamSecurePolicy steamSecurePolicy(GameDef? d, {int appId = 0}) {
  final key = d?.key.trim().toLowerCase() ?? '';
  final app = appId > 0 ? appId : (d?.steamApp ?? 0);
  if (isEacGame(key, appId: app)) return SteamSecurePolicy.eac;
  if (_battlEyeAppIds.contains(app) || _battlEyeGameKeys.contains(key)) return SteamSecurePolicy.battleye;
  if (_ignoreSecureAppIds.contains(app) || _ignoreSecureGameKeys.contains(key)) return SteamSecurePolicy.ignoreSecure;
  return SteamSecurePolicy.vac;
}

final RegExp _seModsKwRx = RegExp(r'(?:^|[\s,])mods:(\d+)(?:$|[\s,])', caseSensitive: false);
final RegExp _kwSplitRx = RegExp(r'[,\s]+');

bool _ruleTruthy(String? v) => v != null && const {'1', 'true', 'on', 'yes'}.contains(v.trim().toLowerCase());

bool _ruleFalsy(String? v) => v == null || v.trim().isEmpty || const {'0', 'false', 'off', 'no'}.contains(v.trim().toLowerCase());

const Set<String> _explicitAcKeys = {
  'eac',
  'eacenabled',
  'buseeac',
  'easyanticheat',
  'battleye',
  'be',
  'sv_battleye',
  'use_battleye',
  'battleye_i',
  'punkbuster',
  'sv_punkbuster',
  'pb',
  'bf2_anticheat',
  'bf2142_anticheat',
  'net_serverpunkbusterenabled',
  'punkbusterlevel',
  'anticheat',
  'isvacsecured',
  'vac_secure',
};

/// Unified anti-cheat classifier across live queries, static feeds, Web API rows, and baseline UI views.
/// Returns comma-separated tool names (e.g. `Valve Anti-Cheat`, `Easy Anti-Cheat`, `BattlEye`, `PunkBuster`),
/// `Yes` for generic boolean anticheat, `None` when explicitly disabled, or empty string when unknown.
String antiCheatOf(GameDef? d, {Map<String, String> rules = const {}, ServerRecord? info}) {
  final raw = info?.raw;
  if (rules.isEmpty && (raw == null || raw.isEmpty)) return '';

  final merged = <String, String>{};
  if (raw != null) {
    for (final e in raw.entries) {
      merged[e.key.toLowerCase()] = e.value;
    }
  }
  for (final e in rules.entries) {
    final k = e.key.toLowerCase();
    if (k == 'keywords' && e.value.trim().isEmpty && (merged['keywords'] ?? '').isNotEmpty) {
      continue;
    }
    merged[k] = e.value;
  }

  String? val(String k) => merged[k];
  bool has(String k) => merged.containsKey(k);

  final key = (d?.key.isNotEmpty == true ? d!.key : (info?.gameKey ?? '')).trim().toLowerCase();
  final app = (info?.appId ?? 0) > 0 ? info!.appId : (d?.steamApp ?? 0);
  final policy = steamSecurePolicy(d, appId: app);
  final tools = <String>[];
  void addTool(String name) {
    if (!tools.contains(name)) tools.add(name);
  }

  final kwRaw = val('keywords') ?? '';
  final kwTokens = kwRaw.isEmpty
      ? const <String>{}
      : {for (final t in kwRaw.toLowerCase().split(_kwSplitRx)) if (t.isNotEmpty) t};
  final isArma3 = key == 'arma3' || app == 107410;
  final isUnturned = key == 'unturned' || app == 304930;
  final unturnedKwTokens = !isUnturned || kwRaw.isEmpty
      ? const <String>{}
      : {for (final t in kwRaw.toLowerCase().split(',')) if (t.trim().isNotEmpty) t.trim()};

  final steamSecureAllowed = d == null || d.hasValveMaster || rules.keys.any((k) => k.toLowerCase() == 'secure');
  final rawSecureOn = _ruleTruthy(val('vac')) || (steamSecureAllowed && _ruleTruthy(val('secure')));
  final utVacOn = _ruleTruthy(val('isvacsecured'));

  switch (policy) {
    case SteamSecurePolicy.eac:
      if (rawSecureOn) addTool('Easy Anti-Cheat');
    case SteamSecurePolicy.battleye:
      // BattlEye requires explicit rules or keywords; never map bare Steam secure=1 to VAC.
      break;
    case SteamSecurePolicy.ignoreSecure:
      // Steamworks auth only; never map bare Steam secure=1 to VAC.
      break;
    case SteamSecurePolicy.vac:
      if (rawSecureOn || utVacOn) addTool('Valve Anti-Cheat');
  }

  if (_ruleTruthy(val('eac')) ||
      _ruleTruthy(val('eacenabled')) ||
      _ruleTruthy(val('buseeac')) ||
      _ruleTruthy(val('easyanticheat'))) {
    addTool('Easy Anti-Cheat');
  }

  final beExplicitOn = _ruleTruthy(val('sv_battleye')) ||
      _ruleTruthy(val('use_battleye')) ||
      _ruleTruthy(val('battleye')) ||
      _ruleTruthy(val('battleye_i')) ||
      _ruleTruthy(val('be')) ||
      kwTokens.contains('battleye') ||
      kwTokens.contains('battleye:1') ||
      kwTokens.contains('battleye=1') ||
      (isArma3 && kwTokens.contains('bt')) ||
      (isUnturned && unturnedKwTokens.contains('bey'));
  if (beExplicitOn) {
    addTool('BattlEye');
  }

  final pbLevel = (val('punkbusterlevel') ?? '').trim();
  final pbOn = _ruleTruthy(val('sv_punkbuster')) ||
      _ruleTruthy(val('punkbuster')) ||
      _ruleTruthy(val('pb')) ||
      _ruleTruthy(val('bf2_anticheat')) ||
      _ruleTruthy(val('bf2142_anticheat')) ||
      _ruleTruthy(val('net_serverpunkbusterenabled')) ||
      const {'1', '2', '3'}.contains(pbLevel);
  if (pbOn) {
    addTool('PunkBuster');
  }

  if (_ruleTruthy(val('vac_secure')) || kwTokens.contains('vac_secure')) {
    addTool('Valve Anti-Cheat');
  }

  if (tools.isNotEmpty) return tools.join(', ');
  if (_ruleTruthy(val('anticheat'))) return 'Yes';

  final hasExplicitSignal = merged.keys.any(_explicitAcKeys.contains) ||
      (isArma3 && kwTokens.contains('bf')) ||
      (isUnturned && unturnedKwTokens.contains('ben')) ||
      ((policy == SteamSecurePolicy.vac || policy == SteamSecurePolicy.eac) &&
          (has('vac') || (has('secure') && steamSecureAllowed)));
  return hasExplicitSignal ? 'None' : '';
}

int _spaceEngineersModCount(LiveResult r) {
  final byRule = int.tryParse((r.rule('mods') ?? '').trim());
  if (byRule != null && byRule > 0) return byRule;
  final kw = r.info?.raw?['keywords'] ?? '';
  if (kw.isNotEmpty) {
    final m = _seModsKwRx.firstMatch(kw);
    final byKw = m == null ? null : int.tryParse(m.group(1)!);
    if (byKw != null && byKw > 0) return byKw;
  }
  return 0;
}

bool _arkHasActiveMods(LiveResult r) {
  if (_ruleTruthy(r.rule('HASACTIVEMODS_i')) || _ruleTruthy(r.rule('HASMODS_i'))) return true;
  final modId = (r.rule('ModId_l') ?? '').trim().toLowerCase();
  if (modId.isNotEmpty && !const {'0', 'false', 'off', 'no', 'none'}.contains(modId)) return true;
  return false;
}

final RegExp _pzModPrefixRx = RegExp(r'^(?:\d+)?\\+');
final RegExp _pzDigitsOnlyRx = RegExp(r'^\d+$');
final RegExp _pzDescChunkKeyRx = RegExp(r'^description:([1-9]\d{0,2})/([1-9]\d{0,2})$', caseSensitive: false);
final RegExp _pzBreakTagRx = RegExp(r'<(?:LINE|BR)>', caseSensitive: false);
final RegExp _pzSpaceTagRx = RegExp(r'<SPACE>', caseSensitive: false);
final RegExp _pzRichTagRx = RegExp(
  r'</?(?:H[1-3]|CENTRE|CENTER|LEFT|RIGHT|RGB|GHC|BHC|SIZE|IMAGE|IMAGECENTRE|INDENT|SETX|TEXT|JOYPAD)(?::[^<>\r\n]{0,200})?>',
  caseSensitive: false,
);
final RegExp _pzMultiSpaceRx = RegExp(r'\s+');

const int _pzLastWipeMinSec = 1400000000;
const int _pzLastWipeMaxSec = 4102444800;
const int _pzMaxModCount = 100000;
const int _pzMaxDescChunks = 64;
const int _pzMaxDescChars = 1000;

bool _pzHasKeyword(String? keywords, String token) {
  if (keywords == null || keywords.isEmpty) return false;
  final want = token.toLowerCase();
  for (final raw in keywords.split(';')) {
    if (raw.trim().toLowerCase() == want) return true;
  }
  return false;
}

bool _ruleExplicitFalse(String? v) =>
    v != null && const {'0', 'false', 'off', 'no'}.contains(v.trim().toLowerCase());

String? _formatPzLastWipe(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (!_pzDigitsOnlyRx.hasMatch(s)) return null;
  final sec = int.tryParse(s);
  if (sec == null || sec < _pzLastWipeMinSec || sec > _pzLastWipeMaxSec) return null;
  final dt = DateTime.fromMillisecondsSinceEpoch(sec * 1000, isUtc: true);
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Project Zomboid detail lines (`PvP`, `Whitelist`, `Last wipe`) shared between live details and baseline rows.
List<(String, String)> projectZomboidDetailLines({
  String? pvpRule,
  String? openRule,
  String? lastWipeRule,
  String? keywords,
}) {
  final out = <(String, String)>[];
  if (_ruleTruthy(pvpRule)) {
    out.add(('PvP', 'Yes'));
  } else if (_ruleExplicitFalse(pvpRule)) {
    out.add(('PvP', 'No'));
  } else if (_pzHasKeyword(keywords, 'pvp')) {
    out.add(('PvP', 'Yes'));
  }
  if (_ruleExplicitFalse(openRule)) {
    out.add(('Whitelist', 'Yes'));
  } else if (!_ruleTruthy(openRule) && _pzHasKeyword(keywords, 'closed')) {
    out.add(('Whitelist', 'Yes'));
  }
  final wipe = _formatPzLastWipe(lastWipeRule);
  if (wipe != null) {
    out.add(('Last wipe', wipe));
  }
  return out;
}

String _truncatePzText(String s, int maxLen, {bool forceEllipsis = false}) {
  if (!forceEllipsis && s.length <= maxLen) return s;
  var cut = maxLen - 3;
  if (cut > s.length) cut = s.length;
  // Avoid splitting a UTF-16 surrogate pair.
  if (cut > 0 && cut < s.length && (s.codeUnitAt(cut - 1) & 0xFC00) == 0xD800) {
    cut--;
  }
  return '${s.substring(0, cut).trimRight()}...';
}

/// Normalizes Project Zomboid rich-text server descriptions (literal `\n`, `<LINE>`, `<BR>`, `<RGB:...>`, `<SIZE:...>`, etc.).
String cleanProjectZomboidDescription(String raw) {
  if (raw.isEmpty) return '';
  final capped = raw.length > 8192 ? raw.substring(0, 8192) : raw;
  var s = capped
      .replaceAll(r'\r\n', ' ')
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\r', ' ')
      .replaceAll('\r\n', ' ')
      .replaceAll('\n', ' ')
      .replaceAll('\r', ' ');
  s = s.replaceAll(_pzBreakTagRx, ' ').replaceAll(_pzSpaceTagRx, ' ').replaceAll(_pzRichTagRx, '');
  s = s.replaceAll(_pzMultiSpaceRx, ' ').trim();
  return _truncatePzText(s, _pzMaxDescChars);
}

int? _zomboidModCount(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (!_pzDigitsOnlyRx.hasMatch(s)) return null;
  final n = int.tryParse(s);
  if (n == null || n < 0 || n > _pzMaxModCount) return null;
  return n;
}

List<String> _zomboidMods(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <String>[];
  final out = <String>[];
  final seen = <String>{};
  for (final part in raw.split(';')) {
    var t = part.trim().replaceFirst(_pzModPrefixRx, '').trim();
    while (t.endsWith(r'\')) {
      t = t.substring(0, t.length - 1).trimRight();
    }
    if (t.isEmpty || _pzDigitsOnlyRx.hasMatch(t)) continue;
    final tl = t.toLowerCase();
    if (const {'0', 'false', 'none'}.contains(tl)) continue;
    if (seen.add(tl)) out.add(t);
  }
  return out;
}

final RegExp _baroPkgKeyRx = RegExp(r'^contentpackage(\d{1,3})$', caseSensitive: false);
final RegExp _baroHashRx = RegExp(r'^[0-9a-fA-F]{32}$');
final RegExp _unityBrTagRx = RegExp(r'<br[ \t]*/?>', caseSensitive: false);
final RegExp _unturnedDescLineKeyRx = RegExp(r'^browser_desc_full_line_(\d+)$', caseSensitive: false);
final RegExp _rustDescChunkKeyRx = RegExp(r'^description_(\d{1,2})$', caseSensitive: false);
final RegExp _vrisingDescChunkKeyRx = RegExp(r'^desc(\d{1,3})$', caseSensitive: false);
final RegExp _vrisingSettingsBlobKeyRx = RegExp(r'^settings\d+$', caseSensitive: false);
final RegExp _strictBase64Rx = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');
final RegExp _base64AlphabetRx = RegExp(r'^[A-Za-z0-9+/=]+$');

const int _maxDecodedDescBytes = 6144;
const int _maxWorkingDescChars = 8192;

String _cleanDisplayDescription(String raw, {bool stripUnity = false}) {
  if (raw.isEmpty) return '';
  final capped = raw.length > _maxWorkingDescChars ? raw.substring(0, _maxWorkingDescChars) : raw;
  var s = stripUnity ? capped.replaceAll(_unityBrTagRx, ' ') : capped;
  s = s
      .replaceAll(r'\r\n', ' ')
      .replaceAll(r'\n', ' ')
      .replaceAll(r'\r', ' ')
      .replaceAll(r'\t', ' ')
      .replaceAll('\r\n', ' ')
      .replaceAll('\n', ' ')
      .replaceAll('\r', ' ')
      .replaceAll('\t', ' ');
  if (stripUnity) {
    s = stripRichTextTags(s, unityBare: true);
  }
  s = s.replaceAll(_pzMultiSpaceRx, ' ').trim();
  s = TextSafe.clean(s, _maxWorkingDescChars).replaceAll(_pzMultiSpaceRx, ' ').trim();
  return _truncatePzText(s, _pzMaxDescChars);
}

String _cleanUnityDisplayText(String raw) => _cleanDisplayDescription(raw, stripUnity: true);

String _cleanRustDescription(String raw) => _cleanDisplayDescription(raw);

String _decodeUnturnedFullDesc(Map<int, String> chunks, int? declaredCount) {
  if (chunks.isEmpty) return '';
  if (declaredCount != null && (declaredCount <= 0 || declaredCount > _pzMaxDescChunks || declaredCount != chunks.length)) {
    return '';
  }
  if (chunks.length > _pzMaxDescChunks) return '';
  final ordered = <String>[];
  var totalChars = 0;
  for (var i = 0; i < chunks.length; i++) {
    final part = chunks[i];
    if (part == null) return '';
    totalChars += part.length;
    if (totalChars > _maxWorkingDescChars) return '';
    if (part.isNotEmpty && !_base64AlphabetRx.hasMatch(part)) return '';
    ordered.add(part);
  }
  if (totalChars == 0) return '';
  final bytes = <int>[];
  try {
    final joined = ordered.join();
    if (joined.length % 4 == 0 && _strictBase64Rx.hasMatch(joined)) {
      final decoded = base64.decode(joined);
      if (decoded.length > _maxDecodedDescBytes) return '';
      bytes.addAll(decoded);
    } else {
      for (final part in ordered) {
        if (part.isEmpty) continue;
        if (part.length % 4 != 0 || !_strictBase64Rx.hasMatch(part)) return '';
        final decoded = base64.decode(part);
        if (bytes.length + decoded.length > _maxDecodedDescBytes) return '';
        bytes.addAll(decoded);
      }
    }
  } on FormatException {
    return '';
  }
  if (bytes.isEmpty) return '';
  for (final b in bytes) {
    if ((b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D) || b == 0x7F) {
      return '';
    }
  }
  try {
    final text = utf8.decode(bytes, allowMalformed: false);
    return _cleanUnityDisplayText(text);
  } on FormatException {
    return '';
  }
}

String _barotraumaAddOnsLabel(LiveResult r) {
  final byIdx = <int, String>{};
  for (final kv in r.rules) {
    final m = _baroPkgKeyRx.firstMatch(kv.$1);
    if (m == null) continue;
    final idx = int.tryParse(m.group(1)!);
    if (idx == null || idx < 0 || idx > 999 || byIdx.containsKey(idx)) continue;
    final val = kv.$2.trim();
    if (val.isEmpty) continue;
    final lastComma = val.lastIndexOf(',');
    final prevComma = lastComma > 0 ? val.lastIndexOf(',', lastComma - 1) : -1;
    if (prevComma <= 0) continue;
    final name = val.substring(0, prevComma).trim();
    final hash = val.substring(prevComma + 1, lastComma).trim();
    final workshopId = val.substring(lastComma + 1).trim();
    if (name.isEmpty || !_baroHashRx.hasMatch(hash)) continue;
    if (workshopId.isNotEmpty && !_pzDigitsOnlyRx.hasMatch(workshopId)) continue;
    byIdx[idx] = name;
  }
  final orderedIdx = byIdx.keys.toList()..sort();
  var observedVanilla = 0;
  final mods = <String>[];
  for (final idx in orderedIdx) {
    final name = byIdx[idx]!;
    if (name.toLowerCase() == 'vanilla') {
      observedVanilla++;
      continue;
    }
    final clean = TextSafe.clean(name, 80).trim();
    if (clean.isNotEmpty) mods.add(clean);
  }
  final pkgCount = _zomboidModCount(r.rule('packagecount'));
  if (mods.isNotEmpty) {
    final rawTotal = pkgCount != null ? max(0, pkgCount - (observedVanilla > 0 ? 1 : 0)) : 0;
    final total = max(mods.length, rawTotal);
    final shown = mods.take(3).toList();
    final extra = total - shown.length;
    return extra > 0 ? '${shown.join(', ')} (+$extra more)' : shown.join(', ');
  }
  if (observedVanilla > 0 && pkgCount != null && pkgCount > 1) {
    final rem = pkgCount - 1;
    return rem == 1 ? '1 mod' : '$rem mods';
  }
  if (observedVanilla == 0 && pkgCount != null && pkgCount > 1) {
    return '$pkgCount packages';
  }
  return '';
}

final RegExp _arma3ModKeyRx = RegExp(r'^(?:mod|dlc)\s+([1-9]\d*)(?:\s+\([^)]+\))?$', caseSensitive: false);
final RegExp _arma3ModSummaryRx = RegExp(r'^(\d+)\s+required\b', caseSensitive: false);

String _arma3AddOnsLabel(LiveResult r) {
  final mods = <String>[];
  final seen = <String>{};
  var requiredCount = 0;
  for (final kv in r.rules) {
    final key = kv.$1.trim();
    final val = kv.$2.trim();
    if (key.toLowerCase() == 'mod 0') {
      final m = _arma3ModSummaryRx.firstMatch(val);
      if (m != null) requiredCount = int.tryParse(m.group(1)!) ?? 0;
      continue;
    }
    if (_arma3ModKeyRx.hasMatch(key) && val.isNotEmpty) {
      final clean = TextSafe.clean(val, 80).trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) mods.add(clean);
    }
  }
  if (mods.isNotEmpty) {
    final total = max(requiredCount, mods.length);
    final shown = mods.take(3).toList();
    final extra = total - shown.length;
    return extra > 0 ? '${shown.join(', ')} (+$extra more)' : shown.join(', ');
  }
  if (requiredCount > 0) {
    return requiredCount == 1 ? '1 mod' : '$requiredCount mods';
  }
  return '';
}

List<String> _alienArenaMods(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const <String>[];
  final out = <String>[];
  final seen = <String>{};
  for (final part in raw.split(RegExp(r'[\s,;]+'))) {
    var t = part.trim();
    while (t.startsWith('%')) {
      t = t.substring(1);
    }
    t = t.trim();
    if (t.isEmpty) continue;
    final tl = t.toLowerCase();
    if (const {'0', 'false', 'none'}.contains(tl)) continue;
    if (seen.add(tl)) out.add(t);
  }
  return out;
}

bool _isGoldSrcEngine(GameDef d, LiveResult r) {
  if (_goldSrcAppIds.contains(d.steamApp)) return true;
  final liveAppId = r.info?.appId ?? 0;
  if (_goldSrcAppIds.contains(liveAppId)) return true;
  if (d.steamApp > 0 || liveAppId > 0) return false;
  final proto = r.protocol > 0 ? r.protocol : (r.info?.proto ?? 0);
  if (proto >= 31 && proto <= 49) return true;
  if (d.minProto >= 31 && d.maxProto <= 49) return true;
  final m = _valveAppIdRx.firstMatch(d.onlineSource);
  if (m != null) return _goldSrcAppIds.contains(int.tryParse(m.group(1)!));
  if (d.onlineSource.startsWith('valve:mod')) return false;
  return true;
}

/// S1: the add-ons and anticheat tools by the rules of `_addons.yml` (type to names).
Map<String, List<String>> addOnsOf(Catalog c, GameDef d, LiveResult r) {
  final all = c.sections['addons'];
  final rules = all is Map ? all : const <dynamic, dynamic>{};
  final found = <String, List<String>>{};
  final groups = <String>['Default'];
  final gm = rules['_games'];
  final gmMap = gm is List && gm.isNotEmpty && gm[0] is Map ? gm[0] as Map : (gm is Map ? gm : null);
  final key = JoinTemplates(c).rawKey(d);
  final own = gmMap == null ? null : (gmMap[d.key] ?? (key.isNotEmpty ? gmMap[key] : null));
  if (own is String) {
    final liveAppId = r.info?.appId ?? 0;
    final liveProto = r.protocol > 0 ? r.protocol : (r.info?.proto ?? 0);
    final liveGoldSrc = d.family == 'goldsrc' &&
        own == 'HL2' &&
        (_goldSrcAppIds.contains(liveAppId) || (liveProto >= 31 && liveProto <= 49));
    groups.add(liveGoldSrc ? 'HL' : own);
  } else {
    groups.add(switch (d.family) {
      'goldsrc' => _isGoldSrcEngine(d, r) ? 'HL' : 'HL2',
      'q3' => 'ET',
      'ase' => 'ASE',
      _ => 'UT2',
    });
  }
  final matchedMuts = <String>{};
  final rawMutators = <String>[
    for (final kv in r.rules)
      if (kv.$1.toLowerCase() == 'mutator' && kv.$2.trim().isNotEmpty) kv.$2.trim(),
  ];
  final mutBlob = [
    ...rawMutators,
    if ((r.rule('mutators') ?? '').isNotEmpty) r.rule('mutators')!,
  ].join(', ').toLowerCase();

  for (final g in groups.toSet()) {
    final lst = rules[g];
    if (lst is! List) continue;
    for (final e in lst) {
      if (e is! Map) continue;
      String? s(String k) => e[k] is String ? e[k] as String : (e[k] == null ? null : '${e[k]}');
      String? v;
      var on = false;
      final pr = s('ParamRule'), ar = s('ActiveRule'), mu = s('Mutator'), av = s('ActiveValue');
      if (pr != null) {
        final pv = r.rule(pr)?.trim();
        if (!_ruleFalsy(pv)) {
          on = true;
          v = pv;
        }
      }
      if (!on && ar != null && r.rule(ar) != null) {
        final rv = r.rule(ar)!.trim();
        on = av != null
            ? rv.toLowerCase() == av.trim().toLowerCase()
            : !_ruleFalsy(rv);
      }
      if (!on && d.family == 'gs1' && mu != null && mutBlob.contains(mu.toLowerCase())) {
        on = true;
      }
      if (!on) continue;
      if (mu != null) matchedMuts.add(mu.toLowerCase());
      final pf = s('ParamFormat');
      final suffix = v != null && v.isNotEmpty && v != '1'
          ? (pf != null && pf.isNotEmpty ? ' ${pf.replaceAll('%', v)}' : ' v$v')
          : '';
      final nm = (s('LongName') ?? s('Name') ?? '') + suffix;
      final lt = found.putIfAbsent(s('Type') ?? 'Plugin', () => []);
      if (!lt.contains(nm)) lt.add(nm);
    }
  }
  // UT2004 and GameSpy 1 servers without a plural mutators line list individual Mutator rules in AddOns.
  final showRawMutators = d.onlineSource.startsWith('ut2k4') ||
      (d.family == 'gs1' && (r.rule('mutators') ?? '').trim().isEmpty);
  if (showRawMutators && rawMutators.isNotEmpty) {
    final plugins = found.putIfAbsent('Plugin', () => []);
    for (final m in rawMutators) {
      if (!matchedMuts.contains(m.toLowerCase()) && !plugins.contains(m)) {
        plugins.add(m);
      }
    }
  }
  final policy = steamSecurePolicy(d, appId: r.info?.appId ?? d.steamApp);
  if (policy != SteamSecurePolicy.vac) {
    found['AntiCheatTool']?.removeWhere((x) => x == 'Valve Anti-Cheat');
  }
  final rulesMap = <String, String>{for (final kv in r.rules) kv.$1: kv.$2};
  final acLabel = antiCheatOf(d, rules: rulesMap, info: r.info);
  if (acLabel.isNotEmpty && acLabel != 'None' && acLabel != 'Yes') {
    final acl = found.putIfAbsent('AntiCheatTool', () => []);
    var insertAt = 0;
    for (final tool in acLabel.split(',')) {
      final t = tool.trim();
      if (t.isEmpty) continue;
      if (acl.contains(t)) {
        if (t == 'Valve Anti-Cheat' || t == 'Easy Anti-Cheat') {
          acl.remove(t);
          acl.insert(insertAt++, t);
        }
      } else {
        acl.insert(insertAt++, t);
      }
    }
  }
  if (d.key == 'spaceengineers' || r.info?.appId == 244850) {
    final mods = _spaceEngineersModCount(r);
    if (mods > 0) {
      final label = mods == 1 ? '1 mod' : '$mods mods';
      final plugins = found.putIfAbsent('Plugin', () => []);
      if (!plugins.contains(label)) plugins.add(label);
    }
  }
  if ((d.key == 'ark_evolved' || r.info?.appId == 346110) && _arkHasActiveMods(r)) {
    final plugins = found.putIfAbsent('Plugin', () => []);
    if (!plugins.contains('Active mods')) plugins.add('Active mods');
  }
  if (d.key == 'projectzomboid' || r.info?.appId == 108600) {
    final mods = _zomboidMods(r.rule('mods'));
    final modCount = _zomboidModCount(r.rule('modCount'));
    String label = '';
    if (mods.isNotEmpty) {
      final total = max(modCount ?? 0, mods.length);
      final shown = mods.take(3).toList();
      final extra = total - shown.length;
      label = extra > 0 ? '${shown.join(', ')} (+$extra more)' : shown.join(', ');
    } else if (modCount != null && modCount > 0) {
      label = modCount == 1 ? '1 mod' : '$modCount mods';
    } else if (modCount == null && _pzHasKeyword(r.info?.raw?['keywords'], 'modded')) {
      label = 'Active mods';
    }
    if (label.isNotEmpty) {
      final plugins = found.putIfAbsent('Plugin', () => []);
      if (!plugins.contains(label)) plugins.add(label);
    }
  }
  if (d.key == 'barotrauma' || r.info?.appId == 602960) {
    final label = _barotraumaAddOnsLabel(r);
    if (label.isNotEmpty) {
      final plugins = found.putIfAbsent('Plugin', () => []);
      if (!plugins.contains(label)) plugins.add(label);
    }
  }
  if (d.key == 'arma3' || r.info?.appId == 107410) {
    final label = _arma3AddOnsLabel(r);
    if (label.isNotEmpty) {
      final plugins = found.putIfAbsent('Plugin', () => []);
      if (!plugins.contains(label)) plugins.add(label);
    }
  }
  if (d.key == 'alienarena') {
    final mods = _alienArenaMods(r.rule('mods'));
    if (mods.isNotEmpty) {
      final plugins = found.putIfAbsent('Plugin', () => []);
      for (final m in mods) {
        if (!plugins.contains(m)) plugins.add(m);
      }
    }
  }
  if (groups.contains('HL')) {
    final plugins = found['Plugin'] ?? const <String>[];
    final hasAmx = plugins.any((p) => p.toLowerCase().startsWith('amx'));
    if (!hasAmx &&
        (r.rule('amx_nextmap') != null ||
            r.rule('amx_timeleft') != null ||
            r.rule('amx_client_languages') != null ||
            r.rule('amx_language') != null)) {
      found.putIfAbsent('Plugin', () => []).add('AMX Mod X');
    }
  }
  return found;
}

/// Active ranking systems from `_addons.yml` (Type: Ranking), comma-separated, "" when none.
String rankingOf(Catalog c, GameDef d, LiveResult r) => (addOnsOf(c, d, r)['Ranking'] ?? const <String>[]).join(', ');

/// S8: "N more are connecting" when the list is shorter than the server's own count.
/// Set [listedExcludesBots] when [listed] already filters out bot rows.
/// When [listedExcludesBots] is false and [listed] exceeds `claimed - bots`, listed rows
/// include bots, so the gap is measured against [claimed].
String connectingText(
  int claimed,
  int bots,
  int listed, {
  bool playersExcludeBots = false,
  bool listedExcludesBots = false,
}) {
  final int expected;
  if (playersExcludeBots) {
    expected = claimed;
  } else if (listedExcludesBots) {
    expected = claimed - bots;
  } else {
    final humans = claimed - bots;
    expected = listed > humans ? claimed : humans;
  }
  final n = expected - listed;
  if (n <= 0) return '';
  return n == 1 ? '1 more is connecting' : '$n more are connecting';
}

/// S8: the hint of an empty player list.
String playerListHint({required bool answered, required int players}) =>
    !answered ? 'The server did not answer.' : (players == 0 ? 'Nobody is playing.' : 'The server does not list its players.');
String playerThirdColumn(String family) => family == 'goldsrc' ? 'Time' : 'Ping';

final RegExp _emptyDescCvarRx = RegExp(r'^description_\d{1,2}$', caseSensitive: false);

void _mergeIndexedDescriptionRows(
  List<(String, String)> rows, {
  required Set<int> dropIndices,
  required Map<int, String> nonEmptyChunks,
  required Set<int> seenIndices,
  required List<int> standaloneIndices,
  required String Function(String) clean,
}) {
  var cleaned = '';
  if (nonEmptyChunks.isNotEmpty) {
    final ordered = nonEmptyChunks.keys.toList()..sort();
    final maxIdx = ordered.last;
    var hasMissingInterior = false;
    for (var i = 0; i < maxIdx; i++) {
      if (!seenIndices.contains(i)) {
        hasMissingInterior = true;
        break;
      }
    }
    final sb = StringBuffer();
    for (final idx in ordered) {
      sb.write(nonEmptyChunks[idx]);
      if (sb.length >= _maxWorkingDescChars) break;
    }
    cleaned = clean(sb.toString());
    if (hasMissingInterior && cleaned.isNotEmpty && !cleaned.endsWith('...')) {
      cleaned = cleaned.length + 4 <= _pzMaxDescChars
          ? '$cleaned ...'
          : _truncatePzText(cleaned, _pzMaxDescChars, forceEllipsis: true);
    }
  }
  final firstStandalone = standaloneIndices.isNotEmpty ? standaloneIndices.first : -1;
  final standaloneSet = standaloneIndices.toSet();
  var standClean = '';
  for (final idx in standaloneIndices) {
    final c = clean(rows[idx].$2);
    if (c.isNotEmpty) {
      standClean = c;
      break;
    }
  }
  final merged = <(String, String)>[];
  var replacedStandalone = false;
  for (var i = 0; i < rows.length; i++) {
    if (dropIndices.contains(i)) continue;
    if (standaloneSet.contains(i)) {
      if (i == firstStandalone) {
        final val = standClean.isNotEmpty ? standClean : cleaned;
        if (val.isNotEmpty) merged.add((rows[i].$1, val));
        replacedStandalone = true;
      }
    } else {
      merged.add(rows[i]);
    }
  }
  if (!replacedStandalone && cleaned.isNotEmpty) {
    merged.add(('description', cleaned));
  }
  rows
    ..clear()
    ..addAll(merged);
}

/// S9: the cvar rows: numbered 01, 02 ...; GoldSrc and Source sorted naturally by key ignoring case;
/// empty keys, empty Q3 challenge, and empty Rust description_X / description_XX cvars dropped.
/// When [gameKey] is `projectzomboid`, `rust`, `vrising`, or `unturned`, game-specific chunked descriptions,
/// Unity markup, and opaque binary settings blobs are cleaned for display without mutating wire rules.
List<List<String>> cvarRows(String family, List<(String, String)> rules, {String gameKey = ''}) {
  final normGame = gameKey.trim().toLowerCase();
  final isPz = normGame == 'projectzomboid';
  final isRust = normGame == 'rust';
  final isVRising = normGame == 'vrising';
  final isUnturned = normGame == 'unturned';
  final l = <(String, String)>[];
  final pzChunks = <int, String>{};
  final pzChunkIndices = <int>[];
  var pzTotal = 0;
  var pzChunksValid = true;
  var pzHasStandaloneDesc = false;
  var pzStandaloneDescIdx = -1;

  final rustChunks = <int, String>{};
  final rustSeenIndices = <int>{};
  final rustChunkIndices = <int>{};
  final rustStandaloneIndices = <int>[];

  final vrChunks = <int, String>{};
  final vrSeenIndices = <int>{};
  final vrChunkIndices = <int>{};
  final vrStandaloneIndices = <int>[];

  final utChunks = <int, String>{};
  final utDropIndices = <int>{};
  var utChunksValid = true;
  var utCountValid = true;
  int? utDeclaredCount;
  final utStandaloneIndices = <int>[];

  for (final r in rules) {
    final k = r.$1;
    if (k.isEmpty) continue;
    final kl = k.toLowerCase();
    if (family == 'q3' && kl == 'challenge' && r.$2.trim().isEmpty) continue;
    if (isRust) {
      final rm = _rustDescChunkKeyRx.firstMatch(k);
      if (rm != null) {
        final idx = int.tryParse(rm.group(1)!);
        if (idx != null) {
          rustSeenIndices.add(idx);
          if (r.$2.isNotEmpty) {
            rustChunks.putIfAbsent(idx, () => r.$2);
            rustChunkIndices.add(l.length);
            l.add(r);
          }
          continue;
        }
      }
      if (kl == 'description') {
        rustStandaloneIndices.add(l.length);
      }
    }
    if (_emptyDescCvarRx.hasMatch(k) && r.$2.trim().isEmpty) continue;
    if (isVRising) {
      if (_vrisingSettingsBlobKeyRx.hasMatch(k)) continue;
      final vm = _vrisingDescChunkKeyRx.firstMatch(k);
      if (vm != null) {
        final idx = int.tryParse(vm.group(1)!);
        if (idx != null && idx >= 0 && idx < _pzMaxDescChunks) {
          vrSeenIndices.add(idx);
          if (r.$2.isNotEmpty) {
            vrChunks.putIfAbsent(idx, () => r.$2);
            vrChunkIndices.add(l.length);
            l.add(r);
          }
          continue;
        }
      }
      if (kl == 'description' || kl == 'desc') {
        vrStandaloneIndices.add(l.length);
      }
    }
    if (isUnturned) {
      if (kl == 'browser_desc_hint') {
        final cleanHint = _cleanUnityDisplayText(r.$2);
        if (cleanHint.isNotEmpty) l.add((k, cleanHint));
        continue;
      }
      if (kl == 'browser_desc_full_count') {
        final cs = r.$2.trim();
        if (_pzDigitsOnlyRx.hasMatch(cs)) {
          final parsed = int.tryParse(cs);
          if (parsed == null || parsed > _pzMaxDescChunks) {
            utCountValid = false;
          } else if (utDeclaredCount != null && utDeclaredCount != parsed) {
            utCountValid = false;
          } else {
            utDeclaredCount = parsed;
          }
        } else {
          utCountValid = false;
        }
        continue;
      }
      final um = _unturnedDescLineKeyRx.firstMatch(k);
      if (um != null) {
        final idx = int.tryParse(um.group(1)!);
        if (idx == null || idx < 0 || idx >= _pzMaxDescChunks) {
          utChunksValid = false;
        } else if (utChunks.containsKey(idx) && utChunks[idx] != r.$2) {
          utChunksValid = false;
        } else {
          utChunks[idx] = r.$2;
        }
        utDropIndices.add(l.length);
        l.add(r);
        continue;
      }
      if (kl == 'browser_desc_full') {
        utStandaloneIndices.add(l.length);
      }
    }
    if (isPz) {
      final cm = _pzDescChunkKeyRx.firstMatch(k);
      if (cm != null) {
        final idx = int.tryParse(cm.group(1)!) ?? 0;
        final tot = int.tryParse(cm.group(2)!) ?? 0;
        if (idx >= 1 && tot >= 1 && idx <= tot && tot <= _pzMaxDescChunks) {
          if (pzTotal == 0) {
            pzTotal = tot;
          } else if (pzTotal != tot) {
            pzChunksValid = false;
          }
          pzChunks.putIfAbsent(idx, () => r.$2);
          pzChunkIndices.add(l.length);
        } else {
          pzChunksValid = false;
        }
      } else if (kl == 'description') {
        pzHasStandaloneDesc = true;
        pzStandaloneDescIdx = l.length;
      }
    }
    l.add(r);
  }
  if (isPz) {
    if (pzChunksValid && pzTotal > 0 && pzChunks.isNotEmpty) {
      final drop = pzChunkIndices.toSet();
      final ordered = pzChunks.keys.toList()..sort();
      final sb = StringBuffer();
      for (final i in ordered) {
        sb.write(pzChunks[i]);
      }
      var cleaned = cleanProjectZomboidDescription(sb.toString());
      if (ordered.length < pzTotal && cleaned.isNotEmpty && !cleaned.endsWith('...')) {
        cleaned = cleaned.length + 4 <= _pzMaxDescChars
            ? '$cleaned ...'
            : _truncatePzText(cleaned, _pzMaxDescChars, forceEllipsis: true);
      }
      final merged = <(String, String)>[];
      var replacedStandalone = false;
      for (var i = 0; i < l.length; i++) {
        if (drop.contains(i)) continue;
        if (i == pzStandaloneDescIdx) {
          final standClean = cleanProjectZomboidDescription(l[i].$2);
          final val = standClean.isNotEmpty ? standClean : cleaned;
          if (val.isNotEmpty) merged.add((l[i].$1, val));
          replacedStandalone = true;
        } else {
          merged.add(l[i]);
        }
      }
      if (!replacedStandalone && cleaned.isNotEmpty) {
        merged.add(('description', cleaned));
      }
      l
        ..clear()
        ..addAll(merged);
    } else if (pzHasStandaloneDesc && pzStandaloneDescIdx >= 0) {
      final cleaned = cleanProjectZomboidDescription(l[pzStandaloneDescIdx].$2);
      l[pzStandaloneDescIdx] = (l[pzStandaloneDescIdx].$1, cleaned);
    }
  } else if (isRust && (rustChunkIndices.isNotEmpty || rustStandaloneIndices.isNotEmpty)) {
    _mergeIndexedDescriptionRows(
      l,
      dropIndices: rustChunkIndices,
      nonEmptyChunks: rustChunks,
      seenIndices: rustSeenIndices,
      standaloneIndices: rustStandaloneIndices,
      clean: _cleanRustDescription,
    );
  } else if (isVRising && (vrChunkIndices.isNotEmpty || vrStandaloneIndices.isNotEmpty)) {
    _mergeIndexedDescriptionRows(
      l,
      dropIndices: vrChunkIndices,
      nonEmptyChunks: vrChunks,
      seenIndices: vrSeenIndices,
      standaloneIndices: vrStandaloneIndices,
      clean: _cleanUnityDisplayText,
    );
  } else if (isUnturned && (utDropIndices.isNotEmpty || utStandaloneIndices.isNotEmpty)) {
    final decoded = (utChunksValid && utCountValid) ? _decodeUnturnedFullDesc(utChunks, utDeclaredCount) : '';
    final firstStandalone = utStandaloneIndices.isNotEmpty ? utStandaloneIndices.first : -1;
    final standaloneSet = utStandaloneIndices.toSet();
    var standClean = '';
    for (final idx in utStandaloneIndices) {
      final c = _cleanUnityDisplayText(l[idx].$2);
      if (c.isNotEmpty) {
        standClean = c;
        break;
      }
    }
    final merged = <(String, String)>[];
    var replacedStandalone = false;
    for (var i = 0; i < l.length; i++) {
      if (utDropIndices.contains(i)) continue;
      if (standaloneSet.contains(i)) {
        if (i == firstStandalone) {
          final val = standClean.isNotEmpty ? standClean : decoded;
          if (val.isNotEmpty) merged.add((l[i].$1, val));
          replacedStandalone = true;
        }
      } else {
        merged.add(l[i]);
      }
    }
    if (!replacedStandalone && decoded.isNotEmpty) {
      merged.add(('Browser_Desc_Full', decoded));
    }
    l
      ..clear()
      ..addAll(merged);
  }
  if (family == 'goldsrc') {
    final idx = List.generate(l.length, (i) => i)
      ..sort((a, b) {
        final c = compareNatural(l[a].$1, l[b].$1);
        return c != 0 ? c : a.compareTo(b);
      });
    final s = [for (final i in idx) l[i]];
    l
      ..clear()
      ..addAll(s);
  }
  return [for (var i = 0; i < l.length; i++) [(i + 1).toString().padLeft(2, '0'), l[i].$1, l[i].$2]];
}

/// S9: the copied line of a cvar.
String cvarCopy(String key, String value) =>
    '${key.length > 200 ? key.substring(0, 200) : key} ${value.length > 1000 ? value.substring(0, 1000) : value}';

const String cvarHintNoAnswer = 'The server did not answer.';
const String cvarHintCs2 = 'CS2 servers give out no variables (rules query is off).';
const String cvarHintNone = 'The server gives out no variables (rules query unanswered).';

/// S10: the latency shown after each answer: the lowest of the last three answers above 0.
List<int> latencyShown(List<int> answers) {
  final n = answers.length;
  if (n == 0) return <int>[];
  final out = List<int>.filled(n, -1, growable: true);
  var prev = -1;
  var p0 = 0;
  var p1 = 0;
  var p2 = 0;
  for (var i = 0; i < n; i++) {
    p0 = p1;
    p1 = p2;
    p2 = answers[i];
    var best = 0;
    if (p0 > 0) best = p0;
    if (p1 > 0 && (best == 0 || p1 < best)) best = p1;
    if (p2 > 0 && (best == 0 || p2 < best)) best = p2;
    if (best > 0) prev = best;
    out[i] = prev;
  }
  return out;
}

/// S10: green below 60 ms, amber 60 to 120, red above; a lost answer is a gap.
String latencyColour(int ms) => ms <= 0 ? 'gap' : ms < 60 ? 'green' : (ms <= 120 ? 'amber' : 'red');

/// S10: the bars of the old graph that fit a width.
int latencyBars(int widthPx) => max(0, (widthPx - 4) ~/ 3);

/// S10 (design graph): 38 slots, height ping / 150 x 18 rounded, 2 to 18.
const int latencySlots = 38;
int latencyBarHeight(int ms) => (ms / 150 * 18).round().clamp(2, 18);

/// S11: "Last N queries: min A, avg B, max C ms" over the answers (lost ones not counted); null without any.
String? latencyTooltip(List<int> answers) {
  final a = [for (final x in answers) if (x > 0) x];
  if (a.isEmpty) return null;
  final avg = (a.reduce((x, y) => x + y) / a.length).round();
  return 'Last ${a.length} queries: min ${a.reduce(min)}, avg $avg, max ${a.reduce(max)} ms';
}

/// S13: a tick every 5 s (details band and Auto-retry alike, 02 rule 81); the full details every 4th, a status query else.
const int detailsTickSeconds = 5;
bool fullDetailsAt(int tick) => tick % 4 == 0;

/// S12: while Auto-retry is on, the first answer online and not full joins and ends it.
class AutoRetry {
  bool on = true;
  String toast = '';

  /// One tick with an answer (players text, null = no answer); true = join now.
  bool tick(String? players) {
    if (!on || players == null) return false;
    final m = RegExp(r'^\s*(-?\d+)(?:\s*\((\d+)\))?\s*/\s*(\d+)').firstMatch(players);
    if (m == null) return false;
    final mx = int.parse(m.group(3)!);
    if (mx <= 0) return false;
    final humans = int.parse(m.group(1)!);
    final total = m.group(2) != null ? int.parse(m.group(2)!) : humans;
    final full = m.group(2) != null && humans < mx && (total > mx || humans == 0) ? false : total >= mx;
    if (full) return false;
    on = false;
    toast = 'A slot is free - joining';
    return true;
  }
}

/// S12 (vector skins): Connect on a full server: with Auto-retry ticked it waits, else it asks "Server is full".
String connectOnFull({required bool autoRetryTicked}) => autoRetryTicked ? 'waits' : 'asks';
