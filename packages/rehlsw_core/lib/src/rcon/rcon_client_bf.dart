part of 'rcon_client.dart';

/// Battlefield RCON transports: BF1942/Vietnam TCP, BF2/2142 TCP, Frostbite (BFBC2/BF3/BF4) TCP.
extension _RconBattlefield on RconClient {
  // Battlefield 1942 and Vietnam (R14a), seen on a real 1.61 server: TCP; the server sends a 10 byte key, the login is
  // u32 length + user XOR key + NUL, the same for the password; one byte answers (1 ok, 0 refused). A command is
  // u32 2 | u32 17 | "ConsoleMessage 0" NUL | u32 length | command CR NUL; the answer u32 n | n x (u32 length | text).
  Future<String> _bf(String cmd) async {
    final t = await _ensureBf();
    _resetReadBudget();
    try {
      final body = [...rconBytes(cmd.length > 1000 ? cmd.substring(0, 1000) : cmd), 13, 0];
      final head = rconBytes('ConsoleMessage 0');
      final out = BytesBuilder()
        ..add(RconClient._le32(2))
        ..add(RconClient._le32(head.length + 1))
        ..add(head)
        ..addByte(0)
        ..add(RconClient._le32(body.length))
        ..add(body);
      await t.write(out.takeBytes());
      final until = clock.nowMs() + 6000;
      final n = ByteData.sublistView(await _readExact(t, 4, until)).getUint32(0, Endian.little);
      if (n > rconMaxFrames) throw const RconError('Invalid answer from the server.');
      final sb = StringBuffer();
      for (var i = 0; i < n; i++) {
        final len = ByteData.sublistView(await _readExact(t, 4, until)).getUint32(0, Endian.little);
        if (len > sourceMaxPacket) throw const RconError('Invalid answer from the server.');
        var b = await _readExact(t, len, until);
        if (b.isNotEmpty && b.last == 0) b = Uint8List.sublistView(b, 0, b.length - 1);
        if (sb.length < rconMaxAnswer) {
          if (sb.isNotEmpty) sb.write('\n');
          final line = _decode(b);
          final room = rconMaxAnswer - sb.length;
          if (room > 0) sb.write(line.length > room ? line.substring(0, room) : line);
        }
      }
      return sb.toString();
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }

  Future<TcpLink> _ensureBf() async {
    if (_tcp != null) return _tcp!;
    final ip = await _resolve();
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    _tcp = t;
    _tcpBuf.clear();
    _resetReadBudget();
    try {
      final until = clock.nowMs() + 5000;
      final key = await _readExact(t, 10, until);
      Uint8List enc(String s) {
        final b = rconBytes(s);
        return Uint8List.fromList([...RconClient._le32(b.length + 1), for (var i = 0; i < b.length; i++) b[i] ^ key[i % 10], 0]);
      }

      await t.write(Uint8List.fromList([...enc(_user), ...enc(_pw)]));
      final ok = await _readExact(t, 1, until);
      if (ok[0] == 1) return t;
      throw RconError(ok[0] == 0 ? 'Wrong Rcon user or password (letters only or digits only).' : 'Invalid answer from the server.');
    } on TimeoutException {
      close();
      throw const RconError('The server did not answer the login.');
    } on Object {
      close();
      rethrow;
    }
  }

  // Battlefield 2 and 2142 (R14b), seen on a real 1.5 server with its admin module: TCP; lines up to `### Digest seed: SEED`,
  // login 02 `login` MD5(SEED + password) LF; every answer ends with 04; console commands go through `exec`.

  /// Bytes up to [mark] (taken out with it); more than [max] before it: "Invalid answer from the server.".
  Future<Uint8List> _readTo(TcpLink t, int mark, int max, int until) async {
    while (true) {
      final i = _tcpBuf.indexOf(mark);
      if (i > max) throw const RconError('Invalid answer from the server.');
      if (i >= 0) {
        final out = Uint8List.fromList(_tcpBuf.sublist(0, i));
        _tcpBuf.removeRange(0, i + 1);
        return out;
      }
      if (_tcpBuf.length > max) throw const RconError('Invalid answer from the server.');
      final left = until - clock.nowMs();
      if (left <= 0) throw TimeoutException('read');
      final c = await t.read(65536, left);
      if (c == null) throw TimeoutException('read');
      if (c.isEmpty) throw const RconError(rconLostMessage);
      if (_tcpBuf.length + c.length > rconMaxAnswer + 65536) throw const RconError('Invalid answer from the server.');
      _tcpBuf.addAll(c);
    }
  }

  /// One command line and its answer up to 04, line breaks at its start dropped.
  Future<String> _bf2Send(TcpLink t, String line, int until) async {
    await t.write(Uint8List.fromList([2, ..._enc(line), 10]));
    var s = _decode(await _readTo(t, 4, rconMaxAnswer, until));
    while (s.startsWith('\n') || s.startsWith('\r')) {
      s = s.substring(1);
    }
    return s;
  }

  /// Text to bytes: UTF-8 when the set says so, else Latin-1 with `?` for what it cannot hold.
  List<int> _enc(String s) => set.utf8 ? utf8.encode(s) : [for (final c in s.codeUnits) c > 255 ? 0x3F : c];

  Future<TcpLink> _ensureBf2() async {
    if (_tcp != null) return _tcp!;
    final ip = await _resolve();
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    _tcp = t;
    _tcpBuf.clear();
    _resetReadBudget();
    try {
      final until = clock.nowMs() + 5000;
      String? seed;
      var seen = 0;
      while (seed == null) {
        final ln = latin1.decode(await _readTo(t, 10, RconClient.bf2MaxBanner - seen, until));
        seen += ln.length + 1;
        seed = RconClient._bf2Seed.firstMatch(ln.endsWith('\r') ? ln.substring(0, ln.length - 1) : ln)?.group(1);
      }
      final a = await _bf2Send(t, 'login ${hexOf(md5(utf8.encode(seed + _pw)))}', until);
      if (a.startsWith('Authentication successful')) return t;
      throw RconError(a.startsWith('Authentication failed') ? 'Wrong Rcon password.' : 'Invalid answer from the server.');
    } on TimeoutException {
      close();
      throw const RconError('The server did not answer the login.');
    } on Object {
      close();
      rethrow;
    }
  }

  Future<String> _bf2(String cmd) async {
    final t = await _ensureBf2();
    try {
      return await _bf2Send(t, RconClient.bf2Line(cmd), clock.nowMs() + 6000);
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }

  // Frostbite TCP RCON (BFBC2 / BF3 / BF4)
  Future<(int, bool, List<String>)> _readFrostbite(TcpLink t, int until) async {
    final hdr = ByteData.sublistView(await _readExact(t, 12, until));
    final rawSeq = hdr.getUint32(0, Endian.little);
    final total = hdr.getUint32(4, Endian.little);
    final count = hdr.getUint32(8, Endian.little);
    if (total < 12 || total > sourceMaxPacket || count > 8192) throw const RconError('Invalid answer from the server.');
    final body = await _readExact(t, total - 12, until);
    final words = <String>[];
    var off = 0;
    for (var i = 0; i < count; i++) {
      if (off + 4 > body.length) throw const RconError('Invalid answer from the server.');
      final len = ByteData.sublistView(body, off, off + 4).getUint32(0, Endian.little);
      off += 4;
      if (len + 1 > body.length - off || body[off + len] != 0) throw const RconError('Invalid answer from the server.');
      words.add(utf8.decode(Uint8List.sublistView(body, off, off + len), allowMalformed: true));
      off += len + 1; // NUL terminator
    }
    return (rawSeq & 0x3FFFFFFF, (rawSeq & 0x40000000) != 0, words);
  }

  Future<List<String>> _bf3Call(TcpLink t, List<String> words, int until) async {
    final seq = ++_bf3Seq & 0x3FFFFFFF;
    await t.write(RconClient.frostbitePacket(seq, words));
    for (var i = 0; i < 256; i++) {
      final (rseq, isResp, rwords) = await _readFrostbite(t, until);
      if (isResp && rseq == seq) return rwords;
    }
    throw const RconError('Invalid answer from the server.');
  }

  Future<TcpLink> _ensureBf3() async {
    if (_tcp != null) return _tcp!;
    final ip = await _resolve();
    final t = await net.tcp(ip, port, 4000);
    if (t == null) throw const RconError('The server does not accept a rcon connection on this port.');
    _tcp = t;
    _tcpBuf.clear();
    _bf3Seq = 0;
    _resetReadBudget();
    try {
      final until = clock.nowMs() + 5000;
      final saltResp = await _bf3Call(t, const ['login.hashed'], until);
      if (saltResp.length >= 2 && saltResp[0] == 'OK') {
        final hexSalt = saltResp[1].trim();
        if (hexSalt.length.isOdd || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hexSalt)) {
          throw const RconError('Invalid answer from the server.');
        }
        final salt = [for (var i = 0; i < hexSalt.length; i += 2) int.parse(hexSalt.substring(i, i + 2), radix: 16)];
        final hash = hexOf(md5([...salt, ...utf8.encode(_pw)])).toUpperCase();
        final auth = await _bf3Call(t, ['login.hashed', hash], until);
        if (auth.isNotEmpty && auth[0] == 'OK') return t;
        if (auth.isNotEmpty && auth[0] == 'PasswordNotSet') throw const RconError('Rcon is not enabled on the server.');
        throw const RconError('Wrong Rcon password.');
      }
      if (saltResp.isNotEmpty && saltResp[0] == 'PasswordNotSet') throw const RconError('Rcon is not enabled on the server.');
      // Plain text only for a server without the hashed login; any other answer would be a downgrade.
      if (saltResp.isEmpty || saltResp[0] != 'UnknownCommand') throw const RconError('Invalid answer from the server.');
      final plain = await _bf3Call(t, ['login.plainText', _pw], until);
      if (plain.isNotEmpty && plain[0] == 'OK') return t;
      throw const RconError('Wrong Rcon password.');
    } on TimeoutException {
      close();
      throw const RconError('The server did not answer the login.');
    } on Object {
      close();
      rethrow;
    }
  }

  Future<String> _bf3(String cmd) async {
    final t = await _ensureBf3();
    _resetReadBudget();
    try {
      final words = RconClient.frostbiteWords(cmd);
      if (words.isEmpty) return '';
      final resp = await _bf3Call(t, words, clock.nowMs() + 6000);
      _lastBf3Ok = resp.isNotEmpty && resp[0] == 'OK';
      _lastBf3Status = resp.isEmpty ? '' : resp.join(' ');
      if (resp.isEmpty) return '';
      if (resp[0] == 'OK') return resp.length == 1 ? 'OK' : resp.sublist(1).join('\n');
      return resp.join(' ');
    } on RconError {
      close();
      rethrow;
    } on Object {
      close();
      throw const RconError(rconLostMessage);
    }
  }
}
