/// Join templates of `_join-templates.yml` (07-join-launch J1, J2): the template key of a game, mod names (05-server-lists L13),
/// the join arguments built from checked values only, never a shell string.
library;

import 'dart:convert';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../catalog/rules.dart';
import '../common/ip.dart' show isOwnNetwork;
import '../masters/lists.dart' show lanByText;
import 'join_args.dart' show cmdSafePassword, safeJoinHost, splitOptions;

/// Built-in games without a template key: template key and default mod.
const Map<String, (String, String)> builtInTemplates = {
  'halflife_won': ('HLWON', ''),
  'teamfortress2': ('HL2', 'tf'),
  'cs_source': ('HL2', 'cstrike'),
  'counterstrike_go': ('HL2', 'csgo'),
  // 07 J1p: its own template (the Source 2 parameter list), not the Source one
  'counterstrike2': ('CS2', 'csgo'),
  'garrysmod': ('HL2', 'garrysmod'),
};

/// Checked values of a template (J1).
final RegExp templateHostRx = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.\-]{0,98}$');
final RegExp templateModRx = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_\-]{0,39}$');
final RegExp _codModsPathRx = RegExp(r'^[Mm][Oo][Dd][Ss]/[A-Za-z0-9_][A-Za-z0-9_\-.]{0,47}$');

bool _isValidModArg(GameDef? d, String templateKey, String mod) {
  if (templateModRx.hasMatch(mod)) return true;
  final isCodModGame =
      (d?.key == 'callofduty4' && templateKey == 'CoD4') ||
      (d?.key == 'callofduty_waw' && templateKey == 'CoDWW');
  if (!isCodModGame) return false;
  if (mod.contains('..') || mod.endsWith('.')) return false;
  return _codModsPathRx.hasMatch(mod);
}
final RegExp plainPasswordRx = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_\-]{0,31}$');
final RegExp templatePlayerRx = RegExp(r'^[\p{L}\p{N} _.\-\[\]()]{1,32}$', unicode: true);
final RegExp _placeholderRx = RegExp(r'<[A-Z0-9]+(\([^)]*\))?>');
final RegExp _subTokenRx = RegExp(r'<[A-Z0-9_]+>');

/// Invite code of an OpenTTD server listed without an address: "+" and 1 to 32 letters or digits.
bool validInviteCode(String? s) => s != null && RegExp(r'^\+[A-Za-z0-9]{1,32}$').hasMatch(s);

final RegExp _wardogsJoinUrlRx = RegExp(
  r'^https://wardogserverlist\.com/join\?key=(?:id|inst)%7C[A-Za-z0-9._\-]{1,128}$',
);

final RegExp _wardogsJoinUrlCaseRx = RegExp(
  r'^https://wardogserverlist\.com/join\?key=(id|inst)%7C([A-Za-z0-9._\-]{1,128})$',
  caseSensitive: false,
);

/// Allowed browser join URL for a WARDOGS server (`https://wardogserverlist.com/join?key=id%7C...` or `inst%7C...`).
bool validWardogsJoinUrl(String? s) => s != null && _wardogsJoinUrlRx.hasMatch(s);

/// Extracts the community server ID from a WARDOGS `id%7C<id>` join URL, or empty string otherwise.
String wardogsCommunityCodeFromInvite(String? s) {
  if (s == null) return '';
  final m = _wardogsJoinUrlCaseRx.firstMatch(s.trim());
  if (m == null || m.group(1)!.toLowerCase() != 'id') return '';
  return m.group(2)!;
}

final RegExp _ss14JoinUrlRx = RegExp(
  r'^ss14s?://[A-Za-z0-9](?:[A-Za-z0-9.\-]{0,98}[A-Za-z0-9])?(?::\d{1,5})?(?:/[A-Za-z0-9._\-]{1,64}){0,4}/?$',
);

/// Allowed Space Station 14 server URI (`ss14://` or `ss14s://`, public host, optional port and path, no userinfo/query/fragment).
bool validSs14JoinUrl(String? s) {
  if (s == null || s.length > 200 || !_ss14JoinUrlRx.hasMatch(s)) return false;
  if (s.contains('/..') || s.contains('/./') || s.endsWith('/.')) return false;
  final u = Uri.tryParse(s);
  if (u == null || u.userInfo.isNotEmpty || u.hasQuery || u.hasFragment) return false;
  if (u.hasPort && (u.port < 1 || u.port > 65535)) return false;
  if (u.pathSegments.any((seg) => seg == '.' || seg == '..')) return false;
  final h = u.host.toLowerCase();
  if (h.isEmpty || h == 'localhost' || h.endsWith('.localhost')) return false;
  if (lanByText(u.host) == true || isOwnNetwork(u.host)) return false;
  return true;
}

