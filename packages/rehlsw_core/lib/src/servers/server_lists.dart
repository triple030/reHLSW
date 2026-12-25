/// Addresses typed by the user, named lists, import and export, history (05-server-lists L16 to L22).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/catalog.dart';
import '../common/json_bounded.dart';
import '../common/md5.dart';
import '../common/text.dart';
import '../join/join_templates.dart';
import 'old_lists.dart';

// Address input (L16 to L18).

final RegExp _hostRx = RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.\-]{0,98}[A-Za-z0-9])?$');

/// "host" or "host:port" (default 27015); null when invalid.
(String, int)? parseAddress(String? text) {
  final t = (text ?? '').trim();
  if (t.isEmpty || t.length > 120) return null;
  var port = 27015;
  var host = t;
  final i = t.lastIndexOf(':');
  if (i >= 0) {
    host = t.substring(0, i);
    final p = tryInt(t.substring(i + 1));
    if (p == null || p < 1 || p > 65535) return null;
    port = p;
  }
  return _hostRx.hasMatch(host) && !_numberNoAddress(host) ? (host, port) : null;
}

final RegExp _digitsDots = RegExp(r'^[0-9.]+$');
final RegExp _v4 = RegExp(r'^(?:(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])$');

/// L16a: digits and dots that are no full IPv4 address (`12`, `192.168.1`): the system would read another address.
bool _numberNoAddress(String host) => _digitsDots.hasMatch(host) && !_v4.hasMatch(host);

/// L16a: a piece without a port is a host when it is an IPv4 address, `localhost` or a name with a dot; a bare name
/// (a machine of the LAN) only when it is the whole text of its line ([alone]). Words of a sentence are no hosts.
bool _hostWithoutPort(String host, {required bool alone}) =>
    _hostRx.hasMatch(host) && !_numberNoAddress(host) && (alone || host.contains('.') || host.toLowerCase() == 'localhost');

/// "host:port:queryport" or "host[:port]" (query port 0).
(String, int, int)? parseAddressQ(String? text) {
  final t = (text ?? '').trim();
  final parts = t.split(':');
  if (parts.length == 3) {
    final q = tryInt(parts[2]);
    final a = parseAddress('${parts[0]}:${parts[1]}');
    if (q != null && q >= 1 && q <= 65535 && a != null) return (a.$1, a.$2, q);
  }
  final a = parseAddress(t);
  return a == null ? null : (a.$1, a.$2, 0);
}

final RegExp _sep = RegExp('[\n\r\t ,;]');
final RegExp _lineEnd = RegExp('[\n\r]');
final RegExp _scheme = RegExp(r'^[A-Za-z]+://');

const int maxConnectTextChars = 256 * 1024;

String _capConnectText(String? text) {
  if (text == null || text.isEmpty) return '';
  return text.length > maxConnectTextChars ? text.substring(0, maxConnectTextChars) : text;
}

/// The pieces of typed or pasted text (500 at most), each with whether it is the whole text of its line (L16a).
List<(String, bool)> _pieces(String? text) {
  final capped = _capConnectText(text);
  final out = <(String, bool)>[];
  for (final line in capped.split(_lineEnd)) {
    final ps = line.split(_sep).where((x) => x.isNotEmpty).toList();
    for (final p in ps) {
      if (out.length >= 500) return out;
      out.add((p, ps.length == 1));
    }
  }
  return out;
}
final RegExp _steamConnect = RegExp(r'^steam://connect/([^/]+)(?:/([^/\s]+))?', caseSensitive: false);

String _token(String raw) {
  // L17a: a Steam join link gives its address (a password behind it is no part of the address)
  final sc = _steamConnect.firstMatch(raw.trim());
  if (sc != null) return sc.group(1)!;
  var t = raw.trim().replaceFirst(_scheme, '');
  while (t.endsWith('/')) {
    t = t.substring(0, t.length - 1);
  }
  return t;
}

