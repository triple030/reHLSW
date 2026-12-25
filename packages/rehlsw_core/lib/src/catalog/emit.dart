/// Writing a game as the block of games_user.yml (01-game-catalog user-games).
library;

import 'game_def.dart';
import 'master_entries.dart';
import 'yaml.dart';

bool _plainOk(String s) {
  if (s.isEmpty || s != s.trim()) return false;
  const lead = "-?:,[]{}#&*!|>'\"%@`";
  if (lead.contains(s[0]) &&
      !(s[0] == '-' && s.length > 1 && s[1] != ' ') &&
      !(s[0] == '?' && s.length > 1 && s[1] != ' ') &&
      !(s[0] == ':' && s.length > 1 && s[1] != ' ')) {
    return false;
  }
  if (s.contains(': ') || s.endsWith(':') || s.contains(' #') || s.codeUnits.any((c) => c < 0x20) ||
      s.startsWith('- ') || s == '-') {
    return false;
  }
  // The reader opens a quote after "[", "," or "- " (spaces between allowed): such a text is quoted.
  var tokenStart = false;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (tokenStart && (c == '"' || c == "'")) return false;
    if (c == ' ') continue;
    tokenStart = c == '[' || c == ',' || (c == '-' && (i + 1 >= s.length || s[i + 1] == ' '));
  }
  return true;
}

/// A text as YAML: plain when safe, else single quotes, else double quotes with escapes.
String yamlQuote(String s) {
  if (_plainOk(s)) return s;
  if (s.codeUnits.every((c) => c >= 0x20)) return "'${s.replaceAll("'", "''")}'";
  return '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n').replaceAll('\t', r'\t')}"';
}

String _k(String s) => _plainOk(s) && !s.contains(',') && s[0] != '[' ? s : yamlQuote(s);

String _sq(String s) => s.codeUnits.every((c) => c >= 0x20) ? "'${s.replaceAll("'", "''")}'" : yamlQuote(s);

String _ranges(List<int> l) {
  final parts = <String>[];
  for (var i = 0; i < l.length;) {
    var j = i;
    while (j + 1 < l.length && l[j + 1] == l[j] + 1) {
      j++;
    }
    if (j - i >= 2) {
      parts.add('${l[i]}-${l[j]}');
    } else {
      for (var x = i; x <= j; x++) {
        parts.add('${l[x]}');
      }
    }
    i = j + 1;
  }
  return parts.join(', ');
}

String? _flow(List<Object?> l) {
  if (l.isEmpty) return '[]';
  final parts = <String>[];
  for (final i in l) {
    if (i is Map || i is List) return null;
    final v = _scalar(i);
    var t = v;
    if (!_plainOk(v) || v.contains(RegExp(r'[,\[\]{}]'))) t = _sq(v);
    if (t.contains('\n')) return null;
    parts.add(t);
  }
  final line = '[${parts.join(', ')}]';
  return line.length <= 100 ? line : null;
}

String _scalar(Object? v) => v == true ? 'yes' : v == false ? 'no' : '${v ?? ''}';

void _emit(StringBuffer sb, Object? n, int ind) {
  final pad = ' ' * ind;
  if (n is Map) {
    for (final e in n.entries) {
      final k = '${e.key}', v = e.value;
      if (v is! Map && v is! List) {
        sb.write('$pad${_k(k)}: ${yamlQuote(_scalar(v))}\n');
      } else if (v is List && _flow(v) != null) {
        sb.write('$pad${_k(k)}: ${_flow(v)}\n');
      } else {
        sb.write('$pad${_k(k)}:\n');
        _emit(sb, v, ind + 2);
      }
    }
  } else if (n is List) {
    for (final i in n) {
      if (i is! Map && i is! List) {
        sb.write('$pad- ${yamlQuote(_scalar(i))}\n');
      } else {
        final sub = StringBuffer();
        _emit(sub, i, ind + 2);
        sb.write('$pad- ${sub.toString().substring(ind + 2)}');
      }
    }
  }
}

void _emitList(StringBuffer sb, int ind, String key, Iterable<String> items) {
  sb.write('${' ' * ind}${_k(key)}:\n');
  for (final i in items) {
    sb.write('${' ' * (ind + 2)}- ${yamlQuote(i)}\n');
  }
}

