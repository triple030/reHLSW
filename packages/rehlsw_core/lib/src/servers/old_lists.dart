/// Old list files read by the import (05 L21a): the reference tool's `.slNN`, Half-Life `favsvrs.dat`, Steam
/// `serverbrowser_hist.vdf`. Every reader is bounded; nothing of a file runs.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/catalog.dart';
import 'server_lists.dart';

/// A `.slNN` file: u32 format 9 to 33 (sl09 to sl33), little endian.
bool looksRefList(Uint8List b) => b.length >= 4 && b[1] == 0 && b[2] == 0 && b[3] == 0 && b[0] >= 9 && b[0] <= 0x21;

/// MFC CArchive count at [p]: u8, 0xFF then u16, 0xFFFF then u32; (value, next) or null past [end].
(int, int)? _count(Uint8List d, int p, int end) {
  if (p >= end) return null;
  var n = d[p++];
  if (n == 0xFF) {
    if (p + 2 > end) return null;
    n = d[p] | d[p + 1] << 8;
    p += 2;
    if (n == 0xFFFF) {
      if (p + 4 > end) return null;
      n = d[p] | d[p + 1] << 8 | d[p + 2] << 16 | d[p + 3] << 24;
      p += 4;
    }
  }
  return (n, p);
}

/// A CArchive string (UTF-8, else Latin-1); (text, next) or null.
(String, int)? _cstr(Uint8List d, int p, int end) {
  final c = _count(d, p, end);
  if (c == null || c.$1 < 0 || c.$2 + c.$1 > end) return null;
  final raw = Uint8List.sublistView(d, c.$2, c.$2 + c.$1);
  String s;
  try {
    s = utf8.decode(raw);
  } on FormatException {
    s = latin1.decode(raw);
  }
  return (s, c.$2 + c.$1);
}

int _u32(Uint8List d, int p) => d[p] | d[p + 1] << 8 | d[p + 2] << 16 | d[p + 3] << 24;

/// The server blobs when "u16 count, count times (u32 length, blob)" from [p] ends the file exactly.
/// [work] counts the blobs walked over all tries (preventing a file of blob runs from being walked from
/// thousands of offsets), and past [_maxBlobWork] the file is not read.
List<Uint8List>? _blobs(Uint8List d, int p, List<int> work) {
  if (p + 2 > d.length) return null;
  final n = d[p] | d[p + 1] << 8;
  final first = p + 2;
  p = first;
  for (var i = 0; i < n; i++) {
    if (++work[0] > _maxBlobWork || p + 4 > d.length) return null;
    final len = _u32(d, p);
    if (len <= 0 || p + 4 + len > d.length) return null;
    p += 4 + len;
  }
  if (p != d.length) return null;
  final out = <Uint8List>[];
  p = first;
  for (var i = 0; i < n; i++) {
    final len = _u32(d, p);
    out.add(Uint8List.sublistView(d, p + 4, p + 4 + len));
    p += 4 + len;
  }
  return out;
}

const int _maxBlobWork = 2000000;

/// The servers of a `.slNN` file, null when it cannot be read. The header between the list name and the servers is not
/// read: the server part is found where its count and blobs end the file (searched in the first 64 KiB).
List<ListEntry>? readRefList(Uint8List d, Catalog c) {
  if (!looksRefList(d)) return null;
  final version = d[0];
  var pos = 4;
  if (version > 5) {
    final name = _cstr(d, pos, d.length);
    if (name == null) return null;
    pos = name.$2;
  }
  List<Uint8List>? blobs;
  var at = pos;
  final work = [0];
  for (; at < d.length - 1 && at < pos + 65536 && blobs == null && work[0] <= _maxBlobWork; at++) {
    blobs = _blobs(d, at, work);
  }
  // an empty list has a short header (the LAN list about 1 KiB); "0 servers" late in a file is a cut file
  if (blobs == null || blobs.isEmpty && at - pos > 4096) return null;
  final out = <ListEntry>[];
  for (final b in blobs.take(maxListEntries)) {
    final p = Uint8List.fromList(b);
    for (var i = 1; i < p.length; i++) {
      p[i] ^= p[i - 1]; // chain XOR (the reference tool's server records)
    }
    final addr = _cstr(p, 0, p.length);
    if (addr == null || addr.$2 + 8 > p.length) continue;
    final ip = '${p[addr.$2]}.${p[addr.$2 + 1]}.${p[addr.$2 + 2]}.${p[addr.$2 + 3]}';
    final port = _u32(p, addr.$2 + 4);
    final host = addr.$1.trim().isNotEmpty ? addr.$1.trim() : ip;
    final a = parseAddress('$host:$port') ?? parseAddress('$ip:$port');
    if (a == null) continue;
    // the name, map, folder and mod follow as the first readable strings
    final strs = <String>[];
    var k = addr.$2 + 8;
    while (k < p.length && strs.length < 4) {
      final n = p[k];
      final s = n >= 2 && n < 0x80 && k + 1 + n <= p.length ? _cstr(p, k, p.length) : null;
      if (s != null && s.$1.runes.every((r) => r >= 32 && r != 0x7F)) {
        strs.add(s.$1);
        k = s.$2;
      } else {
        k++;
      }
    }
    final game = strs.length >= 4 ? (c.byName(strs[3])?.name ?? '') : '';
    out.add(ListEntry(host: a.$1, port: a.$2, title: strs.isEmpty ? '' : strs[0], game: game));
  }
  return out;
}