/// Parses pasted text including console connect strings (`connect 1.2.3.4:27015; password secret`) and `steam://connect/ip:port/pw`.
({List<(String, int, int)> valid, List<String> bad, String password}) parseConnectText(String? text) {
  final capped = _capConnectText(text);
  final valid = <(String, int, int)>[];
  final bad = <String>[];
  final seen = <String>{};
  var password = '';
  for (final line in capped.split(_lineEnd)) {
    final ps = line.split(_sep).where((x) => x.isNotEmpty).toList();
    final alone = ps.length == 1;
    for (var i = 0; i < ps.length; i++) {
      final raw = ps[i];
      final low = raw.toLowerCase();
      // Console paste: `connect ip:port` or `password xxx`
      if (low == 'connect' && i + 1 < ps.length && parseAddressQ(_token(ps[i + 1])) != null) {
        continue;
      }
      if ((low == 'password' || low == '+password' || low == 'sv_password') && i + 1 < ps.length) {
        final pw = ps[i + 1].replaceAll('"', '').trim();
        if (password.isEmpty && pw.isNotEmpty && pw.length <= 64) password = pw;
        i++;
        continue;
      }
      final sc = _steamConnect.firstMatch(raw.trim());
      if (sc != null && sc.group(2) != null && password.isEmpty) {
        password = sc.group(2)!;
      }
      final t = _token(raw);
      // L16a: a word of a sentence is no host
      final a = t.contains(':') || _hostWithoutPort(t, alone: alone) ? parseAddressQ(t) : null;
      if (a != null) {
        if (seen.add('${a.$1}:${a.$2}'.toLowerCase())) valid.add(a);
      } else {
        bad.add(raw.length > 40 ? '${raw.substring(0, 40)}..' : raw);
      }
      if (valid.length + bad.length >= 500) break;
    }
    if (valid.length + bad.length >= 500) break;
  }
  return (valid: valid, bad: bad, password: password);
}

/// Addresses out of pasted text: the valid ones once (ignoring case), the bad pieces cut to 40 + "..".
(List<(String, int, int)>, List<String>) parseAddresses(String? text) {
  final r = parseConnectText(text);
  return (r.valid, r.bad);
}

/// Hosts written without a port (their port is looked for, L18).
List<String> noPortHosts(String? text) {
  final capped = _capConnectText(text);
  final res = <String>[];
  for (final (raw, alone) in _pieces(capped)) {
    final t = _token(raw);
    if (t.isNotEmpty && !t.contains(':') && _hostWithoutPort(t, alone: alone) && !res.contains(t)) res.add(t);
  }
  return res;
}

/// The ports tried for a host without one, in order (1.8 s each); 27015 when none answers.
const List<int> noPortCandidates = [27015, 25565, 19132, 27960, 28960];

/// [text] with [host], written without a port, given [port] at every place it stands alone (L18).
String withPort(String text, String host, int port) =>
    text.replaceAll(RegExp(r'(?<![\w.\-])' + RegExp.escape(host) + r'(?![\w.\-:])'), '$host:$port');

// Named lists (L19).

class ListEntry {
  ListEntry({this.key = '', this.game = '', required this.host, required this.port, this.qport = 0, this.title = ''});
  String key, game, host;
  int port, qport;
  String title;
  ListEntry copy() => ListEntry(key: key, game: game, host: host, port: port, qport: qport, title: title);
  Map<String, Object?> toJson() => {'Key': key, 'Game': game, 'Host': host, 'Port': port, 'QPort': qport, 'Title': title};
}

/// The server id: MD5 of "lst:" + lower case host + ":" + port, as a GUID.
String serverId(String host, int port) => guidText(md5(utf8.encode('lst:${host.toLowerCase()}:$port')));

const int maxLists = 50, maxListEntries = 5000, maxListName = 40, maxListFile = 2000000;

class NamedLists {
  NamedLists() : _lists = {'Favorites': []};
  String current = 'Favorites';
  final Map<String, List<ListEntry>> _lists;

  /// Called after every change (the program saves favorites.json).
  void Function()? changed;

  /// Called when a change was refused for want of room ([maxListEntries], [maxListFile]); nothing changed then.
  void Function()? refused;

  // The size of favorites.json: its text is ASCII, one byte a character. Counted a few bytes too high, never too low.

