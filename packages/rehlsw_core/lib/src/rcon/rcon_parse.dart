/// Parsers of rcon answers (12-rcon R27, R35, R37 to R41): every line that does not fit is skipped; input bounded.
library;

import '../common/ip.dart';
import '../common/json_bounded.dart';
import '../common/text.dart';
import '../query/q3.dart';

/// Answers are parsed up to this size (the Source answer limit).
const int rconMaxAnswer = 4 * 1024 * 1024;

class RconPlayer {
  const RconPlayer(this.slot, this.name, this.id, this.ping, this.address);
  final String slot, name, id, ping, address;
  Map<String, Object?> toJson() => {'slot': slot, 'name': name, 'id': id, 'ping': ping, 'address': address};
}

class RconBan {
  const RconBan(this.kind, this.value, this.info, {this.removeKey = ''});
  final String kind, value, info, removeKey;
  String get unbanTarget => removeKey.isNotEmpty ? removeKey : value;
  String get selectionKey => removeKey.isEmpty ? '$kind|$value' : '$kind|$value|$removeKey';
  Map<String, Object?> toJson() => {
        'kind': kind,
        'value': value,
        'info': info,
        if (removeKey.isNotEmpty) 'removeKey': removeKey,
      };
}

String _cap(String t) => t.length > rconMaxAnswer ? t.substring(0, rconMaxAnswer) : t;
bool _digits(String s) => s.isNotEmpty && s.codeUnits.every((c) => c >= 48 && c <= 57);

final RegExp _q3Line = RegExp(r'^\s*(\d+)\s+(-?\d+)\s+(\d+|CNCT|ZMBI|ACTIVE)\s+(.*?)\s+(\d+)\s+(\S+)\s+(-?\d+)\s+(\d+)\s*$');
final RegExp _q2Line = RegExp(r'^\s*(\d+)\s+(-?\d+)\s+(\d+|CNCT|ZMBI)\s+(.*?)\s+(\d+)\s+(\S+:\d+)\s+(\d+)\s*$');
final RegExp _codGuidLine = RegExp(r'^\s*(\d+)\s+(-?\d+)\s+(\d+|CNCT|ZMBI)\s+([0-9a-fA-F]{8,32})\s+(.*?)\s+(\d+)\s+(\S+:\d+)\s+(-?\d+)\s+(\d+)\s*$');
final RegExp _cs2Line = RegExp(r"^\s*(\d+)\s+(\S+)\s+(\d+)\s+(\d+)\s+(\S+)\s+(\d+)\s+(\S+)\s+'(.*)'\s*$");
final RegExp _cs2BotLine = RegExp(r"^\s*(\d+)\s+(BOT)\s+(\d+)\s+(\d+)\s+(\S+)\s+(\d+)\s+'(.*)'\s*$");
final RegExp _bfPlayerLine = RegExp(r'^Id:\s*(\d+)\s*-\s*(.+?)\s+is\s+(?:remote\s+ip:\s*(\S+)|local)', caseSensitive: false);
final RegExp _bfHashLine = RegExp(r'hash:\s*([0-9a-fA-F]{32})', caseSensitive: false);
final RegExp _bePlayerLine = RegExp(r'^\s*(\d+)\s+(\d{1,3}(?:\.\d{1,3}){3}:\d+)\s+(\d+|-1)\s+([0-9a-fA-F]{32})\([^)]*\)\s+(.+?)\s*$');
final RegExp _d3PlayerLine = RegExp(r'^\s*(\d+)\s+(-?\d+)\s+(\d+)\s+(\d{1,3}(?:\.\d{1,3}){3}:\d+)\s+(.+?)\s*$');
final RegExp _qwPlayerLine = RegExp(r'^\s*(\d+)\s+(-?\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s+"([^"]*)"\s+(\S+:\d+)\s*$');
final RegExp _hllV1PlayerLine = RegExp(r'^(.+?)\s+:\s+([0-9]{15,20}|[0-9a-fA-F]{32}|[A-Za-z0-9\-]{16,64})\s*$');

/// A run of blanks no player line holds (names are at most 32 characters): the line patterns below backtrack over a long run (16 X5a).
final RegExp _blankRun = RegExp(r'\s{33}');

final RegExp _mcPlayersHeader = RegExp(r'^There are (\d+)(?: of a max of |\/)(\d+) players online:\s*(.*)$', caseSensitive: false);
final RegExp _mcPlayerName = RegExp(r'^[A-Za-z0-9_]{3,16}$');
final RegExp _arkPlayerLine = RegExp(r'^\s*\d+\.\s+(.+?),\s*(\d{15,20}|[0-9a-fA-F]{32})\s*$');
final RegExp _zomboidPlayersHeader = RegExp(r'^Players connected \((\d+)\):\s*$', caseSensitive: false);
final RegExp _zomboidLegacyLine = RegExp(r'^(\d+)\s+players online:\s*(.+)$', caseSensitive: false);

