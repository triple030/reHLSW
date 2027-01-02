/// Join arguments without a window (07-join-launch J3 to J10, J13 to J15): passwords in the engine's form, masking, Steam and game URLs,
/// title profiles, the library entry that joins, Choose a version, the launch command line.
library;

import 'dart:convert' show utf8;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/ip.dart' show formatIPv6, parseIPv6;
import '../common/text.dart';
import '../query/rehldswon.dart';
import '../servers/server_rows.dart' show compareGameNames;
import 'join_templates.dart';

// Address (J15).

final RegExp _safeHost = RegExp(
    r'^(?:[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?\.)*[A-Za-z0-9](?:[A-Za-z0-9\-]{0,61}[A-Za-z0-9])?$');

/// An address that may go into a command line: a plain host name or an IP text, at most 253, port 1 to 65535.
bool safeJoinHost(String host) => host.isNotEmpty && host.length <= 253 && (_safeHost.hasMatch(host) || parseIPv6(host) != null);
bool safeJoinAddress(String host, int port) => safeJoinHost(host) && port >= 1 && port <= 65535;

// Passwords (J3, J4).

/// A typed password without control characters and double quotes.
String cleanTypedPassword(String pw) => String.fromCharCodes(pw.runes.where((c) => !(c < 0x20 || (c >= 0x7F && c <= 0x9F)) && c != 0x22));

final RegExp _unrealAddr = RegExp(r'^(unreal://)?(?:[A-Za-z0-9.\-]+|\[[0-9A-Fa-f:.]+\]):\d+$');

final RegExp _unrealUrlStrip = RegExp(r'[&?#\s\x00-\x1F\x7F-\x9F]');

String _effectivePasswordMode(GameDef? d) {
  if (d != null && d.passwordMode.isNotEmpty) return d.passwordMode;
  if (d?.key == 'arma3') return 'dashEquals';
  if (d != null && d.key.startsWith('openra_')) return 'none';
  if (d != null && (d.name.toLowerCase().contains('unreal') || d.key.startsWith('ut'))) return 'urlQuery';
  final fam = d?.family ?? '';
  if (fam == 'q3' || fam == 'q2' || fam == 'qw' || fam == 'd3' || d?.key == 'quakelive') return 'set';
  return 'plus';
}

/// The server password in the game's form (`password-mode` when set, else family fallback); Arma 3 and DayZ also get `-mod=...`.
List<String>? withPassword(GameDef? d, List<String>? args, String? pw, {String armaMods = ''}) {
  if (args == null) return null;
  final base = ((d?.key == 'arma3' || d?.key == 'dayz') && armaMods.isNotEmpty) ? [...args, armaMods] : args;
  if (pw == null || pw.isEmpty || base.isEmpty) return base;
  final mode = _effectivePasswordMode(d);
  if (mode == 'none') return base;
  if (mode == 'dashEquals') {
    if (!cmdSafePassword(pw)) return base;
    return [...base, '-password=$pw'];
  }
  if (pw.contains(';')) return base;
  if (mode == 'urlQuery' || mode == 'serverPassword') {
    final l = List.of(base);
    final i = l.indexWhere(_unrealAddr.hasMatch);
    if (i >= 0) {
      final urlPw = pw.replaceAll(_unrealUrlStrip, '');
      if (urlPw.isEmpty || !cmdSafePassword(urlPw)) return base;
      final param = mode == 'serverPassword' ? 'ServerPassword' : 'password';
      l[i] += '?$param=$urlPw';
      return l;
    }
    if (d != null && d.passwordMode.isNotEmpty) return base;
  }
  if (!cmdSafePassword(pw)) return base;
  return switch (mode) {
    'set' => ['+set', 'password', pw, ...base],
    'plusAfter' => [...base, '+password', pw],
    'dashAfter' => [...base, '-password', pw],
    'doubleDashAfter' => [...base, '--password', pw],
    'positional' => [...base, pw],
    _ => ['+password', pw, ...base],
  };
}

/// Arguments for a log line: the password as ****.
List<String> masked(List<String> args, String? pw) {
  if (pw == null || pw.isEmpty) return args;
  final bare = pw.replaceAll(';', '');
  final urlBare = bare.replaceAll(_unrealUrlStrip, '');
  final forms = <String>{pw, if (bare.isNotEmpty) bare, if (urlBare.isNotEmpty) urlBare}.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return [
    for (final a in args) forms.fold<String>(a, (cur, f) => cur.replaceAll(f, '****')),
  ];
}

// Game file join arguments (J1 fallback).

/// The join arguments of the game file (`<ADDRPORT>`, `<QADDRPORT>`, `<IP>`, `<PORT>`, `<QPORT>`), plus a plain
/// password in the game's `password-mode` (or GoldSrc/Quake 3 fallback when unset).
List<String> gameJoinArgs(GameDef d, String host, int port, {String pw = '', int qport = 0}) {
  final effectivePort = d.connectPort == 'query' && qport > 0 ? qport : port;
  final effectiveQPort = qport > 0 ? qport : port;
  String fmt(int p) => host.contains(':') && !host.startsWith('[') ? '[$host]:$p' : '$host:$p';
  final hp = fmt(effectivePort);
  final qhp = fmt(effectiveQPort);
  final a = [
    for (final x in d.joinArgs)
      x
          .replaceAll('<ADDRPORT>', hp)
          .replaceAll('<QADDRPORT>', qhp)
          .replaceAll('<IP>', host)
          .replaceAll('<PORT>', '$effectivePort')
          .replaceAll('<QPORT>', '$effectiveQPort'),
  ];
  if (pw.isNotEmpty && plainPasswordRx.hasMatch(pw)) {
    if (d.passwordMode.isNotEmpty) return withPassword(d, a, pw) ?? a;
    if (d.family == 'goldsrc') a.insertAll(0, ['+password', pw]);
    if (d.family == 'q3') a.insertAll(0, ['+set', 'password', pw]);
  }
  return a;
}