  /// The braces, the version and the longest "Current", so that any list can be chosen in a full file.
  static const int _frameBytes = 400;
  static int _entryBytes(ListEntry e) => netJson(e.toJson(), 3).length + 9;
  static int _listBytes(String name, Iterable<ListEntry> items) => items.fold(_q(name).length + 17, (n, e) => n + _entryBytes(e));

  int? _bytes;
  int get _size => _bytes ??= _lists.entries.fold<int>(_frameBytes, (n, kv) => n + _listBytes(kv.key, kv.value));

  /// Whether [more] bytes still fit into a favorites.json that is read back; a change that needs none always does.
  bool _fits(int more) => more <= 0 || _size + more <= maxListFile;

  bool _room(int more) {
    if (_fits(more)) return true;
    refused?.call();
    return false;
  }

  void _done([int? bytes]) {
    _bytes = bytes;
    changed?.call();
  }

  static List<ListEntry> _once(Iterable<ListEntry> items) {
    final have = <String>{};
    return [for (final e in items) if (have.add(serverId(e.host, e.port))) e];
  }

  String? _real(String name) {
    for (final k in _lists.keys) {
      if (k.toLowerCase() == name.toLowerCase()) return k;
    }
    return null;
  }

  List<String> get names => _lists.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  List<ListEntry> entries(String name) => _lists[_real(name)] ?? [];

  static String cleanName(String n) {
    final s = String.fromCharCodes(n.runes.where((c) => !(c < 0x20 || (c >= 0x7F && c <= 0x9F)) && c != 0x2F && c != 0x5C)).trim();
    return s.length > maxListName ? s.substring(0, maxListName) : s;
  }

  /// [name] with [suffix] behind it, the name cut so that both fit into [maxListName].
  static String nameWith(String name, String suffix) {
    final n = cleanName(name);
    var end = maxListName - suffix.length;
    if (n.length <= end) return '$n$suffix';
    // never half of a surrogate pair
    if ((n.codeUnitAt(end) & 0xFC00) == 0xDC00) end--;
    return '${n.substring(0, end)}$suffix';
  }

  bool create(String name) => createWith(name, const []);

  /// A new list of [items] (duplicates by address ignored, at most [maxListEntries]); false when the name is empty or
  /// taken or there is no room: no list is made then.
  bool createWith(String name, Iterable<ListEntry> items) {
    name = cleanName(name);
    if (name.isEmpty || _lists.length >= maxLists || _real(name) != null) return false;
    final l = _once(items).take(maxListEntries).toList();
    final more = _listBytes(name, l);
    if (!_room(more)) return false;
    final bytes = _size + more;
    _lists[name] = l;
    _done(bytes);
    return true;
  }

  bool rename(String from, String to) {
    to = cleanName(to);
    final f = _real(from);
    final t = _real(to);
    if (to.isEmpty || f == null || (t != null && t.toLowerCase() != f.toLowerCase())) return false;
    if (!_room(_q(to).length - _q(f).length)) return false;
    final l = _lists.remove(f)!;
    _lists[to] = l;
    if (current.toLowerCase() == f.toLowerCase()) current = to;
    _done();
    return true;
  }

  bool delete(String name) {
    final r = _real(name);
    if (_lists.length <= 1 || r == null) return false;
    _lists.remove(r);
    if (_real(current) == null) {
      final ks = _lists.keys.toList()..sort();
      current = ks.first;
    }
    _done();
    return true;
  }

  void use(String name) {
    final r = _real(name);
    if (r != null) {
      current = r;
      _done(_bytes);
    }
  }

  /// Adds servers (duplicates by address ignored); how many were new. None is added when the file has no room for all.
  int add(String list, Iterable<ListEntry> items) {
    final r = _real(list) ?? cleanName(list);
    final known = _lists[r];
    final l = known ?? <ListEntry>[];
    final have = {for (final e in l) serverId(e.host, e.port)};
    final fresh = <ListEntry>[];
    for (final e in items) {
      if (l.length + fresh.length >= maxListEntries) break;
      if (have.add(serverId(e.host, e.port))) fresh.add(e);
    }
    final more = fresh.fold<int>(known == null ? _listBytes(r, const []) : 0, (n, e) => n + _entryBytes(e));
    if (!_room(more)) return 0;
    final bytes = _size + more;
    _lists[r] = l..addAll(fresh);
    _bytes = bytes;
    if (fresh.isNotEmpty) _done(bytes);
    return fresh.length;
  }

