/// The rcon client (12-rcon R5 to R16, R19 to R24): GoldSrc UDP with challenge, Source TCP, Quake 3 family UDP, id Tech 4 UDP,
/// Battlefield 1942/2/Frostbite TCP, BattlEye UDP, HLL TCP, Rust WebRCON; one command at a time with the set's pause,
/// nothing of an answer runs. Network and time are the injected ones of 02.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;
import 'dart:typed_data';

import '../common/bytes.dart';
import '../common/bzip2.dart';
import '../common/ip.dart';
import '../common/json_bounded.dart';
import '../common/md5.dart';
import '../query/record.dart';
import '../query/trackmania.dart';
import '../query/transport.dart';
import 'pb_ucon.dart';
import 'rcon_data.dart';
import 'rcon_parse.dart';

part 'rcon_client_bf.dart';
part 'rcon_client_classic.dart';
part 'rcon_client_modern.dart';

const int rconMaxPackets = 64;
const int rconHlMaxPackets = 512;
const int rconHlMaxBytes = 2 * 1024 * 1024;
const int rconHlMaxSplitIds = 32;
const int rconHlMaxSplitBytes = 256 * 1024;
const int rconMaxFrames = 512;
const int rconMaxReadBytes = 8 * 1024 * 1024;
const int rconMaxTcpBuf = 2 * 1024 * 1024;
const int sourceMinPacket = 10, sourceMaxPacket = 1 << 20;
const List<int> _ff = [0xFF, 0xFF, 0xFF, 0xFF];

final RegExp _badPassword = RegExp(r'(bad|invalid|wrong|incorrect)\W+(rcon[\W_]*)?pass|pass\w*\W+(is\W+)?(bad|invalid|wrong|incorrect)', caseSensitive: false);

/// Answer text of a set without UTF-8 (R8): UTF-8 when the bytes are valid UTF-8 (Steam HLDS, ioquake3), else Latin-1.
String rconText(List<int> b) {
  try {
    return utf8.decode(b);
  } on FormatException {
    return latin1.decode(b);
  }
}

class RconClient {
  RconClient(
    this.net,
    this.clock,
    this.host,
    this.port,
    String password,
    this.set, {
    String user = '',
    Future<UconSocket?> Function(String serverIp)? openUcon,
    String uconSelf = '',
    Random? random,
    this.hlEchoSentinel = false,
    this.goldsrcFallback = false,
    this.gameKey = '',
    this.setKey = '',
  }) : _pw = password,
        _user = user.trim(),
        _openUcon = openUcon,
        _uconSelf = uconSelf.trim(),
        _random = random {
    final e = rconPasswordError(password, protocol: set.protocol);
    if (e != null) throw RconError(e);
    if (set.protocol == 'BF') {
      // R14a: a long user or password crashes old Battlefield 1942 servers (CVE-2003-1355): never sent
      if (_user.isEmpty) throw const RconError('This game needs a rcon user name.');
      if (_user.length > bfMaxLogin || password.length > bfMaxLogin) throw const RconError('User name and password: 32 characters at most.');
    }
    if (set.protocol == 'PBUCON') {
      if (_user.isEmpty) throw const RconError('PunkBuster UCON needs a user name.');
    }
  }

  /// Creates a new [RconClient] with updated metadata/options while preserving private transport hooks (`openUcon`, `random`).
  RconClient copyWith({
    bool? hlEchoSentinel,
    bool? goldsrcFallback,
    String? gameKey,
    String? setKey,
  }) =>
      RconClient(
        net,
        clock,
        host,
        port,
        _pw,
        set,
        user: _user,
        openUcon: _openUcon,
        uconSelf: _uconSelf,
        random: _random,
        hlEchoSentinel: hlEchoSentinel ?? this.hlEchoSentinel,
        goldsrcFallback: goldsrcFallback ?? this.goldsrcFallback,
        gameKey: gameKey ?? this.gameKey,
        setKey: setKey ?? this.setKey,
      );

  /// Longest user name and password sent to a Battlefield 1942 server (R14a).
  static const int bfMaxLogin = 32;

  /// Longest banner before the seed line (R14b).
  static const int bf2MaxBanner = 4096;
  static final RegExp _bf2Seed = RegExp(r'^### Digest seed: ([A-Za-z0-9]{1,64})$');

  /// Hell Let Loose RCON v2 framing magic.
  static const int hllV2Magic = 0xDE450508;

  static final Random _secureRandom = Random.secure();

  final String _user;
  final Future<UconSocket?> Function(String serverIp)? _openUcon;
  final String _uconSelf;
  final Random? _random;
  final Network net;
  final Clock clock;
  final String host;
  final int port;
  final RconSet set;
  final String _pw;

  /// When true, GoldSrc RCON appends a unique `echo rehlsw-end-<nonce>` marker after safe commands.
  final bool hlEchoSentinel;

  /// When true, `connect()` for HL2 falls back to GoldSrc UDP if TCP RCON is refused.
  final bool goldsrcFallback;