/// The join arguments of game [d] (J1, J1b, J1c, J3): the template, else the game file's join arguments; an installed
/// client's own [connectArgs] win; the password in the form of the template, the client or the engine family. One function
/// for the join and the example of the Options window ([joinExample]).
List<String> joinArgsFor(JoinTemplates templates, GameDef d, String host, int port,
    {String password = '', String mod = '', String extra = '', String connectArgs = '', String armaMods = '', int proto = 0, int qport = 0, bool? xash3d, RehldsWonInfo? rehldsWon, String wonToken = ''}) {
  final hasSemicolon = password.contains(';');
  final ok = password.isNotEmpty && !hasSemicolon && plainPasswordRx.hasMatch(password);
  final tplSafe = password.isNotEmpty && !hasSemicolon && (ok || (!templates.isUrl(d) && cmdSafePassword(password)));
  final at = host.contains(':') && !host.startsWith('[') ? '[$host]:$port' : '$host:$port';
  final own = connectArgs.isNotEmpty && safeJoinHost(host);
  final inTemplate = !own && tplSafe && templates.takesPassword(d);
  final built = templates.build(d, host, port, mod: mod, extra: extra, password: inTemplate ? password : '', qport: qport);
  var args = built ?? [...extraArgs(extra), ...gameJoinArgs(d, host, port, qport: qport)];
  if (own) {
    final ownTokens = splitOptions(connectArgs);
    final embeddedPw = ownTokens.any((t) => t.contains('<PASSWORD>') && t != '<PASSWORD>');
    final clientPw = hasSemicolon
        ? ''
        : (embeddedPw
            ? (ok ? password : '')
            : (password.isNotEmpty && !password.contains(RegExp(r'\s')) && cmdSafePassword(password) ? password : ''));
    final ownArgs = clientConnectArgs(connectArgs, at, clientPw);
    final ownSetsMod = ownTokens.any((t) {
      final low = t.toLowerCase();
      return low == '-game' || low == 'fs_game' || low == 'game';
    });
    final modV = ownSetsMod ? const <String>[] : templates.modArgs(d, mod);
    final extV = extraArgs(extra);
    final isUrlOwn = ownArgs.length == 1 && ownArgs.first.contains('://');
    args = isUrlOwn ? [...ownArgs, ...extV] : [...extV, ...modV, ...ownArgs];
  }
  // a URL template never gets a +password in front (it would be read as the address): the game asks itself
  final url = !own && built != null && templates.isUrl(d) && !d.key.startsWith('ut') && !d.name.toLowerCase().contains('unreal');
  if (url && !inTemplate && args.isNotEmpty && ok) args = [args.first + '?password=$password', ...args.skip(1)];
  final isXash = xash3d ?? (d.key == 'halflife_xash3d');
  final isGzdJoin = !connectArgs.contains('<PASSWORD>') &&
      (d.key == 'doom' || d.key == 'doom2') &&
      args.any((a) => a.toLowerCase() == '-join');
  if (inTemplate || url || isGzdJoin || (own && connectArgs.contains('<PASSWORD>'))) {
    final withMods = ((d.key == 'arma3' || d.key == 'dayz') && armaMods.isNotEmpty) ? [...args, armaMods] : args;
    return withXash3dProto(withMods, proto: proto, isXash3d: isXash, rehldsWon: rehldsWon, wonToken: wonToken);
  }
  if (args.length == 1 && args.first.contains('://')) return args;
  // the family form takes only a password that cannot start a second command; else it is left out (the game asks)
  final allowSemi = _effectivePasswordMode(d) == 'dashEquals';
  final pwForMode = (!allowSemi && hasSemicolon) ? '' : password;
  final r = withPassword(d, args, cmdSafePassword(pwForMode) ? pwForMode : '', armaMods: armaMods)!;
  // a join that is only the address keeps it first: a form in front would be read as the address (J3a)
  final n = r.length - args.length;
  final out = n > 0 && args.isNotEmpty && _unrealAddr.hasMatch(args.first) && r[n] == args.first ? [...args, ...r.take(n)] : r;
  return withXash3dProto(out, proto: proto, isXash3d: isXash, rehldsWon: rehldsWon, wonToken: wonToken);
}

/// GoldSrc and Xash3D protocols spoken by Xash3D-FWGS (`CL_StringToProtocol` in `engine/client/cl_main.c`):
/// 45 (`won45` / HL 1.1.0.8 & 1.1.0.9), 46 (`won` / HL 1.1.1.0), 48 (`gs` / Steam), and 49 (native Xash3D).
const Set<int> xash3dGoldSrcProtocols = {45, 46, 48, 49};

/// CS16Client (Xash3D) only joins Steam protocol 48 and native Xash3D protocol 49 servers.
const Set<int> xash3dCs16Protocols = {48, 49};

const Set<String> _xash3dConnectProtoTokens = {'gs', 'goldsrc', '48', 'won', '46', 'won45', '45', '49', 'current'};

/// Protocols spoken by Xash3D entry [e], respecting any manual [JoinEntry.goldVersion] override
/// and scoping `counterstrike16` (CS16Client) to `{48, 49}`.
Set<int> xash3dProtocolsOf(JoinEntry e, {Catalog? catalog}) {
  if (catalog != null && e.goldVersion.isNotEmpty) {
    final p = goldProtocolOf(catalog, e.goldVersion);
    if (p > 0) return {p};
  }
  return e.gameKey == 'counterstrike16' ? xash3dCs16Protocols : xash3dGoldSrcProtocols;
}

/// True when Xash3D entry [e] speaks [proto] (0 = unknown counts as yes).
bool xash3dSpeaksProtocol(JoinEntry e, int proto, {Catalog? catalog}) {
  if (proto <= 0) return true;
  return xash3dProtocolsOf(e, catalog: catalog).contains(proto);
}

String _xash3dTokenForProto(int proto) => switch (proto) {
      48 => 'gs',
      46 => 'won',
      45 => 'won45',
      _ => '',
    };

/// Appends the GoldSrc connect protocol token (`gs`, `won`, or `won45`) after `+connect <addr>` when Xash3D joins
/// a GoldSrc server (protocol 48, 46, or 45, including reHLDSWON crossplay servers). Omits the suffix for protocol 49
/// or unknown/unsupported protocols.
List<String> withXash3dProto(
  List<String> args, {
  required int proto,
  required bool isXash3d,
  RehldsWonInfo? rehldsWon,
  String wonToken = '',
}) {
  if (!isXash3d || args.isEmpty) return args;
  final i = args.indexWhere((a) => a.toLowerCase() == '+connect');
  if (i < 0 || i + 1 >= args.length) return args;
  if (i + 2 < args.length && _xash3dConnectProtoTokens.contains(args[i + 2].toLowerCase())) return args;

  var token = '';
  if (rehldsWon != null && rehldsWon.protocols.isNotEmpty) {
    final wt = wonToken.trim().toLowerCase();
    final spec = wt.isEmpty ? null : wonClientSpecs[wt];
    if (spec != null && !spec.protocols.contains(48)) {
      for (final p in const [46, 45]) {
        if (rehldsWon.protocols.contains(p) && spec.protocols.contains(p)) {
          token = _xash3dTokenForProto(p);
          break;
        }
      }
    }
    if (token.isEmpty) {
      for (final p in const [48, 46, 45]) {
        if (rehldsWon.protocols.contains(p)) {
          token = _xash3dTokenForProto(p);
          break;
        }
      }
    }
  } else {
    token = _xash3dTokenForProto(proto);
  }
  if (token.isEmpty) return args;
  return [...args.take(i + 2), token, ...args.skip(i + 2)];
}

/// A password for the family form (J3): no `+`, backslash, quote or control character, no `-` first (ioq3 common.c splits the
/// command line at every `+` outside quotes; ReHLDS cmd.cpp ends a command at an argument starting with `+` or `-`).
/// Only ASCII and the letters of Latin-1. A program that reads its command line as ANSI text gets other
/// characters folded to their best fit (U+FF02 and U+2033 become a quote, U+FF0B a plus); such a password is left out
/// and the game asks for it.
bool cmdSafePassword(String pw) => _cmdSafe.hasMatch(pw);
final RegExp _cmdSafe = RegExp(r'^[^+\-\\"\x00-\x1F\x7F-\xBF\xD7\xF7\u0100-\uFFFF][^+\\"\x00-\x1F\x7F-\xBF\xD7\xF7\u0100-\uFFFF]{0,63}$');