List<RconPlayer> _minecraftPlayers(String text) {
  final lines = text.replaceAll('\r', '').split('\n').take(1024).toList();
  for (var i = 0; i < lines.length; i++) {
    final m = _mcPlayersHeader.firstMatch(lines[i].trim());
    if (m == null) continue;
    var rest = m.group(3)!.trim();
    if (rest.isEmpty && i + 1 < lines.length) {
      for (var j = i + 1; j < lines.length; j++) {
        final next = lines[j].trim();
        if (next.isNotEmpty) {
          rest = next;
          break;
        }
      }
    }
    if (rest.isEmpty) return const [];
    final out = <RconPlayer>[];
    final seen = <String>{};
    for (final rawName in rest.split(',').take(512)) {
      final name = rawName.trim();
      if (_mcPlayerName.hasMatch(name) && seen.add(name.toLowerCase())) {
        out.add(RconPlayer(name, name, name, '', ''));
      }
    }
    return out;
  }
  return const [];
}

List<RconPlayer> _arkPlayers(String text) {
  final lines = text.replaceAll('\r', '').split('\n').take(2048);
  final out = <RconPlayer>[];
  final seen = <String>{};
  for (final raw in lines) {
    final m = _arkPlayerLine.firstMatch(raw);
    if (m == null) continue;
    final name = m.group(1)!.trim();
    final steamId = m.group(2)!;
    if (name.isNotEmpty && seen.add(steamId)) {
      out.add(RconPlayer(steamId, name, steamId, '', ''));
    }
  }
  return out;
}

List<RconPlayer> _zomboidPlayers(String text) {
  final lines = text.replaceAll('\r', '').split('\n').take(2048).toList();
  final out = <RconPlayer>[];
  final seen = <String>{};
  var inList = false;
  for (final raw in lines) {
    final ln = raw.trim();
    if (_zomboidPlayersHeader.hasMatch(ln)) {
      inList = true;
      continue;
    }
    if (inList) {
      if (ln.startsWith('-')) {
        final name = ln.substring(1).trim();
        if (name.isNotEmpty && seen.add(name.toLowerCase())) {
          out.add(RconPlayer(name, name, name, '', ''));
        }
      }
      continue;
    }
    final legacy = _zomboidLegacyLine.firstMatch(ln);
    if (legacy != null) {
      for (final rawName in legacy.group(2)!.split(',').take(512)) {
        final name = rawName.trim();
        if (name.isNotEmpty && seen.add(name.toLowerCase())) {
          out.add(RconPlayer(name, name, name, '', ''));
        }
      }
      return out;
    }
  }
  return out;
}

