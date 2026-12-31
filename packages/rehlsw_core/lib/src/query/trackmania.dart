/// TrackMania GBXRemote 2 (TCP XML-RPC, default port 5000) server query and wire codec.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/text.dart';
import 'family.dart';
import 'record.dart';
import 'transport.dart';

const int trackmaniaDefaultGamePort = 2350;
const int trackmaniaDefaultXmlRpcPort = 5000;
const int trackmaniaQueryTimeoutMs = 3000;
const int trackmaniaMaxFrame = 1 << 20;
const int trackmaniaHandleBase = 0x80000000;
const int trackmaniaMaxCallbacksSkipped = 64;
const int trackmaniaMaxXmlDepth = 16;
const String trackmaniaHandshake = 'GBXRemote 2';

/// Strips TrackMania `$` color, style, and link codes while turning `$$` into a literal `$`.
String stripTrackmaniaCodes(String input) {
  if (!input.contains(r'$')) return input.trim();
  final out = StringBuffer();
  final len = input.length;
  var i = 0;
  while (i < len) {
    final ch = input.codeUnitAt(i);
    if (ch != 0x24) {
      out.writeCharCode(ch);
      i++;
      continue;
    }
    if (i + 1 >= len) {
      out.writeCharCode(0x24);
      break;
    }
    final next = input.codeUnitAt(i + 1);
    // Escaped literal dollar sign: `$$` -> `$`.
    if (next == 0x24) {
      out.writeCharCode(0x24);
      i += 2;
      continue;
    }
    // 3-hex-digit color code: `$000`..`$fff`.
    if (i + 3 < len && _isHex(next) && _isHex(input.codeUnitAt(i + 2)) && _isHex(input.codeUnitAt(i + 3))) {
      i += 4;
      continue;
    }
    // Link/manialink with bracketed argument: `$l[...]`, `$h[...]`, `$p[...]`.
    if (_isLinkCode(next)) {
      i += 2;
      if (i < len && input.codeUnitAt(i) == 0x5B) {
        final close = input.indexOf(']', i + 1);
        if (close > i) i = close + 1;
      }
      continue;
    }
    // Grouping/quote tags `$<`, `$>`, `$"`, or single-letter style codes `$i`, `$s`, `$w`, `$n`, `$o`, `$t`, `$m`, `$g`, `$z`.
    if (_isAsciiLetter(next) || next == 0x3C || next == 0x3E || next == 0x22) {
      i += 2;
      continue;
    }
    out.writeCharCode(0x24);
    i++;
  }
  return out.toString().trim();
}