/// The join arguments of an installed client (`-connect <ADDRPORT> <PASSWORD>`, J1): [pw] a checked plain password; without
/// one a `<PASSWORD>` token goes, with the `+cvar` right before it.
List<String> clientConnectArgs(String connect, String at, String pw) {
  final t = splitOptions(connect).where((x) => x.isNotEmpty).toList();
  final out = <String>[];
  for (var i = 0; i < t.length; i++) {
    if (t[i].contains('<PASSWORD>') && pw.isEmpty) {
      if (out.length >= 5 &&
          out[out.length - 5] == '--game-args' &&
          out[out.length - 4] == '+set' &&
          out[out.length - 3] == '--game-args' &&
          out[out.length - 2].toLowerCase() == 'password' &&
          out.last == '--game-args') {
        out.removeRange(out.length - 5, out.length);
      } else if (out.length >= 3 &&
          out[out.length - 3] == '--game-args' &&
          out[out.length - 2].startsWith('+') &&
          out.last == '--game-args') {
        out.removeRange(out.length - 3, out.length);
      } else if (out.length >= 2 && out[out.length - 2] == '+set' && out.last.toLowerCase() == 'password') {
        out.removeRange(out.length - 2, out.length);
      } else if (out.isNotEmpty && out.last.startsWith('+') && !out.last.contains('<')) {
        out.removeLast();
      }
      continue;
    }
    out.add(t[i].replaceAll('<ADDRPORT>', at).replaceAll('<PASSWORD>', pw));
  }
  return out;
}

// Title profiles (J9).

class TitleProfile {
  const TitleProfile(this.family, this.keywords, this.args);
  final String family;
  final List<String> keywords;
  final List<String> Function(String host, int port, String pw) args;
}

List<String> _connect(String h, int p) => ['+connect', '$h:$p'];

final List<TitleProfile> titleProfiles = [
  TitleProfile('goldsrc', const ['counter-strike 1', 'condition zero', 'half-life', 'team fortress classic', 'day of defeat', 'deathmatch classic', 'ricochet', 'sven co-op', 'natural selection'],
      (h, p, pw) => [if (pw.isNotEmpty) ...['+password', pw], ..._connect(h, p)]),
  TitleProfile('source', const [
    'counter-strike: source', 'counter-strike: global', 'counter-strike 2', 'team fortress 2', 'half-life 2', 'left 4 dead', "garry's mod",
    'day of defeat: source', 'insurgency', 'black mesa', 'dystopia', 'empires', 'zombie master', 'the hidden: source', 'age of chivalry',
    'nuclear dawn', 'pirates, vikings, and knights ii', 'fortress forever', 'synergy', 'battle grounds 2', 'obsidian conflict', 'dino d-day', 'portal'
  ], (h, p, pw) => [if (pw.isNotEmpty) ...['+password', pw], ..._connect(h, p)]),
  TitleProfile('quake1', const ['quake'], (h, p, pw) => _connect(h, p)),
  TitleProfile('idtech3', const [
    'quake ii', 'quake 2', 'quake iii', 'quake 3', 'quake live', 'urban terror', 'openarena', 'return to castle wolfenstein', 'enemy territory',
    'call of duty', 'jedi knight', 'soldier of fortune'
  ], (h, p, pw) => [if (pw.isNotEmpty) ...['+set', 'password', pw], ..._connect(h, p)]),
  TitleProfile('unreal', const ['unreal tournament', 'unreal'], (h, p, pw) => ['$h:$p${pw.isNotEmpty ? '?password=$pw' : ''}']),
];

/// The profile of a title: the longest matching keyword wins.
TitleProfile? profileFor(String title) {
  final t = title.toLowerCase();
  TitleProfile? best;
  var len = 0;
  for (final p in titleProfiles) {
    for (final k in p.keywords) {
      if (t.contains(k) && k.length > len) {
        best = p;
        len = k.length;
      }
    }
  }
  return best;
}

List<String>? titleArgs(String title, String host, int port, {String pw = ''}) => profileFor(title)?.args(host, port, pw);

/// The note when no automatic join is known.
List<String> noJoinKnown(String game, String host, int port) =>
    ['No automatic join is known for $game.', 'Start the game and connect manually:', '$host:$port'];

// Steam (J5).

const List<String> steamTitles = [
  'counter-strike 2', 'counter-strike: global', 'counter-strike: source', 'team fortress 2', 'half-life 2', 'left 4 dead', "garry's mod",
  'day of defeat: source', 'insurgency', 'black mesa', 'portal', 'counter-strike 1.6',
  'counter-strike 1.6 (steam)', 'half-life (steam)'
];
final RegExp steamUrlRx = RegExp(
    r'^steam://(connect/(?:[A-Za-z0-9][A-Za-z0-9.\-]{0,98}|\[[0-9A-Fa-f:.]{2,45}\]):\d{1,5}(/[A-Za-z0-9_\-]{1,32})?|rungameid/\d{1,10}|run/\d{1,10}//(?:[A-Za-z0-9%_.\-]{1,1500}|connect=[A-Za-z0-9_\-]{1,64})/|url/CommunityFilePage/\d{1,12}|store/\d{1,10}|install/\d{1,10})$');

/// Formats a validated IPv4 or IPv6 host + port (`1..65535`) for `steam://connect/<endpoint>`, or null if invalid.
String? _steamConnectEndpoint(String? host, int port) {
  if (host == null || port < 1 || port > 65535) return null;
  if (_ipv4.hasMatch(host)) return '$host:$port';
  final v6 = parseIPv6(host);
  if (v6 != null) return '[${formatIPv6(v6)}]:$port';
  return null;
}

/// A Steam game by its definition, never by a title (Xash3D and WON servers show "Counter-Strike 1.6" too).
bool isSteamDef(GameDef? d) => d != null && (d.steamApp > 0 || d.onlineSource.startsWith('valve:'));

/// Games Steam starts with the join arguments (`steam.exe -applaunch` / `steam://run/APP//ARGS/`) instead of steam://connect.
const Set<String> steamRunGames = {'arma2', 'arma3', 'barotrauma'};
bool steamRuns(GameDef? d) => d != null && (d.steamRun || steamRunGames.contains(d.key) || d.family != 'goldsrc');

final RegExp _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

/// Games that do not accept `steam://connect/<ip>:<port>` and must use `steam://run/<app>//<args>/` or a direct launch.
const Set<String> steamNoConnect = {
  'killingfloor2', 'projectzomboid', 'risingstorm2', 'natselection2', 'quakelive',
  'dayz', 'hellletloose', 'vrising',
};

