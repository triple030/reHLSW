/// Reading one game file into entries (the form the catalog builder merges) and problems (01-game-catalog validation).
library;

import 'fields.dart';
import 'yaml.dart';

/// One problem of a game file: file, line, character (1 based, 0 = whole file) and a short text; [source] is the line of
/// the place (at most [maxSource] characters from [sourceFrom], 0 based) for the red mark of the window (11b).
class FileProblem {
  const FileProblem(this.file, this.line, this.col, this.detail, [this.source = '', this.sourceFrom = 0]);
  final String file;
  final int line, col;
  final String detail;
  final String source;
  final int sourceFrom;

  static const int maxSource = 200;

  /// A problem at [line] and [col] of [lineText]: a long line is kept as a window around the character.
  factory FileProblem.at(String file, int line, int col, String detail, String lineText) {
    var s = lineText;
    while (s.endsWith('\r')) {
      s = s.substring(0, s.length - 1);
    }
    var from = 0;
    if (s.length > maxSource) {
      from = (col - 60).clamp(0, s.length - maxSource);
      s = s.substring(from, from + maxSource);
    }
    return FileProblem(file, line, col, detail, s, from);
  }

  /// The character at the place, named when it is not visible (old `YamlException.Offender`).
  String get offender {
    if (line <= 0 || col <= 0) return '';
    final i = col - 1 - sourceFrom;
    if (i == source.length) return 'end of line';
    if (i < 0 || i > source.length) return '';
    final c = source.codeUnitAt(i);
    if (c == 9) return 'TAB';
    if (c == 32) return 'space';
    if (c == 0xA0) return 'no-break space';
    if (c == 0x200B) return 'zero-width space';
    if (c < 32 || (c >= 0x7F && c <= 0x9F)) return 'control character U+${c.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    return '"${String.fromCharCode(c)}"';
  }

  @override
  String toString() => '$file${line > 0 ? ' line $line, character $col' : ''}: $detail';
}

/// Sections every file may carry: they merge key by key over all files.
const List<String> sectionNames = ['join-templates', 'rcon', 'addons', 'icons', 'launchers'];

const Set<String> _gameFields = {
  'title', 'icon', 'keywords', 'keywords+', 'query', 'masters', 'join', 'folders', 'folders+', 'identify',
  'names', 'modes', 'versions', 'versions+', 'builds', 'builds+', 'launchers', 'hidden', 'steam', 'steam-exe', 'download',
  'fetch', 'heading-style', 'config', 'redist',
};

final RegExp _fileNameRx = RegExp(r'^[A-Za-z0-9_-]{1,60}\.yml$');
const int maxIndexFiles = 400;

/// What one read of a file gives besides its game entries.
class FileReadState {
  /// Default master lists (shipped files only): name to entries host/port.
  Map<String, List<String>>? masterLists;

  /// The user's master slots of the last file that has a masters section.
  Map<String, List<String>>? userMasters;
  bool hasUserMasters = false;

  /// Merged data sections.
  final Map<String, Object?> sections = {};
}