  /// The list holds [items] in their order (duplicates by address ignored); false when there is no such list or no room
  /// for all of them: the list stays as it is then.
  bool replace(String list, Iterable<ListEntry> items) {
    final r = _real(list);
    if (r == null) return false;
    final next = _once(items);
    if (next.length > maxListEntries) {
      refused?.call();
      return false;
    }
    if (!_room(_listBytes(r, next) - _listBytes(r, _lists[r]!))) return false;
    _lists[r] = next;
    _done();
    return true;
  }

  /// Gives the entry [e] of a list the [game] and [title] its server told; false when the file has no room for them.
  bool fill(ListEntry e, {required String game, required String title}) {
    final more = _q(game).length - _q(e.game).length + _q(title).length - _q(e.title).length;
    if (!_fits(more)) return false;
    final bytes = _size + more;
    e
      ..game = game
      ..title = title;
    _bytes = bytes;
    return true;
  }

  int remove(String list, Iterable<String> ids) {
    final set = ids.toSet();
    final l = entries(list);
    final before = l.length;
    l.removeWhere((e) => set.contains(serverId(e.host, e.port)));
    if (l.length != before) _done();
    return before - l.length;
  }

  Set<String> _ids(String list) => {for (final e in entries(list)) serverId(e.host, e.port)};

  /// The active list is safe: empty, or another list holds the same servers.
  bool currentIsSaved() {
    final cur = _ids(current);
    if (cur.isEmpty) return true;
    for (final n in _lists.keys) {
      if (n.toLowerCase() == current.toLowerCase()) continue;
      final o = _ids(n);
      if (o.length == cur.length && o.containsAll(cur)) return true;
    }
    return false;
  }

  bool saveCurrentAs(String name) => createWith(name, [for (final e in entries(current)) e.copy()]);

  /// The active list gets the servers of another list in its order; how many it has now (-1 = no such list or no room).
  int replaceCurrentWith(String source) {
    final s = _real(source);
    if (s == null || s.toLowerCase() == current.toLowerCase()) return -1;
    return replace(current, [for (final e in _lists[s]!) e.copy()]) ? entries(current).length : -1;
  }

  /// "NAME copy", then "NAME copy 2" ... (D4).
  String duplicateName(String name) {
    final base = cleanName('$name copy');
    if (_real(base) == null) return base;
    for (var i = 2; i < 1000; i++) {
      final n = cleanName('$name copy $i');
      if (_real(n) == null) return n;
    }
    return '';
  }

  /// Duplicate (D4): a copy of a list under "NAME copy"; the new name or null.
  String? duplicate(String name) {
    final src = _real(name);
    if (src == null) return null;
    final n = duplicateName(src);
    return n.isNotEmpty && createWith(n, [for (final e in _lists[src]!) e.copy()]) ? n : null;
  }

  static const int schemaVersion = 1;

  /// favorites.json: { "schemaVersion": 1, "Current", "Lists": { NAME: [ entries ] } }.
  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'Current': current,
        'Lists': {for (final kv in _lists.entries) kv.key: [for (final e in kv.value) e.toJson()]},
      };

  /// Whether favorites.json text is empty or of the form [fromText] reads (L27a: a broken one is kept as .bad).
  static bool readable(String? text) {
    if (text == null || text.trim().isEmpty) return true;
    final j = boundedJson(text, maxChars: maxListFile * 2, maxDepth: 8);
    return j is Map && j['Lists'] is Map;
  }

  /// favorites.json read back; a broken file reads as the default.
  static NamedLists fromText(String? text) {
    final s = NamedLists();
    final j = text == null ? null : boundedJson(text, maxChars: maxListFile * 2, maxDepth: 8);
    if (j is Map && j['Lists'] is Map) {
      s._lists.clear();
      (j['Lists'] as Map).forEach((k, v) {
        if (k is! String || s._lists.length >= maxLists || cleanName(k).isEmpty) return;
        s._lists[cleanName(k)] = [
          if (v is List)
            for (final e in v.take(maxListEntries))
              if (_entryOf(e, stored: true) case final x?) x
        ];
      });
      if (s._lists.isEmpty) s._lists['Favorites'] = [];
      final c = j['Current'] is String ? s._real(j['Current'] as String) : null;
      s.current = c ?? s._lists.keys.first;
    }
    return s;
  }
}