/// KeyValues text (Valve): quoted or bare tokens, `{` `}`; a map of keys to text or nested maps (lists of them for
/// keys that repeat). Null when broken or deeper than 8.
Object? _keyValues(String t) {
  var i = 0;
  String? token() {
    while (i < t.length) {
      final ch = t.codeUnitAt(i);
      if (ch <= 32) {
        i++;
      } else if (ch == 0x2F && i + 1 < t.length && t.codeUnitAt(i + 1) == 0x2F) {
        while (i < t.length && t.codeUnitAt(i) != 10) {
          i++;
        }
      } else {
        break;
      }
    }
    if (i >= t.length) return null;
    final ch = t[i];
    if (ch == '{' || ch == '}') {
      i++;
      return ch;
    }
    if (ch == '"') {
      final e = t.indexOf('"', i + 1);
      if (e < 0) return null;
      final s = t.substring(i + 1, e);
      i = e + 1;
      return '"$s';
    }
    final st = i;
    while (i < t.length && t.codeUnitAt(i) > 32 && t[i] != '{' && t[i] != '}' && t[i] != '"') {
      i++;
    }
    return '"${t.substring(st, i)}';
  }

  List<(String, Object)>? block(int depth) {
    if (depth > 8) return null;
    final out = <(String, Object)>[];
    while (true) {
      final k = token();
      if (k == null || k == '}') return out;
      if (k == '{') return null;
      final v = token();
      if (v == null) return null;
      if (v == '{') {
        final inner = block(depth + 1);
        if (inner == null) return null;
        out.add((k.substring(1), inner));
      } else if (v == '}') {
        return null;
      } else {
        out.add((k.substring(1), v.substring(1)));
      }
      if (out.length > 200000) return null;
    }
  }

  // Half-Life's file opens with a bare `{`
  final first = token();
  if (first == null) return null;
  if (first == '{') return block(1);
  final v = token();
  if (v != '{') return null;
  final b = block(1);
  return b == null ? null : <(String, Object)>[(first.substring(1), b)];
}

String _text(List<(String, Object)> b, String key) {
  for (final (k, v) in b) {
    if (k.toLowerCase() == key && v is String) return v;
  }
  return '';
}

/// Half-Life `favsvrs.dat`: every `server` block and the count of blocks without an address; null when it is no such file.
/// The game by `protocol` when one GoldSrc game of the catalog has it (35 to 46 WON, 47 and 48 Steam).
(List<ListEntry>, int)? readHlFavorites(String text, Catalog c) {
  final kv = _keyValues(text);
  if (kv is! List<(String, Object)>) return null;
  final gold = [for (final g in c.games) if (g.family == 'goldsrc' && g.minProto > 0) g];
  final out = <ListEntry>[];
  var servers = 0;
  for (final (k, v) in kv) {
    if (k.toLowerCase() != 'server' || v is! List<(String, Object)>) continue;
    servers++;
    final a = parseAddress('${_text(v, 'address').trim()}:${_text(v, 'port').trim()}');
    if (a == null || out.length >= maxListEntries) continue;
    final proto = int.tryParse(_text(v, 'protocol').trim()) ?? 0;
    final by = [for (final g in gold) if (proto >= g.minProto && proto <= g.maxProto) g.name];
    out.add(ListEntry(host: a.$1, port: a.$2, title: _text(v, 'name').trim(), game: by.length == 1 ? by.first : ''));
  }
  return servers == 0 ? null : (out, servers - out.length);
}

/// Steam `serverbrowser_hist.vdf`: the `favorites` entries; the game by `appid` when one catalog game has it.
List<ListEntry>? readSteamFavorites(String text, Catalog c) {
  final kv = _keyValues(text);
  if (kv is! List<(String, Object)>) return null;
  List<(String, Object)>? sub(List<(String, Object)> b, String key) {
    for (final (k, v) in b) {
      if (k.toLowerCase() == key && v is List<(String, Object)>) return v;
    }
    return null;
  }

  final filters = sub(kv, 'filters');
  final fav = filters == null ? null : sub(filters, 'favorites');
  if (fav == null) return null;
  // the catalog games by Steam app id (`valve:appid=N` in their sources), once
  final byApp = <int, List<String>>{};
  final appRx = RegExp(r'appid=(\d+)');
  for (final g in c.games) {
    for (final m in appRx.allMatches(g.onlineSource)) {
      final appId = int.tryParse(m.group(1)!);
      if (appId == null) continue;
      (byApp[appId] ??= <String>[]).add(g.name);
    }
  }
  final out = <ListEntry>[];
  for (final (_, v) in fav) {
    if (v is! List<(String, Object)> || out.length >= maxListEntries) continue;
    final a = parseAddress(_text(v, 'address').trim());
    if (a == null) continue;
    final games = byApp[int.tryParse(_text(v, 'appid')) ?? 0] ?? const <String>[];
    final name = _text(v, 'name').trim();
    out.add(ListEntry(host: a.$1, port: a.$2, title: name == '${a.$1}:${a.$2}' ? '' : name, game: games.length == 1 ? games.first : ''));
  }
  return out;
}