/// Players of `status` / `listPlayers` / `players` / `playerlist` / `GetPlayers` (R37, R38).
List<RconPlayer> parseRconPlayers(String text, {String protocol = '', String setKey = ''}) {
  final capped = _cap(text);
  final proto = protocol.trim().toUpperCase();
  final sk = setKey.trim().toUpperCase();
  if (sk == 'MINECRAFT') return _minecraftPlayers(capped);
  if (sk == 'ARK') return _arkPlayers(capped);
  if (sk == 'ZOMBOID') return _zomboidPlayers(capped);
  final trimmed = capped.trim();
  if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
    final decoded = boundedJson(trimmed, maxChars: rconMaxAnswer, maxDepth: 16);
    final list = decoded is List
        ? decoded
        : (decoded is Map ? (decoded['players'] ?? decoded['Players'] ?? decoded['result']) : null);
    if (list is List) {
      final out = <RconPlayer>[];
      for (final item in list.take(512)) {
        if (item is Map) {
          final name = '${item['DisplayName'] ?? item['name'] ?? item['Name'] ?? ''}'.trim();
          final id = '${item['SteamID'] ?? item['playerId'] ?? item['PlayerId'] ?? item['iD'] ?? item['id'] ?? ''}'.trim();
          final ping = '${item['Ping'] ?? item['ping'] ?? ''}'.trim();
          final addr = '${item['Address'] ?? item['address'] ?? ''}'.trim();
          if (name.isNotEmpty || id.isNotEmpty) {
            out.add(RconPlayer(id.isNotEmpty ? id : name, name, id, ping, addr));
          }
        }
      }
      if (out.isNotEmpty) return out;
    }
  }
  final l = <RconPlayer>[];
  final lines = capped.split('\n').take(4096).toList();
  final fb = _frostbitePlayers(lines);
  if (fb != null) return fb;
  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    final ln = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (proto == 'HLL' && ln.contains('\t')) {
      for (final seg in ln.split('\t').take(512)) {
        final s = seg.trim();
        if (s.isEmpty || s.length > 256 || _blankRun.hasMatch(s)) continue;
        final hm = _hllV1PlayerLine.firstMatch(s);
        if (hm != null) {
          l.add(RconPlayer(hm.group(2)!, hm.group(1)!.trim(), hm.group(2)!, '', ''));
        }
      }
      continue;
    }
    if (ln.length > 2048 || _blankRun.hasMatch(ln)) continue;
    final q1 = ln.indexOf('"'), q2 = ln.lastIndexOf('"');
    if (ln.trimLeft().startsWith('#') && q1 > 0 && q2 > q1) {
      final preTrim = ln.substring(0, q1).trim();
      final afterHash = preTrim.substring(1).trim();
      final preTokens = afterHash.isEmpty ? const <String>[] : afterHash.split(RegExp(r'\s+'));
      final preSlot = preTokens.isNotEmpty && _digits(preTokens.first) ? preTokens.first : '';
      final post = ln.substring(q2 + 1).split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
      final name = ln.substring(q1 + 1, q2);
      if (preSlot.isNotEmpty && post.length >= 5) {
        if (_digits(post[0]) && post.length >= 7) {
          l.add(RconPlayer(post[0], name, post[1], post[4], post.last)); // GoldSrc: userid uniqueid frag time ping loss adr
        } else if (_digits(post[0]) && post.length == 6 && post[3].contains(':') && !post[5].contains(':')) {
          l.add(RconPlayer(post[0], name, post[1], post[4], '')); // GoldSrc bot: no address (R38), userid is post[0]
        } else {
          l.add(RconPlayer(preSlot, name, post[0], post.length > 2 ? post[2] : '', post.last)); // Source
        }
      } else if (preSlot.isNotEmpty && post.isNotEmpty && post[0].toUpperCase() == 'BOT') {
        l.add(RconPlayer(preSlot, name, 'BOT', '0', '')); // Source bot: `# userid "name" BOT active`
      }
      continue;
    }
    var m = _codGuidLine.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(1)!, Q3Text.strip(m.group(5)!).trim(), m.group(4)!, m.group(3)!, m.group(7)!));
      continue;
    }
    m = _q3Line.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(1)!, m.group(4)!, '', m.group(3)!, m.group(6)!));
      continue;
    }
    m = _q2Line.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(1)!, m.group(4)!, '', m.group(3)!, m.group(6)!));
      continue;
    }
    m = _cs2Line.firstMatch(ln);
    if (m != null && m.group(1) != '65535') {
      final id = (m.group(2) == 'BOT' || m.group(5) == 'BOT') ? 'BOT' : '';
      l.add(RconPlayer(m.group(1)!, m.group(8)!, id, m.group(3)!, m.group(7)!));
      continue;
    }
    m = _cs2BotLine.firstMatch(ln);
    if (m != null && m.group(1) != '65535') {
      l.add(RconPlayer(m.group(1)!, m.group(7)!, 'BOT', m.group(3)!, ''));
      continue;
    }
    m = _bfPlayerLine.firstMatch(ln);
    if (m != null) {
      var hash = '';
      if (i + 1 < lines.length) {
        final hm = _bfHashLine.firstMatch(lines[i + 1]);
        if (hm != null) hash = hm.group(1)!;
      }
      l.add(RconPlayer(m.group(1)!, m.group(2)!.trim(), hash, '', m.group(3) ?? ''));
      continue;
    }
    m = _bePlayerLine.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(1)!, m.group(5)!.trim(), m.group(4)!, m.group(3)!, m.group(2)!));
      continue;
    }
    m = _d3PlayerLine.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(1)!, Q3Text.strip(m.group(5)!).trim(), '', m.group(3)!, m.group(4)!));
      continue;
    }
    m = _qwPlayerLine.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(1)!, m.group(6)!, '', m.group(4)!, m.group(7)!));
      continue;
    }
    m = _hllV1PlayerLine.firstMatch(ln);
    if (m != null) {
      l.add(RconPlayer(m.group(2)!, m.group(1)!.trim(), m.group(2)!, '', ''));
    }
  }
  return l;
}

bool _letters(String s) =>
    s.isNotEmpty && s.length <= 32 && s.codeUnits.every((c) => (c >= 65 && c <= 90) || (c >= 97 && c <= 122));

/// Frostbite `admin.listPlayers` (Bad Company 2, Battlefield 3 and 4): one answer word per line, the field count,
/// the field names, the player count, then the values player by player; null = not this layout.
/// At most 32 fields and 512 players are read, whatever the wire says.
List<RconPlayer>? _frostbitePlayers(List<String> lines) {
  if (lines.length < 3 || lines[0].length > 2 || !_digits(lines[0])) return null;
  final nCols = int.parse(lines[0]);
  if (nCols < 1 || nCols > 32 || lines.length < nCols + 2) return null;
  final cols = [for (var i = 1; i <= nCols; i++) lines[i].toLowerCase()];
  if (!cols.every(_letters)) return null;
  final nameCol = cols.indexOf('name');
  final countLine = lines[nCols + 1];
  if (nameCol < 0 || countLine.length > 4 || !_digits(countLine)) return null;
  final guidCol = cols.indexOf('guid'), pingCol = cols.indexOf('ping');
  final nPlayers = int.parse(countLine) > 512 ? 512 : int.parse(countLine);
  final out = <RconPlayer>[];
  var off = nCols + 2;
  for (var p = 0; p < nPlayers && off + nCols <= lines.length; p++, off += nCols) {
    final name = lines[off + nameCol].trim();
    if (name.isEmpty) continue;
    out.add(RconPlayer('', name, guidCol < 0 ? '' : lines[off + guidCol].trim(), pingCol < 0 ? '' : lines[off + pingCol].trim(), ''));
  }
  return out;
}

