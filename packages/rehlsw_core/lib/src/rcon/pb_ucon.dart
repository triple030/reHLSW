/// PunkBuster UCON (12-rcon R14c): a console of its own beside the game's rcon, UDP to the game port, answers sent by the
/// server to the address the client states. Checked on a real PunkBuster server v1.458 (Battlefield Vietnam 1.21).
library;

import 'dart:convert';
import 'dart:typed_data';

import '../common/md5.dart';
import '../query/record.dart';
import '../query/transport.dart';
import 'rcon_client.dart' show rconMaxPackets;
import 'rcon_data.dart';
import 'rcon_session.dart';

/// A UDP socket that sends to the server and takes packets from anyone (the client filters); [address] and [port] are the own ones.
abstract class UconSocket extends LogSocket {
  Future<void> send(List<int> b, Endpoint to);
}

const List<int> _magic = [0xFF, 0xFF, 0xFF, 0xFF, 0x50, 0x42, 0x5F, 0x55]; // FF FF FF FF PB_U

/// MD5 with its start words raised by 11v, 71v, 37v, 97v.
Uint8List pbMd5(List<int> data, int v) => md5(data, start: [0x67452301 + 11 * v, 0xEFCDAB89 + 71 * v, 0x98BADCFE + 37 * v, 0x10325476 + 97 * v]);

/// The 624 key bytes of a password: MT19937 seeded with the first word of [pbMd5] (v = 3), the low byte of each word.
Uint8List pbKeystream(List<int> password) {
  final seed = ByteData.sublistView(pbMd5(password, 3)).getUint32(0, Endian.little);
  final mt = List<int>.filled(624, 0);
  mt[0] = seed;
  for (var i = 1; i < 624; i++) {
    mt[i] = (mt[i - 1] * 69069) & 0xFFFFFFFF;
  }
  for (var k = 0; k < 624; k++) {
    final y = (mt[k] & 0x80000000) | (mt[(k + 1) % 624] & 0x7FFFFFFF);
    mt[k] = mt[(k + 397) % 624] ^ (y >> 1) ^ ((y & 1) != 0 ? 0x9908B0DF : 0);
  }
  final out = Uint8List(624);
  for (var k = 0; k < 624; k++) {
    var y = mt[k];
    y ^= y >> 11;
    y ^= (y << 7) & 0x9D2C5680;
    y ^= (y << 15) & 0xEFC60000;
    y ^= y >> 18;
    out[k] = y & 0xFF;
  }
  return out;
}

/// XOR with the key from index 0; only the first 624 bytes (the rest is dropped).
Uint8List pbCrypt(List<int> data, Uint8List ks) {
  final n = data.length < ks.length ? data.length : ks.length;
  return Uint8List.fromList([for (var i = 0; i < n; i++) data[i] ^ ks[i]]);
}

/// One packet to the server.
Uint8List pbUconPacket(int clientId, List<int> serverId, String self, String user, List<int> password, String command, Uint8List ks) {
  final b = BytesBuilder()
    ..add(_magic)
    ..add((ByteData(4)..setUint32(0, clientId & 0xFFFFFFFF, Endian.little)).buffer.asUint8List())
    ..add(serverId);
  if (serverId.every((x) => x == 0)) {
    b.add(Uint8List(16));
  } else {
    b.add(pbCrypt(pbMd5(password, ByteData.sublistView(Uint8List.fromList(serverId)).getUint32(0, Endian.big)), ks));
  }
  b.add(rconBytes('$self;'));
  b.add([for (final c in user.codeUnits) c > 255 ? 0x3F : c]);
  b.addByte(0x3B);
  if (command.isEmpty) {
    b.addByte(0);
  } else {
    b.add(pbCrypt([for (final c in command.codeUnits) c > 255 ? 0x3F : c, 0], ks));
  }
  return b.takeBytes();
}

