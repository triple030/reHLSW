/// Own games of Add a game (08 G56 to G61): their join template, its block in games_user.yml (01 rule 46a), their client
/// file, and the game file that shares them (`NAME.rehlsw-game.yml`) with the checks of a stranger's file.
library;

import 'dart:convert';

import '../catalog/catalog.dart';
import '../catalog/emit.dart';
import '../catalog/fields.dart';
import '../catalog/game_def.dart';
import '../catalog/game_files.dart';
import '../catalog/yaml.dart';
import '../common/ip.dart' show isOwnNetwork;
import '../common/text.dart';
import '../masters/lists.dart' show lanByText, sourceHosts;
import 'library_manifests.dart';

/// G60: the join template of an own game.
class OwnTemplate {
  const OwnTemplate({required this.name, this.type = 'Parameter', this.file = '', this.connect = const [], this.password = const []});
  final String name, type, file;
  final List<String> connect, password;

  /// The template as the catalog's join-templates section holds it.
  Map<String, Object> toSection() => {
        'name': name,
        'type': type,
        if (file.isNotEmpty) 'file': file,
        'connect': connect,
        if (password.isNotEmpty) 'password': password,
      };
}

/// The template key of an own game.
String ownTemplateKey(String gameKey) => 'own_$gameKey';

/// The client of an own game (G61): one download, the program inside it; the fields of the shipped client files
/// (`exe` up to 3 folders down, `start-in: install`, an `inner` zip, 08 G33e, G34b).
class OwnClient {
  const OwnClient({required this.name, required this.exe, required this.url, this.sha256 = '', this.strip = 0, this.title = '', this.startInInstall = false, this.inner = ''});
  final String name, exe, url, sha256, title, inner;
  final int strip;
  final bool startInInstall;
}

const Set<String> templatePlaceholders = {'<CONNECTADDRPORT>', '<CONNECTIP>', '<CONNECTPORT>', '<PASSWORD>'};
const Set<String> gameArgPlaceholders = {'<ADDRPORT>', '<IP>', '<PORT>'};
final RegExp _literalRx = RegExp(r'^[A-Za-z0-9_.+\-=?:]*$');
final RegExp _exeNameRx = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._\-]{0,59}\.exe$', caseSensitive: false);
const int maxOwnArgs = 6;

/// G60: one argument of an own join: placeholders of [ph] with letters, digits and `_ . + - = ? :` around them, or such a
/// literal of at most 32 characters; no blank, quote, slash, backslash, `@`, `%`, no other `<...>`.
bool ownArgOk(String t, Set<String> ph) {
  if (t.isEmpty || t.length > 60) return false;
  var rest = t;
  var named = false;
  for (final p in ph) {
    if (rest.contains(p)) {
      named = true;
      rest = rest.replaceAll(p, '');
    }
  }
  if (!_literalRx.hasMatch(rest) || rest.length > 32) return false;
  return named || rest.isNotEmpty;
}

/// A name as it is shown: nothing the display cleaner would take out (control, format and direction characters, private
/// use, unassigned; 16 X10, X10a).
bool shownTextOk(String s) => TextSafe.clean(s, 4096) == s && !s.contains(String.fromCharCode(1));

/// G60: the checks of an own join template (a section map); null = usable, else the reason.
String? checkOwnTemplate(Object? t) {
  if (t is! Map) return 'The join template is not a block.';
  for (final k in t.keys) {
    if (!const {'name', 'type', 'file', 'connect', 'password'}.contains(k)) return 'The join template may not have "$k".';
  }
  final name = t['name'];
  if (name is! String || name.trim().isEmpty || name.length > 60 || !shownTextOk(name)) return 'The join template needs a name.';
  final type = t['type'] ?? 'Parameter';
  if (type != 'Parameter' && type != 'URL') return 'The join template type is Parameter or URL.';
  final file = t['file'];
  if (file != null && (file is! String || !_exeNameRx.hasMatch(file))) return 'The join template file is a program name (NAME.exe).';
  List<String>? list(Object? v) => v is List ? [for (final x in v) '$x'] : null;
  final c = list(t['connect']);
  if (c == null || c.isEmpty || c.length > maxOwnArgs || !c.every((x) => ownArgOk(x, templatePlaceholders))) {
    return 'The join arguments may hold only placeholders and short plain words.';
  }
  if (!c.any((x) => x.contains('<CONNECTADDRPORT>') || x.contains('<CONNECTIP>'))) return 'The join arguments must name the address.';
  if (t.containsKey('password')) {
    final p = list(t['password']);
    if (p == null || p.isEmpty || p.length > maxOwnArgs || !p.every((x) => ownArgOk(x, templatePlaceholders)) || !p.any((x) => x.contains('<PASSWORD>'))) {
      return 'The password arguments may hold only <PASSWORD> and short plain words.';
    }
  }
  return null;
}