/// A text cell of the .csv export: one line, no `;`, and never a spreadsheet formula
/// (a server name like `=HYPERLINK(...)` gets a leading apostrophe before `= + - @` or tab).
String _csvCell(String s) {
  final t = s.replaceAll(';', ',').replaceAll('\r\n', ' ').replaceAll('\r', ' ').replaceAll('\n', ' ');
  return t.isNotEmpty && '=+-@\t'.contains(t[0]) ? "'$t" : t;
}

/// The text of a .csv cell as written: the apostrophe of [_csvCell] before a formula sign goes.
String _uncell(String s) => s.length > 1 && s[0] == "'" && '=+-@\t'.contains(s[1]) ? s.substring(1) : s;

ListEntry? _entryOf(Object? e, {bool stored = false}) {
  if (e is! Map) return null;
  String str(String k) => e[k] is String ? e[k] as String : '';
  int num(String k) => e[k] is int ? e[k] as int : 0;
  final host = str('Host').trim(), game = str('Game'), title = str('Title');
  final port = num('Port');
  if (parseAddress('$host:$port') == null) return null;
  // an import leaves an entry with an over long text out (L20); the user's own favorites.json keeps it, cleaned and cut as an
  // import cleans (a long game text of a server would drop the user's entry at the next start; a
  // title would keep its direction marks)
  if (!stored && (game.length > 80 || title.length > 200)) return null;
  return _bounded(ListEntry(key: str('Key'), game: game, host: host, port: port, qport: num('QPort'), title: title));
}

// Import and export (L20, L21).

/// Pretty-printed JSON text: two spaces indent, CRLF, with quotes and non-ASCII escaped as \uXXXX.
String netJson(Object? v, [int depth = 0]) {
  final ind = '  ' * (depth + 1), end = '  ' * depth;
  if (v is Map) {
    if (v.isEmpty) return '{}';
    return '{\r\n${v.entries.map((e) => '$ind${_q(e.key as String)}: ${netJson(e.value, depth + 1)}').join(',\r\n')}\r\n$end}';
  }
  if (v is List) {
    if (v.isEmpty) return '[]';
    return '[\r\n${v.map((e) => '$ind${netJson(e, depth + 1)}').join(',\r\n')}\r\n$end]';
  }
  if (v is String) return _q(v);
  return '$v';
}

String _q(String s) {
  final sb = StringBuffer('"');
  for (final c in s.codeUnits) {
    switch (c) {
      case 0x5C:
        sb.write(r'\\');
      case 0x0A:
        sb.write(r'\n');
      case 0x0D:
        sb.write(r'\r');
      case 0x09:
        sb.write(r'\t');
      case 0x08:
        sb.write(r'\b');
      case 0x0C:
        sb.write(r'\f');
      default:
        if (c < 0x20 || c > 0x7E || '"<>&\'+`'.codeUnits.contains(c)) {
          sb.write('\\u${c.toRadixString(16).toUpperCase().padLeft(4, '0')}');
        } else {
          sb.writeCharCode(c);
        }
    }
  }
  sb.write('"');
  return sb.toString();
}

/// An exported file (UTF-8 without byte order mark) and the entries the shared list format had to leave out.
(String, int) exportList(String list, List<ListEntry> l, String ext, Catalog c) {
  switch (ext.toLowerCase()) {
    case '.json':
      return (netJson({'Current': list, 'Lists': {list: [for (final e in l) e.toJson()]}}), 0);
    case '.sslf':
      return _sslf(list, l, c);
    case '.csv':
      // L20: line breaks in a title become blanks, the entry stays one line
      return (
        l.map((e) => '${e.host}:${e.port};${_csvCell(e.game)};${_csvCell(e.title)}\n').join(),
        0
      );
    default:
      return (l.map((e) => '${e.host}:${e.port}\n').join(), 0);
  }
}