final RegExp _mapFile = RegExp(r'([A-Za-z0-9_\-\.]+)\.(bsp|d3dbsp|map|entities|pbo)\b', caseSensitive: false);
final RegExp _mapName = RegExp(r'([A-Za-z0-9_\-\.]+)\.(?:bsp|d3dbsp|map|entities|pbo|bsp\.bz2)\b', caseSensitive: false);
final RegExp _codRotMap = RegExp(r'\bmap\s+([A-Za-z0-9_\-]{2,64})\b', caseSensitive: false);
final RegExp _mapWord = RegExp(r'[A-Za-z0-9_\-\.]+');

/// The matches of a map pattern, word by word: on the whole text the pattern walked the rest of a
/// long run of name characters from every position (a 300 KB answer of one letter took half a minute). A file name is one
/// run of name characters, so each run is checked alone, and any run over 300 characters is skipped.
Iterable<RegExpMatch> _wordMatches(RegExp rx, String text) sync* {
  for (final w in _mapWord.allMatches(text)) {
    if (w.end - w.start > 300) continue;
    yield* rx.allMatches(w.group(0)!);
  }
}

/// Map names (R39) without duplicates, in the order found.
List<String> parseRconMaps(String text) {
  final capped = _cap(text);
  final out = <String>[];
  final seen = <String>{};
  for (final m in _wordMatches(_mapName, capped).take(20000)) {
    if (seen.add(m.group(1)!.toLowerCase())) out.add(m.group(1)!);
  }
  // Battlefield 1942 `game.listMaps`: Map:N 'name' Mod:M GPM:G (R39a, seen on a real 1.61 server)
  for (final m in _bfMap.allMatches(capped).take(20000)) {
    if (seen.add(m.group(1)!.toLowerCase())) out.add(m.group(1)!);
  }
  // Battlefield 2 `mapList.list` (R14b)
  for (final m in _bf2Map.allMatches(capped).take(20000)) {
    if (seen.add(m.group(2)!.toLowerCase())) out.add(m.group(2)!);
  }
  // Frostbite `mapList.list` (BF3, BF4, BC2)
  final fbMaps = _frostbiteMaps(capped);
  if (fbMaps != null) {
    for (final n in fbMaps) {
      if (seen.add(n.toLowerCase())) out.add(n);
    }
  }
  // Call of Duty `sv_maprotation`: "gametype dm map mp_crash map mp_crossfire"
  if (capped.toLowerCase().contains('sv_maprotation')) {
    for (final m in _codRotMap.allMatches(capped).take(2000)) {
      if (seen.add(m.group(1)!.toLowerCase())) out.add(m.group(1)!);
    }
  }
  // HLL RCON v2 JSON map lists
  final tr = capped.trim();
  if (tr.startsWith('{') || tr.startsWith('[')) {
    final d = boundedJson(tr, maxChars: rconMaxAnswer, maxDepth: 16);
    final list = d is List ? d : (d is Map ? (d['mAPS'] ?? d['maps'] ?? d['Maps'] ?? d['mapRotation']) : null);
    if (list is List) {
      for (final item in list.take(512)) {
        final name = item is String ? item : (item is Map ? '${item['iD'] ?? item['id'] ?? item['name'] ?? item['mapName'] ?? ''}' : '');
        if (name.isNotEmpty && seen.add(name.toLowerCase())) out.add(name);
      }
    }
  }
  return out;
}

final RegExp _bfMap = RegExp(r"Map:\d+ '([^'\r\n]{1,64})'");

/// Battlefield 2 `mapList.list`: N: "name" MODE SIZE (R14b, seen on a real 1.5 server).
/// Blanks before the number, never line ends (S-01: `\s*` ran through every empty line below, from every line).
final RegExp _bf2Map = RegExp(r'^[ \t]{0,64}(\d{1,4}): "([^"\r\n]{1,64})"', multiLine: true);

final RegExp _fbMapName = RegExp(r'^[A-Za-z0-9_/\-\.]{1,128}$');
final RegExp _fbBc2Level = RegExp(r'^Levels/[A-Za-z0-9_/\-\.]{1,120}$', caseSensitive: false);

/// Frostbite `mapList.list` (BF3/BF4: numMaps, wordsPerMap, map/mode/rounds tuples; BC2: `Levels/...` lines).
/// Returns `(mapName, modeName)` entries in 0-based server rotation order; null = not this layout.
List<(String, String)>? _frostbiteMapRows(String text) {
  final rawLines = text.split('\n');
  final lines = <String>[
    for (final raw in rawLines.take(20000)) raw.endsWith('\r') ? raw.substring(0, raw.length - 1).trim() : raw.trim(),
  ];
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  if (lines.isEmpty) return null;
  if (lines.length >= 2 && lines[0].length <= 4 && _digits(lines[0]) && lines[1].length <= 2 && _digits(lines[1])) {
    final numMaps = int.parse(lines[0]);
    final wordsPerMap = int.parse(lines[1]);
    if (wordsPerMap >= 1 && wordsPerMap <= 16 && numMaps >= 0 && numMaps <= 2000 && lines.length == 2 + numMaps * wordsPerMap) {
      final out = <(String, String)>[];
      for (var i = 0; i < numMaps; i++) {
        final name = lines[2 + i * wordsPerMap];
        if (!_fbMapName.hasMatch(name)) return null;
        final mode = wordsPerMap >= 2 ? lines[2 + i * wordsPerMap + 1] : '';
        out.add((name, mode));
      }
      return out;
    }
  }
  if (lines.length <= 2000 && lines.every((ln) => _fbBc2Level.hasMatch(ln))) {
    return [for (final ln in lines) (ln, '')];
  }
  return null;
}