/// Allowed invite value for saved lists and history (WARDOGS join URL, SS14 URI, or OpenTTD invite code).
bool validListInvite(String? s) => validWardogsJoinUrl(s) || validSs14JoinUrl(s) || validInviteCode(s);

/// Canonical comparison key for a server invite URL or code.
/// Normalizes scheme/host/ID casing consistently across list IDs, favorites, history, and row keys
/// while preserving `%7C` in WARDOGS join URLs and exact case for OpenTTD codes.
String canonicalInviteKey(String invite) {
  final inv = invite.trim();
  if (inv.isEmpty) return '';
  final wd = _wardogsJoinUrlCaseRx.firstMatch(inv);
  if (wd != null) {
    return 'https://wardogserverlist.com/join?key=${wd.group(1)!.toLowerCase()}%7C${wd.group(2)!.toLowerCase()}';
  }
  final low = inv.toLowerCase();
  if (low.startsWith('ss14://') || low.startsWith('ss14s://')) {
    final u = Uri.tryParse(inv);
    if (u != null && u.host.isNotEmpty) {
      final port = u.hasPort ? ':${u.port}' : '';
      var path = u.path;
      while (path.endsWith('/')) {
        path = path.substring(0, path.length - 1);
      }
      final norm = '${u.scheme.toLowerCase()}://${u.host.toLowerCase()}$port$path';
      if (validSs14JoinUrl(norm)) return norm;
    }
  }
  return inv;
}

/// One selectable parameter of a template list.
class TemplateParam {
  const TemplateParam(this.name, this.values, this.incompatible, this.desc, [this.incompatibles = const []]);
  final String name;
  final List<String> values;
  final String incompatible, desc;
  final List<String> incompatibles;

  /// Every parameter name mutually exclusive with this parameter.
  List<String> get incompatibleNames =>
      incompatibles.isNotEmpty ? incompatibles : (incompatible.isEmpty ? const [] : [incompatible]);
}

/// The screen mode for `<SCREENW>`, `<SCREENH>`, `<SCREENHZ>`; null = unknown (such parameters are left out).
typedef ScreenMode = (int, int, int)? Function();

class JoinTemplates {
  JoinTemplates(this.catalog, {this.screen});
  final Catalog catalog;
  final ScreenMode? screen;

  Map<dynamic, dynamic> get _root {
    final s = catalog.sections['join-templates'];
    return s is Map ? s : const {};
  }

  Map<dynamic, dynamic> get games => _root['games'] is Map ? _root['games'] as Map : const {};
  Map<dynamic, dynamic> get lists => _root['lists'] is Map ? _root['lists'] as Map : const {};
  Map<dynamic, dynamic> get mods => _root['mods'] is Map ? _root['mods'] as Map : const {};

  static final RegExp _normRx = RegExp('[^a-z0-9]');
  static String _norm(String s) => s.toLowerCase().replaceAll(_normRx, '');

  int _cacheGen = -1;
  Map<String, String>? _gamesByNormName;
  final Map<GameDef, (String, String)> _keyCache = Map<GameDef, (String, String)>.identity();

  void _ensureCache() {
    final gen = catalog.generation;
    if (_cacheGen == gen && _gamesByNormName != null) return;
    _cacheGen = gen;
    _keyCache.clear();
    final map = <String, String>{};
    for (final kv in games.entries) {
      final k = '${kv.key}';
      // the template of an own game (08 G56) is reached by its game's key only, never by a name it claims
      if (k.startsWith('own_')) continue;
      final g = kv.value;
      if (g is Map && g['name'] is String) {
        map.putIfAbsent(_norm(g['name'] as String), () => k);
      }
    }
    _gamesByNormName = map;
  }

  /// The template key of a game and its default mod ("" = none).
  (String, String) keyFor(GameDef? d) {
    if (d == null) return ('', '');
    _ensureCache();
    final cached = _keyCache[d];
    if (cached != null) return cached;
    (String, String) res = ('', '');
    final b = builtInTemplates[d.key];
    if (b != null && games.containsKey(b.$1)) {
      res = b;
    } else if (d.templateKey.isNotEmpty && games.containsKey(d.templateKey)) {
      res = (d.templateKey, '');
    } else {
      final matched = _gamesByNormName![_norm(d.name)];
      if (matched != null) res = (matched, '');
    }
    if (_keyCache.length < 2048) _keyCache[d] = res;
    return res;
  }

