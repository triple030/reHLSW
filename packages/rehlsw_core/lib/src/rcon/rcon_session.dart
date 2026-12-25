/// Around the rcon client (12-rcon R16 to R18, R26, R42 to R44): remembered passwords (opt in, protected store, never logged), the
/// console lines and history, the versions read in this run, the live log of GoldSrc and Source servers.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../common/text.dart';
import '../common/json_bounded.dart';
import '../join/join_flow.dart' show ProtectedStore;
import '../library/library_fs.dart';
import '../query/record.dart';
import 'rcon_client.dart';
import 'rcon_complete.dart';
import 'rcon_data.dart';
import 'rcon_matches.dart';
import 'rcon_parse.dart';

export 'rcon_chat.dart';
export 'rcon_complete.dart';
export 'rcon_maps.dart';
export 'steam_id.dart';

/// The protected store name of a remembered password: `rconpw.HOST_PORT`, host lower case (R42).
String rconStoreName(String host, int port) => 'rconpw.${host.toLowerCase()}_$port';

/// The store name of a kept rcon port: `rconport.HOST_PORT` of the game address (R42).
String rconPortStoreName(String host, int port) => 'rconport.${host.toLowerCase()}_$port';

/// The store name of a kept rcon user name: `rconuser.HOST_PORT` (R42).
String rconUserStoreName(String host, int port) => 'rconuser.${host.toLowerCase()}_$port';

/// The store name of an optional NAT/external live-log address (`IP` or `IP:PORT`).
const String rconLogAddressStoreName = 'rconlog.advertise';

/// The store name of an optional fixed local UDP/TCP bind port for live logs (`0` = OS auto).
const String rconLogBindPortStoreName = 'rconlog.bindport';

/// The store name of the live-log address mode (`lan` or `internet`).
const String rconLogModeStoreName = 'rconlog.mode';

/// Whether live-log registration advertises the local LAN interface or an external/internet address.
enum RconLogAddressMode {
  lan,
  internet;

  static RconLogAddressMode fromName(String raw) =>
      raw.trim().toLowerCase() == 'internet' ? RconLogAddressMode.internet : RconLogAddressMode.lan;
}

/// Remembered rcon passwords (R42): nothing is stored unless Remember is ticked; unticking and connecting again removes it.
class RconPasswords {
  RconPasswords(this.store, {this.fs, this.oldFile});
  final ProtectedStore store;
  final LibFs? fs;

  /// The plain `rcon-passwords.json` of old versions, moved in once and deleted only when every entry was stored.
  final String? oldFile;
  bool _moved = false;

  String? get(String host, int port) {
    _moveOld();
    final v = store.read(rconStoreName(host, port));
    return v == null || v.isEmpty ? null : v;
  }

  /// The rcon port kept for the server at [host]:[port] (R15a, R42), else null.
  int? port(String host, int port) => rconPortOf(store.read(rconPortStoreName(host, port)) ?? '');

  /// The rcon user name kept for the server (R14a, R42), else null.
  String? user(String host, int port) {
    final v = store.read(rconUserStoreName(host, port));
    return v == null || v.isEmpty || v.length > 64 ? null : v;
  }

  /// Optional external/NAT address advertised for live logs (`IP` or `IP:PORT`).
  String logAddress() {
    final v = store.read(rconLogAddressStoreName)?.trim() ?? '';
    return v.isNotEmpty && rconAdvertiseError(v) == null ? v : '';
  }

  /// Persists or clears the optional live-log external/NAT address.
  void setLogAddress(String address) {
    final t = address.trim();
    if (t.isEmpty) {
      if (store.read(rconLogAddressStoreName) != null) store.remove(rconLogAddressStoreName);
    } else if (rconAdvertiseError(t) == null) {
      store.write(rconLogAddressStoreName, t);
    }
  }

  /// Persisted fixed local bind port for live logs (`0` = automatic free port).
  int logBindPort() => rconPortOf(store.read(rconLogBindPortStoreName) ?? '') ?? 0;

  /// Persists a fixed live-log bind port (`0` clears back to automatic).
  void setLogBindPort(int port) {
    if (port <= 0) {
      if (store.read(rconLogBindPortStoreName) != null) store.remove(rconLogBindPortStoreName);
    } else if (port <= 65535) {
      store.write(rconLogBindPortStoreName, '$port');
    }
  }