bool isDefaultFile(String f) => f.replaceAll(r'\', '/').startsWith('games/');

/// Names listed in an index.yml (files: list): plain .yml names, never index.yml, at most 400, duplicates once.
List<String> indexNames(String text, String where, List<FileProblem>? problems) {
  final l = <String>[];
  try {
    final root = Yaml.parse(text, where);
    if (root is YMap) {
      final fl = root.get('files');
      if (fl is YList) {
        List<String>? ls;
        for (final x in fl.items.whereType<YScalar>()) {
          if (!_fileNameRx.hasMatch(x.value) || x.value.toLowerCase() == 'index.yml') {
            ls ??= text.split('\n');
            problems?.add(FileProblem.at(where, x.line, x.col,
                '"${x.value}" is not a usable file name (letters, digits, _ and -, ending .yml).',
                x.line >= 1 && x.line <= ls.length ? ls[x.line - 1] : ''));
            continue;
          }
          if (l.length >= maxIndexFiles) break;
          if (!l.any((e) => e.toLowerCase() == x.value.toLowerCase())) l.add(x.value);
        }
      }
    }
  } on YamlError catch (e) {
    problems?.add(FileProblem.at(where, e.line, e.col, e.detail, e.sourceLine));
  }
  return l;
}

/// Reads one file.
/// [known]: keys that exist (a change without a title needs one); new keys of default files are added.
/// [defaultFile]: the file is a shipped one (its masters section is ignored, its master-lists are read).
void readGameText(String file, String text, List<Map<String, Object?>> entries, List<FileProblem> problems,
    FileReadState state, Set<String> known) {
  YNode root;
  try {
    root = Yaml.parse(text, file);
  } on YamlError catch (e) {
    problems.add(FileProblem.at(file, e.line, e.col, e.detail, e.sourceLine));
    return;
  }
  final lines = text.split('\n');
  if (root is! YMap) {
    problems.add(FileProblem.at(file, 1, 1, 'The file must be a list of "key: value" entries at the top level (games: ...).',
        lines.first));
    return;
  }
  final shipped = isDefaultFile(file);
  FileProblem prob(int line, int col, String msg) {
    var src = line >= 1 && line <= lines.length ? lines[line - 1] : '';
    while (src.endsWith('\r')) {
      src = src.substring(0, src.length - 1);
    }
    var c = col;
    final q = RegExp(r'^"([^"]{1,40})" ').firstMatch(msg);
    if (q != null && src.isNotEmpty) {
      final from = col - 1 < 0 ? 0 : col - 1;
      final i = from <= src.length ? src.indexOf(q.group(1)!, from) : -1;
      if (i >= 0) c = i + 1;
    }
    return FileProblem.at(file, line, c, msg, src);
  }

  FileProblem probN(YNode n, String msg) => prob(n.line, n.col, msg);
  for (final top in root.items) {
    final key = top.key, val = top.value;
    if (key == 'version') continue;
    if (key == 'master-lists') {
      if (val is YMap && shipped) {
        final d = <String, List<String>>{};
        for (final it in val.items) {
          d[it.key] = listOf(it.value).map(toSlash).toList();
        }
        state.masterLists = d;
      }
      continue;
    }
    if (key == 'masters') {
      if (!shipped) {
        final um = <String, List<String>>{};
        if (val is YMap) {
          for (final it in val.items) {
            um[slotNorm(it.key)] = listOf(it.value);
          }
        } else if (!(val is YScalar && val.value.isEmpty)) {
          problems.add(probN(val, '"masters:" must be a block of "slot:" lists (won2, dpmaster, gamespy ...).'));
        }
        state.userMasters = um;
        state.hasUserMasters = true;
      }
      continue;
    }
    if (sectionNames.contains(key)) {
      _addSection(state.sections, key, val);
      continue;
    }
    if (key != 'games') {
      problems.add(probN(val,
          'Unknown top level entry "$key" (expected: games, master-lists, masters, ${sectionNames.join(', ')}, version).'));
      continue;
    }
    if (val is YScalar && val.value.isEmpty) continue;
    if (val is! YMap) {
      problems.add(probN(val, '"games:" must contain one block per game.'));
      continue;
    }
    for (final g in val.items) {
      var node = _translate(g.key, g.value, (l, c, m) => problems.add(prob(l, c, m)));
      final nk = GameKeys.norm(g.key).toLowerCase();
      if (node != null && shipped) {
        known.add(nk);
      } else if (node != null && !node.containsKey('name') && !known.contains(nk) && !node.containsKey('hidden')) {
        problems.add(prob(g.keyLine, g.keyCol,
            '"${g.key}" is not a game of games/, so it needs a "title:" to be added as a new game.'));
        node = null;
      }
      if (node != null) {
        node['_file'] = file;
        entries.add(node);
      }
    }
  }
}

/// A user slot with an old key (game:id_q3, gamekey:gs_mohaa) under today's key.
String slotNorm(String slot) {
  for (final p in const ['game:', 'gamekey:']) {
    if (slot.toLowerCase().startsWith(p)) return p + GameKeys.norm(slot.substring(p.length));
  }
  return slot;
}

List<String> listOf(YNode n) => switch (n) {
      YList l => l.items.whereType<YScalar>().map((x) => x.value).toList(),
      YScalar s => s.value.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList(),
      _ => <String>[],
    };

String _text(YNode n) => n is YScalar ? n.value : '';

final RegExp _slashRx = RegExp(r'^([A-Za-z0-9][A-Za-z0-9.\-]*):(\d{1,5})');

/// host:port/arg to host/port/arg (the argument may hold spaces).
String toSlash(String e) => e.trim().replaceFirstMapped(_slashRx, (m) => '${m.group(1)}/${m.group(2)}');

final RegExp _downloadRx =
    RegExp(r'^https://[A-Za-z0-9][A-Za-z0-9.\-]{0,100}(/[A-Za-z0-9._~%/\-+?=&#]{0,200})?$');
final RegExp _qpRx = RegExp(r'^[+-]?\d{1,5}$');

typedef _Warn = void Function(int line, int col, String msg);

bool _yes(String s) => s == 'yes' || s == 'true' || s == 'on' || s == '1';

/// Parses a 32-bit signed integer with optional surrounding whitespace and sign.
int? _int(String s) {
  final t = s.trim();
  if (!RegExp(r'^[+-]?\d+$').hasMatch(t)) return null;
  final v = int.tryParse(t);
  if (v == null || v > 2147483647 || v < -2147483648) return null;
  return v;
}

Map<String, Object?>? _translate(String key, YNode n, _Warn warn) {
  void w(YNode at, String msg) => warn(at.line, at.col, msg);
  if (n is! YMap) {
    w(n, '"$key" must be a block with the fields of the game (title, query ...).');
    return null;
  }
  final o = <String, Object?>{'key': GameKeys.norm(key)};
  for (final it in n.items) {
    final k = it.key, v = it.value;
    if (!_gameFields.contains(k)) {
      final known = _gameFields.where((x) => !x.endsWith('+')).toList()..sort();
      warn(it.keyLine, it.keyCol, 'Unknown field "$k" in game "$key" (known: ${known.join(', ')}).');
      continue;
    }
    switch (k) {
      case 'title':
        o['name'] = _text(v);
      case 'icon':
        o['icon'] = _text(v);
      case 'heading-style':
        if (HeadingNames.valid(_text(v))) {
          o['heading-style'] = _text(v);
        } else {
          w(v, '"heading-style:" must be caps-colon, caps, plain or plain-colon.');
        }
      case 'download':
        if (!_text(v).contains('\n') && _downloadRx.hasMatch(_text(v))) {
          o['download'] = _text(v);
        } else {
          w(v, '"download:" must be a web address that starts with https:// (the page where the client of the game can be downloaded).');
        }
      case 'fetch':
        if (FetchSpec.isValid(_text(v))) {
          o['fetch'] = _text(v);
        } else {
          w(v, '"fetch:" must look like github:OWNER/REPO/FILE (the Windows archive of the newest release).');
        }
      case 'config':
        final cfs = listOf(v);
        if (cfs.isNotEmpty && cfs.length <= 4 && cfs.every(GameConfigProgram.valid)) {
          o['config'] = cfs;
        } else {
          w(v, '"config:" is up to 4 program files below the game folder, for example: nwconfig.exe, System\\Setup.exe.');
        }
      case 'redist':
        final known = _redist;
        if (known == null) {
          // the web version ships no runtimes: the line means nothing there and is no mistake
          break;
        }
        final rds = listOf(v);
        if (rds.isNotEmpty && rds.length <= 6 && rds.every(known.contains)) {
          o['redist'] = rds;
        } else {
          w(v, '"redist:" names what the game needs: ${known.join(', ')}.');
        }
      case 'steam':
        final sid = _int(_text(v));
        if (sid != null && sid > 0) {
          o['steam'] = sid;
        } else {
          w(v, '"steam:" must be the number of the Steam app (for example 440).');
        }
      case 'steam-exe':
        final se = _text(v).trim();
        if (GameConfigProgram.valid(se)) {
          o['steamExe'] = se;
        } else {
          w(v, '"steam-exe:" must be a program file below the Steam game folder, for example: CoDMP.exe.');
        }
      case 'hidden':
        o['hidden'] = _yes(_text(v));
      case 'keywords' || 'keywords+':
        o[k == 'keywords' ? 'titles' : 'titles+'] = listOf(v);
      case 'folders' || 'folders+':
        o[k] = listOf(v);
      case 'query':
        o['_query'] = true;
        if (v is! YMap) {
          w(v, '"query:" must be a block (family, lan-ports ...).');
          break;
        }
        _query(v, o, warn);
      case 'masters':
        final src = _source(v, warn);
        if (src != null) o[src.$2 ? 'source+' : 'source'] = src.$1;
      case 'join':
        if (v is! YMap) {
          w(v, '"join:" must be a block (args, template).');
          break;
        }
        for (final j in v.items) {
          switch (j.key) {
            case 'args':
              final jv = j.value;
              o['join'] = jv is YList
                  ? jv.items.whereType<YScalar>().map((x) => x.value).toList()
                  : _text(jv).split(' ').where((x) => x.isNotEmpty).toList();
            case 'template':
              o['template'] = _text(j.value);
            case 'password-mode':
              final pm = _text(j.value).trim();
              if (PasswordModes.valid(pm)) {
                o['passwordMode'] = pm;
              } else {
                w(j.value, '"password-mode:" must be one of: ${PasswordModes.names.join(', ')}.');
              }
            case 'steam-run':
              o['steamRun'] = _yes(_text(j.value));
            case 'anti-cheat':
              o['antiCheat'] = _yes(_text(j.value));
            case 'connect-port':
              final cp = _text(j.value).trim();
              if (ConnectPorts.valid(cp)) {
                o['connectPort'] = cp;
              } else {
                w(j.value, '"connect-port:" must be game or query.');
              }
            default:
              warn(j.keyLine, j.keyCol, 'Unknown field "${j.key}" in "join" (known: args, template, password-mode, steam-run, anti-cheat, connect-port).');
          }
        }
      case 'identify':
        if (v is! YMap) {
          w(v, '"identify:" must be a block (priority, strict, match).');
          break;
        }
        for (final i in v.items) {
          switch (i.key) {
            case 'priority':
              final pri = _int(_text(i.value));
              if (pri != null) {
                o['priority'] = pri;
              } else {
                w(i.value, '"priority" must be a whole number.');
              }
            case 'strict':
              o['strict'] = _yes(_text(i.value));
            case 'match':
              o['match'] = toJsonRules(i.value, null);
            default:
              warn(i.keyLine, i.keyCol, 'Unknown field "${i.key}" in "identify" (known: priority, strict, match).');
          }
        }
      case 'names':
        o['names'] = toJsonRules(v, null);
      case 'modes' || 'versions' || 'versions+' || 'builds' || 'builds+' || 'launchers':
        if (v is YMap) {
          o[k] = {for (final e in v.items) e.key: _text(e.value)};
        } else {
          w(v, '"$k:" must be a block of "number: name" lines.');
        }
    }
  }
  return o;
}

/// Known redistributable keys (set by the catalog builder from data/redist/redist.yml); null: the file is not shipped.
List<String>? _redist = const [];
set redistKeysForChecks(List<String>? keys) => _redist = keys;
List<String>? get redistKeysForChecks => _redist;

void _query(YMap q, Map<String, Object?> o, _Warn warn) {
  void w(YNode at, String msg) => warn(at.line, at.col, msg);
  for (final it in q.items) {
    final qk = it.key, qv = it.value;
    switch (qk) {
      case 'family':
        o['family'] = _text(qv);
      case 'probe':
        o['probe'] = _text(qv);
      case 'query-ports':
        final qps = _text(qv).split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
        final ok = qps.isNotEmpty &&
            qps.length <= 4 &&
            qps.every((x) {
              if (!_qpRx.hasMatch(x)) return false;
              final n = _int(x);
              return n != null && n.abs() > 0 && n.abs() <= 65535;
            });
        if (ok) {
          o['queryPorts'] = qps;
        } else {
          w(qv, '"query-ports" is up to 4 ports or offsets, for example: +1, 27016.');
        }
      case 'lan-ports' || 'lan-ports+':
        final ports = _ports(qv, warn);
        if (ports != null) o[qk == 'lan-ports' ? 'lanPorts' : 'lanPorts+'] = ports;
      case 'template':
        if (qv is YMap) {
          final to = <String, Object?>{};
          for (final t in qv.items) {
            switch (t.key) {
              case 'transport' || 'request' || 'header' || 'format' || 'delim':
                to[t.key] = _text(t.value);
              case 'master-url':
                to['masterUrl'] = _text(t.value);
              case 'master-path':
                to['masterPath'] = _text(t.value);
              case 'port-offset':
                final po = _int(_text(t.value));
                if (po != null) {
                  to['portOffset'] = po;
                } else {
                  w(t.value, '"port-offset" must be a whole number.');
                }
              case 'fields' when t.value is YMap:
                to['fields'] = {for (final f in (t.value as YMap).items) f.key: _text(f.value)};
              default:
                warn(t.keyLine, t.keyCol,
                    'Unknown field "${t.key}" in "template" (known: transport, request, header, format, delim, master-url, master-path, port-offset, fields).');
            }
          }
          o['tpl'] = to;
        } else {
          w(qv, '"template:" must be a block (transport, request, ...).');
        }
      case 'protocols':
        final t = _text(qv);
        final dash = t.indexOf('-');
        final lo = dash >= 0 ? _int(t.substring(0, dash)) : null;
        final hi = dash >= 0 ? _int(t.substring(dash + 1)) : null;
        if (lo != null && hi != null) {
          o['protoMin'] = lo;
          o['protoMax'] = hi;
        } else {
          w(qv, '"protocols" is two numbers with a dash, for example 47-48.');
        }
      default:
        warn(it.keyLine, it.keyCol,
            'Unknown field "$qk" in "query" (known: family, probe, lan-ports, query-ports, protocols, template).');
    }
  }
}

/// Ports one `lan-ports` field may list, overlaps counted: the LAN search asks each port of a game (about 5 ms each),
/// so a foreign file of many ranges would hold it for minutes. One full range (1999 ports) still fits.
const int _maxLanPorts = 2048;

List<int>? _ports(YNode n, _Warn warn) {
  final res = <int>{};
  var listed = 0;
  for (final part in listOf(n)) {
    final p = part.trim();
    final dash = p.indexOf('-');
    final a = dash >= 0 ? _int(p.substring(0, dash)) : null;
    final b = dash >= 0 ? _int(p.substring(dash + 1)) : null;
    final int lo, hi;
    if (a != null && b != null && a > 0 && a < 65536 && b >= a && b < 65536 && b - a < 2000) {
      (lo, hi) = (a, b);
    } else if (_int(p) case final one? when one > 0 && one < 65536) {
      (lo, hi) = (one, one);
    } else {
      warn(n.line, n.col, '"$p" is not a port. Write ports like: 27015, 27016 or a range 27015-27030.');
      return null;
    }
    listed += hi - lo + 1;
    if (listed > _maxLanPorts) {
      warn(n.line, n.col, '"lan-ports" is up to $_maxLanPorts ports.');
      return null;
    }
    for (var x = lo; x <= hi; x++) {
      res.add(x);
    }
  }
  return res.toList();
}

(String, bool)? _source(YNode v, _Warn warn) {
  void w(YNode at, String msg) => warn(at.line, at.col, msg);
  if (v is YScalar) return (v.value, false);
  if (v is! YMap) {
    w(v, '"masters:" is a text (valve:appid=440, won2 ...) or a block (dp, qwm, q2m, d3m, gamespy).');
    return null;
  }
  if (v.items.length != 1) {
    w(v, '"masters:" takes exactly one of: dp, qwm, q2m, d3m, gamespy.');
    return null;
  }
  final k = v.items[0].key, lv = v.items[0].value;
  final append = k.endsWith('+');
  var kind = k;
  while (kind.endsWith('+')) {
    kind = kind.substring(0, kind.length - 1);
  }
  switch (kind) {
    case 'dp' || 'qwm' || 'q2m' || 'd3m':
      return ('$kind:${listOf(lv).map(toSlash).join(',')}', append);
    case 'gamespy':
      if (lv is! YMap || lv.items.isEmpty) {
        w(lv, '"gamespy:" needs lines of "game name: key".');
        return null;
      }
      final pairs = lv.items.map((x) => '${x.key}:${_text(x.value)}').toList();
      return (pairs.length == 1 ? 'gs1:${pairs[0]}' : 'gsm:${pairs.join(';')}', false);
    default:
      w(lv, 'Unknown kind of masters "$k" (known: dp, qwm, q2m, d3m, gamespy).');
      return null;
  }
}

/// A rules block as JSON: map, list, text; the values of Min/Max fields become numbers.
Object? toJsonRules(YNode n, String? key) => switch (n) {
      YMap m => {for (final i in m.items) i.key: toJsonRules(i.value, i.key)},
      YList l => [for (final i in l.items) toJsonRules(i, key)],
      YScalar s => key != null && (key.endsWith('Min') || key.endsWith('Max')) && _int(s.value) != null
          ? _int(s.value)
          : s.value,
    };

/// Data sections: an unquoted whole number (up to 9 digits) is a number, true/false a boolean, all else text.
Object? toJsonTyped(YNode n) => switch (n) {
      YMap m => {for (final i in m.items) i.key: toJsonTyped(i.value)},
      YList l => [for (final i in l.items) toJsonTyped(i)],
      YScalar s when !s.quoted && (s.value == 'true' || s.value == 'false') => s.value == 'true',
      YScalar s when !s.quoted && RegExp(r'^-?\d{1,9}$').hasMatch(s.value) => int.parse(s.value),
      YScalar s => s.value,
    };

void _addSection(Map<String, Object?> to, String name, YNode val) {
  final j = toJsonTyped(val);
  final have = to[name];
  if (j is Map<String, Object?> && have is Map<String, Object?>) {
    mergeSections(have, j);
  } else {
    to[name] = j;
  }
}

/// Maps merge key by key (the later wins); under "lists" parameter lists append and the same name replaces.
void mergeSections(Map<String, Object?> into, Map<String, Object?> from, {bool inLists = false}) {
  for (final kv in from.entries.toList()) {
    final fv = kv.value, iv = into[kv.key];
    if (fv is Map<String, Object?> && iv is Map<String, Object?>) {
      mergeSections(iv, fv, inLists: kv.key == 'lists');
    } else if (inLists && fv is List && iv is List && fv.every(_named) && iv.every(_named)) {
      for (final n in fv) {
        final name = '${(n as Map)['name']}';
        final at = iv.indexWhere((x) => '${(x as Map)['name']}' == name);
        if (at >= 0) {
          iv[at] = n;
        } else {
          iv.add(n);
        }
      }
    } else {
      into[kv.key] = fv;
    }
  }
}

bool _named(Object? x) => x is Map && x['name'] != null && x['name'] is! Map && x['name'] is! List;