String _sq(String t) => t.replaceAll('"', "'").replaceAll('\r', ' ').replaceAll('\n', ' ').trim();

(String, int) _sslf(String name, List<ListEntry> l, Catalog c) {
  final jt = JoinTemplates(c);
  final sb = StringBuffer('SSLF - Shared Server List Format - Version 1.01\r\n\r\n// Created by reHLSW\r\n\r\n');
  sb.write('Name="${_sq(name)}"\r\n\r\n');
  var skipped = 0;
  for (final e in l) {
    final key = e.key.isNotEmpty ? e.key : jt.rawKey(c.byName(e.game));
    if (key.isEmpty || key.contains(' ')) {
      skipped++;
      continue;
    }
    sb.write('Server=$key ${e.host}:${e.port}${e.qport > 0 && e.qport != e.port ? ':${e.qport}' : ''} "" "${_sq(e.title)}"\r\n');
  }
  return (sb.toString(), skipped);
}

List<String> _tokens(String t) {
  final r = <String>[];
  var i = 0;
  while (i < t.length) {
    if (t[i] == ' ' || t[i] == '\t') {
      i++;
      continue;
    }
    if (t[i] == '"') {
      var e = t.indexOf('"', i + 1);
      if (e < 0) e = t.length;
      r.add(t.substring(i + 1, e));
      i = e + 1;
    } else {
      var e = i;
      while (e < t.length && t[e] != ' ' && t[e] != '\t') {
        e++;
      }
      r.add(t.substring(i, e));
      i = e;
    }
  }
  return r;
}

class ImportResult {
  const ImportResult(this.items, this.skipped, this.error);
  final List<ListEntry> items;
  final int skipped;
  final String? error;
}

/// Reads a list file ([bytes] null = missing): valid entries and the count of bad ones; nothing of it runs.
ImportResult importList(String name, Uint8List? bytes, Catalog c) {
  if (bytes == null) return const ImportResult([], 0, 'File not found.');
  if (bytes.length > maxListFile) return const ImportResult([], 0, 'File is too large.');
  var raw = bytes;
  if (raw.length >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) raw = Uint8List.sublistView(raw, 3);
  // Legacy .slNN server lists
  if (looksRefList(raw)) {
    final l = readRefList(raw, c);
    return l == null
        ? const ImportResult([], 0, 'Could not read the list file of the reference tool.')
        : ImportResult([for (final e in l) _bounded(e)], 0, null);
  }
  final text = utf8.decode(raw, allowMalformed: true);
  final list = <ListEntry>[];
  var skip = 0;
  final lower = name.toLowerCase();
  // L21a: Half-Life favsvrs.dat and Steam serverbrowser_hist.vdf
  if (lower.endsWith('.dat') || lower.endsWith('.vdf')) {
    if (lower.endsWith('.dat')) {
      final h = readHlFavorites(latin1.decode(raw, allowInvalid: true), c);
      return h == null ? const ImportResult([], 0, 'Not a Half-Life favorites file.') : ImportResult([for (final e in h.$1) _bounded(e)], h.$2, null);
    }
    final l = readSteamFavorites(text, c);
    return l == null ? const ImportResult([], 0, 'Not a Steam favorites file.') : ImportResult([for (final e in l) _bounded(e)], 0, null);
  }
  if (lower.endsWith('.json')) {
    final j = boundedJson(text, maxChars: maxListFile, maxDepth: 16);
    if (j == null && text.trim().isNotEmpty) return const ImportResult([], 0, 'Could not read the file: not a JSON text.');
    if (j is! Map || j['Lists'] is! Map) return const ImportResult([], 0, 'Not a reHLSW list file.');
    for (final v in (j['Lists'] as Map).values) {
      if (v is! List) continue;
      for (final e in v) {
        final x = _entryOf(e);
        if (x != null) {
          list.add(x);
        } else {
          skip++;
        }
      }
    }
  } else if (lower.endsWith('.sslf') || text.startsWith('SSLF')) {
    final jt = JoinTemplates(c);
    // one look per key, not one walk of the catalog per line
    final byRawKey = <String, String>{};
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (!t.toLowerCase().startsWith('server=')) continue;
      final f = _tokens(t.substring(7));
      if (f.length < 2) {
        skip++;
        continue;
      }
      final parts = f[1].split(':');
      final a = parts.length < 2 || parts.length > 3 ? null : parseAddress('${parts[0]}:${parts[1]}');
      if (a == null) {
        skip++;
        continue;
      }
      final q = parts.length == 3 ? tryInt(parts[2]) : null;
      final def = byRawKey.length < 2000 || byRawKey.containsKey(f[0])
          ? byRawKey.putIfAbsent(f[0], () => c.games.where((d) => jt.rawKey(d) == f[0]).firstOrNull?.name ?? '')
          : '';
      list.add(ListEntry(
          key: f[0].length <= 40 ? f[0] : '', game: def, host: a.$1, port: a.$2,
          qport: q != null && q > 0 && q < 65536 ? q : 0, title: f.length > 3 ? f[3].trim() : ''));
    }
  } else {
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      final f = t.split(';');
      final a = parseAddress(f[0]);
      if (a == null) {
        skip++;
        continue;
      }
      list.add(ListEntry(host: a.$1, port: a.$2, game: f.length > 1 ? _uncell(f[1].trim()) : '', title: f.length > 2 ? _uncell(f[2].trim()) : ''));
    }
  }
  return ImportResult([for (final e in list.take(maxListEntries)) _bounded(e)], skip, null);
}