bool _isHex(int c) => (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66);
bool _isAsciiLetter(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
bool _isLinkCode(int c) => c == 0x6C || c == 0x4C || c == 0x68 || c == 0x48 || c == 0x70 || c == 0x50;

/// Maps TrackMania Forever `GameMode` integers to readable mode names.
String trackmaniaModeName(int code) => switch (code) {
      0 => 'Rounds',
      1 => 'TimeAttack',
      2 => 'Team',
      3 => 'Laps',
      4 => 'Stunts',
      5 => 'Cup',
      _ => '',
    };

/// XML-RPC fault returned inside `<methodResponse><fault>`.
class GbxRpcFault {
  const GbxRpcFault(this.code, this.message);
  final int code;
  final String message;

  @override
  String toString() => 'Fault $code: $message';
}

/// Decoded XML-RPC `<methodResponse>`: either a [value] or a [fault].
class GbxRpcResult {
  const GbxRpcResult.ok(this.value) : fault = null;
  const GbxRpcResult.fault(GbxRpcFault this.fault) : value = null;

  final Object? value;
  final GbxRpcFault? fault;

  bool get isFault => fault != null;
}

/// Server handshake greeting: 4-byte LE length (11) + ASCII `"GBXRemote 2"`.
Uint8List gbxHandshakeBytes() {
  final body = ascii.encode(trackmaniaHandshake);
  final out = Uint8List(4 + body.length);
  ByteData.sublistView(out, 0, 4).setUint32(0, body.length, Endian.little);
  out.setRange(4, out.length, body);
  return out;
}

/// Frames a GBXRemote 2 XML-RPC payload with 4-byte LE size + 4-byte LE handle + UTF-8 XML.
Uint8List gbxFramePacket(int handle, String xmlPayload) {
  final body = utf8.encode(xmlPayload);
  final out = Uint8List(8 + body.length);
  final hdr = ByteData.sublistView(out, 0, 8);
  hdr
    ..setUint32(0, body.length, Endian.little)
    ..setUint32(4, handle & 0xFFFFFFFF, Endian.little);
  out.setRange(8, out.length, body);
  return out;
}

/// Encodes an XML-RPC `<methodCall>` with strict entity escaping and control-character stripping.
String gbxEncodeCall(String method, [List<Object?> params = const []]) {
  final sb = StringBuffer()
    ..write('<?xml version="1.0" encoding="utf-8"?>')
    ..write('<methodCall><methodName>')
    ..write(_xmlEscape(method))
    ..write('</methodName>');
  if (params.isNotEmpty) {
    sb.write('<params>');
    for (final p in params) {
      sb.write('<param>');
      _writeXmlValue(sb, p, 0);
      sb.write('</param>');
    }
    sb.write('</params>');
  }
  sb.write('</methodCall>');
  return sb.toString();
}

/// Encodes an XML-RPC `<methodResponse>` (useful for testing and mock servers).
String gbxEncodeResponse(Object? value) {
  final sb = StringBuffer()
    ..write('<?xml version="1.0" encoding="utf-8"?>')
    ..write('<methodResponse><params><param>');
  _writeXmlValue(sb, value, 0);
  sb.write('</param></params></methodResponse>');
  return sb.toString();
}

/// Encodes an XML-RPC `<methodResponse><fault>` payload.
String gbxEncodeFault(int code, String message) {
  final sb = StringBuffer()
    ..write('<?xml version="1.0" encoding="utf-8"?>')
    ..write('<methodResponse><fault>');
  _writeXmlValue(sb, <String, Object?>{'faultCode': code, 'faultString': message}, 0);
  sb.write('</fault></methodResponse>');
  return sb.toString();
}

void _writeXmlValue(StringBuffer sb, Object? value, int depth) {
  if (depth > trackmaniaMaxXmlDepth) {
    sb.write('<value><string></string></value>');
    return;
  }
  sb.write('<value>');
  if (value is bool) {
    sb.write('<boolean>${value ? 1 : 0}</boolean>');
  } else if (value is int) {
    sb.write('<int>$value</int>');
  } else if (value is double) {
    sb.write('<double>$value</double>');
  } else if (value is List) {
    sb.write('<array><data>');
    for (final item in value) {
      _writeXmlValue(sb, item, depth + 1);
    }
    sb.write('</data></array>');
  } else if (value is Map) {
    sb.write('<struct>');
    value.forEach((k, v) {
      sb
        ..write('<member><name>')
        ..write(_xmlEscape('$k'))
        ..write('</name>');
      _writeXmlValue(sb, v, depth + 1);
      sb.write('</member>');
    });
    sb.write('</struct>');
  } else {
    sb
      ..write('<string>')
      ..write(_xmlEscape(value == null ? '' : '$value'))
      ..write('</string>');
  }
  sb.write('</value>');
}

String _xmlEscape(String s) {
  final sb = StringBuffer();
  for (final code in s.runes) {
    if (code < 0x20 && code != 0x09 && code != 0x0A && code != 0x0D) continue;
    switch (code) {
      case 0x26:
        sb.write('&amp;');
      case 0x3C:
        sb.write('&lt;');
      case 0x3E:
        sb.write('&gt;');
      case 0x22:
        sb.write('&quot;');
      case 0x27:
        sb.write('&apos;');
      default:
        sb.writeCharCode(code);
    }
  }
  return sb.toString();
}

String _xmlUnescape(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]{1,6}|#\d{1,7}|amp|lt|gt|quot|apos);'), (m) {
    final ent = m.group(1)!;
    switch (ent) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
      default:
        final code = ent.startsWith('#x')
            ? int.tryParse(ent.substring(2), radix: 16)
            : int.tryParse(ent.substring(1));
        if (code == null || code <= 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) {
          return '';
        }
        return String.fromCharCode(code);
    }
  });
}