/// steam://connect for a row: only for a Steam definition, or without one when the title says so. [ipv4] is the resolved host (3 s); null = none.
String? steamUrl(GameDef? def, String title, String? ipv4, int port, {String password = ''}) {
  if (title.toLowerCase().contains('1.5')) return null;
  if (def != null) {
    if (!isSteamDef(def) || steamRuns(def) || steamNoConnect.contains(def.key)) return null;
    final ep = _steamConnectEndpoint(ipv4, port);
    if (def.family == 'goldsrc' && ep != null) {
      final url = 'steam://connect/$ep${password.isNotEmpty && plainPasswordRx.hasMatch(password) ? '/$password' : ''}';
      return steamUrlRx.hasMatch(url) ? url : null;
    }
    return null;
  }
  return steamUrlByTitle(title, ipv4, port, password: password);
}

String? steamUrlByTitle(String title, String? ipv4, int port, {String password = ''}) {
  final t = title.toLowerCase();
  if (!steamTitles.any((k) =>
      t.contains(k) &&
      !(k == 'counter-strike 1.6' && t.contains('1.5')) &&
      !(k == 'insurgency' && t.contains('sandstorm')))) {
    return null;
  }
  final ep = _steamConnectEndpoint(ipv4, port);
  if (ep == null) return null;
  final url = 'steam://connect/$ep${password.isNotEmpty && plainPasswordRx.hasMatch(password) ? '/$password' : ''}';
  return steamUrlRx.hasMatch(url) ? url : null;
}

/// `steam://run/APP//ARGS/` with the join arguments quoted and escaped (a `~` too, J10d); null when too long or not valid.
String? steamRunUrl(int app, List<String> args) {
  final url = 'steam://run/$app//${escapeDataString(quoteArgs(args)).replaceAll('~', '%7E')}/';
  return steamUrlRx.hasMatch(url) ? url : null;
}

// Game URLs (J6), launcher games (J7), missing game (J8).

final RegExp gameUrlRx = RegExp(
    r'^(?:mtasa://[A-Za-z0-9][A-Za-z0-9.\-]{0,98}:\d{1,5}|(?:fivem|redm)://connect/[A-Za-z0-9][A-Za-z0-9.\-]{0,98}:\d{1,5}|ss14s?://[A-Za-z0-9][A-Za-z0-9.\-]{0,98}(?::\d{1,5})?(?:/[A-Za-z0-9._\-]{1,64}){0,4}/?|tmtp://#(?:join|spectate)=[A-Za-z0-9][A-Za-z0-9.\-_@]{0,98}(?::\d{1,5})?)$');

/// The join URL of a game whose only join argument is "scheme://<ADDRPORT>" of a known scheme; null = joins another way.
String? gameUrl(List<String>? joinArgs, String host, int port) {
  if (joinArgs == null || joinArgs.length != 1 || !joinArgs[0].contains('://') || !joinArgs[0].endsWith('<ADDRPORT>')) return null;
  final url = joinArgs[0].replaceAll('<ADDRPORT>', '$host:$port');
  return gameUrlRx.hasMatch(url) ? url : null;
}

/// Multi Theft Auto 0.5 servers (version 0.x) are joined by hand with the 0.5 client.
List<String>? mta05Note(GameDef? d, String version, String host, int port) => d?.family == 'ase' && version.startsWith('0.')
    ? ['This is a Multi Theft Auto 0.5 server (GTA III / Vice City).', 'Start the MTA 0.5 client and connect to:', '$host:$port']
    : null;

const Set<String> launcherGames = {'arma3', 'dayz', 'battlefield1942'};
bool isLauncherGame(GameDef? d) => d != null && launcherGames.contains(d.key);

/// Launcher games without direct-connect CLI arguments always open the launcher and copy the server address.
bool isLauncherOnlyGame(GameDef? d) => isLauncherGame(d) && d!.joinArgs.isEmpty;

String launcherOnlyUrl(GameDef d) =>
    d.key == 'battlefield1942' ? 'origin2://library/open' : 'steam://rungameid/${d.steamApp > 0 ? d.steamApp : 107410}';

/// True when an Arma 3 server uses a query port other than `port` or `port + 1`, where passing
/// `-connect`/`-port` to the Arma 3 Launcher causes it to stall probing `port`/`port + 1`.
bool isNonStandardArma3QueryPort(int port, int qport) => qport > 0 && qport != port && qport != port + 1;

/// Arguments passed to the Arma 3 / DayZ Launcher (`-connect=` and `-port=` without `-noLauncher` or `-password=`)
/// so the launcher opens its server join and mod setup dialog directly for the target server.
List<String> arma3LauncherArgs(String host, int port) => <String>[
      '-connect=$host',
      '-port=$port',
    ];

final RegExp webPageRx = RegExp(r'^https://[A-Za-z0-9][A-Za-z0-9.\-]{0,100}(/[A-Za-z0-9._~%/\-+?=&#]{0,200})?$');

/// Known delisted Steam AppIDs without an active store page, where `steam://install/<app>` is still
/// the direct Steam client action for owners.
const Set<int> delistedSteamApps = <int>{
  2780, // ARMA: Combat Operations
  13200, // Unreal II: The Awakening
  13210, // Unreal Tournament 3
  13230, // Unreal Tournament 2004
  13240, // Unreal Tournament GOTY
  13250, // Unreal Gold
  24960, // Battlefield: Bad Company 2
  4465480, // Counter-Strike: Global Offensive Legacy
};

bool isDelistedSteamApp(int appId) => delistedSteamApps.contains(appId);

/// The page or Steam action where the user gets a missing game: its own https download page, else Open in Steam
/// (`steam://store/<app>`) when [hasSteam] is true (or Install in Steam for delisted Steam apps), else its web
/// Steam store page; null = nothing.
(String, String)? getGameLink(GameDef? d, {bool hasSteam = false}) {
  if (d == null) return null;
  if (d.download != null && d.download!.isNotEmpty && webPageRx.hasMatch(d.download!)) return ('Download Client', d.download!);
  if (d.steamApp > 0) {
    if (hasSteam) {
      return isDelistedSteamApp(d.steamApp)
          ? ('Install in Steam', 'steam://install/${d.steamApp}')
          : ('Open in Steam', 'steam://store/${d.steamApp}');
    }
    return ('Steam Store', 'https://store.steampowered.com/app/${d.steamApp}/');
  }
  return null;
}

// Half-Life versions (J13).

/// The protocol of a Half-Life version (table builds); 0 = not known, never guessed.
int goldProtocolOf(Catalog c, String version) {
  if (version.isEmpty) return 0;
  return int.tryParse(c.byName('Half-Life (Steam)')?.builds?[version] ?? '') ?? 0;
}