/// Frostbite `mapList.list` map names in 0-based order including duplicates so [bf3MapIndex] resolves exact list indices.
List<String>? _frostbiteMaps(String text) {
  final rows = _frostbiteMapRows(text);
  return rows == null ? null : [for (final r in rows) r.$1];
}

/// The 0-based index of [name] in a Frostbite `mapList.list` answer; null = not listed.
int? bf3MapIndex(String text, String name) {
  final maps = _frostbiteMaps(_cap(text));
  if (maps == null) return null;
  final want = name.trim().toLowerCase();
  if (want.isEmpty) return null;
  for (var i = 0; i < maps.length; i++) {
    if (maps[i].toLowerCase() == want) return i;
  }
  return null;
}

/// The index of [name] in a Battlefield 2 `mapList.list` answer; null = not listed.
int? bf2MapIndex(String text, String name) {
  for (final m in _bf2Map.allMatches(_cap(text)).take(20000)) {
    if (m.group(2)!.toLowerCase() == name.toLowerCase()) return int.parse(m.group(1)!);
  }
  return null;
}

/// `(fileOrIndex, displayName)` of server maps.
/// When [protocol] is `'BF2'` or `'BF3'`, preserves exact server rotation order and authoritative rotation indices in `$1`.
/// When [protocol] is `'GBX'`, preserves TrackMania `FileName` in `$1` and display `Name` in `$2`.
List<(String, String)> parseRconMapFiles(String text, {String protocol = ''}) {
  final capped = _cap(text);
  final proto = protocol.trim().toUpperCase();
  if (proto == 'BF2') {
    final raw = <(String, String)>[];
    final counts = <String, int>{};
    for (final m in _bf2Map.allMatches(capped).take(20000)) {
      final idx = m.group(1)!;
      final name = m.group(2)!;
      raw.add((idx, name));
      final low = name.toLowerCase();
      counts[low] = (counts[low] ?? 0) + 1;
    }
    if (raw.isNotEmpty) {
      return [
        for (final (idx, name) in raw)
          (idx, (counts[name.toLowerCase()] ?? 0) > 1 ? '$name (#$idx)' : name),
      ];
    }
  }
  if (proto == 'BF3') {
    final rows = _frostbiteMapRows(capped);
    if (rows != null) {
      final nameCounts = <String, int>{};
      for (final (name, _) in rows) {
        final low = name.toLowerCase();
        nameCounts[low] = (nameCounts[low] ?? 0) + 1;
      }
      final labelCounts = <String, int>{};
      final staged = <(String, String)>[];
      for (var i = 0; i < rows.length; i++) {
        final (name, mode) = rows[i];
        final base = (nameCounts[name.toLowerCase()] ?? 0) > 1 && mode.isNotEmpty ? '$name ($mode)' : name;
        staged.add(('$i', base));
        final low = base.toLowerCase();
        labelCounts[low] = (labelCounts[low] ?? 0) + 1;
      }
      return [
        for (final (idx, label) in staged)
          (idx, (labelCounts[label.toLowerCase()] ?? 0) > 1 ? '$label (#$idx)' : label),
      ];
    }
  }
  final tr = capped.trim();
  if (tr.startsWith('{') || tr.startsWith('[')) {
    final d = boundedJson(tr, maxChars: rconMaxAnswer, maxDepth: 16);
    final list = d is List ? d : (d is Map ? (d['mAPS'] ?? d['maps'] ?? d['Maps'] ?? d['mapRotation']) : null);
    if (list is List) {
      final gbxRows = <(String, String)>[];
      var isGbxStructured = proto == 'GBX';
      for (final item in list.take(512)) {
        if (item is Map && (item.containsKey('file') || item.containsKey('FileName'))) {
          isGbxStructured = true;
          final file = '${item['file'] ?? item['FileName'] ?? ''}'.trim();
          final name = '${item['name'] ?? item['Name'] ?? ''}'.trim();
          if (file.isNotEmpty || name.isNotEmpty) {
            gbxRows.add((file.isNotEmpty ? file : name, name.isNotEmpty ? name : file));
          }
        }
      }
      if (isGbxStructured && gbxRows.isNotEmpty) {
        final nameCounts = <String, int>{};
        for (final (_, name) in gbxRows) {
          final low = name.toLowerCase();
          nameCounts[low] = (nameCounts[low] ?? 0) + 1;
        }
        final out = <(String, String)>[];
        final seenFiles = <String>{};
        for (final (file, name) in gbxRows) {
          if (!seenFiles.add(file.toLowerCase())) continue;
          final label = (nameCounts[name.toLowerCase()] ?? 0) > 1 && name.toLowerCase() != file.toLowerCase()
              ? '$name ($file)'
              : name;
          out.add((file, label));
        }
        return out;
      }
    }
  }

  final out = <(String, String)>[];
  final seen = <String>{};
  for (final m in _wordMatches(_mapFile, capped).take(20000)) {
    final n = m.group(1)!;
    if (seen.add(n.toLowerCase())) out.add(('$n.${m.group(2)!.toLowerCase()}', n));
  }
  for (final m in _bfMap.allMatches(capped).take(20000)) {
    final n = m.group(1)!;
    if (seen.add(n.toLowerCase())) out.add((n, n));
  }
  for (final m in _bf2Map.allMatches(capped).take(20000)) {
    final n = m.group(2)!;
    if (seen.add(n.toLowerCase())) out.add((n, n));
  }
  final fbMaps = _frostbiteMaps(capped);
  if (fbMaps != null) {
    for (final n in fbMaps) {
      if (seen.add(n.toLowerCase())) out.add((n, n));
    }
  }
  if (capped.toLowerCase().contains('sv_maprotation')) {
    for (final m in _codRotMap.allMatches(capped).take(2000)) {
      final n = m.group(1)!;
      if (seen.add(n.toLowerCase())) out.add((n, n));
    }
  }
  if (tr.startsWith('{') || tr.startsWith('[')) {
    final d = boundedJson(tr, maxChars: rconMaxAnswer, maxDepth: 16);
    final list = d is List ? d : (d is Map ? (d['mAPS'] ?? d['maps'] ?? d['Maps'] ?? d['mapRotation']) : null);
    if (list is List) {
      for (final item in list.take(512)) {
        final n = item is String ? item : (item is Map ? '${item['iD'] ?? item['id'] ?? item['name'] ?? item['mapName'] ?? ''}' : '');
        if (n.isNotEmpty && seen.add(n.toLowerCase())) out.add((n, n));
      }
    }
  }
  out.sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
  return out;
}