  /// Persisted live-log address mode (`lan` or `internet`).
  RconLogAddressMode logMode() => RconLogAddressMode.fromName(store.read(rconLogModeStoreName) ?? '');

  /// Persists the live-log address mode (`lan` or `internet`).
  void setLogMode(RconLogAddressMode mode) {
    store.write(rconLogModeStoreName, mode.name);
  }

  /// After a connect: [remember] keeps the password, else a kept one is removed; [rconPort] and [user] are kept always (no secrets).
  void connected(String host, int port, String password, {required bool remember, int? rconPort, String user = ''}) {
    _moveOld();
    if (remember && password.isNotEmpty) {
      store.write(rconStoreName(host, port), password);
    } else {
      store.remove(rconStoreName(host, port));
    }
    if (rconPort != null) store.write(rconPortStoreName(host, port), '$rconPort');
    if (user.trim().isNotEmpty) store.write(rconUserStoreName(host, port), user.trim());
  }

  void _moveOld() {
    if (_moved) return;
    _moved = true;
    final f = fs, p = oldFile;
    if (f == null || p == null) return;
    final b = f.read(p, max: 1000000);
    if (b == null) return;
    try {
      final o = boundedJson(utf8.decode(b, allowMalformed: true), maxDepth: 2);
      if (o is! Map) return;
      var all = true;
      for (final kv in o.entries.take(500)) {
        final k = kv.key, pw = kv.value;
        if (k is! String || pw is! String || pw.isEmpty) continue;
        final i = k.lastIndexOf(':');
        final port = i > 0 ? int.tryParse(k.substring(i + 1)) : null;
        if (port == null || port < 1 || port > 65535) continue;
        final name = rconStoreName(k.substring(0, i), port);
        all &= store.write(name, pw) && store.read(name) == pw;
      }
      if (all) f.delete(p);
    } on Object {
      // the old file stays
    }
  }
}

/// The console of the panel (R18): 3000 lines, the shown command hides the password, up and down walk the history.
class RconConsole {
  RconConsole({this.maxLines = 3000, this.maxHistory = 100});
  final int maxLines, maxHistory;
  final List<String> lines = [];
  final List<String> history = [];
  int _at = -1;

  static final RegExp _secretCmdRx = RegExp(
    r'((?:^|;)\s*(?:(?:set|seta|sets)\s+)?(?:[A-Za-z0-9_.\-]*pass(?:word|wd)[A-Za-z0-9_.\-]*|sv_setsteamaccount|rcon|login)(?:\s*=\s*|\s+))(?:"[^"]*"|\S+)',
    caseSensitive: false,
  );
  static final RegExp _httpLogTokenRx = RegExp(r'(/log/)[0-9a-fA-F]{16,}(/)');
  static final RegExp _hldsRconLogRx = RegExp(
    r'(Rcon:\s*"rcon\s+(?:\d+\s+)?")([^"]*)(")',
    caseSensitive: false,
  );

  /// The shown form of a typed line: `rcon PASSWORD ...` as `rcon ****`, secret commands after `;`,
  /// HTTP log bearer tokens, and the active password anywhere as `****`.
  static String shown(String typed, String password) {
    var t = typed;
    if (password.isNotEmpty) t = t.replaceAll(password, '****');
    t = t.replaceAllMapped(_secretCmdRx, (m) => '${m.group(1)}****');
    t = t.replaceAllMapped(_httpLogTokenRx, (m) => '${m.group(1)}****${m.group(2)}');
    return t;
  }

  /// Redacts HLDS live-log `Rcon: "rcon <challenge> "<pw>" ..."` entries, HTTP log tokens, and [password].
  static String redactLogLine(String line, [String password = '']) {
    var s = line;
    if (password.isNotEmpty) s = s.replaceAll(password, '****');
    s = s.replaceAllMapped(_hldsRconLogRx, (m) => '${m.group(1)}****${m.group(3)}');
    s = s.replaceAllMapped(_httpLogTokenRx, (m) => '${m.group(1)}****${m.group(2)}');
    return s;
  }

  void add(String line) {
    for (final l in line.split('\n')) {
      // Server output is untrusted text: strip control characters (such as terminal escape
      // sequences when pasted), direction marks and other hidden characters, and expand tabs to four spaces
      lines.add(TextSafe.clean(l.replaceAll('\t', '    '), 2000).replaceAll('\x01', ''));
    }
    if (lines.length > maxLines) lines.removeRange(0, lines.length - maxLines);
  }

