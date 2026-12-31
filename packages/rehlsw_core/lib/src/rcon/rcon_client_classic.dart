part of 'rcon_client.dart';

/// Classic RCON transports: GoldSrc UDP, Source TCP, Quake 3 / MoHAA UDP, QuakeWorld UDP, PunkBuster UCON, id Tech 4 UDP.
extension _RconClassic on RconClient {
  /// Auth/error replies from GoldSrc, Quake 3 and QuakeWorld are short single-packet notices (1-2 lines),
  /// never multi-line command output such as `status` (which contains attacker-controlled player names).
  /// When [allowDuplicate] is true (GoldSrc echo sentinel sent alongside a command), two identical auth lines also match.
  static String? _authErrorLine(String text, int packetCount, {bool allowDuplicate = false}) {
    if (text.length > 240) return null;
    if (packetCount > 1 && !(allowDuplicate && packetCount == 2)) return null;
    final lines = text.replaceAll('\r', '').split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty) return null;
    if (packetCount == 1) {
      if (lines.length > 2) return null;
      return lines.join('\n').toLowerCase();
    }
    final unique = lines.map((l) => l.toLowerCase()).toSet();
    if (unique.length > 2) return null;
    return unique.join('\n');
  }

  /// Commands that restart, quit, change map, or alter echo/password and must not be followed by an echo sentinel.
  static const Set<String> _hlNoEchoCommands = {
    'quit',
    'exit',
    '_restart',
    'restart',
    'changelevel',
    'changelevel2',
    'map',
    'reload',
    'sv_restart',
    'sv_restartround',
    'rcon_password',
    'echo',
  };

  static const Set<String> _hlReplyCommands = {
    'status',
    'version',
    'maps',
    'listip',
    'listid',
    'stats',
    'users',
    'cmdlist',
    'cvarlist',
    'echo',
  };

  static bool _hlExpectsReply(String cmd) {
    final t = cmd.trim();
    if (t.isEmpty) return false;
    final sp = t.indexOf(RegExp(r'\s'));
    final head = (sp < 0 ? t : t.substring(0, sp)).toLowerCase();
    return _hlReplyCommands.contains(head);
  }

  static bool _hlCanFollowWithEcho(String cmd) {
    final parts = cmd.split(';');
    for (final rawPart in parts) {
      final t = rawPart.trim();
      if (t.isEmpty) continue;
      final sp = t.indexOf(RegExp(r'\s'));
      final head = (sp < 0 ? t : t.substring(0, sp)).toLowerCase();
      if (_hlNoEchoCommands.contains(head)) return false;
    }
    return true;
  }

  /// Finds [marker] only when it occupies a standalone line in [text], allowing optional trailing horizontal
  /// whitespace (`Cmd_Echo_f` in HLDS/ReHLDS always emits `"<marker> \n"`). Returns `(start, end)` span including
  /// trailing spaces and one line terminator, or null when not matched.
  static (int, int)? _matchStandaloneMarker(String text, String marker, {required bool startsAtLineStart}) {
    var from = 0;
    while (true) {
      final idx = text.indexOf(marker, from);
      if (idx < 0) return null;
      final beforeOk = idx == 0
          ? startsAtLineStart
          : (text.codeUnitAt(idx - 1) == 0x0A || text.codeUnitAt(idx - 1) == 0x0D);
      var end = idx + marker.length;
      while (end < text.length && (text.codeUnitAt(end) == 0x20 || text.codeUnitAt(end) == 0x09)) {
        end++;
      }
      final afterOk = end == text.length ||
          text.codeUnitAt(end) == 0x0A ||
          text.codeUnitAt(end) == 0x0D;
      if (beforeOk && afterOk) {
        if (end < text.length && text.codeUnitAt(end) == 0x0D) end++;
        if (end < text.length && text.codeUnitAt(end) == 0x0A) end++;
        return (idx, end);
      }
      from = idx + 1;
    }
  }

  /// Strips the GoldSrc echo sentinel standalone line cleanly from assembled output.
  static String _stripHlEchoMarker(String text, String marker, {int? matchStart, int? matchEnd}) {
    if (matchStart != null && matchEnd != null && matchStart >= 0 && matchEnd <= text.length && matchStart < matchEnd) {
      return text.substring(0, matchStart) + text.substring(matchEnd);
    }
    final m = _matchStandaloneMarker(text, marker, startsAtLineStart: true);
    if (m == null) return text;
    return text.substring(0, m.$1) + text.substring(m.$2);
  }

  String _nextHlEchoMarker() {
    final rng = _random ?? RconClient._secureRandom;
    final buf = StringBuffer('rehlsw-end-');
    for (var i = 0; i < 16; i++) {
      buf.write(rng.nextInt(16).toRadixString(16));
    }
    return buf.toString();
  }

  // GoldSrc (R8 to R11)
  Future<String> _hl(String cmd) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final u = await _udp();
      try {
        var chal = _hlChallenge;
        if (chal == null) {
          await u.send([..._ff, ...ascii.encode('challenge rcon\n')]);
          final p = await u.receive(2000);
          if (p != null && p.length >= 4) {
            final m = RegExp(r'challenge rcon (\d{1,12})').firstMatch(latin1.decode(Uint8List.sublistView(p, 4)));
            if (m != null) chal = m.group(1);
          }
        }
        String rconLine(String c) => chal == null ? 'rcon "$_pw" $c\n' : 'rcon $chal "$_pw" $c\n';
        await u.send([..._ff, ...rconBytes(rconLine(cmd))]);
        final useEcho = hlEchoSentinel && _hlSupportsEcho != false && _hlCanFollowWithEcho(cmd);
        final marker = useEcho ? _nextHlEchoMarker() : '';
        if (useEcho) {
          await u.send([..._ff, ...rconBytes(rconLine('echo $marker'))]);
        }

        final split = _HlSplitReassembler();
        final sb = StringBuffer();
        final deadline = clock.nowMs() + 10000;
        var rawPackets = 0;
        var decodedPackets = 0;
        var totalBytes = 0;
        var foundMarker = false;
        int? markerStart;
        int? markerEnd;
        var tail = '';
        var tailAtLineStart = true;
        final tailKeep = marker.length + 16;

        while (rawPackets < rconHlMaxPackets && totalBytes < rconHlMaxBytes) {
          final left = deadline - clock.nowMs();
          if (left <= 0) break;
          final waitMs = rawPackets == 0
              ? 2500
              : (foundMarker ? 200 : (useEcho ? 1500 : 200));
          final p = await u.receive(waitMs < left ? waitMs : left);
          if (p == null) break;
          rawPackets++;
          final joined = split.feed(p);
          if (joined == null) continue;
          if (joined.length > 5 &&
              joined[0] == 0xFF &&
              joined[1] == 0xFF &&
              joined[2] == 0xFF &&
              joined[3] == 0xFF &&
              joined[4] == 0x6C) {
            var e = joined.indexOf(0, 5);
            if (e < 0) e = joined.length;
            final sliceLen = e - 5;
            final beforeLen = sb.length;
            var chunk = '';
            if (sliceLen > 0) {
              final room = rconHlMaxBytes - totalBytes;
              final take = sliceLen > room ? room : sliceLen;
              chunk = _decode(Uint8List.sublistView(joined, 5, 5 + take));
              sb.write(chunk);
              totalBytes += take;
            }
            decodedPackets++;
            if (useEcho && !foundMarker && chunk.isNotEmpty) {
              // Check standalone line across packet boundary first, then allow a fresh UDP print packet
              // starting with the echo nonce even if the prior command omitted a trailing newline.
              final window = tail.isEmpty ? chunk : '$tail$chunk';
              final winMatch = _matchStandaloneMarker(window, marker, startsAtLineStart: tailAtLineStart);
              if (winMatch != null) {
                foundMarker = true;
                _hlSupportsEcho = true;
                final winOrigin = beforeLen - tail.length;
                markerStart = winOrigin + winMatch.$1;
                markerEnd = winOrigin + winMatch.$2;
                if (!split.hasPending) break;
              } else {
                final pktMatch = _matchStandaloneMarker(chunk, marker, startsAtLineStart: true);
                if (pktMatch != null && pktMatch.$1 == 0) {
                  foundMarker = true;
                  _hlSupportsEcho = true;
                  markerStart = beforeLen;
                  markerEnd = beforeLen + pktMatch.$2;
                  if (!split.hasPending) break;
                }
              }
              if (window.length <= tailKeep) {
                tail = window;
              } else {
                final drop = window.length - tailKeep;
                final prevChar = window.codeUnitAt(drop - 1);
                tailAtLineStart = prevChar == 0x0A || prevChar == 0x0D;
                tail = window.substring(drop);
              }
            } else if (foundMarker && !split.hasPending) {
              break;
            }
          }
        }

        var t = sb.toString();
        if (foundMarker) {
          t = _stripHlEchoMarker(t, marker, matchStart: markerStart, matchEnd: markerEnd);
        }
        if (split.hasPending) {
          throw const RconError('Incomplete answer from the server.');
        }
        if ((chal == null && t.isEmpty) || (decodedPackets == 0 && (useEcho || _hlExpectsReply(cmd)))) {
          _hlChallenge = null;
          throw const RconError('No answer from the server (wrong port, firewall, or the server is down).');
        }
        final auth = _authErrorLine(t, decodedPackets, allowDuplicate: useEcho);
        if (auth != null) {
          // R11: "No password set" means rcon is off, even when the server also says bad password
          if (auth.contains('no password set') || auth.contains('rcon is not enabled') || auth.contains('no rcon password')) {
            _hlChallenge = null;
            throw const RconError('Rcon is not enabled on the server (no rcon_password set).');
          }
          if (auth.contains('bad rcon_password')) {
            _hlChallenge = null;
            throw const RconError('Wrong Rcon password.');
          }
          if (auth.contains('bad challenge')) {
            _hlChallenge = null;
            continue;
          }
        }
        if (useEcho && !foundMarker && decodedPackets > 0) {
          _hlSupportsEcho = false;
        }
        _hlChallenge = chal;
        return t;
      } finally {
        u.close();
      }
    }
    throw const RconError('The server did not accept the challenge.');
  }

  // Source / CS2 (R14)
  static bool _isSourceSentinelBody(Uint8List rawBody) {
    if (rawBody.isEmpty) return true;
    if (rawBody.length == 2 && rawBody[0] == 0x00 && rawBody[1] == 0x01) return true;
    if (rawBody.length == 1 && rawBody[0] == 0x00) return true;
    return false;
  }

  Future<(int, int, String, Uint8List)> _readSourcePacket(TcpLink t, int until, {int? idleUntil}) async {
    // Only apply the short idle timeout while waiting for the very first byte of a new packet when _tcpBuf is empty.
    if (_tcpBuf.isEmpty && idleUntil != null && idleUntil < until) {
      await _fillTcpBuf(t, 1, idleUntil);
    }
    await _fillTcpBuf(t, 4, until);
    final size = ByteData.sublistView(Uint8List.fromList(_tcpBuf.sublist(0, 4))).getInt32(0, Endian.little);
    if (size < sourceMinPacket || size > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
    final total = 4 + size;
    if (_readBytes + total > rconMaxReadBytes) throw const RconError('Invalid answer from the server.');
    await _fillTcpBuf(t, total, until);
    _readBytes += total;
    final b = Uint8List.fromList(_tcpBuf.sublist(4, total));
    _tcpBuf.removeRange(0, total);
    final bd = ByteData.sublistView(b);
    final id = bd.getInt32(0, Endian.little);
    final type = bd.getInt32(4, Endian.little);
    final rawEnd = size >= 10 ? size - 2 : size;
    final rawBody = rawEnd > 8 ? Uint8List.sublistView(b, 8, rawEnd) : Uint8List(0);
    var e = b.indexOf(0, 8);
    if (e < 0) e = size;
    return (id, type, utf8.decode(Uint8List.sublistView(b, 8, e < 8 ? 8 : e), allowMalformed: true), rawBody);
  }

  Future<TcpLink> _ensureTcp() async {
    if (_tcp != null) return _tcp!;
    final ip = await _resolve();
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    _tcp = t;
    _tcpBuf.clear();
    _resetReadBudget();
    try {
      await t.write(RconClient.sourcePacket(1, 3, _pw));
      final until = clock.nowMs() + 5000;
      for (var packets = 0; packets < rconMaxFrames; packets++) {
        final (id, type, _, _) = await _readSourcePacket(t, until);
        if (type == 2) {
          if (id == -1) throw const RconError('Wrong Rcon password.');
          if (id != 1) throw const RconError('Invalid answer from the server.');
          _sourceAuthed = true;
          return t;
        }
      }
      throw const RconError('Invalid answer from the server.');
    } on TimeoutException {
      close();
      throw const RconError('The server did not answer the login.');
    } on Object {
      close();
      rethrow;
    }
  }

  void _drainTrailingSentinel(int end) {
    if (_tcpBuf.length < 14) return;
    final sz = ByteData.sublistView(Uint8List.fromList(_tcpBuf.sublist(0, 4))).getInt32(0, Endian.little);
    if (sz < sourceMinPacket || sz > 16 || _tcpBuf.length < 4 + sz) return;
    final nextId = ByteData.sublistView(Uint8List.fromList(_tcpBuf.sublist(4, 8))).getInt32(0, Endian.little);
    if (nextId != end) return;
    final bodyEnd = 4 + sz - 2;
    final rawBody = bodyEnd > 12 ? Uint8List.fromList(_tcpBuf.sublist(12, bodyEnd)) : Uint8List(0);
    if (_isSourceSentinelBody(rawBody)) {
      _tcpBuf.removeRange(0, 4 + sz);
    }
  }

  Future<String> _source(String cmd) async {
    final t = await _ensureTcp();
    _resetReadBudget();
    final id = ++_nextId, end = ++_nextId;
    final deferSentinel = gameKey == 'minecraft' || port == 25575;
    try {
      await t.write(RconClient.sourcePacket(id, 2, cmd));
      var sentinelSent = false;
      if (!deferSentinel) {
        await t.write(RconClient.sourcePacket(end, 0, ''));
        sentinelSent = true;
      }
      final outBytes = BytesBuilder(copy: false);
      final until = clock.nowMs() + 6000;
      var gotData = false;
      var finished = false;
      void appendBody(Uint8List rawBody) {
        if (rawBody.isEmpty || outBytes.length >= rconMaxAnswer) return;
        final nul = rawBody.indexOf(0);
        final slice = nul < 0 ? rawBody : Uint8List.sublistView(rawBody, 0, nul);
        if (slice.isEmpty) return;
        final room = rconMaxAnswer - outBytes.length;
        outBytes.add(slice.length > room ? Uint8List.sublistView(slice, 0, room) : slice);
      }

      for (var packets = 0; packets < rconMaxFrames; packets++) {
        // Adaptive idle window: keep a generous 1500 ms wait for Valve SRCDS/CS2 servers that pause between chunks,
        // and drop to 350 ms only after learning this connection does not echo empty sentinel packets.
        // Only apply the short idle timeout when _tcpBuf is empty; mid-packet reads use the full command deadline.
        final int? idleLimit;
        if (!gotData || _tcpBuf.isNotEmpty) {
          idleLimit = null;
        } else {
          final idleMs = _sourceEndsAnswers == false ? 350 : 1500;
          final cand = clock.nowMs() + idleMs;
          idleLimit = cand < until ? cand : until;
        }
        final (int, int, String, Uint8List) pkt;
        try {
          pkt = await _readSourcePacket(t, until, idleUntil: idleLimit);
        } on TimeoutException {
          if (gotData && _tcpBuf.isEmpty) {
            _sourceEndsAnswers = false;
            finished = true;
            break;
          }
          // Timeout fired before any data or mid-packet: close connection so the TCP stream never desyncs.
          rethrow;
        }
        final (pid, type, body, rawBody) = pkt;
        if (pid == end) {
          if (_isSourceSentinelBody(rawBody) || body.startsWith('Unknown request')) {
            _sourceEndsAnswers = true;
            _drainTrailingSentinel(end);
            finished = true;
            break;
          }
          // CS2 stamps real answer packets with the most recently received request ID (`end`).
          if (type == 0) {
            gotData = true;
            appendBody(rawBody);
          }
          continue;
        }
        if (type == 0 && pid == id) {
          gotData = true;
          appendBody(rawBody);
          // MC-87863: Minecraft Java drops the connection if command and end-marker coalesce in one TCP read;
          // wait for the first response packet before sending the empty end-marker packet.
          if (!sentinelSent && _sourceEndsAnswers != false) {
            await t.write(RconClient.sourcePacket(end, 0, ''));
            sentinelSent = true;
          }
        }
      }
      if (!finished) throw const RconError('Invalid answer from the server.');
      return utf8.decode(outBytes.takeBytes(), allowMalformed: true);
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }

  // Quake 3 family (R12)
  // [moh]: Medal of Honor (R12a, seen on a real MoHAA 1.12 server): 02 before `rcon`, answers 01 before `print`
  Future<String> _q3(String cmd, {bool moh = false}) async {
    final pwErr = rconPasswordError(_pw, protocol: moh ? 'MoHAA' : 'Q3');
    if (pwErr != null) throw RconError(pwErr);
    final u = await _udp();
    try {
      await u.send([..._ff, if (moh) 0x02, ...rconBytes('rcon $_pw $cmd')]);
      final packets = await _collect(u, 2500, 500);
      final sb = StringBuffer();
      var accepted = 0;
      for (final p in packets) {
        if (p.length < 4 || p[0] != 0xFF || p[1] != 0xFF || p[2] != 0xFF || p[3] != 0xFF) continue;
        final at = moh && p.length > 4 && p[4] == 0x01 ? 5 : 4;
        if (p.length >= at + 6 && latin1.decode(Uint8List.sublistView(p, at, at + 6)) == 'print\n') {
          final start = at + 6;
          final nul = p.indexOf(0, start);
          final end = nul < 0 ? p.length : nul;
          sb.write(_decode(Uint8List.sublistView(p, start, end)));
          accepted++;
        }
      }
      final s = sb.toString();
      final auth = _authErrorLine(s, accepted);
      if (auth != null) {
        // CoD4X says only "Bad rcon"
        if (auth.contains('bad rconpassword') || auth.contains('bad rcon_password') || auth.startsWith('bad rcon') || auth.contains('invalid password')) {
          throw const RconError('Wrong Rcon password.');
        }
        if (auth.contains('shorter than 8')) {
          throw const RconError('Rcon is not enabled on the server, or its password is shorter than 8 characters.');
        }
        if (auth.contains('no rconpassword set') || auth.contains('rcon is disabled')) {
          throw const RconError('Rcon is not enabled on the server (no rconpassword set).');
        }
      }
      if (accepted == 0 && RegExp(r'^(status|rehlsw_test)').hasMatch(cmd)) throw const RconError('No answer: wrong password, rcon not enabled, or the port is wrong.');
      return s;
    } finally {
      u.close();
    }
  }

  // QuakeWorld UDP RCON: FF FF FF FF "rcon <pw> <cmd>\n", replies FF FF FF FF 'n' <text>
  Future<String> _qw(String cmd) async {
    final pwErr = rconPasswordError(_pw, protocol: 'QW');
    if (pwErr != null) throw RconError(pwErr);
    final u = await _udp();
    try {
      await u.send([..._ff, ...rconBytes('rcon $_pw $cmd\n')]);
      final packets = await _collect(u, 2500, 350);
      final sb = StringBuffer();
      for (final p in packets) {
        if (p.length > 5 && p[0] == 0xFF && p[1] == 0xFF && p[2] == 0xFF && p[3] == 0xFF && p[4] == 0x6E) {
          var e = p.indexOf(0, 5);
          if (e < 0) e = p.length;
          sb.write(_decode(Uint8List.sublistView(p, 5, e)));
        }
      }
      final s = sb.toString();
      final auth = _authErrorLine(s, packets.length);
      if (auth != null) {
        if (auth.contains('bad rcon_password') || auth.contains('bad rcon password') || auth.contains('invalid password')) {
          throw const RconError('Wrong Rcon password.');
        }
        if (auth.contains('rcon is not enabled') || auth.contains('no rcon_password') || auth.contains('no password set')) {
          throw const RconError('Rcon is not enabled on the server (no rcon_password set).');
        }
      }
      if (packets.isEmpty) throw const RconError('No answer from the server.');
      return s;
    } finally {
      u.close();
    }
  }

  // PunkBuster UCON (R14c)
  Future<PbUcon> _ensureUcon() async {
    if (_ucon != null) return _ucon!;
    final opener = _openUcon;
    if (opener == null) throw const RconError('PunkBuster UCON socket is not available.');
    final ip = await _resolve();
    final sock = await opener(ip);
    if (sock == null) throw const RconError('No network address for PunkBuster UCON.');
    try {
      _ucon = PbUcon(sock, clock, Endpoint(ip, port), _user, _pw, self: _uconSelf);
      return _ucon!;
    } on Object {
      sock.close();
      rethrow;
    }
  }

  Future<String> _pbucon(String cmd) async {
    final u = await _ensureUcon();
    try {
      if (!u.connected) await u.connect();
      return await u.exec(cmd);
    } on Object {
      if (!u.connected) close();
      rethrow;
    }
  }

  // id Tech 4 (R13)
  Future<String> _d3(String cmd) async {
    final u = await _udp();
    try {
      await u.send([0xFF, 0xFF, ...rconBytes('rcon\x00$_pw\x00$cmd\x00')]);
      final packets = await _collect(u, 2500, 500);
      final sb = StringBuffer();
      for (final p in packets) {
        if (p.length > 8 && p[0] == 0xFF && p[1] == 0xFF && latin1.decode(Uint8List.sublistView(p, 2, 8)) == 'print\x00') {
          var start = 8;
          // Quake 4 and ETQW insert a 4-byte binary header after "print\0"; Doom 3 starts text immediately at offset 8.
          if (p.length > 12 && ((p[8] < 32 && p[8] != 10 && p[8] != 13 && p[8] != 9) || p[9] == 0 || p[10] == 0 || p[11] == 0)) {
            start = 12;
          }
          var e = p.indexOf(0, start);
          if (e < 0) e = p.length;
          sb
            ..write(utf8.decode(Uint8List.sublistView(p, start, e), allowMalformed: true))
            ..write('\n');
        }
      }
      var s = sb.toString();
      while (s.startsWith('\n')) {
        s = s.substring(1);
      }
      while (s.endsWith('\n')) {
        s = s.substring(0, s.length - 1);
      }
      if (RegExp(r'^#str_\d*04847$').hasMatch(s)) throw const RconError('Wrong rcon password or rcon is not enabled.');
      if (packets.isEmpty) throw const RconError('No answer from the server.');
      return s.isNotEmpty ? '$s\n' : s;
    } finally {
      u.close();
    }
  }
}

/// Bounded GoldSrc UDP split-packet reassembler (`0xFE 0xFF 0xFF 0xFF` + int32 id + 4-bit index/total).
class _HlSplitReassembler {
  static const int _maxDoneIds = 64;
  final Map<int, _HlSplitBucket> _pending = {};
  final Set<int> _doneIds = <int>{};
  int _bufferedBytes = 0;

  bool get hasPending => _pending.isNotEmpty;

  Uint8List? feed(Uint8List packet) {
    if (packet.length < 4 ||
        packet[0] != 0xFE ||
        packet[1] != 0xFF ||
        packet[2] != 0xFF ||
        packet[3] != 0xFF) {
      return packet;
    }
    if (packet.length <= 9) return null;
    final id = ByteData.sublistView(packet, 4, 8).getInt32(0, Endian.little);
    if (_doneIds.contains(id)) return null;
    final meta = packet[8];
    final index = (meta >> 4) & 0x0F;
    final total = meta & 0x0F;
    if (total == 0 || index >= total) return null;

    var bucket = _pending[id];
    if (bucket == null) {
      if (_pending.length >= rconHlMaxSplitIds) return null;
      bucket = _HlSplitBucket(total);
      _pending[id] = bucket;
    } else if (bucket.total != total || bucket.parts.containsKey(index)) {
      return null;
    }

    final payload = Uint8List.sublistView(packet, 9);
    if (_bufferedBytes + payload.length > rconHlMaxSplitBytes) return null;
    bucket.parts[index] = payload;
    bucket.bytes += payload.length;
    _bufferedBytes += payload.length;

    if (bucket.parts.length < bucket.total) return null;
    _pending.remove(id);
    _bufferedBytes -= bucket.bytes;
    if (_doneIds.length >= _maxDoneIds) {
      _doneIds.remove(_doneIds.first);
    }
    _doneIds.add(id);
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < bucket.total; i++) {
      final part = bucket.parts[i];
      if (part == null) return null;
      out.add(part);
    }
    return out.takeBytes();
  }
}

class _HlSplitBucket {
  _HlSplitBucket(this.total);
  final int total;
  final Map<int, Uint8List> parts = {};
  int bytes = 0;
}