final RegExp _gBan = RegExp(r'"g_banIPs"\s+is:"([^"]*)"');
/// A SteamID64 (Rust `banlistex`) is 17 digits starting with 7656 and stands alone.
final RegExp _idBan = RegExp(r'(STEAM_\d+:\d+:\d+|\[U:\d+:\d+\]|[0-9a-fA-F]{32}|\b7656\d{13}\b)\s*:?\s*(.*)$');
/// Matches both compact IPv4 (`198.51.100.77`) and GoldSrc `SV_ListIP_f` `%3i.%3i.%3i.%3i` padded IPv4 (`198. 51.100. 77`).
final RegExp _ipBan = RegExp(r'(?:^|[ \t:])(\d{1,3}(?:\.[ \t]{0,2}\d{1,3}){3})(?=[ \t:]|$)[ \t]*:?[ \t]*(.*)$');

bool _isQ3BanIpOrWildcard(String ip) {
  if (parseIPv4(ip) != null) return true;
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  var hasStar = false;
  for (final p in parts) {
    if (p == '*') {
      hasStar = true;
      continue;
    }
    final v = int.tryParse(p);
    if (v == null || v < 0 || v > 255 || (p.length > 1 && p.startsWith('0'))) return false;
  }
  return hasStar;
}

/// Frostbite `banList.list`: six words per ban (id type, id, ban type, seconds left, rounds left, reason), one per line;
/// null = not this layout. Only guid bans are listed: a name or address ban cannot be lifted by guid.
List<RconBan>? _frostbiteBans(String t) {
  final lines = t.split('\n');
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  if (lines.isEmpty || lines.length % 6 != 0 || lines.length > 6 * 2000) return null;
  const idTypes = {'name', 'ip', 'guid'}, banTypes = {'perm', 'rounds', 'seconds'};
  final out = <RconBan>[];
  for (var i = 0; i < lines.length; i += 6) {
    if (!idTypes.contains(lines[i].trim()) || !banTypes.contains(lines[i + 2].trim())) return null;
    if (lines[i].trim() == 'guid' && lines[i + 1].trim().isNotEmpty) out.add(RconBan('ID', lines[i + 1].trim(), lines[i + 5].trim()));
  }
  return out;
}

final RegExp _beBanLine = RegExp(r'^\s*(\d+)\s+([0-9a-fA-F]{32}|\d{1,3}(?:\.\d{1,3}){3})\s+(\S+)(?:\s+(.*))?$');
final RegExp _beGuid32 = RegExp(r'^[0-9a-fA-F]{32}$');
final RegExp _mcIdBanLine = RegExp(r'^([A-Za-z0-9_]{3,16})\s+was banned by\s+(.+)$', caseSensitive: false);
final RegExp _mcIpBanLine = RegExp(r'^(?:IP\s+)?(\d{1,3}(?:\.\d{1,3}){3})\s+was banned by\s+(.+)$', caseSensitive: false);