  /// The key a shared list file writes (Half-Life Steam is "HL").
  String rawKey(GameDef? d) {
    if (d == null) return '';
    if (d.key == 'halflife_steam') return 'HL';
    final b = builtInTemplates[d.key];
    if (b != null) return b.$1;
    if (d.templateKey.isNotEmpty) return d.templateKey;
    return keyFor(d).$1;
  }

  String defaultMod(GameDef? d) => keyFor(d).$2;

  /// The template names the password form of the game (a `password` part or `<PASSWORD>` in connect, J1); GoldSrc and
  /// Source (type HL) keep the family form of J3.
  bool takesPassword(GameDef? d) {
    final k = keyFor(d).$1;
    final g = k.isEmpty ? null : _g(k);
    if (g == null || _s(g, 'type') == 'HL') return false;
    return (_v(g, 'password')?.isNotEmpty ?? false) || (_v(g, 'connect') ?? const []).any((t) => t.contains('<PASSWORD>'));
  }

  /// A URL template (Unreal): the address is the first plain argument, a `+password` in front would replace it.
  bool isUrl(GameDef? d) {
    final k = keyFor(d).$1;
    return k.isNotEmpty && _s(_g(k), 'type') == 'URL';
  }
  bool has(GameDef? d) => keyFor(d).$1.isNotEmpty;

  Map<dynamic, dynamic>? _g(String key) => games[key] is Map ? games[key] as Map : null;
  static String _s(Map<dynamic, dynamic>? g, String k) => g?[k] is String ? g![k] as String : '';
  static List<String>? _v(Map<dynamic, dynamic>? g, String k) => g?[k] is List ? [for (final x in g![k] as List) '$x'] : null;

  /// Program file and sub folder of the game's template ("" when none).
  (String, String) exeFor(GameDef? d) {
    final k = keyFor(d).$1;
    final g = k.isEmpty ? null : _g(k);
    return g == null ? ('', '') : (_s(g, 'file'), _s(g, 'sub'));
  }

  /// The default parameters of the game's template ("" = none): what a new library entry starts with.
  String defaultOptions(GameDef? d) {
    final k = keyFor(d).$1;
    final v = k.isEmpty ? '' : _s(_g(k), 'default').trim();
    return v.length > 200 || v.codeUnits.any((c) => c < 0x20) ? '' : v;
  }

  /// The selectable parameters of the game's template.
  List<TemplateParam> params(GameDef? d) {
    final k = keyFor(d).$1;
    if (k.isEmpty) return const [];
    final l = lists[_s(_g(k), 'list')];
    if (l is! List) return const [];
    return [
      for (final p in l)
        if (p is Map)
          () {
            final incList = _v(p, 'incompatible');
            final incStr = incList != null ? (incList.isNotEmpty ? incList.first : '') : _s(p, 'incompatible');
            return TemplateParam(
              p['name'] is String ? p['name'] as String : '',
              _v(p, 'values') ?? const [],
              incStr,
              _s(p, 'desc'),
              incList ?? (incStr.isEmpty ? const [] : [incStr]),
            );
          }()
    ];
  }

  /// True when [folder] has an explicit entry in the GoldSrc mod tables (HL or HLWON).
  bool hasModName(String folder) {
    final f = folder.toLowerCase();
    for (final k in const ['HL', 'HLWON']) {
      final m = mods[k];
      if (m is Map && m[f] is String && (m[f] as String).isNotEmpty) return true;
    }
    return false;
  }

  /// The name of a GoldSrc folder from the mod tables (HL, then HLWON), else the folder.
  String modName(String folder) {
    final f = folder.toLowerCase();
    for (final k in const ['HL', 'HLWON']) {
      final m = mods[k];
      if (m is Map && m[f] is String && (m[f] as String).isNotEmpty) return m[f] as String;
    }
    return folder;
  }

