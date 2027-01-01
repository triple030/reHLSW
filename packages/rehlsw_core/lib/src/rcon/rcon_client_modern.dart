part of 'rcon_client.dart';

/// Modern RCON transports: BattlEye v2 UDP, Hell Let Loose v2/v1 TCP XOR, Rust WebRCON (WebSocket).
extension _RconModern on RconClient {
  static const int _beCommandDeadlineMs = 10000;
  static const int _beMaxPackets = 256;
  static const int _beMaxAcks = 64;
  static const int _wsMaxPongs = 64;
  static const int _wsMaxForeignBytes = 2 * 1024 * 1024;
  static const int _hllV1IdleMs = 600;

  // BattlEye RCON v2 UDP (Arma 2 OA, Arma 3, DayZ)
  Future<UdpLink> _ensureBe() async {
    if (_beUdp != null) return _beUdp!;
    final u = await _udp();
    _beUdp = u;
    _beSeq = 0;
    try {
      await u.send(RconClient.battleyePacket([0xFF, 0x00, ...utf8.encode(_pw)]));
      final until = clock.nowMs() + 5000;
      for (var rx = 0; rx < _beMaxPackets; rx++) {
        final left = until - clock.nowMs();
        if (left <= 0) throw const RconError('The server did not answer the login.');
        final p = await u.receive(left);
        if (p == null) throw const RconError('The server did not answer the login.');
        final pay = RconClient.parseBattleyePacket(p);
        if (pay == null || pay.length < 3 || pay[1] != 0x00) continue;
        if (pay[2] == 0x01) {
          _beLastMs = clock.nowMs();
          return u;
        }
        throw const RconError('Wrong Rcon password.');
      }
      throw const RconError('Invalid answer from the server.');
    } on Object {
      _beUdp?.close();
      _beUdp = null;
      rethrow;
    }
  }