/// Parses the duration token and static reason stored in a BattlEye [RconBan.info] field.
({bool permanent, int? minutes, String reason}) parseBattleyeBanInfo(String info) {
  final trimmed = info.trim();
  if (trimmed.isEmpty) return (permanent: false, minutes: null, reason: '');
  final sp = trimmed.indexOf(RegExp(r'\s'));
  final dur = sp < 0 ? trimmed : trimmed.substring(0, sp);
  final reason = sp < 0 ? '' : trimmed.substring(sp).trim();
  final low = dur.toLowerCase();
  if (low == 'perm' || low == '-1') {
    return (permanent: true, minutes: null, reason: reason);
  }
  final mins = int.tryParse(dur);
  if (mins != null && mins >= 0) {
    return (permanent: false, minutes: mins, reason: reason);
  }
  return (permanent: false, minutes: null, reason: trimmed);
}

/// True when refreshed BattlEye ban [candidate] represents the same ban entry as [selected],
/// allowing remaining temporary ban minutes to count down without false mismatch.
bool battleyeBanMatches(RconBan selected, RconBan candidate) {
  if (candidate.kind != selected.kind) return false;
  final sameVal = selected.kind == 'ID'
      ? candidate.value.toLowerCase() == selected.value.toLowerCase()
      : candidate.value == selected.value;
  if (!sameVal) return false;
  final sel = parseBattleyeBanInfo(selected.info);
  final cand = parseBattleyeBanInfo(candidate.info);
  if (sel.reason != cand.reason) return false;
  if (sel.permanent) return cand.permanent;
  if (sel.minutes != null) return !cand.permanent && cand.minutes != null && cand.minutes! <= sel.minutes!;
  return candidate.info == selected.info;
}

/// BattlEye `bans` output: requires explicit `GUID Bans:` / `IP Bans:` sections and preserves integer ban indices in [RconBan.removeKey].
List<RconBan> _battleyeBans(String t) {
  String section = '';
  final parsed = <RconBan>[];
  final indexCounts = <String, int>{};
  for (final raw in t.split('\n').take(20000)) {
    final ln = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (ln.length > 1024) continue;
    final trimmed = ln.trim();
    final low = trimmed.toLowerCase();
    if (low == 'guid bans:' || low.startsWith('guid bans:')) {
      section = 'ID';
      continue;
    }
    if (low == 'ip bans:' || low.startsWith('ip bans:')) {
      section = 'IP';
      continue;
    }
    if (section.isEmpty) continue;
    final m = _beBanLine.firstMatch(ln);
    if (m == null) continue;
    final numIdx = int.tryParse(m.group(1)!);
    if (numIdx == null) continue;
    final idx = '$numIdx';
    final target = m.group(2)!;
    final dur = m.group(3)!;
    final reason = (m.group(4) ?? '').trim();
    final info = reason.isEmpty ? dur : '$dur $reason';
    if (section == 'ID') {
      if (!_beGuid32.hasMatch(target)) continue;
      parsed.add(RconBan('ID', target, info, removeKey: idx));
      indexCounts[idx] = (indexCounts[idx] ?? 0) + 1;
    } else if (section == 'IP') {
      final octets = parseIPv4(target);
      if (octets == null) continue;
      parsed.add(RconBan('IP', octets.join('.'), info, removeKey: idx));
      indexCounts[idx] = (indexCounts[idx] ?? 0) + 1;
    }
  }
  return [
    for (final b in parsed)
      if (indexCounts[b.removeKey] == 1) b,
  ];
}

List<RconBan> _minecraftBans(String t, String kind) {
  final out = <RconBan>[];
  for (final raw in t.split('\n').take(20000)) {
    final ln = (raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw).trim();
    if (ln.isEmpty || ln.length > 1024) continue;
    if (kind == 'ID') {
      final m = _mcIdBanLine.firstMatch(ln);
      if (m != null) out.add(RconBan('ID', m.group(1)!, m.group(2)!.trim()));
    } else {
      final m = _mcIpBanLine.firstMatch(ln);
      if (m != null) {
        final octets = parseIPv4(m.group(1)!);
        if (octets != null) out.add(RconBan('IP', octets.join('.'), m.group(2)!.trim()));
      }
    }
  }
  return out;
}