/// G60: a game's own `join: args`; null = usable.
String? checkOwnJoinArgs(List<String> args) => args.length <= maxOwnArgs && args.every((a) => ownArgOk(a, gameArgPlaceholders))
    ? null
    : 'The join arguments may hold only placeholders and short plain words.';

String _item(String s) => RegExp(r'^[A-Za-z0-9_<>+\-]+$').hasMatch(s) ? s : "'${s.replaceAll("'", "''")}'";

/// The lines of an own template block at [indent] spaces.
String emitOwnTemplate(String key, OwnTemplate t, {int indent = 4}) {
  final p = ' ' * indent, q = ' ' * (indent + 2);
  final sb = StringBuffer('$p$key:\n')
    ..write('${q}name: ${yamlQuote(t.name)}\n')
    ..write('${q}type: ${t.type}\n');
  if (t.file.isNotEmpty) sb.write('${q}file: ${yamlQuote(t.file)}\n');
  sb.write('${q}connect: [${t.connect.map(_item).join(', ')}]\n');
  if (t.password.isNotEmpty) sb.write('${q}password: [${t.password.map(_item).join(', ')}]\n');
  return sb.toString();
}

bool _content(String l) => l.trim().isNotEmpty && !l.trimLeft().startsWith('#');

int _lastContent(List<String> lines, int upTo, int from) {
  for (var i = upTo < lines.length ? upTo : lines.length; i >= from; i--) {
    if (i >= 1 && _content(lines[i - 1])) return i;
  }
  return from;
}

String _joined(List<String> l) {
  var s = l.join('\n');
  while (s.endsWith('\n')) {
    s = s.substring(0, s.length - 1);
  }
  return '$s\n';
}

/// [lines] moved so that the first one starts at [to] spaces; the blocks inside keep their steps.
List<String> _shifted(List<String> lines, int to) {
  if (lines.isEmpty) return lines;
  var base = 0;
  while (base < lines.first.length && lines.first[base] == ' ') {
    base++;
  }
  final d = to - base;
  return [
    for (final x in lines)
      if (d >= 0)
        '${' ' * d}$x'
      else
        x.substring(x.length < -d ? x.length : -d),
  ];
}