/// The protocol of a library entry: the version set by hand wins, then Xash3D/Steam (48), then the program file.
int goldProtocolOfEntry(Catalog c, JoinEntry e, {String Function(String exe)? exeVersion}) {
  final p = goldProtocolOf(c, e.goldVersion);
  if (p > 0) return p;
  if (isXash3dEntry(e)) return 48;
  if (e.exe.replaceAll('/', r'\').toLowerCase().contains(r'\steamapps\common\')) return 48;
  return goldProtocolOf(c, exeVersion?.call(e.exe) ?? '');
}

/// No install speaks the server's protocol: the lines of the note (button Choose Executable).
List<String> protocolMismatchLines(Catalog c, int proto) {
  // the catalog's text ends with its own protocol mark ("1.0.1.6 (P40)"); an unknown version is the mark alone ("P40")
  final known = c.goldVersion(proto);
  final mark = ' (P$proto)';
  final version = known.endsWith(mark) ? known.substring(0, known.length - mark.length) : '';
  return [
    version.isEmpty ? 'This server runs Half-Life (Protocol $proto).' : 'This server runs Half-Life $version (Protocol $proto).',
    'None of your Half-Life versions can join it.',
  ];
}

// Library entries (J13, J14).

/// The parts of a library entry a join reads (area 08 owns the library).
class JoinEntry {
  const JoinEntry(
      {required this.id,
      required this.title,
      this.exe = '',
      this.launchOptions = '',
      this.goldVersion = '',
      this.gameKey = '',
      this.workDir = '',
      this.connectArgs = '',
      this.joinExtra = '',
      this.note = '',
      this.steamAppId = 0,
      this.useSteam = false,
      this.direct = false,
      this.startSteam = false,
      this.launcherId = '',
      this.incomplete = false,
      bool incompatible = false,
      this.incompatReason = '',
      this.also = const []})
      : incompatible = incompatible || incompatReason != '';
  final String id, title, exe, launchOptions, goldVersion, gameKey, workDir, connectArgs, joinExtra;

  /// Other games the client manifest of this entry serves (Odamex installed for Doom also serves Doom II, 07 J13).
  final List<String> also;

  /// The entry starts game [key]: its own game or one its client serves.
  bool serves(String key) => gameKey == key || also.contains(key);
  final int steamAppId;
  final bool useSteam;

  /// "Game executable" chosen in the options: [exe] starts, never Steam (08 G13a).
  final bool direct;

  /// Launch goes by Steam ("Start game with", 08 G13a, G13b, G15); [useSteam] is the same for a join (G13c).
  final bool startSteam;

  /// "Steam app ID" of the options: the Steam app of an entry without one (08 G23d).
  final String launcherId;

  /// The install did not finish: it cannot start (08 G8).
  final bool incomplete;

  /// The configured mod binary cannot be loaded by its target engine (e.g. encrypted Valve client.dll on Xash3D or Steam).
  final bool incompatible;

  /// Human-readable reason explaining why [incompatible] is true, or empty when compatible.
  final String incompatReason;

  /// A copy with other values; every other part stays (the start reads all of them, 07 J10b).
  JoinEntry copyWith({String? gameKey, String? launchOptions, String? exe, bool? useSteam, bool? direct, bool? startSteam, String? launcherId, bool? incompatible, String? incompatReason, List<String>? also}) => JoinEntry(
      id: id,
      title: title,
      exe: exe ?? this.exe,
      launchOptions: launchOptions ?? this.launchOptions,
      goldVersion: goldVersion,
      gameKey: gameKey ?? this.gameKey,
      workDir: workDir,
      connectArgs: connectArgs,
      joinExtra: joinExtra,
      note: note,
      steamAppId: steamAppId,
      useSteam: useSteam ?? this.useSteam,
      direct: direct ?? this.direct,
      startSteam: startSteam ?? this.startSteam,
      launcherId: launcherId ?? this.launcherId,
      incomplete: incomplete,
      incompatible: incompatible ?? this.incompatible,
      incompatReason: incompatReason ?? this.incompatReason,
      also: also ?? this.also);

  /// The small note behind the shown title (08 G6: tells two entries of one name apart); display only.
  final String note;
}

String _fileName(String path) {
  final p = path.replaceAll(r'\', '/');
  return p.substring(p.lastIndexOf('/') + 1);
}

String _stem(String path) {
  final f = _fileName(path);
  final i = f.lastIndexOf('.');
  return i > 0 ? f.substring(0, i) : f;
}

bool _isSetAssign(String token) {
  final low = token.toLowerCase();
  return low == '+set' || low == '+seta' || low == '+setu' || low == '+sets';
}

String modOfLaunch(String opts) => modOfArgs(splitOptions(opts));

/// Extracts `-game <mod>` or `+set`/`+seta fs_game <mod>` from an argument list, or empty when absent.
String modOfArgs(List<String> args) {
  for (var i = 0; i + 1 < args.length; i++) {
    if (args[i].toLowerCase() == '-game') {
      return args[i + 1];
    }
    if (i + 2 < args.length && _isSetAssign(args[i]) && args[i + 1].toLowerCase() == 'fs_game') {
      final v = args[i + 2];
      if (!const <String>{'baseq3', 'baseq2', 'main', 'uo'}.contains(v.toLowerCase())) {
        return v;
      }
    }
  }
  return '';
}

/// True when [args] contains a `+set`/`+seta fs_game` assignment.
bool hasFsGameArg(List<String> args) {
  for (var i = 0; i + 1 < args.length; i++) {
    if (_isSetAssign(args[i]) && args[i + 1].toLowerCase() == 'fs_game') {
      return true;
    }
  }
  return false;
}

/// Returns a copy of [args] with all `+set`/`+seta fs_game <mod>` triples (and any dangling `+set fs_game`) removed.
List<String> withoutFsGameArg(List<String> args) {
  final out = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (i + 1 < args.length && _isSetAssign(args[i]) && args[i + 1].toLowerCase() == 'fs_game') {
      i += (i + 2 < args.length && !args[i + 2].startsWith('+')) ? 2 : 1;
      continue;
    }
    out.add(args[i]);
  }
  return out;
}

/// Validates Call of Duty 4 final command-line limits (`Com_ParseCommandLine`: 31 `+`/`\n` commands;
/// `WinMain`: 1,023 bytes on Stock 1.7 vs 4,096 bytes on CoD4X). Returns null when within budget.
String? cod4CommandLineError(List<String> args, {bool isCod4x = false}) {
  final cmdLine = quoteArgs(args);
  var slots = 1;
  for (final c in cmdLine.codeUnits) {
    if (c == 0x2B || c == 0x0A) slots++;
  }
  if (slots > 32) {
    return 'Too many launch commands for Call of Duty 4 (maximum 31). Remove some launch options.';
  }
  final maxBytes = isCod4x ? 4096 : 1023;
  final byteLen = utf8.encode(cmdLine).length;
  if (byteLen > maxBytes) {
    return 'Launch options are too long for Call of Duty 4 (maximum $maxBytes bytes). Shorten launch options.';
  }
  return null;
}

/// Returns a copy of [args] with all `-game <mod>` pairs and any dangling trailing `-game` removed.
List<String> withoutGameArg(List<String> args) {
  final out = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i].toLowerCase() == '-game') {
      if (i + 1 < args.length) i++;
      continue;
    }
    out.add(args[i]);
  }
  return out;
}