  /// A typed command: shown as "> ..." without the password; secret or masked commands are never added to arrow-up history.
  void typed(String command, String password) {
    final h = shown(command, password);
    add('> $h');
    final trimmed = command.trim();
    if (trimmed.isNotEmpty &&
        h == command &&
        !isSecretRconCommand(trimmed, currentPassword: password) &&
        (history.isEmpty || history.last != trimmed)) {
      history.add(trimmed);
      if (history.length > maxHistory) history.removeAt(0);
    }
    _at = history.length;
  }

  String up() {
    if (history.isEmpty) return '';
    _at = (_at - 1).clamp(0, history.length - 1);
    return history[_at];
  }

  String down() {
    if (history.isEmpty) return '';
    _at = (_at + 1).clamp(0, history.length);
    return _at >= history.length ? '' : history[_at];
  }
}

/// A UDP socket the live log listens on: its address as the server reaches it, packets with their sender. The real one in io.dart.
abstract class LogSocket {
  String get address;
  int get port;
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs);
  void close();
}

/// Optional closed-state indicator for [LogSocket] implementations so live-log pump loops stop on EOF/close.
abstract interface class CloseableLogSocket implements LogSocket {
  bool get isClosed;
}

/// An HTTP/1.1 log receiver for CS2 `logaddress_add_http`. The real implementation lives in `rcon_http_log.dart`.
abstract class HttpLogReceiver {
  String get address;
  int get port;
  String get token;
  String get serverId;
  int get dropped;
  Stream<String> get lines;
  String urlFor({String? host, int? port});
  Future<void> close();
}

/// The live log (R26, R27, R44): UDP `logaddress_add` for GoldSrc/Source and HTTP `logaddress_add_http` for CS2.
class RconLiveLog {
  /// Creates a UDP (or optional CS2 HTTP) live log session.
  /// Optional [advertiseAddress] (`IP:PORT` or `IP`) lets admins behind NAT advertise a public forwarded address.
  RconLiveLog(
    this.client,
    LogSocket this.socket, {
    MatchLog? matches,
    String advertiseAddress = '',
    this.bindPort = 0,
    this.addressMode = RconLogAddressMode.lan,
    this.httpLog,
    this.gameId = '',
    this.appId = 0,
    bool? useHttpLog,
  })  : matches = matches ?? MatchLog(),
        _advertise = advertiseAddress.trim(),
        _useHttpFlag = useHttpLog;

  /// Creates an HTTP-only live log session for CS2 (`logaddress_add_http`).
  RconLiveLog.http(
    this.client,
    HttpLogReceiver this.httpLog, {
    MatchLog? matches,
    String advertiseAddress = '',
    this.bindPort = 0,
    this.addressMode = RconLogAddressMode.lan,
    this.gameId = 'cs2',
    this.appId = 730,
  })  : socket = null,
        matches = matches ?? MatchLog(),
        _advertise = advertiseAddress.trim(),
        _useHttpFlag = true;

  final RconClient client;
  final LogSocket? socket;
  final HttpLogReceiver? httpLog;
  final MatchLog matches;
  final String _advertise;
  final int bindPort;
  final RconLogAddressMode addressMode;
  final String gameId;
  final int appId;
  final bool? _useHttpFlag;
  final StreamController<String> _lineCtrl = StreamController<String>.broadcast();
  StreamSubscription<String>? _httpSub;
  void Function(String line)? onLine;
  bool _on = false;
  int dropped = 0;

  /// Broadcast stream of cleaned log lines (identical across UDP and CS2 HTTP modes).
  Stream<String> get lineStream => _lineCtrl.stream;

  /// True when the game uses CS2 HTTP log delivery (`logaddress_add_http`).
  static bool shouldUseHttpLog({String gameId = '', int appId = 0, bool? useHttpLog}) {
    if (useHttpLog != null) return useHttpLog;
    if (appId == 730) return true;
    final g = gameId.trim().toLowerCase();
    return g == 'cs2' || g == 'counterstrike2';
  }

  bool get useHttp => httpLog != null && shouldUseHttpLog(gameId: gameId, appId: appId, useHttpLog: _useHttpFlag);