class PbUcon {
  /// [self]: `IP:PORT` the server sends its answers to; empty = the socket's own address and port. [clientId]: fixed for tests.
  PbUcon(this.socket, this.clock, this.server, String user, String password, {String self = '', int? clientId})
      : _user = user.trim(),
        _pw = [for (final c in password.codeUnits) c > 255 ? 0x3F : c],
        _self = self.trim() {
    if (_user.isEmpty) throw const RconError('PunkBuster UCON needs a user name.');
    if (password.isEmpty) throw const RconError('Enter the rcon password.');
    if (_user.length > maxField || password.length > maxField || _self.length > maxField) throw const RconError('User name, password and address: 64 characters at most.');
    if (RegExp(r'[;\x00-\x1F]').hasMatch(_user)) throw const RconError('The user name must not contain ; or control characters.');
    final e = rconPasswordError(password);
    if (e != null) throw RconError(e);
    _ks = pbKeystream(_pw);
    _clientId = (clientId ?? clock.nowMs() + 1) & 0xFFFFFFFF;
  }

  static const int maxField = 64, maxCommand = 600, tries = 5, retryMs = 1000, firstMs = 2500, quietMs = 500;
  final UconSocket socket;
  final Clock clock;
  final Endpoint server;
  final String _user, _self;
  final List<int> _pw;
  late final Uint8List _ks;
  late final int _clientId;
  List<int> _sid = const [0, 0, 0, 0];
  bool _connected = false;

  String get self => _self.isNotEmpty ? _self : '${socket.address}:${socket.port}';
  bool get connected => _connected;

  /// The payload of a packet of the server for us, else null.
  Uint8List? _take((Uint8List, Endpoint) got) {
    final (p, from) = got;
    if (from.host != server.host || from.port != server.port || p.length < 9) return null;
    if (ByteData.sublistView(p).getUint32(0, Endian.little) != _clientId) return null;
    _sid = p.sublist(4, 8);
    return Uint8List.sublistView(p, 8);
  }

  Future<void> _send(String command) => socket.send(pbUconPacket(_clientId, _sid, self, _user, _pw, command, _ks), server);

  /// The challenge: the empty command, again every second, 5 tries.
  Future<void> connect() async {
    if (_connected) return;
    _sid = const [0, 0, 0, 0];
    for (var t = 0; t < tries; t++) {
      await _send('');
      final until = clock.nowMs() + retryMs;
      while (true) {
        final left = until - clock.nowMs();
        if (left <= 0) break;
        final got = await socket.receive(left);
        if (got == null) break;
        final pay = _take(got);
        if (pay == null) continue;
        if (pay.isNotEmpty && pbCrypt(pay, _ks)[0] != 0) throw const RconError('Wrong Rcon password.');
        _connected = true;
        return;
      }
    }
    throw const RconError('No answer from PunkBuster (UCON off, unknown user, no free session, or the server cannot reach this address).');
  }

  /// One command; the lines of its answer joined by line breaks.
  Future<String> exec(String command) async {
    var cmd = String.fromCharCodes(command.codeUnits.where((c) => c >= 32)).trim();
    if (cmd.isEmpty) return '';
    if (cmd.length > maxCommand) cmd = cmd.substring(0, maxCommand);
    await connect();
    await _send(cmd);
    final lines = <String>[];
    var n = 0;
    // the wait ends at a fixed time: a stranger's packet never moves it (the socket takes packets from anyone)
    var until = clock.nowMs() + firstMs;
    while (n < rconMaxPackets) {
      final left = until - clock.nowMs();
      if (left <= 0) break;
      final got = await socket.receive(left);
      if (got == null) break;
      final pay = _take(got);
      if (pay == null) continue;
      n++;
      until = clock.nowMs() + quietMs;
      final d = pbCrypt(pay, _ks);
      final end = d.indexOf(0);
      if (end < 0) continue;
      lines.add(latin1.decode(Uint8List.sublistView(d, 0, end)));
    }
    return lines.join('\n');
  }

  void close() => socket.close();
}