/// Trailing version, edition, or duplicate suffix stripped when comparing renamed GoldSrc mod folders
/// (e.g. `dod_beta13b`, `dod_beta13b_2`, `svencoop_48`, `svencoop40b`, `esf123`, `si_097bsp2`, `action_dc`).
final RegExp _goldSrcModVersionTailRx = RegExp(
  r'(?:[._-]?(?:(?:beta|alpha|rc|v)?\d+(?:[._]\d+)*(?:[a-z][a-z0-9]*)?)|[._-](?:dc|gold|sp\d+|openbeta|beta|alpha|rc))$',
);

final RegExp _csShortModRx = RegExp(r'^(?:cstrk|cs)[._-]?(?:beta)?\d+[a-z0-9._-]*$');

/// Strips trailing version, edition, or numeric collision suffixes from a GoldSrc mod folder name (lowercase).
String baseGoldSrcModFolder(String mod) {
  var cur = mod.trim().toLowerCase();
  for (var i = 0; i < 3; i++) {
    final next = cur.replaceFirst(_goldSrcModVersionTailRx, '');
    if (next.isEmpty || next == cur) break;
    cur = next;
  }
  return cur;
}

/// True when [entryMod] is an explicit renamed variant of [serverMod] (e.g. `dod_beta13b` for `dod`,
/// `svencoop_48` or `svencoop48` for `svencoop`, `cstrk13` for `cstrike`).
/// Returns false for base folders (`valve`, etc.) or identical names.
bool isRenamedGoldSrcModFolder(String entryMod, String serverMod) {
  final em = entryMod.trim().toLowerCase();
  final sm = serverMod.trim().toLowerCase();
  if (em.isEmpty || sm.isEmpty || em == sm || baseModFolders.contains(em)) {
    return false;
  }
  if (em.startsWith('${sm}_') || em.startsWith('$sm-') || em.startsWith('$sm.')) {
    return true;
  }
  if (baseGoldSrcModFolder(em) == sm) {
    return true;
  }
  if (sm == 'cstrike' && _csShortModRx.hasMatch(em)) {
    return true;
  }
  return false;
}

/// True when [entryMod] and [serverMod] belong to the same GoldSrc mod family
/// (exact match, Counter-Strike folders like `cstrike`/`cstrk61`/`cstrk13`, renamed variants in either
/// direction like `dod_beta13b` <-> `dod` or `svencoop_48` <-> `svencoop`, or matched by [isSameModFamily]).
bool isGoldSrcModFamilyMatch(
  String entryMod,
  String serverMod, {
  bool Function(String entryMod, String serverMod)? isSameModFamily,
}) {
  final em = entryMod.trim().toLowerCase();
  final sm = serverMod.trim().toLowerCase();
  if (em.isEmpty || sm.isEmpty || baseModFolders.contains(em) || baseModFolders.contains(sm)) {
    return false;
  }
  if (em == sm) return true;
  if (isCsModFolder(em) && isCsModFolder(sm)) return true;
  if (isRenamedGoldSrcModFolder(em, sm) || isRenamedGoldSrcModFolder(sm, em)) return true;
  if (isSameModFamily != null && (isSameModFamily(em, sm) || isSameModFamily(sm, em))) return true;
  return false;
}

/// Several entries fit: the protocol first, then the server's mod folder (or a retail launcher named like it,
/// or a family-compatible explicit `-game` mod), else the one plain entry; null = ask.
JoinEntry? preferredEntry(Catalog c, List<JoinEntry> cands,
    {String folder = '',
    int proto = 0,
    String version = '',
    String Function(String exe)? exeVersion,
    bool Function(String entryMod, String serverMod)? isSameModFamily}) {
  if (proto > 0) {
    var exact = [
      for (final e in cands)
        if (goldProtocolOfEntry(c, e, exeVersion: exeVersion) == proto ||
            (isXash3dEntry(e) && xash3dSpeaksProtocol(e, proto, catalog: c)))
          e
    ];
    if (exact.isEmpty) exact = [for (final e in cands) if (goldProtocolOfEntry(c, e, exeVersion: exeVersion) == 0) e];
    if (exact.isNotEmpty) cands = exact;
  }
  if (folder.isNotEmpty) {
    final f = folder.toLowerCase();
    final m = [
      for (final e in cands)
        if (modOfLaunch(e.launchOptions).toLowerCase() == f || (modOfLaunch(e.launchOptions).isEmpty && _stem(e.exe).toLowerCase() == f)) e
    ];
    if (m.length == 1) return m[0];
    if (m.length > 1) return null;
    if (!baseModFolders.contains(f)) {
      final fam = [
        for (final e in cands)
          if (isGoldSrcModFamilyMatch(modOfLaunch(e.launchOptions), f, isSameModFamily: isSameModFamily)) e
      ];
      if (fam.length == 1) return fam[0];
      if (fam.length > 1) return null;
    }
  }
  final plain = [for (final e in cands) if (modOfLaunch(e.launchOptions).isEmpty) e];
  if (plain.length == 1) return plain[0];
  // J13e: the one install whose version is the server's (UT 469 against 436, UT2004 3369, ET 2.60b against 2.83.2)
  final v = serverVersionText(version);
  final same = v.isEmpty ? const <JoinEntry>[] : [for (final e in plain.isEmpty ? cands : plain) if (e.note.toLowerCase() == v) e];
  return same.length == 1 ? same[0] : null;
}