  /// Optional catalog game key (e.g. `minecraft`) for protocol-specific wire quirks such as MC-87863.
  final String gameKey;

  /// Optional RCON set key from `_rcon.yml` (e.g. `MINECRAFT`, `ARK`, `ZOMBOID`) for isolated parsing.
  final String setKey;

  String get effectiveSetKey {
    if (setKey.isNotEmpty) return setKey;
    return switch (gameKey.trim().toLowerCase()) {
      'minecraft' => 'MINECRAFT',
      'ark' || 'ark_evolved' => 'ARK',
      'projectzomboid' => 'ZOMBOID',
      _ => '',
    };
  }

  /// Every command and answer for the console: ("> ", command) and ("< ", text); the password is never in it.
  void Function(String dir, String text)? traffic;

  String get protocol => _effectiveProtocol ?? set.protocol;
  bool get supported => rconBuilt.contains(protocol);
  bool get fellBackToGoldSrc => _effectiveProtocol == 'HL' && set.protocol == 'HL2';
  bool? get sourceEndsAnswers => _sourceEndsAnswers;
  String? get resolvedIp => _ip;

  String? _ip;
  String? _effectiveProtocol;
  bool _closed = false;
  int _gen = 0;
  TcpLink? _tcp;
  bool _sourceAuthed = false;
  bool? _sourceEndsAnswers;
  bool? _hlSupportsEcho;
  UdpLink? _beUdp;
  PbUcon? _ucon;
  String? _hlChallenge;
  int _beSeq = 0;
  int _beLastMs = 0;
  int _bf3Seq = 0;
  bool _lastBf3Ok = false;
  String _lastBf3Status = '';
  Uint8List? _hllKey;
  bool _hllV2 = false;
  String _hllToken = '';
  int _hllReqId = 0;
  final Map<String, String> _hllV1Names = <String, String>{};
  int _wsId = 100;
  int _gbxHandle = trackmaniaHandleBase;
  bool _gbxAuthed = false;
  String? _lastGbxFault;
  bool? _lastGbxBool;
  final List<int> _tcpBuf = [];
  int _readBytes = 0;
  int _nextId = 10;
  int? _last;
  Future<void> _gate = Future.value();

  /// Redacts this client's active password from log or status text without exposing the secret.
  String redact(String text) => _pw.isEmpty ? text : text.replaceAll(_pw, '****');