/// 01 rule 46a: [fileText] with the block [key] under the path [path] (`join-templates`, `games`) added or replaced by
/// [block] (its lines at indent 2 x path length, moved to the indent the file already uses there); missing parents are
/// made at that indent too; every other line stays. Text or error.
({String? text, String? error}) upsertNestedBlock(String fileText, List<String> path, String key, String block) {
  final lines = fileText.replaceAll('\r\n', '\n').split('\n');
  final b = block.replaceAll('\r\n', '\n').split('\n')..removeWhere((x) => x.isEmpty);
  YNode root;
  try {
    root = fileText.trim().isEmpty ? YMap(1, 1) : Yaml.parse(lines.join('\n'), 'games_user.yml');
  } on YamlError catch (e) {
    return (text: null, error: 'games_user.yml has a problem (line ${e.line}, character ${e.col}: ${e.detail}). Fix it first.');
  }
  if (root is! YMap) return (text: null, error: 'games_user.yml is not a block of entries. Fix it first.');
  var cur = root;
  var from = 1, limit = lines.length;
  var step = 0;
  for (var depth = 0; depth < path.length; depth++) {
    final idx = cur.items.indexWhere((i) => i.key == path[depth]);
    if (idx < 0) {
      final at = depth == 0 ? limit : _lastContent(lines, limit, from);
      final add = <String>[
        if (depth == 0 && lines.isNotEmpty && lines.take(at).any(_content)) '',
        for (var j = depth; j < path.length; j++) '${' ' * (step + 2 * (j - depth))}${path[j]}:',
        ..._shifted(b, step + 2 * (path.length - depth)),
      ];
      final l = List.of(lines)..insertAll(depth == 0 ? _lastContent(lines, lines.length, 0) : at, add);
      return (text: _joined(l), error: null);
    }
    final e = cur.items[idx];
    final end = idx + 1 < cur.items.length ? cur.items[idx + 1].keyLine - 1 : limit;
    final v = e.value;
    if (v is YScalar && v.value.isEmpty) {
      final at = _lastContent(lines, end, e.keyLine);
      final own = e.keyCol - 1;
      final l = List.of(lines)
        ..insertAll(at, <String>[
          for (var j = depth + 1; j < path.length; j++) '${' ' * (own + 2 * (j - depth))}${path[j]}:',
          ..._shifted(b, own + 2 * (path.length - depth)),
        ]);
      return (text: _joined(l), error: null);
    }
    if (v is! YMap) return (text: null, error: 'games_user.yml: "${path[depth]}" is not a block. Fix it first.');
    cur = v;
    step = v.items.isEmpty ? e.keyCol + 1 : v.items.first.keyCol - 1;
    from = e.keyLine;
    limit = end;
  }
  final at = cur.items.indexWhere((i) => i.key == key);
  final l = List.of(lines);
  final shifted = _shifted(b, cur.items.isEmpty ? step : cur.items.first.keyCol - 1);
  if (at >= 0) {
    final first = cur.items[at].keyLine;
    final last = _lastContent(lines, at + 1 < cur.items.length ? cur.items[at + 1].keyLine - 1 : limit, first);
    l
      ..removeRange(first - 1, last)
      ..insertAll(first - 1, shifted);
  } else {
    l.insertAll(_lastContent(lines, limit, from), shifted);
  }
  return (text: _joined(l), error: null);
}

/// 01 rule 46a: [fileText] without the block [key] under [path]; null when it is not there.
String? removeNestedBlock(String fileText, List<String> path, String key) {
  final lines = fileText.replaceAll('\r\n', '\n').split('\n');
  YNode root;
  try {
    root = Yaml.parse(lines.join('\n'), 'games_user.yml');
  } on YamlError {
    return null;
  }
  if (root is! YMap) return null;
  var cur = root;
  var limit = lines.length;
  for (final seg in path) {
    final idx = cur.items.indexWhere((i) => i.key == seg);
    if (idx < 0 || cur.items[idx].value is! YMap) return null;
    limit = idx + 1 < cur.items.length ? cur.items[idx + 1].keyLine - 1 : limit;
    cur = cur.items[idx].value as YMap;
  }
  final at = cur.items.indexWhere((i) => i.key == key);
  if (at < 0) return null;
  final first = cur.items[at].keyLine;
  final last = _lastContent(lines, at + 1 < cur.items.length ? cur.items[at + 1].keyLine - 1 : limit, first);
  return _joined(List.of(lines)..removeRange(first - 1, last));
}