ListEntry _bounded(ListEntry e) => e
  ..key = e.key.length <= 40 ? TextSafe.clean(e.key, 40) : ''
  ..game = TextSafe.clean(e.game, 80)
  ..title = TextSafe.clean(e.title, 200)
  ..qport = e.qport < 0 || e.qport > 65535 ? 0 : e.qport;

/// Paste into a list (L17): new addresses added with [game], known ones counted; the note of the Favorites paste.
(int, int, List<String>) pasteInto(NamedLists lists, String list, String text, {int handLimit = 500, String game = ''}) {
  final capped = _capConnectText(text);
  final (all, bad0) = parseAddresses(capped);
  // a host without a port needs the port search (L18): a paste takes host:port only
  final noPortList = noPortHosts(capped);
  final noPort = noPortList.map((h) => h.toLowerCase()).toSet();
  final valid = [for (final a in all) if (!(a.$2 == 27015 && a.$3 == 0 && noPort.contains(a.$1.toLowerCase()))) a];
  final bad = [...bad0, ...noPortList];
  final have = {for (final e in lists.entries(list)) serverId(e.host, e.port)};
  final fresh = [for (final (h, p, q) in valid) if (!have.contains(serverId(h, p))) ListEntry(game: game, host: h, port: p, qport: q)];
  final room = handLimit - lists.entries(list).length;
  final added = lists.add(list, fresh.take(room < 0 ? 0 : room));
  return (added, valid.length - fresh.length, bad);
}

/// What a typed text without any address is told (L17d: Quick add, Add a server, the Lists paste field).
const String noAddressTyped = 'Please enter an address like 192.168.1.10:27015 (or a list of them)';

/// The note of a paste (L17); [typed]: the text came from a field, not from the clipboard (L17d).
String pasteNote(int added, int existing, {bool typed = false}) {
  if (added == 0 && existing == 0) return typed ? noAddressTyped : 'No server addresses in the clipboard';
  if (added == 0) return 'These servers are already in the favorites';
  return '$added server${added == 1 ? '' : 's'} added, $existing already there';
}

// History (L22).

class HistoryItem {
  HistoryItem(this.game, this.host, this.port, this.qport, this.title, this.last, this.count);
  String game, host;
  int port, qport;
  String title;
  DateTime last;
  int count;
  Map<String, Object?> toJson() =>
      {'Game': game, 'Host': host, 'Port': port, 'QPort': qport, 'Title': title, 'Last': last.toUtc().toIso8601String(), 'Count': count};
}

final RegExp _histHost = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.\-]{0,98}$');
const int historyMax = 200, historyFileMax = 500000;