void _emitSource(StringBuffer sb, String src) {
  final c = src.indexOf(':');
  final kind = c < 0 ? src : src.substring(0, c);
  final rest = c < 0 ? '' : src.substring(c + 1);
  if ((kind == 'dp' || kind == 'qwm' || kind == 'q2m' || kind == 'd3m') && rest.isNotEmpty) {
    sb.write('    masters:\n');
    _emitList(sb, 6, kind, rest.split(',').map(masterShow));
  } else if (kind == 'gs1' && rest.contains(':')) {
    final p = rest.split(':');
    sb.write('    masters:\n      gamespy:\n        ${_k(p[0])}: ${yamlQuote(p[1])}\n');
  } else if (kind == 'gsm') {
    sb.write('    masters:\n      gamespy:\n');
    for (final p in rest.split(';')) {
      final kv = p.split(':');
      sb.write('        ${_k(kv[0])}: ${yamlQuote(kv.length > 1 ? kv[1] : '')}\n');
    }
  } else {
    sb.write('    masters: ${yamlQuote(src)}\n');
  }
}

/// One game as the lines of a block under "games:".
String emitGame(GameDef g) {
  final sb = StringBuffer();
  void line(int ind, String k, String v) => sb.write('${' ' * ind}${_k(k)}: ${yamlQuote(v)}\n');
  sb.write('  ${_k(g.key)}:\n');
  line(4, 'title', g.name);
  if (g.icon != null && g.icon!.isNotEmpty) line(4, 'icon', g.icon!);
  if (g.titles.isNotEmpty) {
    if (g.titles.any((t) => t.contains(',') || t != t.trim())) {
      _emitList(sb, 4, 'keywords', g.titles);
    } else {
      line(4, 'keywords', g.titles.join(', '));
    }
  }
  sb.write('    query:\n');
  line(6, 'family', g.family);
  if (g.lanPorts.isNotEmpty) line(6, 'lan-ports', _ranges(g.lanPorts));
  if (g.minProto != 0 || g.maxProto != 255) line(6, 'protocols', '${g.minProto}-${g.maxProto}');
  final t = g.query;
  if (t != null) {
    sb.write('      template:\n');
    line(8, 'transport', t.transport);
    line(8, 'request', t.request);
    if (t.header.isNotEmpty) line(8, 'header', t.header);
    line(8, 'format', t.format);
    line(8, 'delim', t.delim);
    if (t.masterUrl.isNotEmpty) line(8, 'master-url', t.masterUrl);
    if (t.masterPath.isNotEmpty) line(8, 'master-path', t.masterPath);
    if (t.portOffset != 0) line(8, 'port-offset', '${t.portOffset}');
    if (t.fields.isNotEmpty) {
      sb.write('        fields:\n');
      t.fields.forEach((k, v) => line(10, k, v));
    }
  }
  if (g.onlineSource.isNotEmpty) _emitSource(sb, g.onlineSource);
  if (g.joinArgs.isNotEmpty ||
      g.templateKey.isNotEmpty ||
      g.passwordMode.isNotEmpty ||
      g.steamRun ||
      g.antiCheat ||
      g.connectPort.isNotEmpty) {
    sb.write('    join:\n');
    if (g.joinArgs.isNotEmpty) {
      if (g.joinArgs.any((a) => a.isEmpty || a.contains(' '))) {
        _emitList(sb, 6, 'args', g.joinArgs);
      } else {
        line(6, 'args', g.joinArgs.join(' '));
      }
    }
    if (g.templateKey.isNotEmpty) line(6, 'template', g.templateKey);
    if (g.passwordMode.isNotEmpty) line(6, 'password-mode', g.passwordMode);
    if (g.steamRun) line(6, 'steam-run', 'yes');
    if (g.antiCheat) line(6, 'anti-cheat', 'yes');
    if (g.connectPort.isNotEmpty) line(6, 'connect-port', g.connectPort);
  }
  if (g.folders != null && g.folders!.isNotEmpty) line(4, 'folders', g.folders!.join(', '));
  if (g.priority != 0 || g.strict || g.match != null) {
    sb.write('    identify:\n');
    if (g.priority != 0) line(6, 'priority', '${g.priority}');
    if (g.strict) line(6, 'strict', 'yes');
    if (g.match != null) {
      sb.write('      match:\n');
      _emit(sb, g.match, 8);
    }
  }
  if (g.names != null) {
    sb.write('    names:\n');
    _emit(sb, g.names, 6);
  }
  for (final (name, d) in [('modes', g.modes), ('versions', g.versions), ('builds', g.builds), ('launchers', g.launchers)]) {
    if (d != null && d.isNotEmpty) {
      sb.write('    $name:\n');
      d.forEach((k, v) => line(6, k, v));
    }
  }
  return sb.toString();
}