  /// The game's own folder, no mod (06 S0): the game's declared folders, the template's noMod, and per-family base folders.
  bool isBaseFolder(GameDef? d, String folder) {
    final f = folder.trim().toLowerCase();
    if (f.isEmpty) return false;
    if (d?.key == 'cs_source') return f == 'cstrike';
    final folders = d?.folders;
    if (folders != null && folders.any((x) => x.toLowerCase() == f)) return true;
    final k = keyFor(d).$1;
    if (k.isNotEmpty && _s(_g(k), 'noMod').toLowerCase() == f) return true;
    return switch (d?.family) {
      'q2' => f == 'baseq2',
      'qw' => f == 'qw' || f == 'id1',
      'd3' => switch (d?.key) {
        'quake4' => f == 'q4base',
        _ => f == 'base',
      },
      'gs1' || 'gs3' => switch (d?.key) {
        'battlefield1942' => f == 'bf1942',
        'battlefield2' => f == 'bf2',
        'battlefield2142' => f == 'bf2142',
        'bfvietnam' => f == 'bfvietnam',
        _ => false,
      },
      'q3' => switch (d?.key) {
        'quake3' => f == 'baseq3' || f == 'quake3arena',
        'openarena' => f == 'baseoa' || f == 'baseq3',
        'q3rally' => f == 'baseq3r' || f == 'baseq3',
        'urbanterror' => f == 'q3ut4' || f.startsWith('q3urt'),
        'warfork' => f == 'basewf',
        'warsow' => f == 'basewsw',
        'unvanquished' => f == 'base',
        'jediknight2' => f == 'base' || f == 'basejk' || f == 'basemv',
        'jediacademy' => f == 'base' || f == 'basejk' || f == 'basejka',
        'eliteforce' => f == 'baseef',
        'eliteforce2' => f == 'base',
        'rtcw' => f == 'main',
        'wolfenstein_et' => f == 'etmain',
        'padman' => f == 'wop',
        'smokinguns' => f == 'smokinguns',
        'soldierfortune2' => f == 'base' || f == 'sof2mp',
        _ => f == 'baseq3',
      },
      'goldsrc' => switch (d?.key) {
        'spaceengineers' => f == 'space engineers' || f == 'spaceengineers',
        'counterstrike_go' => f == 'csgo',
        'blackmesa' => f == 'bms',
        'rust' => f == 'rust',
        'dayz' => f == 'dayz',
        'arma3' => f == 'arma3',
        'vrising' => f == 'v rising',
        'barotrauma' => f == 'barotrauma',
        'hellletloose' => f == 'hlldir',
        'arma2' => f == 'arma2arrowpc',
        'mordhau' => f == 'mordhau',
        'natselection2' => f == 'natural selection 2',
        'redorchestra2' => f == 'ro2',
        _ => false,
      },
      _ => false,
    };
  }

  /// The display name of a mod or game type for [d] from the game's mod table, else [folder].
  String modNameFor(GameDef? d, String folder) {
    final f = folder.trim();
    if (f.isEmpty) return '';
    final fl = f.toLowerCase();
    final k = rawKey(d);
    if (k.isNotEmpty) {
      final m = mods[k] ?? (d?.family == 'qw' ? mods['Q1'] : null);
      if (m is Map) {
        final v = m[fl] ?? m[f];
        if (v is String && v.isNotEmpty) return v;
      }
      if ((k == 'CoD4' || k == 'CoDWW') && fl.startsWith('mods/') && f.length > 5) {
        final sub = f.substring(5).trim();
        if (sub.isNotEmpty) return sub;
      }
    }
    if (d != null && d.family == 'goldsrc') {
      if (d.onlineSource.startsWith('valve:appid')) {
        final m = mods['HL2'];
        if (m is Map) {
          final v = m[fl] ?? m[f];
          if (v is String && v.isNotEmpty) return v;
        }
      }
      return modName(f);
    }
    return f;
  }

  /// "Mod name (folder)": the Half-Life names rules first, then the mod table, else the folder.
  String modDisplay(String folder, {int proto = 0, String serverName = '', String version = ''}) {
    final facts = <String, String>{'folder': folder};
    if (serverName.isNotEmpty) facts['name'] = serverName;
    final hl = catalog.byName('Half-Life (Steam)');
    if (proto > 0) {
      facts['proto'] = '$proto';
      final v = hl?.versions?['$proto'];
      if (v != null) facts['version'] = v;
    }
    if (version.isNotEmpty) facts['version'] = version;
    final named = hl?.names == null ? null : Rules.name(hl!.names, facts);
    if (named != null) return named;
    final n = modName(folder);
    return n.toLowerCase() == folder.toLowerCase() ? n : '$n ($folder)';
  }