  bool get supported => client.protocol == 'HL' || client.protocol == 'HL2';

  (String, int) _targetEndpoint() {
    final localHost = useHttp ? httpLog!.address : socket!.address;
    final boundPort = useHttp ? httpLog!.port : socket!.port;
    final effectivePort = boundPort > 0 ? boundPort : bindPort;
    if (_advertise.isEmpty) return (localHost, effectivePort);
    final c = _advertise.lastIndexOf(':');
    if (c > 0) {
      final p = int.tryParse(_advertise.substring(c + 1));
      if (p != null && p >= 1 && p <= 65535) return (_advertise.substring(0, c), p);
    }
    return (_advertise, effectivePort);
  }

  String get where {
    final (ip, p) = _targetEndpoint();
    return useHttp ? httpLog!.urlFor(host: ip, port: p) : '$ip:$p';
  }

  String _logArg() {
    final (ip, p) = _targetEndpoint();
    // Source (HL2) takes `IP:PORT`, GoldSrc (HL) takes `IP PORT`.
    return client.protocol == 'HL2' ? '$ip:$p' : '$ip $p';
  }

  String _httpUrl() {
    final (ip, p) = _targetEndpoint();
    return httpLog!.urlFor(host: ip, port: p);
  }

  void _emitLine(String line) {
    final cleaned = rconLogClean(line);
    if (cleaned.isEmpty) return;
    final t = RconConsole.redactLogLine(client.redact(cleaned));
    matches.feed(t);
    onLine?.call(t);
    if (!_lineCtrl.isClosed) _lineCtrl.add(t);
  }

  Future<void> start({required String serverIp}) async {
    if (!supported) throw const RconError('The live log works for GoldSrc and Source servers only.');
    final advErr = rconAdvertiseError(_advertise);
    if (advErr != null) throw RconError(advErr);
    if (addressMode == RconLogAddressMode.internet && _advertise.isEmpty) {
      throw const RconError('Internet live log mode requires an external IP address (manual or UPnP).');
    }
    if (useHttp) {
      final recv = httpLog;
      if (recv == null) throw const RconError('HTTP log receiver is not available.');
      _on = true;
      _httpSub = recv.lines.listen(_emitLine, onError: (Object _) {});
      final url = _httpUrl();
      try {
        await client.exec('logaddress_add_http "$url"\\nlog on');
      } on Object {
        _on = false;
        await _httpSub?.cancel();
        _httpSub = null;
        await recv.close();
        rethrow;
      }
      return;
    }
    final sock = socket;
    if (sock == null) throw const RconError('UDP log socket is not available.');
    _on = true;
    unawaited(_pump(sock, serverIp));
    try {
      await client.exec('logaddress_add ${_logArg()}\\nlog on');
    } on Object {
      // Close the reader loop and socket immediately so a failed start does not leak resources
      _on = false;
      sock.close();
      rethrow;
    }
  }

  Future<void> _pump(LogSocket sock, String serverIp) async {
    while (_on) {
      final got = await sock.receive(250);
      if (got == null) {
        if (sock is CloseableLogSocket && sock.isClosed) break;
        continue;
      }
      if (got.$2.host != serverIp) {
        dropped++;
        continue;
      }
      final raw = utf8.decode(got.$1.length > 4096 ? Uint8List.sublistView(got.$1, 0, 4096) : got.$1, allowMalformed: true);
      for (final part in raw.split('\n')) {
        _emitLine(part);
      }
    }
  }

  /// Stop log: the match ends, `logaddress_del` (or `logaddress_del_http` for CS2) is sent.
  Future<void> stop() async {
    if (!_on) return;
    _on = false;
    matches.stop();
    if (useHttp) {
      await _httpSub?.cancel();
      _httpSub = null;
      final url = _httpUrl();
      dropped += httpLog?.dropped ?? 0;
      await httpLog?.close();
      if (!_lineCtrl.isClosed) await _lineCtrl.close();
      try {
        await client.exec('logaddress_del_http "$url"');
      } on Object {
        // the server is gone
      }
      return;
    }
    socket?.close();
    if (!_lineCtrl.isClosed) await _lineCtrl.close();
    try {
      await client.exec('logaddress_del ${_logArg()}');
    } on Object {
      // the server is gone
    }
  }
}