/// Decodes an XML-RPC `<methodResponse>` string into a [GbxRpcResult], or null when malformed.
GbxRpcResult? gbxDecodeResponse(String xml) {
  if (xml.isEmpty || xml.length > trackmaniaMaxFrame) return null;
  final p = _XmlRpcParser(xml);
  return p.parseResponse();
}

class _XmlRpcParser {
  _XmlRpcParser(this.src);
  final String src;
  int pos = 0;
  int _steps = 0;
  static const int _maxSteps = 200000;

  void _step() {
    if (++_steps > _maxSteps) throw const FormatException('XML-RPC limit');
  }

  void _skipWsAndMeta() {
    while (pos < src.length) {
      _step();
      final c = src.codeUnitAt(pos);
      if (c <= 0x20) {
        pos++;
        continue;
      }
      if (src.startsWith('<?', pos)) {
        final end = src.indexOf('?>', pos + 2);
        if (end < 0) throw const FormatException('unterminated processing instruction');
        pos = end + 2;
        continue;
      }
      if (src.startsWith('<!--', pos)) {
        final end = src.indexOf('-->', pos + 4);
        if (end < 0) throw const FormatException('unterminated comment');
        pos = end + 3;
        continue;
      }
      break;
    }
  }

  // Returns (tagName, isClosing, isSelfClosing).
  (String, bool, bool)? _readTag() {
    _skipWsAndMeta();
    if (pos >= src.length || src.codeUnitAt(pos) != 0x3C) return null;
    final close = src.indexOf('>', pos + 1);
    if (close < 0) throw const FormatException('unterminated tag');
    var inner = src.substring(pos + 1, close).trim();
    pos = close + 1;
    if (inner.isEmpty) throw const FormatException('empty tag');
    final closing = inner.startsWith('/');
    if (closing) inner = inner.substring(1).trim();
    final selfClosing = !closing && inner.endsWith('/');
    if (selfClosing) inner = inner.substring(0, inner.length - 1).trim();
    final sp = inner.indexOf(RegExp(r'\s'));
    final name = sp < 0 ? inner : inner.substring(0, sp);
    return (name, closing, selfClosing);
  }

  String _peekTagName() {
    final saved = pos;
    try {
      final t = _readTag();
      return t == null ? '' : (t.$2 ? '/${t.$1}' : t.$1);
    } finally {
      pos = saved;
    }
  }

  String _readTextUntilTag() {
    final start = pos;
    final lt = src.indexOf('<', pos);
    if (lt < 0) {
      pos = src.length;
      return _xmlUnescape(src.substring(start));
    }
    pos = lt;
    return _xmlUnescape(src.substring(start, lt));
  }

  void _expectClose(String name) {
    final t = _readTag();
    if (t == null || !t.$2 || t.$1 != name) {
      throw FormatException('expected </$name>');
    }
  }