  /// Join arguments; null = no template for the game or the address fails the checks (J1).
  List<String>? build(GameDef? d, String host, int port,
          {String password = '', String mod = '', String player = '', List<String> checked = const [], String extra = '', int qport = 0}) =>
      _core(d, host, port, password, mod, player, checked, extra, true, qport: qport);

  /// Join by invite code (J2): the connect part of the OpenTTD template with the code in place of the address; null = not OpenTTD or a bad code.
  List<String>? buildInvite(GameDef? d, String invite) {
    final key = keyFor(d).$1;
    final c = _v(_g(key), 'connect');
    if (key != 'OpenTTD' || c == null || !validInviteCode(invite) || !c.any((t) => t.contains('<CONNECTADDRPORT>'))) return null;
    return [for (final t in c) t.replaceAll('<CONNECTADDRPORT>', invite)];
  }

  /// The dialog preview: a sample address and placeholders instead of secrets; arguments with a blank in quotes.
  String preview(GameDef? d, {List<String> checked = const [], String extra = '', String player = ''}) {
    final a = _core(d, '192.168.1.10', 27015, '<PASSWORD>', '<MOD>', player.trim().isEmpty ? '' : player, checked, extra, false);
    if (a == null) return '';
    return a.map((x) => x.contains(' ') ? '"$x"' : x).join(' ');
  }

  /// Only the ticked parameters (a plain start without a join).
  List<String> paramArgs(GameDef? d, List<String> checked) {
    if (keyFor(d).$1.isEmpty) return const [];
    final all = params(d);
    final scr = _screen(checked);
    final l = <String>[];
    for (final c in checked) {
      final p = all.where((x) => x.name == c).firstOrNull;
      if (p == null) continue;
      final v = [for (final x in p.values) _scr(x, scr)];
      if (v.any((x) => x.contains('<') || x.isEmpty)) continue;
      l.addAll(v);
    }
    return l;
  }

  (String, String, String) _screen(List<String> checked) {
    final m = checked.isEmpty ? null : screen?.call();
    return m == null ? ('<SCREENW>', '<SCREENH>', '<SCREENHZ>') : ('${m.$1}', '${m.$2}', '${m.$3}');
  }

  static String _scr(String t, (String, String, String) s) =>
      t.replaceAll('<SCREENW>', s.$1).replaceAll('<SCREENH>', s.$2).replaceAll('<SCREENHZ>', s.$3);

  /// Validated template mod arguments (`+set fs_game <mod>`, `+set game <mod>`, `-game <mod>`) for [d] and [mod].
  List<String> modArgs(GameDef? d, String mod, {bool validate = true}) {
    final (key, defMod) = keyFor(d);
    if (key.isEmpty || mod.isEmpty) return const [];
    final isDefMod = defMod.isNotEmpty && mod.toLowerCase() == defMod.toLowerCase();
    final okMod = (!validate || _isValidModArg(d, key, mod)) && (isDefMod || !isBaseFolder(d, mod));
    if (!okMod) return const [];
    final g = _g(key);
    final raw = _v(g, 'game');
    if (raw == null || raw.isEmpty) return const [];
    return [for (final x in raw) x.replaceAll('<GAMEDIR>', mod)];
  }