class History {
  History({DateTime Function()? now}) : now = now ?? (() => DateTime.now().toUtc());
  static const int schemaVersion = 1;
  final DateTime Function() now;
  final List<HistoryItem> all = [];

  /// history.json: { "schemaVersion": 1, "entries": [ ... ] }.
  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'entries': [for (final h in all) h.toJson()],
      };

  static bool ok(String host, int port, int qport) => _histHost.hasMatch(host) && port > 0 && port < 65536 && qport >= 0 && qport < 65536;

  void record(String? game, String? host, int port, int qport, String? title) {
    final h = host ?? '';
    if (!ok(h, port, qport)) return;
    var t = title ?? '', q = qport, n = 0;
    final i = all.indexWhere((x) => x.host.toLowerCase() == h.toLowerCase() && x.port == port);
    if (i >= 0) {
      final old = all.removeAt(i);
      n = old.count;
      if (t.isEmpty) t = old.title;
      if (q == 0) q = old.qport;
    }
    all.insert(0, HistoryItem(TextSafe.clean(game ?? '', 60), h, port, q, TextSafe.clean(t, 100), now(), n + 1));
    if (all.length > historyMax) all.removeRange(historyMax, all.length);
  }

  /// Takes the entry of [host] (any case) and [port] out (L22a); false when there is none.
  bool remove(String host, int port) {
    final h = host.trim().toLowerCase();
    final i = all.indexWhere((x) => x.host.toLowerCase() == h && x.port == port);
    if (i < 0) return false;
    all.removeAt(i);
    return true;
  }

  /// Whether history.json text is empty, a legacy list, or a versioned object with `entries` (L27a: broken kept as .bad).
  static bool readable(String? text) {
    if (text == null || text.trim().isEmpty) return true;
    if (text.length >= historyFileMax) return false;
    final j = boundedJson(text, maxChars: historyFileMax, maxDepth: 5);
    return j is List || (j is Map && j['entries'] is List);
  }

  /// history.json read back (accepts both legacy bare JSON array and `{schemaVersion, entries}`):
  /// bad entries dropped, texts cleaned, newest first, 200.
  static History fromText(String? text, {DateTime Function()? now}) {
    final h = History(now: now);
    if (text == null || text.length >= historyFileMax) return h;
    final j = boundedJson(text, maxChars: historyFileMax, maxDepth: 5);
    final List<Object?>? items = j is List
        ? j
        : (j is Map && j['entries'] is List)
            ? j['entries'] as List<Object?>
            : null;
    if (items == null) return h;
    for (final e in items) {
      if (e is! Map) continue;
      String s(String k) => e[k] is String ? e[k] as String : '';
      int n(String k) => e[k] is int ? e[k] as int : 0;
      final last = DateTime.tryParse(s('Last'))?.toUtc();
      if (!ok(s('Host'), n('Port'), n('QPort')) || last == null) continue;
      h.all.add(HistoryItem(TextSafe.clean(s('Game'), 60), s('Host'), n('Port'), n('QPort'), TextSafe.clean(s('Title'), 100), last, n('Count')));
    }
    h.all.sort((a, b) => b.last.compareTo(a.last));
    if (h.all.length > historyMax) h.all.removeRange(historyMax, h.all.length);
    return h;
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "Today HH:mm", "Yesterday HH:mm", "dd.MM. HH:mm" this year, else "dd.MM.yyyy HH:mm"; " (Nx)" from 2 joins (local times).
String historyWhen(DateTime t, int count, DateTime today) {
  final d = DateTime(t.year, t.month, t.day), n = DateTime(today.year, today.month, today.day);
  final day = d == n
      ? 'Today'
      : d == DateTime(n.year, n.month, n.day - 1) // the calendar day before, also next to a 23 or 25 hour day (L22b)
          ? 'Yesterday'
          : t.year == today.year
              ? '${_two(t.day)}.${_two(t.month)}.'
              : '${_two(t.day)}.${_two(t.month)}.${t.year}';
  return '$day ${_two(t.hour)}:${_two(t.minute)}${count > 1 ? ' (${count}x)' : ''}';
}