/// The version of a server row without its protocol tail ("1.36 (P68)" -> "1.36"), lower case.
String serverVersionText(String version) {
  final i = version.indexOf(' (P');
  final s = (i > 0 ? version.substring(0, i) : version).replaceFirst(RegExp(r'\s*\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false), '');
  return s.trim().toLowerCase();
}

/// The base folders that are the game itself rather than a mod (08 G6a).
const Set<String> baseModFolders = {'valve', 'hl2', 'baseq3', 'baseq2'};

/// GoldSrc Half-Life and Counter-Strike catalog keys whose client versions can join each other's servers.
const Set<String> halfLifeClientKeys = {
  'halflife_steam',
  'halflife_won',
  'halflife_xash3d',
  'counterstrike16',
  'cs_cz',
  'tfc',
  'dod_13',
};

/// True when [d] belongs to the GoldSrc Half-Life / Counter-Strike family.
bool isHalfLifeFamily(GameDef? d) => d != null && halfLifeClientKeys.contains(d.key);

/// True when library entry [e] is a Xash3D FWGS client.
bool isXash3dEntry(JoinEntry e) {
  if (e.gameKey == 'halflife_xash3d') return true;
  final f = _fileName(e.exe).toLowerCase();
  return f == 'xash3d.exe' || f == 'xash3d' || f == 'xash3d.sh';
}

/// True when library entry [e] is a Half-Life or Counter-Strike (GoldSrc) client version.
bool isHalfLifeClientEntry(JoinEntry e) {
  if (e.gameKey == 'svencoop') return false;
  if (halfLifeClientKeys.contains(e.gameKey)) return true;
  final t = e.title.toLowerCase();
  if (t.contains('half-life') || t.contains('half life') || t.contains('counter-strike') || t.contains('counter strike')) {
    return !t.contains('half-life 2') && !t.contains('source') && !t.contains('global offensive') && !t.contains('counter-strike 2');
  }
  final f = _fileName(e.exe).toLowerCase();
  return f == 'hl.exe' || f == 'cstrike.exe' || f == 'xash3d.exe';
}

/// Tie-breaker for Choose a version entries within the same compatibility/priority rank:
/// groups identical games together, then compares version notes, then executable paths.
int compareJoinEntries(JoinEntry a, JoinEntry b) {
  final g = compareGameNames(a.title, b.title);
  if (g != 0) return g;
  final n = compareNames(a.note, b.note);
  if (n != 0) return n;
  return a.exe.toLowerCase().compareTo(b.exe.toLowerCase());
}

/// Collects all Half-Life / Counter-Strike client versions for Choose a version / Connect using other client,
/// ordered with reHLDSWON-compatible installs first (when known), then exact-game and matching-mod installs,
/// then all other Half-Life / Counter-Strike clients.
List<JoinEntry> halfLifeClientChoices(
  List<JoinEntry> allEntries,
  GameDef d, {
  String folder = '',
  Catalog? catalog,
  RehldsWonInfo? rehldsWon,
  int serverProto = 0,
  String Function(String exe)? exeVersion,
  bool Function(String entryMod, String serverMod)? isSameModFamily,
  bool includeIncompatible = false,
}) {
  final f = folder.trim().toLowerCase();
  final exact = <JoinEntry>[];
  final related = <JoinEntry>[];
  for (final e in allEntries) {
    if (e.incompatible && !includeIncompatible) continue;
    if (e.gameKey == d.key) {
      exact.add(e);
    } else if (isHalfLifeClientEntry(e)) {
      related.add(e);
    }
  }
  final hasWonFilter = catalog != null && rehldsWon != null && (rehldsWon.clients.isNotEmpty || rehldsWon.protocols.isNotEmpty);
  final wantMod = f.isNotEmpty && !baseModFolders.contains(f);
  int rank(JoinEntry e, bool isExact) {
    final hasExe = e.exe.trim().isNotEmpty;
    if (!hasExe && e.steamAppId <= 0) return isExact ? 40 : 41;
    final compat = !e.incompatible &&
        (!hasWonFilter ||
            entryCompatibleWithRehldsWon(
              catalog,
              e,
              rehldsWon: rehldsWon,
              serverProto: serverProto,
              serverFolder: folder,
              exeVersion: exeVersion,
            ));
    final penalty = e.incompatible ? 60 : (compat ? 0 : 20);
    final mod = modOfLaunch(e.launchOptions).toLowerCase();
    final stem = _stem(e.exe).toLowerCase();
    final stubMod = !hasExe
        ? switch (e.gameKey) {
            'counterstrike16' => 'cstrike',
            'cs_cz' => 'czero',
            'dod_13' => 'dod',
            'tfc' => 'tfc',
            _ => '',
          }
        : '';
    final effMod = mod.isNotEmpty ? mod : stubMod;
    final isBase = effMod.isEmpty || baseModFolders.contains(effMod);
    if (wantMod) {
      final exactModMatch = effMod == f || (effMod.isEmpty && stem == f);
      final familyModMatch = !exactModMatch &&
          effMod.isNotEmpty &&
          isGoldSrcModFamilyMatch(effMod, f, isSameModFamily: isSameModFamily);
      if (exactModMatch) return penalty + (isExact ? 0 : 1);
      if (familyModMatch) return penalty + (isExact ? 2 : 3);
      if (isBase) return penalty + (isExact ? 4 : 5);
      return penalty + 6;
    }
    if (isBase) return penalty + (isExact ? 0 : 1);
    return penalty + 2;
  }

  final combined = <(int, int, JoinEntry)>[
    for (var i = 0; i < exact.length; i++) (rank(exact[i], true), i, exact[i]),
    for (var i = 0; i < related.length; i++) (rank(related[i], false), exact.length + i, related[i]),
  ]..sort((a, b) {
      if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
      final cmp = compareJoinEntries(a.$3, b.$3);
      return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
    });

  final seen = <String>{};
  final out = <JoinEntry>[];
  for (final (_, _, e) in combined) {
    final normExe = e.exe.replaceAll('/', r'\').toLowerCase();
    final mod = modOfLaunch(e.launchOptions).toLowerCase();
    final key = normExe.isEmpty ? 'id:${e.id}' : '$normExe|$mod';
    if (seen.add(key)) out.add(e);
  }
  return out;
}

/// Narrows [cands] for Choose a version (07 J14):
/// - If [folder] names a mod (not a base folder) and entries match that mod (via `-game` or retail exe stem), returns only those.
/// - Otherwise keeps only real base executable entries (no `-game <mod>` shortcuts), deduplicated by executable path.
List<JoinEntry> fittingForChoose(
  List<JoinEntry> cands, {
  String folder = '',
  bool Function(String entryMod, String serverMod)? isSameModFamily,
}) {
  if (cands.length <= 1) return List.of(cands);
  String normExe(JoinEntry e) => e.exe.replaceAll('/', r'\').toLowerCase();
  List<JoinEntry> dedup(Iterable<JoinEntry> list, {required bool byExeOnly}) {
    final seen = <String>{};
    final out = <JoinEntry>[];
    for (final wantIncompat in const [false, true]) {
      final bucket = <JoinEntry>[];
      for (final e in list) {
        if (e.incompatible != wantIncompat) continue;
        final k = e.exe.isEmpty
            ? 'id:${e.id}'
            : (byExeOnly ? normExe(e) : '${normExe(e)}|${modOfLaunch(e.launchOptions).toLowerCase()}');
        if (seen.add(k)) bucket.add(e);
      }
      bucket.sort(compareJoinEntries);
      out.addAll(bucket);
    }
    return out;
  }

  final f = folder.trim().toLowerCase();
  if (f.isNotEmpty && !baseModFolders.contains(f)) {
    final m = [
      for (final e in cands)
        if (modOfLaunch(e.launchOptions).toLowerCase() == f ||
            (modOfLaunch(e.launchOptions).isEmpty && _stem(e.exe).toLowerCase() == f))
          e,
    ];
    if (m.isNotEmpty) return dedup(m, byExeOnly: false);
    final fam = [
      for (final e in cands)
        if (isGoldSrcModFamilyMatch(modOfLaunch(e.launchOptions), f, isSameModFamily: isSameModFamily)) e,
    ];
    if (fam.isNotEmpty) return dedup(fam, byExeOnly: false);
  }

  final base = [
    for (final e in cands)
      if (modOfLaunch(e.launchOptions).isEmpty || baseModFolders.contains(modOfLaunch(e.launchOptions).toLowerCase())) e,
  ];
  if (base.isNotEmpty) return dedup(base, byExeOnly: true);
  return dedup(cands, byExeOnly: false);
}

/// Short executable labels for Choose a version (07 J14): always shows `ParentFolder\exe` when a parent folder exists,
/// and adds more parent segments whenever two distinct paths would otherwise look the same.
List<String> distinctExePaths(List<String> paths) {
  final parts = [
    for (final p in paths) p.replaceAll('/', r'\').split(r'\').where((s) => s.isNotEmpty).toList(),
  ];
  final depth = List<int>.filled(paths.length, 2);
  String labelAt(int i) {
    final segs = parts[i];
    if (segs.isEmpty) return '';
    final n = depth[i] < segs.length ? depth[i] : segs.length;
    return segs.sublist(segs.length - n).join(r'\');
  }

  // Expand any colliding distinct paths upward until unique or full path reached.
  for (var round = 0; round < 16; round++) {
    final byLabel = <String, List<int>>{};
    for (var i = 0; i < paths.length; i++) {
      if (parts[i].isEmpty) continue;
      (byLabel[labelAt(i).toLowerCase()] ??= []).add(i);
    }
    var grew = false;
    for (final idxs in byLabel.values) {
      if (idxs.length < 2) continue;
      final distinctFull = {for (final i in idxs) parts[i].join(r'\').toLowerCase()};
      if (distinctFull.length < 2) continue;
      for (final i in idxs) {
        if (depth[i] < parts[i].length) {
          depth[i]++;
          grew = true;
        }
      }
    }
    if (!grew) break;
  }
  return [for (var i = 0; i < paths.length; i++) labelAt(i)];
}

/// The rows of Choose a version: the fitting entries, then null (the AVAILABLE GAMES heading) and the rest of the library by title.
List<JoinEntry?> chooseRows(List<JoinEntry> fitting, [List<JoinEntry>? others]) {
  final ids = {for (final e in fitting) e.id};
  final rest = [for (final e in others ?? const <JoinEntry>[]) if (!ids.contains(e.id)) e]
    ..sort((a, b) => compareNames(a.title, b.title)); // L15a
  return [...fitting, if (rest.isNotEmpty) null, ...rest];
}

const String availableGamesHeading = 'AVAILABLE GAMES';
String chooseQuestion(String game) => 'Which $game should start?';

/// The list line of a row: "Title   exe file", the heading for null.
String chooseLine(JoinEntry? e) => e == null ? availableGamesHeading : e.title + (e.exe.isNotEmpty ? '   ${_fileName(e.exe)}' : '');

/// Remember my choice: the setting to write, only for a fitting entry (a pick from AVAILABLE GAMES is never remembered).
MapEntry<String, String>? rememberChoice(String game, JoinEntry picked, List<JoinEntry> fitting, bool remember) =>
    remember && fitting.any((e) => e.id == picked.id) ? MapEntry('join.pick.$game', picked.id) : null;

// Launch (J10).

/// What starts: the program, its arguments one by one, its folder.
class LaunchSpec {
  const LaunchSpec(this.file, this.args, this.workDir, {this.shellLine});
  final String file;
  final List<String> args;
  final String workDir;

  /// Set for a program that needs administrator rights: one quoted command line for the shell.
  final String? shellLine;
}

/// The arguments of a typed line of options (J10i), read as the C runtime reads a command line: blanks and tabs part
/// them, double quotes keep blanks together (`""` is an empty argument), `\"` is a quote; other backslashes stay.
/// [quoteArgs] of the result is the line again.
List<String> splitOptions(String line) {
  final out = <String>[];
  final cur = StringBuffer();
  var quoted = false, has = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == r'\') {
      var n = 1;
      while (i + n < line.length && line[i + n] == r'\') {
        n++;
      }
      final quote = i + n < line.length && line[i + n] == '"';
      // before a quote: two backslashes are one, an odd one makes the quote plain text
      cur.write(r'\' * (quote ? n ~/ 2 : n));
      if (quote && n.isOdd) {
        cur.write('"');
        i++;
      }
      i += n - 1;
      has = true;
    } else if (c == '"') {
      if (quoted && i + 1 < line.length && line[i + 1] == '"') {
        cur.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
      has = true;
    } else if ((c == ' ' || c == '\t') && !quoted) {
      if (has) {
        out.add(cur.toString());
        cur.clear();
        has = false;
      }
    } else {
      cur.write(c);
      has = true;
    }
  }
  if (has) {
    out.add(cur.toString());
  }
  return out;
}

/// Launch options, then the join arguments; a join that names `-game` drops the `-game X` of the options
/// unless the entry explicitly targets a renamed GoldSrc mod variant of that server mod; Linux runs an `.exe` through Wine.
LaunchSpec launchSpec(
  JoinEntry e,
  List<String>? join, {
  required bool windows,
  String Function(String path)? folderOf,
  bool Function(String entryMod, String serverMod)? keepEntryMod,
  bool stripFsGame = false,
}) {
  var lo = splitOptions(e.launchOptions);
  var joinArgs = join;
  if (joinArgs != null && joinArgs.any((a) => a.toLowerCase() == '-game')) {
    final entryMod = modOfArgs(lo);
    final joinMod = modOfArgs(joinArgs);
    final keep = entryMod.isNotEmpty &&
        joinMod.isNotEmpty &&
        (isRenamedGoldSrcModFolder(entryMod, joinMod) || (keepEntryMod?.call(entryMod, joinMod) ?? false));
    if (keep) {
      joinArgs = withoutGameArg(joinArgs);
    } else {
      lo = withoutGameArg(lo);
    }
  }
  if (joinArgs != null && joinArgs.any((a) => a.toLowerCase().startsWith('-mod='))) {
    lo.removeWhere((a) => a.toLowerCase().startsWith('-mod='));
  }
  if (joinArgs != null && (hasFsGameArg(joinArgs) || stripFsGame || e.gameKey.startsWith('callofduty'))) {
    lo = withoutFsGameArg(lo);
  }
  final exe = e.exe.toLowerCase().endsWith('.exe');
  final args = [if (exe && !windows) e.exe, ...lo, ...?joinArgs];
  final dir = e.workDir.isNotEmpty ? e.workDir : (folderOf?.call(e.exe) ?? _folder(e.exe));
  return LaunchSpec(exe && !windows ? 'wine' : e.exe, args, dir);
}

/// The same start through the shell (a program that asks for administrator rights).
LaunchSpec elevated(LaunchSpec s) => LaunchSpec(s.file, s.args, s.workDir, shellLine: quoteArgs(s.args));

String _folder(String path) {
  final i = path.replaceAll(r'\', '/').lastIndexOf('/');
  return i > 0 ? path.substring(0, i) : '';
}

/// One command line by the C runtime rules: blanks, tabs and quotes in quotes, backslashes before a quote doubled.
String quoteArgs(List<String> args) {
  final sb = StringBuffer();
  for (final a in args) {
    if (sb.isNotEmpty) sb.write(' ');
    if (a.isNotEmpty && !a.contains(' ') && !a.contains('\t') && !a.contains('"')) {
      sb.write(a);
      continue;
    }
    sb.write('"');
    var bs = 0;
    for (final ch in a.split('')) {
      if (ch == r'\') {
        bs++;
      } else if (ch == '"') {
        sb.write(r'\' * (bs * 2 + 1));
        sb.write('"');
        bs = 0;
      } else {
        sb.write(r'\' * bs);
        sb.write(ch);
        bs = 0;
      }
    }
    sb.write(r'\' * (bs * 2));
    sb.write('"');
  }
  return sb.toString();
}