  Future<String> _be(String cmd, {bool allowReconnect = true, bool allowRetry = true}) async {
    final isPositionalRemove = cmd.trimLeft().toLowerCase().startsWith('removeban ');
    final canRetry = allowRetry && !isPositionalRemove;
    final wasOpen = _beUdp != null;
    final idleMs = wasOpen ? clock.nowMs() - _beLastMs : 0;
    final u = await _ensureBe();
    final seq = _beSeq;
    _beSeq = (_beSeq + 1) & 0xFF;
    try {
      final reqPkt = RconClient.battleyePacket([0xFF, 0x01, seq, ...utf8.encode(cmd)]);
      final parts = <int, Uint8List>{};
      int? total;
      var gotAny = false;
      final hardUntil = clock.nowMs() + _beCommandDeadlineMs;
      var rxPackets = 0;
      var acks = 0;
      var rxBytes = 0;

      // Retransmit once with the same sequence byte if no response arrives on the first UDP send,
      // except for non-idempotent positional commands such as `removeBan <index>`.
      final maxSends = canRetry ? 2 : 1;
      for (var sendTry = 0; sendTry < maxSends && !gotAny; sendTry++) {
        await u.send(reqPkt);
        var until = clock.nowMs() + 3000;
        if (until > hardUntil) until = hardUntil;
        while (rxPackets < _beMaxPackets && rxBytes < rconMaxReadBytes) {
          final limit = until < hardUntil ? until : hardUntil;
          final left = limit - clock.nowMs();
          if (left <= 0) break;
          final p = await u.receive(left);
          if (p == null) break;
          rxPackets++;
          rxBytes += p.length;
          final pay = RconClient.parseBattleyePacket(p);
          if (pay == null || pay.length < 3) continue;
          _beLastMs = clock.nowMs();
          if (pay[1] == 0x02) {
            // Server message packet: acknowledge up to the per-command cap so a hostile server cannot trigger an ACK flood.
            if (acks < _beMaxAcks) {
              acks++;
              await u.send(RconClient.battleyePacket([0xFF, 0x02, pay[2]]));
            }
            continue;
          }
          if (pay[1] != 0x01 || pay[2] != seq) continue;
          if (pay.length >= 6 && pay[3] == 0x00) {
            final pktTotal = pay[4];
            final idx = pay[5];
            if (pktTotal == 0 || idx >= pktTotal || idx >= rconMaxPackets) continue;
            total ??= pktTotal;
            if (total != pktTotal) continue;
            gotAny = true;
            parts[idx] = Uint8List.fromList(Uint8List.sublistView(pay, 6));
            final next = clock.nowMs() + 400;
            until = next < hardUntil ? next : hardUntil;
            if (parts.length >= total) break;
          } else {
            return pay.length > 3 ? utf8.decode(Uint8List.sublistView(pay, 3), allowMalformed: true) : '';
          }
        }
      }
      if (!gotAny) {
        if (wasOpen && allowReconnect && canRetry && idleMs >= 30000) {
          // BattlEye drops idle UDP sessions after ~45 s: reconnect once cleanly and retry.
          _beUdp?.close();
          _beUdp = null;
          _beLastMs = 0;
          return await _be(cmd, allowReconnect: false, allowRetry: allowRetry);
        }
        throw const RconError('No answer from the server.');
      }
      if (total != null && parts.length < total) {
        throw const RconError('Incomplete answer from the server.');
      }
      if (parts.isEmpty) return '';
      final outBytes = BytesBuilder(copy: false);
      final rawCount = total ?? parts.length;
      final count = rawCount < rconMaxPackets ? rawCount : rconMaxPackets;
      for (var i = 0; i < count; i++) {
        final b = parts[i];
        if (b != null && outBytes.length < rconMaxAnswer) {
          final room = rconMaxAnswer - outBytes.length;
          outBytes.add(b.length > room ? Uint8List.sublistView(b, 0, room) : b);
        }
      }
      return utf8.decode(outBytes.takeBytes(), allowMalformed: true);
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }

  // Hell Let Loose RCON (TCP XOR v2 JSON with automatic v1 plain-text fallback)
  Future<Map<String, Object?>> _readHllV2(TcpLink t, List<int> key, int expectedReqId, int until) async {
    for (var frames = 0; frames < rconMaxFrames; frames++) {
      final hdr = ByteData.sublistView(await _readExact(t, 12, until));
      final magic = hdr.getUint32(0, Endian.little);
      final respReqId = hdr.getUint32(4, Endian.little);
      final len = hdr.getUint32(8, Endian.little);
      if (magic != RconClient.hllV2Magic || len > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
      final body = RconClient.hllXor(await _readExact(t, len, until), key);
      if (respReqId != expectedReqId) continue;
      final decoded = boundedJson(utf8.decode(body, allowMalformed: true), maxChars: sourceMaxPacket, maxDepth: 16);
      if (decoded is! Map) throw const RconError('Invalid answer from the server.');
      return decoded.cast<String, Object?>();
    }
    throw const RconError('Invalid answer from the server.');
  }

  Future<void> _drainHllV1(TcpLink t) async {
    _tcpBuf.clear();
    var drained = 0;
    while (drained < sourceMaxPacket) {
      final chunk = await t.read(65536, 0);
      if (chunk == null) break;
      if (chunk.isEmpty) throw const RconError(rconLostMessage);
      drained += chunk.length;
    }
  }

  Future<String> _readHllV1(TcpLink t, List<int> key, int until) async {
    final raw = BytesBuilder(copy: false);
    var first = true;
    if (_tcpBuf.isNotEmpty) {
      final take = _tcpBuf.length > sourceMaxPacket ? sourceMaxPacket : _tcpBuf.length;
      raw.add(_tcpBuf.sublist(0, take));
      _tcpBuf.removeRange(0, take);
      first = false;
    }
    for (var reads = 0; reads < rconMaxFrames && raw.length < sourceMaxPacket; reads++) {
      final left = until - clock.nowMs();
      if (left <= 0) break;
      final waitMs = first ? left : (left < _hllV1IdleMs ? left : _hllV1IdleMs);
      final chunk = await t.read(4096, waitMs);
      if (chunk == null) break;
      if (chunk.isEmpty) {
        if (first) throw const RconError(rconLostMessage);
        break;
      }
      raw.add(chunk);
      first = false;
    }
    if (raw.isEmpty) return '';
    return utf8.decode(RconClient.hllXor(raw.takeBytes(), key), allowMalformed: true);
  }

  Future<TcpLink> _ensureHll() async {
    if (_tcp != null && _hllKey != null) return _tcp!;
    final ip = await _resolve();
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    _tcp = t;
    _tcpBuf.clear();
    _hllReqId = 0;
    _resetReadBudget();
    try {
      final until = clock.nowMs() + 5000;
      // Try HLL RCON v2 first (Update 15+ standard): send ServerConnect unmasked, decode base64 XOR key from contentBody,
      // then send masked Login and read authToken from contentBody.
      final connectReqId = ++_hllReqId;
      await t.write(RconClient.hllV2Packet(connectReqId, const <int>[], 'ServerConnect', ''));
      var isV2 = false;
      final first4 = await _readExact(t, 4, until);
      var magic = ByteData.sublistView(first4).getUint32(0, Endian.little);
      if (magic == RconClient.hllV2Magic) {
        isV2 = true;
      } else {
        // Legacy or dual-mode HLL servers send a 4-byte v1 XOR greeting on accept; check if v2 magic follows it.
        final probeUntil = clock.nowMs() + 1500;
        try {
          final next4 = await _readExact(t, 4, probeUntil < until ? probeUntil : until);
          magic = ByteData.sublistView(next4).getUint32(0, Endian.little);
          isV2 = magic == RconClient.hllV2Magic;
        } on TimeoutException {
          isV2 = false;
        } on RconError {
          isV2 = false;
        }
      }
      if (isV2) {
        final restHdr = ByteData.sublistView(await _readExact(t, 8, until));
        final respId = restHdr.getUint32(0, Endian.little);
        final len = restHdr.getUint32(4, Endian.little);
        if (respId != connectReqId || len < 0 || len > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
        final body = await _readExact(t, len, until);
        final decoded = boundedJson(utf8.decode(body, allowMalformed: true), maxChars: sourceMaxPacket, maxDepth: 16);
        if (decoded is! Map) throw const RconError('Invalid answer from the server.');
        if (decoded['statusCode'] != 200) throw const RconError('Invalid answer from the server.');
        final rawKey = decoded['contentBody'];
        if (rawKey is! String || rawKey.isEmpty) throw const RconError('Invalid answer from the server.');
        final Uint8List key;
        try {
          key = base64Decode(rawKey.trim());
        } on FormatException {
          throw const RconError('Invalid answer from the server.');
        }
        if (key.isEmpty) throw const RconError('Invalid answer from the server.');
        _hllKey = key;

        final loginReqId = ++_hllReqId;
        await t.write(RconClient.hllV2Packet(loginReqId, key, 'Login', _pw));
        final loginResp = await _readHllV2(t, key, loginReqId, until);
        final code = loginResp['statusCode'];
        if (code is int && code == 200) {
          _hllV2 = true;
          final token = loginResp['contentBody'] ?? loginResp['result'];
          _hllToken = '${token ?? ''}';
          return t;
        }
        throw const RconError('Wrong Rcon password.');
      }
      // Server did not reply with v2 magic: reconnect cleanly and log in using HLL RCON v1 plain-text XOR.
      t.close();
      _tcp = null;
      _tcpBuf.clear();
      final t1 = await net.tcp(ip, port, 4000);
      if (t1 == null) throw const RconError('The server does not accept a rcon connection on this port.');
      _tcp = t1;
      final key1 = await _readExact(t1, 4, clock.nowMs() + 5000);
      _hllKey = key1;
      await t1.write(RconClient.hllXor(utf8.encode('login $_pw'), key1));
      final reply = (await _readHllV1(t1, key1, clock.nowMs() + 5000)).trim();
      if (reply.toUpperCase() == 'SUCCESS') {
        _hllV2 = false;
        _hllToken = '';
        return t1;
      }
      throw const RconError('Wrong Rcon password.');
    } on TimeoutException {
      close();
      throw const RconError('The server did not answer the login.');
    } on Object {
      close();
      rethrow;
    }
  }

  Future<String> _hll(String cmd) async {
    final t = await _ensureHll();
    final key = _hllKey!;
    _resetReadBudget();
    if (_hllV2) {
      final Map<String, Object?> resp;
      try {
        final (name, body) = RconClient._hllV2Command(cmd);
        final reqId = ++_hllReqId;
        await t.write(RconClient.hllV2Packet(reqId, key, name, body, authToken: _hllToken));
        resp = await _readHllV2(t, key, reqId, clock.nowMs() + 6000);
        if (resp['statusCode'] is! int) throw const RconError('Invalid answer from the server.');
      } on RconError {
        close();
        rethrow;
      } on Object {
        close();
        throw const RconError(rconLostMessage);
      }
      final statusCode = resp['statusCode']! as int;
      if (statusCode != 200) {
        final msg = '${resp['statusMessage'] ?? ''}'.trim();
        throw RconError(msg.isNotEmpty ? msg : 'HLL RCON error ($statusCode).');
      }
      final result = resp['contentBody'] ?? resp['result'];
      if (result == null) return '${resp['statusMessage'] ?? 'OK'}';
      return result is String ? result : jsonEncode(result);
    }
    try {
      await _drainHllV1(t);
      final wireCmd = RconClient._hllV1Command(cmd, idToName: _hllV1Names);
      await t.write(RconClient.hllXor(utf8.encode(wireCmd), key));
      final reply = await _readHllV1(t, key, clock.nowMs() + 5000);
      if (wireCmd == 'get playerids') {
        _hllV1Names.clear();
        for (final p in parseRconPlayers(reply, protocol: 'HLL').take(512)) {
          if (p.id.isNotEmpty && p.name.isNotEmpty) {
            _hllV1Names[p.id] = p.name;
          }
        }
      }
      return reply;
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }

  // Rust WebRCON (RFC 6455 WebSocket over TCP)
  Future<(bool, int, Uint8List)> _readWsFrame(TcpLink t, int until) async {
    final b = await _readExact(t, 2, until);
    final fin = (b[0] & 0x80) != 0;
    final opcode = b[0] & 0x0F;
    final masked = (b[1] & 0x80) != 0;
    var len = b[1] & 0x7F;
    if (len == 126) {
      final ext = await _readExact(t, 2, until);
      len = (ext[0] << 8) | ext[1];
    } else if (len == 127) {
      final ext = await _readExact(t, 8, until);
      // in two halves: the web has no 64 bit accessor; a length past sourceMaxPacket is refused below either way
      final bd = ByteData.sublistView(ext);
      len = bd.getUint32(0, Endian.big) * 0x100000000 + bd.getUint32(4, Endian.big);
    }
    if (len < 0 || len > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
    final mask = masked ? await _readExact(t, 4, until) : null;
    final data = len == 0 ? Uint8List(0) : await _readExact(t, len, until);
    if (mask != null) {
      for (var i = 0; i < data.length; i++) {
        data[i] ^= mask[i & 3];
      }
    }
    return (fin, opcode, data);
  }

  Future<TcpLink> _ensureWebRcon() async {
    if (_tcp != null) return _tcp!;
    final ip = await _resolve();
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    _tcp = t;
    _tcpBuf.clear();
    _resetReadBudget();
    try {
      final rng = _random ?? RconClient._secureRandom;
      final keyBytes = Uint8List(16);
      for (var i = 0; i < 16; i++) {
        keyBytes[i] = rng.nextInt(256);
      }
      final wsKey = base64Encode(keyBytes);
      final expectedAccept = RconClient.wsAcceptFor(wsKey);
      final safeHost = RegExp(r'^[A-Za-z0-9.\-]+$').hasMatch(host) ? host : ip;
      final req = 'GET /${Uri.encodeComponent(_pw)} HTTP/1.1\r\n'
          'Host: $safeHost:$port\r\n'
          'Upgrade: websocket\r\n'
          'Connection: Upgrade\r\n'
          'Sec-WebSocket-Key: $wsKey\r\n'
          'Sec-WebSocket-Version: 13\r\n\r\n';
      await t.write(utf8.encode(req));
      final until = clock.nowMs() + 5000;
      final headerBytes = <int>[];
      while (headerBytes.length < 8192) {
        final byte = await _readExact(t, 1, until);
        headerBytes.add(byte[0]);
        final n = headerBytes.length;
        if (n >= 4 && headerBytes[n - 4] == 13 && headerBytes[n - 3] == 10 && headerBytes[n - 2] == 13 && headerBytes[n - 1] == 10) {
          final lines = latin1.decode(headerBytes).split('\r\n');
          final statusLine = lines.first;
          if (statusLine.contains(' 401 ') || statusLine.contains(' 403 ') || statusLine.contains(' 404 ')) {
            throw const RconError('Wrong Rcon password.');
          }
          if (!statusLine.startsWith('HTTP/1.') || !statusLine.contains(' 101 ')) {
            throw const RconError('The server refused the WebRCON connection.');
          }
          String? upgradeHdr;
          String? acceptHdr;
          for (final line in lines.skip(1)) {
            final sep = line.indexOf(':');
            if (sep <= 0) continue;
            final k = line.substring(0, sep).trim().toLowerCase();
            final v = line.substring(sep + 1).trim();
            if (k == 'upgrade') {
              upgradeHdr = v.toLowerCase();
            } else if (k == 'sec-websocket-accept') {
              acceptHdr = v;
            }
          }
          if (upgradeHdr != 'websocket' || acceptHdr != expectedAccept) {
            throw const RconError('The server refused the WebRCON connection.');
          }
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

  /// Tries to consume one complete WebSocket frame already buffered in [_tcpBuf]; null when incomplete.
  (bool, int, Uint8List)? _tryConsumeBufferedWsFrame() {
    if (_tcpBuf.length < 2) return null;
    final b0 = _tcpBuf[0];
    final b1 = _tcpBuf[1];
    final fin = (b0 & 0x80) != 0;
    final opcode = b0 & 0x0F;
    final masked = (b1 & 0x80) != 0;
    var len = b1 & 0x7F;
    var off = 2;
    if (len == 126) {
      if (_tcpBuf.length < 4) return null;
      len = (_tcpBuf[2] << 8) | _tcpBuf[3];
      off = 4;
    } else if (len == 127) {
      if (_tcpBuf.length < 10) return null;
      final bd = ByteData.sublistView(Uint8List.fromList(_tcpBuf.sublist(2, 10)));
      len = bd.getUint32(0, Endian.big) * 0x100000000 + bd.getUint32(4, Endian.big);
      off = 10;
    }
    if (len < 0 || len > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
    final maskLen = masked ? 4 : 0;
    final total = off + maskLen + len;
    if (_tcpBuf.length < total) return null;
    final mask = masked ? Uint8List.fromList(_tcpBuf.sublist(off, off + 4)) : null;
    final data = len == 0 ? Uint8List(0) : Uint8List.fromList(_tcpBuf.sublist(off + maskLen, total));
    _tcpBuf.removeRange(0, total);
    if (mask != null) {
      for (var i = 0; i < data.length; i++) {
        data[i] ^= mask[i & 3];
      }
    }
    return (fin, opcode, data);
  }

  /// Drains buffered unsolicited WebSocket frames before sending a new WebRCON command, preserving any partial frame.
  Future<void> _drainWs(TcpLink t) async {
    var drainedBytes = 0;
    var pongs = 0;
    while (drainedBytes < _wsMaxForeignBytes) {
      while (_tcpBuf.length < rconMaxTcpBuf && drainedBytes < _wsMaxForeignBytes) {
        final chunk = await t.read(65536, 0);
        if (chunk == null) break;
        if (chunk.isEmpty) throw const RconError(rconLostMessage);
        if (_tcpBuf.length + chunk.length > rconMaxTcpBuf) throw const RconError('Invalid answer from the server.');
        _tcpBuf.addAll(chunk);
        drainedBytes += chunk.length;
      }
      var consumed = false;
      while (true) {
        final frame = _tryConsumeBufferedWsFrame();
        if (frame == null) break;
        consumed = true;
        final (_, opcode, data) = frame;
        if (opcode == 0x08) throw const RconError(rconLostMessage);
        if (opcode == 0x09 && data.length <= 125 && pongs < _wsMaxPongs) {
          pongs++;
          await t.write(RconClient.wsMaskFrame(data, opcode: 0x0A, random: _random));
        }
      }
      if (!consumed) break;
    }
  }

  Future<String> _webRcon(String cmd) async {
    final t = await _ensureWebRcon();
    _resetReadBudget();
    try {
      await _drainWs(t);
      final id = ++_wsId;
      final payload = utf8.encode(jsonEncode(<String, Object?>{
        'Identifier': id,
        'Message': cmd,
        'Name': 'reHLSW',
      }));
      await t.write(RconClient.wsMaskFrame(payload, random: _random));
      final until = clock.nowMs() + 6000;
      // Fragments of one message, joined up to FIN; sourceMaxPacket bounds the whole message.
      // Foreign-identifier broadcast frames are bounded by the command deadline and a 2 MB byte budget.
      final parts = BytesBuilder(copy: false);
      var inText = false;
      var pongs = 0;
      var foreignBytes = 0;
      while (clock.nowMs() < until) {
        final (fin, opcode, data) = await _readWsFrame(t, until);
        if (opcode == 0x09) {
          foreignBytes += data.length + 2;
          if (foreignBytes > _wsMaxForeignBytes) throw const RconError('Invalid answer from the server.');
          if (data.length <= 125 && pongs < _wsMaxPongs) {
            pongs++;
            await t.write(RconClient.wsMaskFrame(data, opcode: 0x0A, random: _random));
          }
          continue;
        }
        if (opcode == 0x08) {
          close();
          throw const RconError(rconLostMessage);
        }
        if (opcode == 0x01 || opcode == 0x02) {
          parts.clear();
          inText = opcode == 0x01;
        }
        if ((opcode != 0x01 && opcode != 0x00) || !inText) {
          foreignBytes += data.length + 2;
          if (foreignBytes > _wsMaxForeignBytes) throw const RconError('Invalid answer from the server.');
          continue;
        }
        if (parts.length + data.length > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
        parts.add(data);
        if (!fin) continue;
        inText = false;
        final msgBytes = parts.takeBytes();
        final text = utf8.decode(msgBytes, allowMalformed: true);
        final decoded = boundedJson(text, maxChars: sourceMaxPacket, maxDepth: 16);
        if (decoded is! Map) throw const RconError('Invalid answer from the server.');
        if (decoded['Identifier'] == id) {
          return '${decoded['Message'] ?? ''}';
        }
        foreignBytes += msgBytes.length + 2;
        if (foreignBytes > _wsMaxForeignBytes) throw const RconError('Invalid answer from the server.');
      }
      throw const RconError('The server did not answer.');
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }

  // TrackMania GBXRemote 2 (TCP XML-RPC, default port 5000)
  static const Set<String> _gbxSingleStringMethods = {
    'setservername',
    'setservercomment',
    'setserverpassword',
    'setserverpasswordforspectator',
    'chatsendservermessage',
    'chatsend',
    'unban',
    'choosenextchallenge',
    'choosenextmap',
    'addchallenge',
    'addmap',
    'removechallenge',
    'removemap',
  };

  Future<GbxRpcResult> _gbxRpc(TcpLink t, String method, [List<Object?> params = const [], int timeoutMs = 6000]) async {
    var nextSeq = ((_gbxHandle + 1) & 0x7FFFFFFF);
    if (nextSeq == 0) nextSeq = 1;
    final handle = trackmaniaHandleBase | nextSeq;
    _gbxHandle = handle;
    await t.write(gbxFramePacket(handle, gbxEncodeCall(method, params)));
    final until = clock.nowMs() + timeoutMs;
    var skipped = 0;
    while (skipped <= trackmaniaMaxCallbacksSkipped) {
      final hdr = ByteData.sublistView(await _readExact(t, 8, until));
      final size = hdr.getUint32(0, Endian.little);
      final respHandle = hdr.getUint32(4, Endian.little);
      if (size == 0 || size > trackmaniaMaxFrame) {
        throw const RconError('Invalid answer from the server.');
      }
      final body = await _readExact(t, size, until);
      if ((respHandle & trackmaniaHandleBase) == 0) {
        skipped++;
        continue;
      }
      if (respHandle != handle) {
        throw const RconError('Invalid answer from the server.');
      }
      final decoded = gbxDecodeResponse(utf8.decode(body, allowMalformed: true));
      if (decoded == null) {
        throw const RconError('Invalid answer from the server.');
      }
      return decoded;
    }
    throw const RconError('Invalid answer from the server.');
  }

  Future<TcpLink> _ensureGbx(int gen) async {
    if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    if (_tcp != null && _gbxAuthed) return _tcp!;
    final ip = await _resolve();
    if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    if (_closed || gen != _gen) {
      t.close();
      throw const RconError(rconLostMessage);
    }
    _tcp = t;
    _tcpBuf.clear();
    _gbxHandle = trackmaniaHandleBase;
    _gbxAuthed = false;
    _resetReadBudget();
    try {
      final until = clock.nowMs() + 5000;
      final lenBytes = await _readExact(t, 4, until);
      final hLen = ByteData.sublistView(lenBytes).getUint32(0, Endian.little);
      if (hLen != trackmaniaHandshake.length) {
        throw const RconError('Invalid answer from the server.');
      }
      final hdr = await _readExact(t, hLen, until);
      if (ascii.decode(hdr, allowInvalid: true) != trackmaniaHandshake) {
        throw const RconError('Invalid answer from the server.');
      }
      final logins = _user.isNotEmpty ? <String>[_user] : const <String>['SuperAdmin', 'Admin'];
      for (final login in logins) {
        if (_closed || gen != _gen) throw const RconError(rconLostMessage);
        final auth = await _gbxRpc(t, 'Authenticate', [login, _pw]);
        if (_closed || gen != _gen) throw const RconError(rconLostMessage);
        if (!auth.isFault && auth.value == true) {
          _gbxAuthed = true;
          return t;
        }
      }
      throw const RconError('Wrong Rcon password.');
    } on TimeoutException {
      if (identical(_tcp, t)) {
        close();
      } else {
        t.close();
      }
      throw const RconError('The server did not answer the login.');
    } on Object {
      if (identical(_tcp, t)) {
        close();
      } else {
        t.close();
      }
      rethrow;
    }
  }

  static List<Object?> _gbxParseArgs(String rest) {
    final out = <Object?>[];
    final cur = StringBuffer();
    var inQ = false;
    var wasQ = false;
    var hasTok = false;
    void emit() {
      final s = cur.toString();
      if (wasQ) {
        out.add(s);
      } else if (s == 'true') {
        out.add(true);
      } else if (s == 'false') {
        out.add(false);
      } else if (RegExp(r'^-?\d+$').hasMatch(s)) {
        out.add(int.tryParse(s) ?? s);
      } else {
        out.add(s);
      }
      cur.clear();
      wasQ = false;
      hasTok = false;
    }

    for (var i = 0; i < rest.length; i++) {
      final ch = rest[i];
      if (ch == '"') {
        inQ = !inQ;
        wasQ = true;
        hasTok = true;
      } else if (!inQ && (ch == ' ' || ch == '\t')) {
        if (hasTok) emit();
      } else {
        cur.write(ch);
        hasTok = true;
      }
    }
    if (hasTok) emit();
    return out;
  }

  static String _gbxFormatResult(GbxRpcResult res) {
    if (res.isFault) return '${res.fault}';
    final v = res.value;
    if (v == null) return 'OK';
    if (v is bool) return v ? 'OK' : 'false';
    if (v is String) return stripTrackmaniaCodes(v);
    if (v is Map || v is List) return jsonEncode(v);
    return '$v';
  }

  String _recordGbx(GbxRpcResult res) {
    _lastGbxFault = res.isFault ? '${res.fault}' : null;
    _lastGbxBool = res.value is bool ? res.value as bool : null;
    return _gbxFormatResult(res);
  }

  static bool _isGbxUnknownMethod(GbxRpcResult res) {
    if (!res.isFault) return false;
    final f = '${res.fault ?? ''}'.toLowerCase();
    return f.contains('unknown') || f.contains('not defined') || f.contains('-506') || f.contains('method');
  }

  Future<String> _gbxChangeMap(TcpLink t, String fileName, int gen) async {
    final clean = fileName.trim();
    if (clean.isEmpty || clean.codeUnits.any((c) => c < 32)) {
      throw const _GbxLogicalError('Invalid track file name.');
    }
    if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    var choose = await _gbxRpc(t, 'ChooseNextChallenge', [clean]);
    if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    if (_isGbxUnknownMethod(choose)) {
      choose = await _gbxRpc(t, 'ChooseNextMap', [clean]);
      if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    }
    if (choose.isFault || choose.value != true) {
      final reason = choose.isFault ? '${choose.fault}' : 'Track not found in server rotation.';
      throw _GbxLogicalError('Could not select track: $reason');
    }
    var next = await _gbxRpc(t, 'NextChallenge');
    if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    if (_isGbxUnknownMethod(next)) {
      next = await _gbxRpc(t, 'NextMap');
      if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    }
    if (next.isFault || next.value == false) {
      final reason = next.isFault ? '${next.fault}' : 'Server refused to advance track.';
      throw _GbxLogicalError('Could not switch track: $reason');
    }
    return _recordGbx(next);
  }

  Future<String> _gbx(String cmd, int gen) async {
    final t = await _ensureGbx(gen);
    if (_closed || gen != _gen) throw const RconError(rconLostMessage);
    _resetReadBudget();
    try {
      final trimmed = cmd.trim();
      final sp = trimmed.indexOf(' ');
      final head = (sp < 0 ? trimmed : trimmed.substring(0, sp)).trim();
      final rest = sp < 0 ? '' : trimmed.substring(sp + 1).trim();
      final low = head.toLowerCase();

      if (low == 'say' && rest.isNotEmpty) {
        return _recordGbx(await _gbxRpc(t, 'ChatSendServerMessage', [rest]));
      }
      if (low == 'changemap' && rest.isNotEmpty) {
        return await _gbxChangeMap(t, rest, gen);
      }
      if (low == 'next') {
        var r = await _gbxRpc(t, 'NextChallenge');
        if (_isGbxUnknownMethod(r)) r = await _gbxRpc(t, 'NextMap');
        return _recordGbx(r);
      }
      if (low == 'restart') {
        var r = await _gbxRpc(t, 'RestartChallenge');
        if (_isGbxUnknownMethod(r)) r = await _gbxRpc(t, 'RestartMap');
        return _recordGbx(r);
      }
      if (low == 'kick' && rest.isNotEmpty) {
        final s2 = rest.indexOf(' ');
        final login = s2 < 0 ? rest : rest.substring(0, s2).trim();
        final reason = s2 < 0 ? '' : rest.substring(s2 + 1).trim();
        final params = reason.isEmpty ? <Object?>[login] : <Object?>[login, reason];
        return _recordGbx(await _gbxRpc(t, 'Kick', params));
      }
      if (low == 'ban' && rest.isNotEmpty) {
        final s2 = rest.indexOf(' ');
        final login = s2 < 0 ? rest : rest.substring(0, s2).trim();
        final reason = s2 < 0 ? '' : rest.substring(s2 + 1).trim();
        final params = reason.isEmpty ? <Object?>[login] : <Object?>[login, reason];
        return _recordGbx(await _gbxRpc(t, 'Ban', params));
      }
      if (low == 'unban' && rest.isNotEmpty) {
        return _recordGbx(await _gbxRpc(t, 'UnBan', [rest]));
      }
      if (low == 'players') {
        final r = await _gbxRpc(t, 'GetPlayerList', const [255, 0]);
        if (r.isFault) return '${r.fault}';
        final rows = <Map<String, Object?>>[];
        if (r.value is List) {
          for (final item in (r.value as List).take(512)) {
            if (item is! Map) continue;
            final login = '${item['Login'] ?? ''}'.trim();
            final nick = stripTrackmaniaCodes('${item['NickName'] ?? ''}');
            final spec = (item['SpectatorStatus'] is int ? item['SpectatorStatus'] as int : 0) > 0;
            rows.add({
              'DisplayName': nick.isNotEmpty ? nick : login,
              'id': login,
              'Ping': spec ? 'Spec' : '',
              'Address': '',
            });
          }
        }
        return jsonEncode(rows);
      }
      if (low == 'maps') {
        var r = await _gbxRpc(t, 'GetChallengeList', const [512, 0]);
        if (_isGbxUnknownMethod(r)) r = await _gbxRpc(t, 'GetMapList', const [512, 0]);
        if (r.isFault) return '${r.fault}';
        final rows = <Map<String, Object?>>[];
        if (r.value is List) {
          for (final item in (r.value as List).take(512)) {
            if (item is! Map) continue;
            final name = stripTrackmaniaCodes('${item['Name'] ?? ''}').trim();
            final file = '${item['FileName'] ?? ''}'.trim();
            if (file.isEmpty && name.isEmpty) continue;
            rows.add({
              'file': file.isNotEmpty ? file : name,
              'name': name.isNotEmpty ? name : file,
              'id': name.isNotEmpty ? name : file,
            });
          }
        }
        return jsonEncode(rows);
      }
      if (low == 'bans') {
        final r = await _gbxRpc(t, 'GetBanList', const [255, 0]);
        if (r.isFault) return '${r.fault}';
        final rows = <Map<String, Object?>>[];
        if (r.value is List) {
          for (final item in (r.value as List).take(2000)) {
            if (item is! Map) continue;
            final login = '${item['Login'] ?? ''}'.trim();
            final client = stripTrackmaniaCodes('${item['ClientName'] ?? ''}');
            if (login.isNotEmpty) rows.add({'id': login, 'userName': client});
          }
        }
        return jsonEncode(rows);
      }
      if (low == 'status') {
        final nameRes = await _gbxRpc(t, 'GetServerName');
        var chRes = await _gbxRpc(t, 'GetCurrentChallengeInfo');
        if (chRes.isFault) chRes = await _gbxRpc(t, 'GetCurrentMapInfo');
        final stRes = await _gbxRpc(t, 'GetStatus');
        final sName = !nameRes.isFault && nameRes.value is String ? stripTrackmaniaCodes(nameRes.value as String) : '';
        final map = !chRes.isFault && chRes.value is Map ? stripTrackmaniaCodes('${(chRes.value as Map)['Name'] ?? ''}') : '';
        final st = !stRes.isFault && stRes.value is Map ? '${(stRes.value as Map)['Name'] ?? ''}' : '';
        return 'Server: $sName\nMap: $map\nStatus: $st';
      }

      // Direct raw XML-RPC method invocation (e.g. `SetServerName My LAN` or `GetSystemInfo`).
      final List<Object?> params;
      if (rest.isEmpty) {
        params = const [];
      } else if (_gbxSingleStringMethods.contains(low) && !rest.contains('"')) {
        params = [rest];
      } else {
        params = _gbxParseArgs(rest);
      }
      return _recordGbx(await _gbxRpc(t, head, params));
    } on _GbxLogicalError {
      rethrow;
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }
}

/// Logical XML-RPC refusal (fault or `false`) that must NOT close an otherwise healthy GBX TCP connection.
class _GbxLogicalError extends RconError {
  const _GbxLogicalError(super.message);
}