bool _content(String l) => l.trim().isNotEmpty && !l.trimLeft().startsWith('#');

/// Where a game's block is in games_user.yml: first and last content line (1 based), the end of games:, its line; or an error.
({int first, int last, int gamesEnd, int gamesLine, String? error}) _locate(String key, List<String> lines) {
  YNode root;
  try {
    root = Yaml.parse(lines.join('\n'), 'games_user.yml');
  } on YamlError catch (e) {
    return (
      first: 0,
      last: 0,
      gamesEnd: 0,
      gamesLine: 0,
      error: 'games_user.yml has a problem (line ${e.line}, character ${e.col}: ${e.detail}). Fix it first.'
    );
  }
  if (root is! YMap) return (first: 0, last: 0, gamesEnd: 0, gamesLine: 0, error: null);
  final idx = root.items.indexWhere((i) => i.key == 'games');
  if (idx < 0) return (first: 0, last: 0, gamesEnd: 0, gamesLine: 0, error: null);
  final gamesLine = root.items[idx].keyLine;
  final limit = idx + 1 < root.items.length ? root.items[idx + 1].keyLine - 1 : lines.length;
  int lastContent(int upTo, int from) {
    for (var i = upTo < lines.length ? upTo : lines.length; i >= from; i--) {
      if (i >= 1 && _content(lines[i - 1])) return i;
    }
    return from;
  }

  final gamesEnd = lastContent(limit, gamesLine);
  final gm = root.items[idx].value;
  if (gm is! YMap) return (first: 0, last: 0, gamesEnd: gamesEnd, gamesLine: gamesLine, error: null);
  final at = gm.items.indexWhere((i) => i.key == key);
  if (at < 0) return (first: 0, last: 0, gamesEnd: gamesEnd, gamesLine: gamesLine, error: null);
  final first = gm.items[at].keyLine;
  final last = lastContent(at + 1 < gm.items.length ? gm.items[at + 1].keyLine - 1 : limit, first);
  return (first: first, last: last, gamesEnd: gamesEnd, gamesLine: gamesLine, error: null);
}

String _joinLines(List<String> l) {
  var s = l.join('\n');
  while (s.endsWith('\n')) {
    s = s.substring(0, s.length - 1);
  }
  return '$s\n';
}

/// games_user.yml with the game's block added or replaced; every other line stays (rule 45). Returns the text or an error.
({String? text, String? error}) upsertGameText(String fileText, GameDef g) {
  final lines = fileText.replaceAll('\r\n', '\n').split('\n');
  final loc = _locate(g.key, lines);
  if (loc.error != null) return (text: null, error: loc.error);
  var block = emitGame(g);
  while (block.endsWith('\n')) {
    block = block.substring(0, block.length - 1);
  }
  final b = block.split('\n');
  final l = List.of(lines);
  if (loc.first > 0) {
    l.removeRange(loc.first - 1, loc.last);
    l.insertAll(loc.first - 1, b);
  } else if (loc.gamesLine > 0) {
    l.insertAll(loc.gamesEnd, b);
    if (loc.gamesEnd > loc.gamesLine) l.insert(loc.gamesEnd, '');
  } else {
    if (l.isNotEmpty && l.last.trim().isNotEmpty) l.add('');
    l.add('games:');
    l.addAll(b);
  }
  return (text: _joinLines(l), error: null);
}

/// games_user.yml without the game's block (rule 46); null when the game is not in the file.
String? removeGameText(String fileText, String key) {
  final lines = fileText.replaceAll('\r\n', '\n').split('\n');
  final loc = _locate(key, lines);
  if (loc.error != null || loc.first == 0) return null;
  final l = List.of(lines)..removeRange(loc.first - 1, loc.last);
  final f = loc.first;
  if (f - 1 < l.length && f - 2 >= 0 && l[f - 2].trim().isEmpty && l[f - 1].trim().isEmpty) l.removeAt(f - 1);
  return _joinLines(l);
}