/// G61: the own client file of game [key].
String emitOwnManifest(String key, OwnClient c, {bool servers = false}) {
  final sb = StringBuffer('# Own client file of reHLSW, written by Add a game (game $key).\n')
    ..write('game: $key\n');
  if (c.title.isNotEmpty) sb.write('title: ${yamlQuote(c.title)}\n');
  sb
    ..write('name: ${yamlQuote(c.name)}\n')
    ..write('exe: ${yamlQuote(c.exe)}\n');
  if (c.startInInstall) sb.write('start-in: install\n');
  if (servers) sb.write('servers: yes\n');
  sb
    ..write('items:\n')
    ..write('  - name: ${yamlQuote(c.name)}\n')
    ..write('    url: ${yamlQuote(c.url)}\n');
  if (c.sha256.isNotEmpty) sb.write('    sha256: ${c.sha256}\n');
  sb.write('    required: yes\n');
  if (c.strip > 0) sb.write('    strip: ${c.strip}\n');
  if (c.inner.isNotEmpty) sb.write('    inner: ${yamlQuote(c.inner)}\n');
  return sb.toString();
}

/// The name of the own client file of a game.
String ownManifestName(String key) => 'own-$key.yml';

/// G61: checks an own client of game [key]; null = usable, else the reason ("A download from HOST needs its SHA-256.").
String? checkOwnClient(String key, OwnClient c) {
  if (c.name.trim().isEmpty || c.name.length > 80 || !shownTextOk(c.name)) return 'The download needs a name.';
  if (c.title.length > 90 || !shownTextOk(c.title)) return 'The title of the download holds hidden characters.';
  if (c.exe.isEmpty || c.exe.contains(r'\') || c.exe.contains('..')) return 'The program of the download is a file name ending .exe.';
  if (c.sha256.isNotEmpty && !RegExp(r'^[0-9a-f]{64}$').hasMatch(c.sha256)) return 'The SHA-256 has 64 hex digits.';
  if (c.strip < 0 || c.strip > 3) return 'Strip is 0 to 3.';
  final h = httpsHost(c.url);
  if (h == null) return 'The download address must start with https://.';
  try {
    final l = parseManifests(emitOwnManifest(key, c), ownManifestName(key), 'windows', own: true);
    if (l.isEmpty || l.first.client == null) return 'The download is not usable.';
  } on ManifestError catch (e) {
    return e.message;
  } on YamlError catch (e) {
    return e.detail;
  }
  return null;
}

/// An own client file read back (Edit game): the first item's fields; null when it is not one.
OwnClient? readOwnClient(String text) {
  try {
    final r = Yaml.parse(text, 'own');
    if (r is! YMap) return null;
    String s(YMap m, String k) => m.get(k) is YScalar ? (m.get(k)! as YScalar).value : '';
    final items = r.get('items');
    final it = items is YList ? items.items.whereType<YMap>().firstOrNull : null;
    if (it == null) return null;
    return OwnClient(
      name: s(r, 'name'),
      exe: s(r, 'exe'),
      url: s(it, 'url'),
      sha256: s(it, 'sha256'),
      strip: int.tryParse(s(it, 'strip')) ?? 0,
      title: s(r, 'title'),
      startInInstall: s(r, 'start-in') == 'install',
      inner: s(it, 'inner'),
    );
  } on YamlError {
    return null;
  }
}

// The game file (G58, G59).

const int maxShareBytes = 256 * 1024;
const Set<String> _shareTop = {'rehlsw-game', 'games', 'join-templates', 'client'};
const Set<String> _shareGame = {'title', 'keywords', 'query', 'masters', 'join', 'folders'};
const Set<String> _shareQuery = {'family', 'lan-ports', 'protocols', 'template'};
const Set<String> _shareJoin = {'args', 'template'};
const Set<String> _shareClient = {'name', 'title', 'exe', 'start-in', 'url', 'sha256', 'strip', 'inner'};

/// G58: the game file of an own game.
String emitShareFile(GameDef g, {OwnTemplate? template, OwnClient? client}) {
  final sb = StringBuffer('# reHLSW game file: drop it on the Games window of reHLSW to add ${g.name.replaceAll('\n', ' ')}.\n')
    ..write('rehlsw-game: 1\n')
    ..write('games:\n')
    ..write(emitGame(g));
  if (template != null) {
    sb
      ..write('join-templates:\n')
      ..write('  games:\n')
      ..write(emitOwnTemplate(ownTemplateKey(g.key), template));
  }
  if (client != null) {
    sb
      ..write('client:\n')
      ..write('  name: ${yamlQuote(client.name)}\n')
      ..write('  exe: ${yamlQuote(client.exe)}\n')
      ..write('  url: ${yamlQuote(client.url)}\n');
    if (client.sha256.isNotEmpty) sb.write('  sha256: ${client.sha256}\n');
    if (client.strip > 0) sb.write('  strip: ${client.strip}\n');
    if (client.title.isNotEmpty) sb.write('  title: ${yamlQuote(client.title)}\n');
    if (client.startInInstall) sb.write('  start-in: install\n');
    if (client.inner.isNotEmpty) sb.write('  inner: ${yamlQuote(client.inner)}\n');
  }
  return sb.toString();
}

/// What a game file holds (G59), checked; [error] set when it is refused.
class ShareRead {
  ShareRead.error(this.error)
      : game = null,
        template = null,
        client = null;
  ShareRead(this.game, this.template, this.client) : error = null;
  final GameDef? game;
  final OwnTemplate? template;
  final OwnClient? client;
  final String? error;
}

/// G59: reads a stranger's game file. [families]: the query families the program knows; [catalog]: the games now;
/// [isOwn]: a key of an own game (it may be replaced after a question). Nothing is written or fetched here.
ShareRead readShareFile(String text, String file, {required Set<String> families, required Catalog catalog, required bool Function(String key) isOwn}) {
  if (utf8.encode(text).length > maxShareBytes) return ShareRead.error('$file is larger than 256 KB.');
  YNode root;
  try {
    root = Yaml.parse(text, file);
  } on YamlError catch (e) {
    return ShareRead.error('$file line ${e.line}, character ${e.col}: ${e.detail}');
  }
  if (root is! YMap) return ShareRead.error('$file is not a reHLSW game file.');
  String at(int line, int col, String msg) => '$file line $line, character $col: $msg';
  for (final e in root.items) {
    if (!_shareTop.contains(e.key)) return ShareRead.error(at(e.keyLine, e.keyCol, '"${e.key}" is not allowed in a game file.'));
  }
  final mark = root.get('rehlsw-game');
  if (mark is! YScalar || mark.value != '1') return ShareRead.error('$file is not a reHLSW game file (rehlsw-game: 1).');
  final games = root.get('games');
  if (games is! YMap || games.items.length != 1) return ShareRead.error('$file must hold exactly one game.');
  final ge = games.items.single;
  final key = ge.key;
  if (!GameKeys.validNew(key) || GameKeys.norm(key) != key) {
    return ShareRead.error(at(ge.keyLine, ge.keyCol, '"$key" is not a usable game key (a to z, 0 to 9, _, at most 16, no old key).'));
  }
  final gv = ge.value;
  if (gv is! YMap) return ShareRead.error(at(ge.keyLine, ge.keyCol, 'The game is not a block.'));
  for (final f in gv.items) {
    final ok = _shareGame.contains(f.key);
    if (!ok) return ShareRead.error(at(f.keyLine, f.keyCol, '"${f.key}" is not allowed in a game file.'));
    final v = f.value;
    final sub = f.key == 'query' ? _shareQuery : f.key == 'join' ? _shareJoin : null;
    if (sub != null) {
      if (v is! YMap) return ShareRead.error(at(f.keyLine, f.keyCol, '"${f.key}" must be a block.'));
      for (final s in v.items) {
        if (!sub.contains(s.key)) return ShareRead.error(at(s.keyLine, s.keyCol, '"${s.key}" is not allowed in a game file.'));
      }
    }
  }
  final jt = root.get('join-templates');
  Map<String, Object?>? tmap;
  if (jt != null) {
    if (jt is! YMap || jt.items.length != 1 || jt.items.single.key != 'games') return ShareRead.error('$file: join-templates may hold only games.');
    final tg = jt.items.single.value;
    if (tg is! YMap || tg.items.length != 1 || tg.items.single.key != ownTemplateKey(key)) {
      return ShareRead.error('$file: join-templates may hold only ${ownTemplateKey(key)}.');
    }
  }
  // the catalog's own reader with its field checks, on the game and its template only (line numbers kept)
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final keep = <int>{};
  for (final e in root.items.where((e) => e.key == 'games' || e.key == 'join-templates')) {
    final i = root.items.indexOf(e);
    final end = i + 1 < root.items.length ? root.items[i + 1].keyLine - 1 : lines.length;
    for (var l = e.keyLine; l <= end; l++) {
      keep.add(l);
    }
  }
  final only = [for (var i = 0; i < lines.length; i++) keep.contains(i + 1) ? lines[i] : ''].join('\n');
  final entries = <Map<String, Object?>>[];
  final problems = <FileProblem>[];
  final state = FileReadState();
  readGameText(file, only, entries, problems, state, <String>{});
  if (problems.isNotEmpty) return ShareRead.error('${problems.first}');
  if (entries.length != 1) return ShareRead.error('$file must hold exactly one game.');
  final g = Catalog.fromEntry(null, entries.single);
  if (g.key != key) return ShareRead.error('$file: the game key is not usable.');
  final existing = catalog.byKey(key);
  if (existing != null && !isOwn(key)) return ShareRead.error('"$key" is already a game of reHLSW.');
  final named = catalog.byName(g.name);
  if (named != null && named.key != key) return ShareRead.error('A game with this name already exists: ${g.name}.');
  if (g.name.trim().length < 2 || g.name.length > 60) return ShareRead.error('$file: the title is 2 to 60 characters.');
  // External game names are shown in the list of games and prompts, so reject hidden control characters
  if (!shownTextOk(g.name)) return ShareRead.error('$file: the title holds hidden characters.');
  if (!families.contains(g.family)) return ShareRead.error('$file: "${g.family}" is no query family of reHLSW.');
  if (g.family == 'tpl' && g.query == null) return ShareRead.error('$file: an own query needs its template.');
  // 16 X90: the lists of a stranger's file come from hosts outside the own network, each one named (G59 "Lists from:")
  for (final h in listSourceHosts(g)) {
    final hl = h.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    if (hl == 'localhost' || hl.endsWith('.localhost') || isOwnNetwork(hl) || lanByText(hl) == true) {
      return ShareRead.error('$file: a list from $h (this computer or the own network) is not allowed in a game file.');
    }
  }
  final ja = checkOwnJoinArgs(g.joinArgs);
  if (ja != null) return ShareRead.error('$file: $ja');
  OwnTemplate? template;
  if (jt != null) {
    final sec = state.sections['join-templates'];
    final gamesSec = sec is Map ? sec['games'] : null;
    final t = gamesSec is Map ? gamesSec[ownTemplateKey(key)] : null;
    tmap = t is Map ? {for (final e in t.entries) '${e.key}': e.value} : null;
    final why = checkOwnTemplate(tmap);
    if (why != null) return ShareRead.error('$file: $why');
    if (g.templateKey != ownTemplateKey(key)) return ShareRead.error('$file: the game must use its join template ${ownTemplateKey(key)}.');
    // a game without a template of its own gets the one named like it (07 J2): a stranger's template never takes that
    // name (its arguments would have joined the user's other game)
    final tn = _plain('${tmap!['name']}');
    for (final d in catalog.games) {
      if (d.key != key && _plain(d.name) == tn) return ShareRead.error('$file: the join template is named like another game (${d.name}).');
    }
    List<String> l(Object? v) => v is List ? [for (final x in v) '$x'] : const [];
    template = OwnTemplate(
      name: tmap['name'] as String,
      type: (tmap['type'] ?? 'Parameter') as String,
      file: (tmap['file'] ?? '') as String,
      connect: l(tmap['connect']),
      password: l(tmap['password']),
    );
  } else if (g.templateKey.isNotEmpty) {
    return ShareRead.error('$file: the join template ${g.templateKey} is not in the file.');
  }
  OwnClient? client;
  final cl = root.get('client');
  if (cl != null) {
    if (cl is! YMap) return ShareRead.error('$file: client must be a block.');
    for (final e in cl.items) {
      if (!_shareClient.contains(e.key) || e.value is! YScalar) return ShareRead.error(at(e.keyLine, e.keyCol, '"${e.key}" is not allowed in the client of a game file.'));
    }
    String s(String k) => (cl.get(k) as YScalar?)?.value ?? '';
    final strip = s('strip').isEmpty ? 0 : int.tryParse(s('strip'));
    if (strip == null) return ShareRead.error('$file: strip is 0 to 3.');
    final si = s('start-in');
    if (si.isNotEmpty && si != 'install') return ShareRead.error('$file: start-in is install.');
    client = OwnClient(
      name: s('name'),
      exe: s('exe'),
      url: s('url'),
      sha256: s('sha256').toLowerCase(),
      strip: strip,
      title: s('title'),
      startInInstall: si == 'install',
      inner: s('inner'),
    );
    final why = checkOwnClient(key, client);
    if (why != null) return ShareRead.error('$file: $why');
  }
  return ShareRead(g, template, client);
}

String _plain(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// Master kinds whose text names lists of the catalog, never a host.
const Set<String> _namedKinds = {'valve', 'steam', 'gs1', 'gsm', 'gs2', 'pws', 'won2', 'dpmaster', 'w3d', 'crymp', 'ddnet', 'ut2k4', '333', 'tpl'};

/// Every host the list sources of a game name themselves (not the catalog's lists): of each kind with an address, and the
/// own query template's list address.
List<String> listSourceHosts(GameDef g) {
  final out = <String>[];
  for (final part in g.onlineSource.split(';')) {
    final c = part.indexOf(':');
    final kind = (c < 0 ? part : part.substring(0, c)).trim();
    if (c < 0 || _namedKinds.contains(kind)) continue;
    final rest = part.substring(c + 1);
    out.addAll(sourceHosts(rest));
    final u = Uri.tryParse(rest.trim());
    if (u != null && u.host.isNotEmpty) out.add(u.host);
    if (RegExp(r'(^|[^A-Za-z0-9.\-])localhost([^A-Za-z0-9.\-]|$)', caseSensitive: false).hasMatch(rest)) out.add('localhost');
    for (final m in RegExp(r'\[([0-9A-Fa-f:.%]+)\]').allMatches(rest)) {
      out.add(m.group(1)!);
    }
    final firstTok = rest.trim().split(RegExp(r'[/:,\s]')).first;
    if (firstTok.isNotEmpty && !firstTok.contains('.') && (isOwnNetwork(firstTok) || lanByText(firstTok) == true)) {
      out.add(firstTok);
    }
  }
  final u = Uri.tryParse(g.query?.masterUrl ?? '');
  if (u != null && u.host.isNotEmpty) out.add(u.host);
  return out;
}

/// The hosts a game's lists come from (G59 "Lists from:"): master hosts, Steam, GameSpy, a template's list address.
List<String> listHostsOf(GameDef g) {
  final out = <String>{};
  for (final part in g.onlineSource.split(';')) {
    final c = part.indexOf(':');
    final kind = c < 0 ? part : part.substring(0, c);
    final rest = c < 0 ? '' : part.substring(c + 1);
    if (kind.isEmpty) continue;
    if (kind == 'valve') {
      out.add('Steam');
    } else if (kind == 'gs1' || kind == 'gsm') {
      out.add('GameSpy');
    } else if (const {'dp', 'qwm', 'q2m', 'd3m'}.contains(kind) && rest.isNotEmpty) {
      for (final e in rest.split(',').take(8)) {
        out.add(e.split('/').first);
      }
    } else if (kind != 'tpl') {
      // the hosts of any other kind with an address; a kind of the catalog's own lists by its name
      final hosts = _namedKinds.contains(kind) ? const <String>[] : sourceHosts(rest);
      hosts.isEmpty ? out.add(kind) : out.addAll(hosts.take(8));
    }
  }
  final u = g.query?.masterUrl ?? '';
  if (u.isNotEmpty) out.add(Uri.tryParse(u)?.host ?? u);
  return out.take(8).toList();
}