  /// Matches only short 1-2 line error replies so player names in `status` output never trigger bad-password errors.
  static bool _isShortBadPasswordReply(String t) {
    if (t.length > 240) return false;
    final lines = t.replaceAll('\r', '').split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty || lines.length > 2) return false;
    for (final ln in lines) {
      final low = ln.toLowerCase();
      if (low.startsWith('#') || low.startsWith('hostname:') || low.startsWith('map:') || low.startsWith('num score')) {
        return false;
      }
    }
    return _badPassword.hasMatch(lines.join('\n'));
  }

  void close() {
    _closed = true;
    _gen++;
    _tcp?.close();
    _tcp = null;
    _effectiveProtocol = null;
    _sourceAuthed = false;
    _sourceEndsAnswers = null;
    _hlSupportsEcho = null;
    _beUdp?.close();
    _beUdp = null;
    _beLastMs = 0;
    _ucon?.close();
    _ucon = null;
    _hlChallenge = null;
    _hllKey = null;
    _hllV2 = false;
    _hllToken = '';
    _hllV1Names.clear();
    _lastBf3Ok = false;
    _lastBf3Status = '';
    _gbxHandle = trackmaniaHandleBase;
    _gbxAuthed = false;
    _lastGbxFault = null;
    _lastGbxBool = null;
    _tcpBuf.clear();
    _readBytes = 0;
  }

  /// One harmless command (the set's player list, else status); an empty answer or a password complaint is a failed login (R15).
  Future<String> connect() async {
    _closed = false;
    _gen++;
    if (protocol == 'PBUCON') {
      final u = await _ensureUcon();
      try {
        await u.connect();
      } on Object {
        close();
        rethrow;
      }
      return set.cmd('listplayers').isNotEmpty ? await exec(set.cmd('listplayers')) : '';
    }
    if (protocol == 'BE') {
      await _ensureBe();
      return set.cmd('listplayers').isNotEmpty ? await exec(set.cmd('listplayers')) : '';
    }
    if (protocol == 'BF3') {
      await _ensureBf3();
      return set.cmd('listplayers').isNotEmpty ? await exec(set.cmd('listplayers')) : '';
    }
    if (protocol == 'HLL') {
      await _ensureHll();
      return set.cmd('listplayers').isNotEmpty ? await exec(set.cmd('listplayers')) : '';
    }
    if (protocol == 'WEBRCON') {
      await _ensureWebRcon();
      return set.cmd('listplayers').isNotEmpty ? await exec(set.cmd('listplayers')) : '';
    }
    if (protocol == 'GBX') {
      await _ensureGbx(_gen);
      return set.cmd('listplayers').isNotEmpty ? await exec(set.cmd('listplayers')) : '';
    }
    if (protocol == 'HL2') {
      final probe = set.cmd('listplayers').isNotEmpty ? set.cmd('listplayers') : (set.knowsStatus ? 'status' : '');
      try {
        if (probe.isEmpty) {
          await _ensureTcp();
          return '';
        }
        final t = await exec(probe);
        // Source TCP verifies authentication via SERVERDATA_AUTH_RESPONSE (id != -1);
        // never match _badPassword against multi-line command output (player names could contain "wrong pass").
        if (!_sourceAuthed && (t.trim().isEmpty || _isShortBadPasswordReply(t))) {
          throw const RconError('Wrong Rcon password.');
        }
        return t;
      } on RconError catch (tcpErr) {
        if (!goldsrcFallback || tcpErr.message != 'The server does not accept a rcon connection on this port.') {
          rethrow;
        }
        _effectiveProtocol = 'HL';
        try {
          final fallbackProbe = probe.isNotEmpty ? probe : 'status';
          final t = await exec(fallbackProbe);
          if (t.trim().isEmpty || _isShortBadPasswordReply(t)) {
            _effectiveProtocol = null;
            throw const RconError('Wrong Rcon password.');
          }
          return t;
        } on RconError catch (udpErr) {
          _effectiveProtocol = null;
          if (udpErr.message.startsWith('No answer from the server')) {
            throw tcpErr;
          }
          rethrow;
        }
      }
    }
    final t = await exec(set.cmd('listplayers').isNotEmpty ? set.cmd('listplayers') : 'status');
    // Battlefield 1942 and 2 answer their own login (R14a, R14b): an empty player list is no bad password
    if (protocol != 'BF' && protocol != 'BF2' && (t.trim().isEmpty || _isShortBadPasswordReply(t))) {
      throw const RconError('Wrong Rcon password.');
    }
    return t;
  }

  Future<String> version() async {
    final v = parseRconVersion(await exec('version'));
    if (v.isNotEmpty) return v;
    if (set.knowsStatus) {
      return parseRconVersion(await exec('status'));
    }
    return '';
  }

  /// Runs a command (several split by the two characters backslash n), the set's pause kept between an answer and the next command (R5).
  /// When [sensitive] is true, suppresses raw `traffic` callbacks for both outbound commands and inbound replies.
  Future<String> exec(String command, {bool allowRetry = true, bool sensitive = false}) async {
    if (_closed) throw const RconError(rconLostMessage);
    if (!supported) throw RconError(notBuilt(protocol));
    final gen = _gen;
    final out = StringBuffer();
    final rawLines = protocol == 'GBX' ? <String>[command] : command.split(r'\n');
    for (final one in rawLines) {
      final cmd = String.fromCharCodes(one.codeUnits.where((c) => c >= 32 || c == 9)).trim();
      if (cmd.isEmpty) continue;
      if (_closed || gen != _gen) throw const RconError(rconLostMessage);
      final prev = _gate;
      final done = Completer<void>();
      _gate = done.future;
      await prev;
      try {
        if (_closed || gen != _gen) throw const RconError(rconLostMessage);
        final last = _last;
        if (last != null) {
          final wait = set.sendInterval - (clock.nowMs() - last);
          if (wait > 0) await clock.delay(wait);
        }
        if (_closed || gen != _gen) throw const RconError(rconLostMessage);
        if (!sensitive) traffic?.call('> ', cmd);
        if (_closed || gen != _gen) throw const RconError(rconLostMessage);
        _lastBf3Ok = false;
        _lastBf3Status = '';
        _lastGbxFault = null;
        _lastGbxBool = null;
        final text = switch (protocol) {
          'HL' => await _hl(cmd),
          'HL2' => await _source(cmd),
          'Q3' => await _q3(cmd),
          'QW' => await _qw(cmd),
          'BF' => await _bf(cmd),
          'BF2' => await _bf2(cmd),
          'BF3' => await _bf3(cmd),
          'BE' => await _be(cmd, allowRetry: allowRetry),
          'HLL' => await _hll(cmd),
          'WEBRCON' => await _webRcon(cmd),
          'GBX' => await _gbx(cmd, gen),
          'PBUCON' => await _pbucon(cmd),
          'MoHAA' => await _q3(cmd, moh: true),
          _ => await _d3(cmd),
        };
        if (_closed || gen != _gen) throw const RconError(rconLostMessage);
        _last = clock.nowMs();
        if (text.isNotEmpty) {
          if (!sensitive) traffic?.call('< ', text);
          out.write(text);
          if (!text.endsWith('\n')) out.write('\n');
          if (out.length > rconMaxAnswer) break;
        }
      } finally {
        if (gen == _gen) _last ??= clock.nowMs();
        done.complete();
      }
    }
    return out.toString();
  }

  Future<String> _resolve() async {
    if (_ip != null) return _ip!;
    if (parseIPv4(host) != null) return _ip = host;
    final ip = await net.resolve(host, 5000);
    if (ip == null) throw const RconError('Host not found.');
    return _ip = ip;
  }

  Future<UdpLink> _udp() async {
    final u = await net.udp(await _resolve(), port);
    if (u == null) throw const RconError('No answer from the server.');
    return u;
  }

  /// UDP answers: the first within [firstMs], then until [quietMs] pass without one; 64 at most (R7).
  Future<List<Uint8List>> _collect(UdpLink u, int firstMs, int quietMs) async {
    final l = <Uint8List>[];
    while (l.length < rconMaxPackets) {
      final p = await u.receive(l.isEmpty ? firstMs : quietMs);
      if (p == null) break;
      l.add(p);
    }
    return l;
  }

  String _decode(List<int> b) => set.utf8 ? utf8.decode(b, allowMalformed: true) : rconText(b);

  void _resetReadBudget() {
    _readBytes = 0;
  }

  Future<void> _fillTcpBuf(TcpLink t, int need, int until) async {
    if (need < 0 || need > rconMaxTcpBuf) throw const RconError('Invalid answer from the server.');
    while (_tcpBuf.length < need) {
      final left = until - clock.nowMs();
      if (left <= 0) throw TimeoutException('read');
      final c = await t.read(65536, left);
      if (c == null) throw TimeoutException('read');
      if (c.isEmpty) throw const RconError(rconLostMessage);
      if (_tcpBuf.length + c.length > rconMaxTcpBuf) throw const RconError('Invalid answer from the server.');
      _tcpBuf.addAll(c);
    }
  }

  Future<Uint8List> _readExact(TcpLink t, int n, int until) async {
    if (n < 0 || n > rconMaxTcpBuf) throw const RconError('Invalid answer from the server.');
    if (_readBytes + n > rconMaxReadBytes) throw const RconError('Invalid answer from the server.');
    await _fillTcpBuf(t, n, until);
    _readBytes += n;
    final out = Uint8List.fromList(_tcpBuf.sublist(0, n));
    _tcpBuf.removeRange(0, n);
    return out;
  }

  static Uint8List _le32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);

  // Protocol packet encoders / helpers (kept as public statics on RconClient for backwards compatibility).

  static Uint8List sourcePacket(int id, int type, String body) {
    final b = utf8.encode(body);
    final out = ByteData(14 + b.length)
      ..setInt32(0, 10 + b.length, Endian.little)
      ..setInt32(4, id, Endian.little)
      ..setInt32(8, type, Endian.little);
    final u = out.buffer.asUint8List()..setRange(12, 12 + b.length, b);
    return u;
  }

  /// The line sent for [cmd]: a console command (a dot in its first word) through `exec`, else as typed (R14b).
  static String bf2Line(String cmd) {
    final c = cmd.length > 1000 ? cmd.substring(0, 1000) : cmd;
    final sp = c.indexOf(' ');
    return (sp < 0 ? c : c.substring(0, sp)).contains('.') ? 'exec $c' : c;
  }

  static Uint8List frostbitePacket(int seq, List<String> words, {bool response = false, bool fromServer = false}) {
    final wBytes = [for (final w in words) utf8.encode(w)];
    var total = 12;
    for (final wb in wBytes) {
      total += 4 + wb.length + 1;
    }
    final out = BytesBuilder();
    final hdr = ByteData(12)
      ..setUint32(0, (seq & 0x3FFFFFFF) | (response ? 0x40000000 : 0) | (fromServer ? 0x80000000 : 0), Endian.little)
      ..setUint32(4, total, Endian.little)
      ..setUint32(8, words.length, Endian.little);
    out.add(hdr.buffer.asUint8List());
    for (final wb in wBytes) {
      out
        ..add(_le32(wb.length))
        ..add(wb)
        ..addByte(0);
    }
    return out.takeBytes();
  }

  static List<String> frostbiteWords(String cmd) {
    final out = <String>[];
    final cur = StringBuffer();
    var inQ = false;
    var hasTok = false;
    for (var i = 0; i < cmd.length; i++) {
      final ch = cmd[i];
      if (ch == '"') {
        inQ = !inQ;
        hasTok = true;
      } else if (!inQ && (ch == ' ' || ch == '\t')) {
        if (hasTok) {
          out.add(cur.toString());
          cur.clear();
          hasTok = false;
        }
      } else {
        cur.write(ch);
        hasTok = true;
      }
    }
    if (hasTok) out.add(cur.toString());
    return out;
  }

  static Uint8List battleyePacket(List<int> payload) {
    final sum = crc32(payload);
    final out = Uint8List(6 + payload.length);
    out[0] = 0x42; // 'B'
    out[1] = 0x45; // 'E'
    ByteData.sublistView(out, 2, 6).setUint32(0, sum, Endian.little);
    out.setRange(6, out.length, payload);
    return out;
  }

  static Uint8List? parseBattleyePacket(Uint8List raw) {
    if (raw.length < 8 || raw[0] != 0x42 || raw[1] != 0x45) return null;
    final want = ByteData.sublistView(raw, 2, 6).getUint32(0, Endian.little);
    final payload = Uint8List.sublistView(raw, 6);
    if (crc32(payload) != want || payload[0] != 0xFF) return null;
    return payload;
  }

  static Uint8List hllXor(List<int> data, List<int> key) {
    final out = Uint8List(data.length);
    if (key.isEmpty) {
      out.setAll(0, data);
      return out;
    }
    for (var i = 0; i < data.length; i++) {
      out[i] = data[i] ^ key[i % key.length];
    }
    return out;
  }

  static Uint8List hllV2Packet(int reqId, List<int> key, String name, Object contentBody, {String authToken = ''}) {
    final body = utf8.encode(jsonEncode(<String, Object?>{
      'authToken': authToken,
      'version': 2,
      'name': name,
      'contentBody': contentBody,
    }));
    final masked = hllXor(body, key);
    final out = Uint8List(12 + masked.length);
    final bd = ByteData.sublistView(out, 0, 12);
    bd
      ..setUint32(0, hllV2Magic, Endian.little)
      ..setUint32(4, reqId, Endian.little)
      ..setUint32(8, masked.length, Endian.little);
    out.setRange(12, out.length, masked);
    return out;
  }

  static (String, Object) _hllV2Command(String cmd) {
    final trimmed = cmd.trim();
    final low = trimmed.toLowerCase();
    if (low == 'get players' || low == 'getplayers') return ('GetServerInformation', jsonEncode({'Name': 'players', 'Value': ''}));
    if (low == 'get mapsforrotation' || low == 'getmaprotation') return ('GetServerInformation', jsonEncode({'Name': 'maprotation', 'Value': ''}));
    if (low == 'get permabans' || low == 'getpermanentbans') return ('GetPermanentBans', '');
    if (low == 'get tempbans' || low == 'gettemporarybans') return ('GetTemporaryBans', '');
    if (low.startsWith('broadcast ')) return ('ServerBroadcast', jsonEncode({'Message': trimmed.substring(10).trim()}));
    if (low.startsWith('map ')) return ('ChangeMap', jsonEncode({'MapName': trimmed.substring(4).trim()}));
    if (low.startsWith('kick ')) {
      final parts = trimmed.substring(5).trim();
      final sp = parts.indexOf(' ');
      final pid = sp < 0 ? parts : parts.substring(0, sp);
      final reason = sp < 0 ? 'Kicked by admin' : parts.substring(sp + 1).trim();
      return ('KickPlayer', jsonEncode({'PlayerId': pid, 'Reason': reason}));
    }
    if (low.startsWith('permaban ')) {
      final parts = trimmed.substring(9).trim();
      final sp = parts.indexOf(' ');
      final pid = sp < 0 ? parts : parts.substring(0, sp);
      final reason = sp < 0 ? 'Banned via reHLSW' : parts.substring(sp + 1).trim();
      return ('PermanentBanPlayer', jsonEncode({'PlayerId': pid, 'Reason': reason, 'AdminName': 'reHLSW'}));
    }
    if (low.startsWith('unban ')) {
      return ('RemovePermanentBan', jsonEncode({'PlayerId': trimmed.substring(6).trim()}));
    }
    final sp = trimmed.indexOf(' ');
    if (sp < 0) return (trimmed, '');
    return (trimmed.substring(0, sp), trimmed.substring(sp + 1).trim());
  }

  static String _hllV1Command(String cmd, {Map<String, String> idToName = const <String, String>{}}) {
    final trimmed = cmd.trim();
    final low = trimmed.toLowerCase();
    if (low == 'get players' || low == 'getplayers') {
      return 'get playerids';
    }
    if (low.startsWith('unban ')) {
      return 'pardonpermaban ${trimmed.substring(6).trim()}';
    }
    if (low.startsWith('kick ')) {
      final parts = trimmed.substring(5).trim();
      String rawTarget;
      String rawReason;
      var wasQuoted = false;
      if (parts.startsWith('"')) {
        wasQuoted = true;
        final close = parts.indexOf('"', 1);
        if (close > 0) {
          rawTarget = parts.substring(1, close);
          rawReason = parts.substring(close + 1).trim();
          if (rawReason.length >= 2 && rawReason.startsWith('"') && rawReason.endsWith('"')) {
            rawReason = rawReason.substring(1, rawReason.length - 1);
          }
        } else {
          rawTarget = parts.substring(1);
          rawReason = '';
        }
      } else {
        final sp = parts.indexOf(' ');
        rawTarget = sp < 0 ? parts : parts.substring(0, sp);
        rawReason = sp < 0 ? '' : parts.substring(sp + 1).trim();
      }
      final mapped = wasQuoted ? rawTarget : (idToName[rawTarget] ?? rawTarget);
      final target = rconSafe(mapped);
      final reason = rconSafe(rawReason);
      final effReason = reason.isEmpty ? 'Kicked by admin' : reason;
      return 'kick "$target" "$effReason"';
    }
    if (low.startsWith('permaban ')) {
      final parts = trimmed.substring(9).trim();
      final sp = parts.indexOf(' ');
      final pid = rconSafe(sp < 0 ? parts : parts.substring(0, sp));
      final reason = rconSafe(sp < 0 ? '' : parts.substring(sp + 1));
      final effReason = reason.isEmpty ? 'Banned via reHLSW' : reason;
      return 'permaban "$pid" "$effReason" "reHLSW"';
    }
    return cmd;
  }

  static const String _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

  /// RFC 6455 Sec-WebSocket-Accept value for a client [wsKey].
  static String wsAcceptFor(String wsKey) => base64Encode(_sha1(utf8.encode('${wsKey.trim()}$_wsGuid')));

  static Uint8List _sha1(List<int> input) {
    final len = input.length;
    final bitLen = len * 8;
    final padLen = ((len + 9 + 63) ~/ 64) * 64;
    final msg = Uint8List(padLen);
    msg.setRange(0, len, input);
    msg[len] = 0x80;
    final bd = ByteData.sublistView(msg);
    bd.setUint32(padLen - 8, (bitLen ~/ 0x100000000) & 0xFFFFFFFF, Endian.big);
    bd.setUint32(padLen - 4, bitLen & 0xFFFFFFFF, Endian.big);

    var h0 = 0x67452301;
    var h1 = 0xEFCDAB89;
    var h2 = 0x98BADCFE;
    var h3 = 0x10325476;
    var h4 = 0xC3D2E1F0;
    final w = Uint32List(80);

    for (var off = 0; off < padLen; off += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = bd.getUint32(off + i * 4, Endian.big);
      }
      for (var i = 16; i < 80; i++) {
        final t = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16];
        w[i] = ((t << 1) | (t >>> 31)) & 0xFFFFFFFF;
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4;
      for (var i = 0; i < 80; i++) {
        final int f, k;
        if (i < 20) {
          f = (b & c) | ((~b & 0xFFFFFFFF) & d);
          k = 0x5A827999;
        } else if (i < 40) {
          f = b ^ c ^ d;
          k = 0x6ED9EBA1;
        } else if (i < 60) {
          f = (b & c) | (b & d) | (c & d);
          k = 0x8F1BBCDC;
        } else {
          f = b ^ c ^ d;
          k = 0xCA62C1D6;
        }
        final temp = ((((a << 5) | (a >>> 27)) & 0xFFFFFFFF) + f + e + k + w[i]) & 0xFFFFFFFF;
        e = d;
        d = c;
        c = ((b << 30) | (b >>> 2)) & 0xFFFFFFFF;
        b = a;
        a = temp;
      }
      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
    }

    final out = Uint8List(20);
    final ob = ByteData.sublistView(out);
    ob
      ..setUint32(0, h0, Endian.big)
      ..setUint32(4, h1, Endian.big)
      ..setUint32(8, h2, Endian.big)
      ..setUint32(12, h3, Endian.big)
      ..setUint32(16, h4, Endian.big);
    return out;
  }

  static Uint8List wsMaskFrame(List<int> payload, {int opcode = 0x01, int? maskSeed, Random? random}) {
    final len = payload.length;
    final out = BytesBuilder(copy: false);
    out.addByte(0x80 | (opcode & 0x0F));
    if (len < 126) {
      out.addByte(0x80 | len);
    } else if (len <= 0xFFFF) {
      out
        ..addByte(0x80 | 126)
        ..addByte((len >> 8) & 0xFF)
        ..addByte(len & 0xFF);
    } else {
      final hdr = Uint8List(8);
      // in two halves: the web has no 64 bit accessor
      ByteData.sublistView(hdr)
        ..setUint32(0, len ~/ 0x100000000, Endian.big)
        ..setUint32(4, len % 0x100000000, Endian.big);
      out
        ..addByte(0x80 | 127)
        ..add(hdr);
    }
    final List<int> mask;
    if (maskSeed != null) {
      mask = <int>[
        (maskSeed >> 24) & 0xFF,
        (maskSeed >> 16) & 0xFF,
        (maskSeed >> 8) & 0xFF,
        maskSeed & 0xFF,
      ];
    } else {
      final rng = random ?? _secureRandom;
      mask = <int>[rng.nextInt(256), rng.nextInt(256), rng.nextInt(256), rng.nextInt(256)];
    }
    out.add(mask);
    final masked = Uint8List(len);
    for (var i = 0; i < len; i++) {
      masked[i] = payload[i] ^ mask[i & 3];
    }
    out.add(masked);
    return out.takeBytes();
  }

  // The panel's calls (R19 to R24).

  void _assertMutationReply(String reply, {String context = 'command'}) {
    if (protocol == 'BF3') {
      if (!_lastBf3Ok) {
        final reason = _lastBf3Status.trim().isEmpty ? 'no OK acknowledgement' : _lastBf3Status.trim();
        throw RconError('The server rejected the $context: $reason');
      }
      return;
    }
    if (protocol == 'GBX') {
      if (_lastGbxFault != null) {
        throw RconError('The server rejected the $context: $_lastGbxFault');
      }
      if (_lastGbxBool == false) {
        throw RconError('The server rejected the $context.');
      }
      return;
    }
    if (protocol == 'HLL' && !_hllV2) {
      final t = reply.trim();
      final up = t.toUpperCase();
      if (up == 'SUCCESS') return;
      final isExplicitFail = up == 'FAIL' || up.startsWith('FAIL ') || up.startsWith('FAIL:') || up.startsWith('FAIL\t');
      if (!isExplicitFail) {
        close();
      }
      throw RconError('The server rejected the $context: ${t.isEmpty ? 'no reply' : t}');
    }
  }

  static bool _isBanSaveCommand(String cmd) {
    final low = cmd.trim().toLowerCase();
    return low == 'banlist.save' || low == 'writeid' || low == 'writeip';
  }

  Future<String> execPlan(RconCommandPlan plan) async {
    final buf = StringBuffer();
    final total = plan.wireCommands.length;
    final tail = plan.bestEffortTailCount.clamp(0, total);
    final requiredCount = total - tail;
    for (var i = 0; i < total; i++) {
      final cmd = plan.wireCommands[i];
      final isBestEffortTail = i >= requiredCount;
      final String r;
      try {
        r = await exec(cmd, allowRetry: plan.allowRetry, sensitive: plan.sensitive);
      } on RconError catch (e) {
        if (isBestEffortTail && e is _GbxLogicalError) {
          continue;
        }
        rethrow;
      }
      if (isBestEffortTail) {
        try {
          _assertMutationReply(r);
        } on RconError {
          // Player already gone or logical refusal on trailing follow-up kick after accepted ban.
          if (_closed) rethrow;
          continue;
        }
      } else {
        final ctx = i > 0 && _isBanSaveCommand(cmd) ? 'ban save (ban was applied, but not saved)' : 'command';
        _assertMutationReply(r, context: ctx);
      }
      if (r.isNotEmpty) buf.write(r);
    }
    return buf.toString();
  }

  RconCommandPlan? planKickFor(RconPlayer p, {String reason = ''}) =>
      planRconKick(set, p, reason: reason, protocolOverride: protocol);

  (RconCommandPlan, bool)? planBanFor(RconPlayer p, int minutes, {bool kick = false, bool? forceIp, String reason = ''}) =>
      planRconBan(set, p, minutes, kick: kick, forceIp: forceIp, reason: reason, protocolOverride: protocol, gameKey: gameKey);

  RconCommandPlan? planManualBanFor(String idOrIp, int minutes, {required bool byIp, String reason = ''}) =>
      planRconManualBan(set, idOrIp, minutes, byIp: byIp, reason: reason, protocolOverride: protocol);

  RconCommandPlan? planUnbanFor(RconBan b) => planRconUnban(set, b, protocolOverride: protocol);

  RconCommandPlan? planManualUnbanFor(String idOrIp, {required bool byIp}) =>
      planRconManualUnban(set, idOrIp, byIp: byIp, protocolOverride: protocol);

  Future<List<RconPlayer>> players() async =>
      parseRconPlayers(await exec(set.cmd('listplayers')), protocol: protocol, setKey: effectiveSetKey);
  Future<List<String>> maps() async => parseRconMaps(await exec(set.cmd('listmaps')));
  Future<List<(String, String)>> mapFiles() async => parseRconMapFiles(await exec(set.cmd('listmaps')), protocol: protocol);

  Future<List<RconBan>> bans() async => [
        if (set.cmd('listipbans').isNotEmpty)
          ...parseRconBans(await exec(set.cmd('listipbans')), 'IP', protocol: protocol, setKey: effectiveSetKey),
        if (set.cmd('listidbans').isNotEmpty)
          ...parseRconBans(await exec(set.cmd('listidbans')), 'ID', protocol: protocol, setKey: effectiveSetKey),
      ];

  Future<String> say(String text) async {
    final r = await exec(rconFill(set.cmd('say'), arg: text));
    if (protocol == 'BF3' || protocol == 'GBX' || (protocol == 'HLL' && !_hllV2)) {
      _assertMutationReply(r, context: 'message');
    }
    return r;
  }

  bool get hasKickChange => set.cmd('changemapkick').isNotEmpty;
  Future<String> changeLevel(String map, {bool kickAll = false}) async {
    var arg = map;
    if (protocol == 'GBX') {
      final cleanFile = map.trim();
      if (cleanFile.isEmpty || cleanFile.codeUnits.any((c) => c < 32)) {
        throw const RconError('Invalid track file name.');
      }
      return exec('changemap $cleanFile');
    }
    // Battlefield 2 and Frostbite (BF3/BF4/BC2) change map by 0-based index of `mapList.list`
    if ((protocol == 'BF2' || protocol == 'BF3') && !RegExp(r'^\d{1,4}$').hasMatch(map.trim())) {
      final listCmd = set.cmd('listmaps');
      final raw = listCmd.isEmpty ? '' : await exec(listCmd);
      final i = protocol == 'BF2' ? bf2MapIndex(raw, map.trim()) : bf3MapIndex(raw, map.trim());
      if (i == null) throw RconError('Map ${map.trim()} is not in the map list of the server.');
      arg = '$i';
    }
    final filled = rconFill(kickAll && hasKickChange ? set.cmd('changemapkick') : set.cmd('changemap'), arg: arg);
    if (protocol == 'BF3' && filled.contains(r'\n')) {
      final parts = [for (final p in filled.split(r'\n')) if (p.trim().isNotEmpty) p.trim()];
      final buf = StringBuffer();
      for (final part in parts) {
        final reply = await exec(part);
        _assertMutationReply(reply, context: 'map change');
        if (reply.isNotEmpty) buf.write(reply);
      }
      return buf.toString();
    }
    final reply = await exec(filled);
    if (protocol == 'BF3' || (protocol == 'HLL' && !_hllV2)) {
      _assertMutationReply(reply, context: 'map change');
    }
    return reply;
  }

  Future<String> kick(RconPlayer p, {String reason = ''}) {
    if (set.cmd('kick').isEmpty) return exec('');
    if (protocol == 'HLL' && !_hllV2 && _hllKey != null) {
      final rawName = p.name.trim();
      final safeName = rconSafe(rawName);
      if (safeName.isEmpty || safeName != rawName) {
        throw const RconError('Cannot kick this player (missing or unsupported characters in name).');
      }
      final safeReason = rconSafe(reason);
      final cmd = safeReason.isEmpty ? 'kick "$safeName"' : 'kick "$safeName" "$safeReason"';
      return execPlan(RconCommandPlan([cmd], preview: cmd));
    }
    final plan = planKickFor(p, reason: reason);
    if (plan == null) throw const RconError('Cannot kick this player (missing or invalid slot or name).');
    return execPlan(plan);
  }

  /// The command of a ban (R20, R21): by Steam id when the set can and the id is a real one, else by IP; null = neither.
  /// Pass [kick] to also remove the player, or [forceIp] to select IP vs ID explicitly.
  (String, bool)? banCommand(RconPlayer p, int minutes, {bool kick = false, bool? forceIp, String reason = ''}) {
    final planned = planRconBan(
      set,
      p,
      minutes,
      kick: kick,
      forceIp: forceIp,
      reason: reason,
      protocolOverride: protocol,
      gameKey: gameKey,
      includeWrite: false,
    );
    if (planned == null) return null;
    return (planned.$1.wireCommands.join(r'\n'), planned.$2);
  }

  Future<String> ban(RconPlayer p, int minutes, {bool kick = false, bool? forceIp, String reason = ''}) async {
    if (minutes < 0) throw const RconError(banMinutesHint);
    if (!set.banTime && minutes != 0) throw const RconError('This game only supports permanent bans.');
    final planned = planBanFor(p, minutes, kick: kick, forceIp: forceIp, reason: reason);
    if (planned == null) throw const RconError('This game cannot ban this player from here (no ID or IP known).');
    return execPlan(planned.$1);
  }

  Future<String> banId(RconPlayer p, int minutes, {bool kick = false, String reason = ''}) =>
      ban(p, minutes, kick: kick, forceIp: false, reason: reason);

  Future<String> banIp(RconPlayer p, int minutes, {bool kick = false, String reason = ''}) =>
      ban(p, minutes, kick: kick, forceIp: true, reason: reason);

  Future<String> unban(RconBan b) async {
    final tpl = set.cmd(b.kind == 'ID' ? 'removebanid' : 'removebanip');
    if (tpl.isEmpty) throw const RconError('This game cannot lift bans from here.');
    final plan = planUnbanFor(b);
    if (plan == null) {
      if (protocol == 'BE') {
        throw const RconError('Ban list changed on the server. Refresh and select the ban again.');
      }
      throw const RconError('This game cannot lift bans from here.');
    }
    return execPlan(plan);
  }
}

/// "Ban minutes: a number, 0 = permanent." when the typed text is not one (R19).
int? banMinutes(String typed) {
  final t = typed.trim();
  if (!RegExp(r'^\d{1,7}$').hasMatch(t)) return null;
  return int.parse(t);
}

const String banMinutesHint = 'Ban minutes: a number, 0 = permanent.';
const String noPlayersText = 'No players (or the answer could not be read).';
const String noMapsText = 'No maps found (the server may not list them by rcon).';
const String noBansText = 'No bans.';