  GbxRpcResult? parseResponse() {
    try {
      final root = _readTag();
      if (root == null || root.$2 || root.$1 != 'methodResponse') return null;
      if (root.$3) return const GbxRpcResult.ok(null);
      final next = _readTag();
      if (next == null || next.$2) return null;
      if (next.$1 == 'fault') {
        if (next.$3) return const GbxRpcResult.fault(GbxRpcFault(-1, 'Unknown fault'));
        final v = _parseValue(0);
        _expectClose('fault');
        if (v is Map) {
          final code = v['faultCode'] is int ? v['faultCode'] as int : (int.tryParse('${v['faultCode'] ?? ''}') ?? -1);
          final msg = '${v['faultString'] ?? 'XML-RPC fault'}';
          return GbxRpcResult.fault(GbxRpcFault(code, msg));
        }
        return const GbxRpcResult.fault(GbxRpcFault(-1, 'XML-RPC fault'));
      }
      if (next.$1 == 'params') {
        if (next.$3) return const GbxRpcResult.ok(null);
        final pTag = _readTag();
        if (pTag == null || pTag.$2 || pTag.$1 != 'param') return null;
        if (pTag.$3) return const GbxRpcResult.ok(null);
        final v = _parseValue(0);
        _expectClose('param');
        _expectClose('params');
        return GbxRpcResult.ok(v);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  Object? _parseValue(int depth) {
    if (depth > trackmaniaMaxXmlDepth) throw const FormatException('XML-RPC depth exceeded');
    final vTag = _readTag();
    if (vTag == null || vTag.$2 || vTag.$1 != 'value') {
      throw const FormatException('expected <value>');
    }
    if (vTag.$3) return '';
    // Bare text inside <value>...</value> (no nested type tag) is a string per XML-RPC spec.
    final beforeWs = pos;
    _skipWsAndMeta();
    if (pos < src.length && src.codeUnitAt(pos) != 0x3C) {
      pos = beforeWs;
      final text = _readTextUntilTag();
      _expectClose('value');
      return text;
    }
    final peek = _peekTagName();
    if (peek == '/value') {
      pos = beforeWs;
      final text = _readTextUntilTag();
      _expectClose('value');
      return text;
    }
    final typeTag = _readTag();
    if (typeTag == null || typeTag.$2) throw const FormatException('expected value type');
    final Object? result;
    switch (typeTag.$1) {
      case 'string' || 'dateTime.iso8601' || 'base64':
        if (typeTag.$3) {
          result = '';
        } else {
          result = _readTextUntilTag();
          _expectClose(typeTag.$1);
        }
      case 'int' || 'i4' || 'i8':
        if (typeTag.$3) {
          result = 0;
        } else {
          final txt = _readTextUntilTag().trim();
          _expectClose(typeTag.$1);
          result = int.tryParse(txt) ?? 0;
        }
      case 'boolean':
        if (typeTag.$3) {
          result = false;
        } else {
          final txt = _readTextUntilTag().trim().toLowerCase();
          _expectClose('boolean');
          result = txt == '1' || txt == 'true';
        }
      case 'double':
        if (typeTag.$3) {
          result = 0.0;
        } else {
          final txt = _readTextUntilTag().trim();
          _expectClose('double');
          result = double.tryParse(txt) ?? 0.0;
        }
      case 'nil':
        if (!typeTag.$3) _expectClose('nil');
        result = null;
      case 'array':
        result = typeTag.$3 ? <Object?>[] : _parseArray(depth + 1);
      case 'struct':
        result = typeTag.$3 ? <String, Object?>{} : _parseStruct(depth + 1);
      default:
        throw FormatException('unknown XML-RPC type ${typeTag.$1}');
    }
    _expectClose('value');
    return result;
  }

  List<Object?> _parseArray(int depth) {
    final out = <Object?>[];
    final dataTag = _readTag();
    if (dataTag == null || dataTag.$2 || dataTag.$1 != 'data') {
      throw const FormatException('expected <data>');
    }
    if (!dataTag.$3) {
      while (true) {
        _step();
        final next = _peekTagName();
        if (next == '/data') {
          _readTag();
          break;
        }
        if (next != 'value') throw const FormatException('expected <value> in <data>');
        out.add(_parseValue(depth));
      }
    }
    _expectClose('array');
    return out;
  }

  Map<String, Object?> _parseStruct(int depth) {
    final out = <String, Object?>{};
    while (true) {
      _step();
      final next = _peekTagName();
      if (next == '/struct') {
        _readTag();
        break;
      }
      final mTag = _readTag();
      if (mTag == null || mTag.$2 || mTag.$1 != 'member') {
        throw const FormatException('expected <member>');
      }
      if (mTag.$3) continue;
      String? key;
      Object? val;
      while (true) {
        _step();
        final mn = _peekTagName();
        if (mn == '/member') {
          _readTag();
          break;
        }
        if (mn == 'name') {
          final nTag = _readTag()!;
          if (nTag.$3) {
            key = '';
          } else {
            key = _readTextUntilTag();
            _expectClose('name');
          }
        } else if (mn == 'value') {
          val = _parseValue(depth);
        } else {
          throw FormatException('unexpected <$mn> in <member>');
        }
      }
      if (key != null) out[key] = val;
    }
    return out;
  }
}

/// Low-level GBXRemote 2 TCP framing helper shared by server queries and RCON.
class GbxSession {
  GbxSession(this.link, this.clock);

  final TcpLink link;
  final Clock clock;
  final List<int> _buf = [];
  int _seq = 0;

  static const int _readChunk = 65536;

  Future<Uint8List?> _readExact(int n, int until) async {
    while (_buf.length < n) {
      final left = until - clock.nowMs();
      if (left <= 0) return null;
      final need = n - _buf.length;
      final chunk = await link.read(need < _readChunk ? need : _readChunk, left);
      if (chunk == null || chunk.isEmpty) return null;
      _buf.addAll(chunk);
      if (_buf.length > trackmaniaMaxFrame + _readChunk) return null;
    }
    final out = Uint8List.fromList(_buf.sublist(0, n));
    _buf.removeRange(0, n);
    return out;
  }

  /// Reads and verifies the server's `"GBXRemote 2"` greeting header.
  Future<bool> readHandshake(int timeoutMs) async {
    final until = clock.nowMs() + timeoutMs;
    final lenBytes = await _readExact(4, until);
    if (lenBytes == null) return false;
    final len = ByteData.sublistView(lenBytes).getUint32(0, Endian.little);
    if (len != trackmaniaHandshake.length) return false;
    final hdr = await _readExact(len, until);
    if (hdr == null) return false;
    return ascii.decode(hdr, allowInvalid: true) == trackmaniaHandshake;
  }

  /// Sends one XML-RPC method call and awaits its matching response handle, skipping server callbacks.
  Future<GbxRpcResult?> call(String method, [List<Object?> params = const [], int timeoutMs = trackmaniaQueryTimeoutMs]) async {
    _seq = (_seq + 1) & 0x7FFFFFFF;
    if (_seq == 0) _seq = 1;
    final handle = trackmaniaHandleBase | _seq;
    await link.write(gbxFramePacket(handle, gbxEncodeCall(method, params)));
    final until = clock.nowMs() + timeoutMs;
    var skipped = 0;
    while (skipped <= trackmaniaMaxCallbacksSkipped) {
      final hdr = await _readExact(8, until);
      if (hdr == null) return null;
      final bd = ByteData.sublistView(hdr);
      final size = bd.getUint32(0, Endian.little);
      final respHandle = bd.getUint32(4, Endian.little);
      if (size == 0 || size > trackmaniaMaxFrame) return null;
      final body = await _readExact(size, until);
      if (body == null) return null;
      // Server callbacks always clear bit 31 (< 0x80000000); skip them safely.
      if ((respHandle & trackmaniaHandleBase) == 0) {
        skipped++;
        continue;
      }
      if (respHandle != handle) return null;
      return gbxDecodeResponse(utf8.decode(body, allowMalformed: true));
    }
    return null;
  }
}

/// Complete GBXRemote 2 query snapshot: server record, players, and detail rules.
class TrackmaniaQueryResult {
  const TrackmaniaQueryResult(this.record, this.players, this.rules, {this.playersReceived = true});
  final ServerRecord record;
  final List<PlayerInfo> players;
  final List<(String, String)> rules;
  final bool playersReceived;
}

/// Queries a TrackMania dedicated server over GBXRemote 2 TCP XML-RPC.
Future<TrackmaniaQueryResult?> trackmaniaQuery(
  QueryEnv env,
  GameDef d,
  String ip,
  int qport, {
  int? gamePort,
  int timeoutMs = trackmaniaQueryTimeoutMs,
}) async {
  if (qport < 1 || qport > 65535) return null;
  final sw = Watch(env.clock);
  final link = await env.net.tcp(ip, qport, timeoutMs);
  if (link == null) return null;
  try {
    final gbx = GbxSession(link, env.clock);
    if (!await gbx.readHandshake(timeoutMs)) return null;
    final ping = sw.ms < 1 ? 1 : sw.ms;

    // Try unauthenticated GetServerOptions first; if server requires User auth, fall back to default User/User.
    var optRes = await gbx.call('GetServerOptions', const [], timeoutMs);
    if (optRes == null) return null;
    if (optRes.isFault) {
      final auth = await gbx.call('Authenticate', const ['User', 'User'], timeoutMs);
      if (auth == null || auth.isFault || auth.value != true) return null;
      optRes = await gbx.call('GetServerOptions', const [], timeoutMs);
      if (optRes == null || optRes.isFault) return null;
    }

    final opts = optRes.value is Map ? (optRes.value as Map).cast<String, Object?>() : const <String, Object?>{};
    var name = stripTrackmaniaCodes('${opts['Name'] ?? ''}');
    if (name.isEmpty) {
      final nameRes = await gbx.call('GetServerName', const [], timeoutMs);
      if (nameRes != null && !nameRes.isFault && nameRes.value is String) {
        name = stripTrackmaniaCodes(nameRes.value as String);
      }
    }
    final maxPlayers = _intOf(opts['CurrentMaxPlayers']) ?? _intOf(opts['NextMaxPlayers']) ?? 0;
    final password = '${opts['Password'] ?? ''}'.isNotEmpty;
    final comment = stripTrackmaniaCodes('${opts['Comment'] ?? ''}');
    final maxSpec = _intOf(opts['CurrentMaxSpectators']);

    final rules = <(String, String)>[];
    final raw = ciMap<String>()..['engine'] = 'gbxremote2';

    var version = '';
    final verRes = await gbx.call('GetVersion', const [], timeoutMs);
    if (verRes != null && !verRes.isFault && verRes.value is Map) {
      final vm = (verRes.value as Map).cast<String, Object?>();
      final vName = '${vm['Name'] ?? ''}'.trim();
      final vVer = '${vm['Version'] ?? ''}'.trim();
      final vBuild = '${vm['Build'] ?? ''}'.trim();
      version = vVer.isNotEmpty ? vVer : vName;
      if (vName.isNotEmpty) {
        raw['tm_name'] = vName;
        rules.add(('server', vName));
      }
      if (vBuild.isNotEmpty) {
        raw['build'] = vBuild;
        rules.add(('build', vBuild));
      }
    }

    final statusRes = await gbx.call('GetStatus', const [], timeoutMs);
    if (statusRes != null && !statusRes.isFault && statusRes.value is Map) {
      final sm = (statusRes.value as Map).cast<String, Object?>();
      final stName = '${sm['Name'] ?? ''}'.trim();
      if (stName.isNotEmpty) rules.add(('status', stName));
    }

    var mapName = '';
    var chRes = await gbx.call('GetCurrentChallengeInfo', const [], timeoutMs);
    if (chRes == null || chRes.isFault) {
      chRes = await gbx.call('GetCurrentMapInfo', const [], timeoutMs);
    }
    if (chRes != null && !chRes.isFault && chRes.value is Map) {
      final cm = (chRes.value as Map).cast<String, Object?>();
      mapName = stripTrackmaniaCodes('${cm['Name'] ?? ''}');
      final author = stripTrackmaniaCodes('${cm['Author'] ?? ''}');
      final envName = '${cm['Environnement'] ?? cm['Environment'] ?? ''}'.trim();
      final mood = '${cm['Mood'] ?? ''}'.trim();
      if (author.isNotEmpty) rules.add(('author', author));
      if (envName.isNotEmpty) {
        raw['environment'] = envName;
        rules.add(('environment', envName));
      }
      if (mood.isNotEmpty) rules.add(('mood', mood));
    }

    var mode = '';
    final giRes = await gbx.call('GetGameInfos', const [], timeoutMs);
    if (giRes != null && !giRes.isFault && giRes.value is Map) {
      final gm = (giRes.value as Map).cast<String, Object?>();
      final cur = gm['CurrentGameInfos'] is Map ? (gm['CurrentGameInfos'] as Map).cast<String, Object?>() : gm;
      final modeCode = _intOf(cur['GameMode']);
      if (modeCode != null) mode = trackmaniaModeName(modeCode);
    }

    final players = <PlayerInfo>[];
    final plRes = await gbx.call('GetPlayerList', const [255, 0], timeoutMs);
    final playersReceived = plRes != null && !plRes.isFault && plRes.value is List;
    if (playersReceived) {
      for (final entry in (plRes.value as List).take(255)) {
        if (entry is! Map) continue;
        final pm = entry.cast<String, Object?>();
        final login = '${pm['Login'] ?? ''}'.trim();
        final nick = stripTrackmaniaCodes('${pm['NickName'] ?? ''}');
        final display = nick.isNotEmpty ? nick : login;
        if (display.isEmpty) continue;
        final ladder = _intOf(pm['LadderRanking']) ?? 0;
        final spec = (_intOf(pm['SpectatorStatus']) ?? 0) > 0;
        final teamId = _intOf(pm['TeamId']) ?? -1;
        final team = teamId == 0 ? 'Blue' : (teamId == 1 ? 'Red' : '');
        players.add(PlayerInfo(display, ladder, spec ? 'Spec' : login, team: team));
      }
    }

    var resolvedGamePort = gamePort ?? (qport >= trackmaniaDefaultXmlRpcPort && qport <= trackmaniaDefaultXmlRpcPort + 49
        ? trackmaniaDefaultGamePort + (qport - trackmaniaDefaultXmlRpcPort)
        : qport);
    final sysRes = await gbx.call('GetSystemInfo', const [], timeoutMs);
    if (sysRes != null && !sysRes.isFault && sysRes.value is Map) {
      final sys = (sysRes.value as Map).cast<String, Object?>();
      final p = _intOf(sys['Port']);
      if (p != null && p >= 1 && p <= 65535) resolvedGamePort = p;
      final sLogin = '${sys['ServerLogin'] ?? ''}'.trim();
      final p2p = _intOf(sys['P2PPort']);
      if (sLogin.isNotEmpty) {
        raw['server_login'] = sLogin;
        rules.add(('serverLogin', sLogin));
      }
      if (p2p != null && p2p > 0) rules.add(('p2pPort', '$p2p'));
    }

    if (comment.isNotEmpty) rules.add(('comment', comment));
    if (maxSpec != null) rules.add(('maxSpectators', '$maxSpec'));
    rules.add(('xmlRpcPort', '$qport'));

    final rec = ServerRecord(
      name: name.isNotEmpty ? name : '$ip:$resolvedGamePort',
      game: d.name,
      players: players.length,
      max: maxPlayers.clamp(0, 10000),
      map: mapName,
      mode: mode,
      password: password,
      version: version,
      pingMs: ping,
      host: ip,
      port: resolvedGamePort,
      queryPort: qport,
      raw: raw,
    ).cleaned();

    return TrackmaniaQueryResult(rec, players, rules, playersReceived: playersReceived);
  } finally {
    link.close();
  }
}

int? _intOf(Object? v) => v is int ? v : int.tryParse('${v ?? ''}');

class TrackmaniaFamily extends QueryFamily {
  @override
  String get name => 'trackmania';

  @override
  bool get usesUdp => false;

  @override
  int queryPort(GameDef d, int gamePort) {
    if (gamePort >= trackmaniaDefaultGamePort && gamePort <= trackmaniaDefaultGamePort + 49) {
      return trackmaniaDefaultXmlRpcPort + (gamePort - trackmaniaDefaultGamePort);
    }
    return gamePort;
  }

  @override
  List<Uint8List> probes(GameDef d) => const [];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => null;

  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async =>
      (await trackmaniaQuery(env, d, ep.host, ep.port))?.record;

  @override
  Future<void> live(LiveContext c) async {
    final res = await trackmaniaQuery(c.env, c.d, c.ip, c.qport, gamePort: c.port > 0 ? c.port : null);
    if (res == null) return;
    c.res.info = res.record.copyWith(host: c.host);
    c.res.players = res.players;
    c.res.playersReceived = res.playersReceived;
    c.res.rules.addAll(res.rules);
  }
}