/// Bans (R40): listip, listid, the Quake 3 cvar g_banIPs, HLL JSON bans, BattlEye bans, Minecraft banlists.
List<RconBan> parseRconBans(String text, String kind, {String protocol = '', String setKey = ''}) {
  final t = _cap(text);
  final proto = protocol.trim().toUpperCase();
  final sk = setKey.trim().toUpperCase();
  if (proto == 'BE') return _battleyeBans(t);
  if (sk == 'MINECRAFT') return _minecraftBans(t, kind);
  final tr = t.trim();
  if (tr.startsWith('{') || tr.startsWith('[')) {
    final d = boundedJson(tr, maxChars: rconMaxAnswer, maxDepth: 16);
    final list = d is List ? d : (d is Map ? (d['banList'] ?? d['bans'] ?? d['permanentBans'] ?? d['temporaryBans'] ?? d['Bans']) : null);
    if (list is List) {
      final out = <RconBan>[];
      for (final item in list.take(2000)) {
        if (item is Map) {
          final v = '${item['userId'] ?? item['playerId'] ?? item['iD'] ?? item['id'] ?? ''}'.trim();
          final info = '${item['userName'] ?? item['reason'] ?? ''}'.trim();
          if (v.isNotEmpty) out.add(RconBan(kind, v, info));
        }
      }
      if (out.isNotEmpty) return out;
    }
  }
  if (kind == 'ID') {
    final fb = _frostbiteBans(t);
    if (fb != null) return fb;
  }
  final g = _gBan.firstMatch(t);
  if (g != null) {
    return [
      for (final ip in g.group(1)!.replaceAll(RegExp(r'\^\d'), '').split(' ').where((x) => x.isNotEmpty).take(1000))
        if (_isQ3BanIpOrWildcard(ip)) RconBan('IP', ip, '')
    ];
  }
  final out = <RconBan>[];
  for (final raw in t.split('\n').take(20000)) {
    final ln = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (ln.length > 1024) continue;
    if (kind == 'ID') {
      final m = _idBan.firstMatch(ln);
      if (m != null) out.add(RconBan(kind, m.group(1)!, m.group(2)!.trim()));
    } else {
      final m = _ipBan.firstMatch(ln);
      if (m != null) {
        final rawIp = m.group(1)!.replaceAll(RegExp(r'[ \t]'), '');
        final octets = parseIPv4(rawIp);
        if (octets != null) out.add(RconBan(kind, octets.join('.'), m.group(2)!.trim()));
      }
    }
  }
  return out;
}

/// The server version of the answer to `version` (R41), 80 characters.
String parseRconVersion(String text) {
  if (text.trim().isEmpty) return '';
  final t = Q3Text.strip(_cap(text).replaceAll('\r', ''));
  final ev = RegExp(r'Exe version\s+([^\n]+)', caseSensitive: false).firstMatch(t);
  if (ev != null) {
    final b = RegExp(r'Exe build:\s*([^\n]+)', caseSensitive: false).firstMatch(t);
    final build = b == null ? '' : ', build ${RegExp(r'\((\d+)\)').firstMatch(b.group(1)!)?.group(1) ?? ''}';
    return TextSafe.clean('${ev.group(1)!.trim()}$build'.trim(), 80);
  }
  final cv = RegExp(r'"(?:version|shortversion)" is:\s*"([^"]+)"', caseSensitive: false).firstMatch(t);
  if (cv != null) return TextSafe.clean(cv.group(1)!.trim(), 80);
  final sv = RegExp(r'^\s*version\s*:\s*([^\n]+)', caseSensitive: false, multiLine: true).firstMatch(t);
  if (sv != null) return TextSafe.clean(sv.group(1)!.trim(), 80);
  final pv = RegExp(r'Protocol version\s+(\d+)', caseSensitive: false).firstMatch(t);
  final first = t
      .split('\n')
      .map((x) => x.trim())
      .where((x) => x.isNotEmpty && !x.toLowerCase().startsWith('print') && !x.toLowerCase().contains('unknown command') && !x.toLowerCase().contains('bad rcon'))
      .firstOrNull;
  return TextSafe.clean(first ?? (pv != null ? 'Protocol ${pv.group(1)}' : ''), 80);
}

final RegExp _statusIpRx = RegExp(
  r'^\s*(?:tcp|udp)/ip\s*:\s*(\d{1,3}(?:\.\d{1,3}){3})(?::\d{1,5})?(?:\s|$)',
  caseSensitive: false,
  multiLine: true,
);

/// Extracts the server's self-reported IPv4 address from a GoldSrc/Source `status` reply (`tcp/ip` or `udp/ip`).
String parseRconStatusIp(String text) {
  if (text.trim().isEmpty) return '';
  final t = _cap(text).replaceAll('\r', '');
  final m = _statusIpRx.firstMatch(t);
  if (m == null) return '';
  final ip = m.group(1)!;
  return parseIPv4(ip) != null ? ip : '';
}

final RegExp _logStamp = RegExp(r'L \d\d/\d\d/\d{4} - \d\d:\d\d:\d\d:.*', dotAll: true);

/// A live log packet as a line (R27): the header up to the time stamp and control/format/Bidi characters (tab kept) go.
String rconLogClean(String raw) {
  var s = raw.length > 4096 ? raw.substring(0, 4096) : raw;
  var i = 0;
  while (i < s.length && (s.codeUnitAt(i) == 0xFFFD || s.codeUnitAt(i) == 0xFF || s.codeUnitAt(i) == 0)) {
    i++;
  }
  s = s.substring(i);
  final m = _logStamp.firstMatch(s);
  if (m != null) s = m.group(0)!;
  if (!s.contains('\t')) return TextSafe.clean(s, 4096).trim();
  final parts = s.split('\t');
  final sb = StringBuffer();
  for (var p = 0; p < parts.length; p++) {
    if (p > 0) sb.write('\t');
    sb.write(TextSafe.clean(parts[p], 4096));
  }
  return sb.toString().trim();
}