  List<String>? _core(GameDef? d, String host, int port, String pw, String mod, String player, List<String> chk, String extra, bool validate, {int qport = 0}) {
    final (key, defMod) = keyFor(d);
    if (key.isEmpty) return null;
    final g = _g(key);
    final connect = _v(g, 'connect');
    if (connect == null) return null;
    if (validate && (!safeJoinHost(host) || port < 1 || port > 65535)) return null;
    final scr = _screen(chk);
    final qp = qport > 0 ? qport : port;
    String fmtAddr(int p) => host.contains(':') && !host.startsWith('[') ? '[$host]:$p' : '$host:$p';
    final isDefMod = defMod.isNotEmpty && mod.toLowerCase() == defMod.toLowerCase();
    final okMod = mod.isNotEmpty && (!validate || _isValidModArg(d, key, mod)) && (isDefMod || !isBaseFolder(d, mod));
    final isUrlTpl = _s(g, 'type') == 'URL';
    final pwTpl = _v(g, 'password') ?? const <String>[];
    final scriptForm = connect.any((t) => t.contains('<PASSWORD>') && t.contains(' ')) ||
        pwTpl.any((t) => t.contains('<PASSWORD>') && t.contains(' '));
    final isStalkerConnect = connect.any((t) => t.contains('client(') && t.contains('<PASSWORD>'));
    final pwValid = plainPasswordRx.hasMatch(pw) ||
        (!isUrlTpl &&
            !scriptForm &&
            cmdSafePassword(pw) &&
            !pw.contains(';') &&
            (!isStalkerConnect || (!pw.contains('/') && !pw.contains(')'))));
    final okPw = pw.isNotEmpty && (!validate || pwValid);
    final safePw = okPw ? pw : (validate ? '' : pw);
    final okName = player.trim().isNotEmpty && (!validate || templatePlayerRx.hasMatch(player));
    final safePlayer = okName ? player : (validate ? 'Player' : player);
    final vars = <String, String>{
      '<CONNECTADDRPORT>': fmtAddr(port),
      '<QADDRPORT>': fmtAddr(qp),
      '<CONNECTIP>': host,
      '<CONNECTPORT>': '$port',
      '<QPORT>': '$qp',
      '<SERVERADDRPORT>': fmtAddr(port),
      '<GAMEDIR>': mod,
      '<PASSWORD>': safePw,
      '<PLAYERNAME2>': escapeDataString(safePlayer),
      '<PLAYERNAME>': safePlayer,
      '<SCREENW>': scr.$1,
      '<SCREENH>': scr.$2,
      '<SCREENHZ>': scr.$3,
    };
    String sub(String t) {
      var s = t;
      if (safePw.isEmpty) {
        s = s.replaceAll('?password=<PASSWORD>', '').replaceAll('/psw=<PASSWORD>', '');
      }
      return s.replaceAllMapped(_subTokenRx, (m) => vars[m[0]!] ?? m[0]!);
    }
    List<String> vec(List<String>? v) => v == null ? const [] : [for (final x in v) sub(x)];
    final gameV = okMod ? vec(_v(g, 'game')) : const <String>[];
    final nameV = okName ? vec(_v(g, 'name_')) : const <String>[];
    // GoldSrc too: the server reads the userinfo "password" (ReHLDS sv_main.cpp); `_pw` is the AMX Mod X admin login
    final pwV = okPw ? vec(pwTpl) : const <String>[];
    final all = params(d);
    final l = <String>[];
    if (_s(g, 'type') == 'URL') {
      l.add(vec(connect).join() + nameV.join() + pwV.join());
      for (final c in chk) {
        final p = all.where((x) => x.name == c).firstOrNull;
        if (p == null) continue;
        final v = vec(p.values);
        if (!v.any((x) => _placeholderRx.hasMatch(x) || x.isEmpty)) l.addAll(v);
      }
      l.addAll(extraArgs(extra));
    } else {
      for (final c in chk) {
        final p = all.where((x) => x.name == c).firstOrNull;
        if (p == null) continue;
        final v = vec(p.values);
        if (v.any((x) => _placeholderRx.hasMatch(x) || x.isEmpty)) continue;
        l.addAll(v);
      }
      l.addAll(extraArgs(extra));
      l.addAll(gameV);
      l.addAll(nameV);
      l.addAll(pwV);
      // an empty `<PASSWORD>` at the end of a connect part leaves no blank (Sauerbraten) and no empty argument (Odamex)
      l.addAll([for (final x in vec(connect)) if (x.trimRight().isNotEmpty) x.trimRight()]);
    }
    return l;
  }
}

/// The user's extra arguments: read as a command line (J10i), at most 20, each up to 100 characters without control
/// characters (J1).
List<String> extraArgs(String extra) => [
      for (final t in splitOptions(extra).take(20))
        if (t.isNotEmpty && t.length <= 100 && !t.runes.any(_isControl)) t
    ];

bool _isControl(int c) => c < 0x20 || (c >= 0x7F && c <= 0x9F);

/// URI escaping as RFC 3986 data: only A-Z a-z 0-9 - _ . ~ stay, the rest as %XX of its UTF-8 bytes.
String escapeDataString(String s) {
  final b = StringBuffer();
  for (final c in utf8.encode(s)) {
    final keep = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x5F || c == 0x2E || c == 0x7E;
    b.write(keep ? String.fromCharCode(c) : '%${c.toRadixString(16).toUpperCase().padLeft(2, '0')}');
  }
  return b.toString();
}
