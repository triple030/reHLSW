import 'dart:async';
import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:rehlsw_core/io.dart' show LogPortInUseException, openHttpLogServer, openLogSocket;
import 'package:rehlsw_core/rehlsw_core.dart';

const String rconLogOnly = 'The live log works for GoldSrc and Source servers only.';
const String rconChoose = 'Choose a server in the list.';

/// Error thrown when a fixed live-log bind port is already in use.
class RconLogPortInUseError extends RconError {
  const RconLogPortInUseError(this.port) : super('Log port $port is already in use by another RCON session.');
  final int port;
}

/// Validates an IPv4 address, IPv6 address, or CIDR subnet (`ip/prefix`).
bool isValidBanIpOrCidr(String raw) {
  if (isValidRconBanIpOrCidr(raw)) {
    return true;
  }
  final t = raw.trim();
  if (t.isEmpty) {
    return false;
  }
  final slash = t.indexOf('/');
  if (slash < 0) {
    return InternetAddress.tryParse(t) != null;
  }
  final host = t.substring(0, slash);
  final prefixStr = t.substring(slash + 1);
  if (!RegExp(r'^\d{1,3}$').hasMatch(prefixStr)) {
    return false;
  }
  final prefix = int.parse(prefixStr);
  final addr = InternetAddress.tryParse(host);
  return addr != null && addr.type == InternetAddressType.IPv6 && prefix >= 0 && prefix <= 128;
}

/// What the rcon band asks of one server (tests give a fake; the real one is [CoreRconLink]).
abstract class RconLink {
  String get protocol;
  bool get hasKickChange;

  /// The live log works for GoldSrc and Source (R26).
  bool get canLog;

  /// Every command ("> ") and answer ("< "); never the password.
  void Function(String dir, String text)? traffic;
  Future<String> connect();
  Future<String> exec(String command);
  Future<String> version();
  Future<List<RconPlayer>> players();
  Future<List<(String, String)>> mapFiles();
  Future<List<RconBan>> bans();
  Future<String> kick(RconPlayer p, {String reason = ''});
  Future<String> say(String text) => exec('say "$text"');
  Future<String> ban(RconPlayer p, int minutes);
  Future<String> unban(RconBan b);
  Future<String> changeLevel(String map, {bool kickAll = false});

  /// Starts the live log; the address the server sends to.
  Future<String> startLog(void Function(String line) onLine, MatchLog matches);
  Future<void> stopLog();
  void close();
}

typedef RconOpen = RconLink Function(String host, int port, String password, RconSet set, {String user});

/// Optional hook on an [RconLink] for advertising an external/NAT address to GoldSrc/Source live log.
abstract interface class RconLogAdvertise {
  set advertiseAddress(String value);
}

/// Optional hook on an [RconLink] for passing the server's self-reported IP from `status` (`tcp/ip` or `udp/ip`).
abstract interface class RconLogServerIp {
  set serverReportedIp(String value);
}

/// Optional hook on an [RconLink] exposing the connected peer's resolved IPv4/IPv6 address.
abstract interface class RconResolvedPeer {
  String get resolvedIp;
}

/// Optional live-log configuration hook supporting fixed bind port, LAN/Internet mode, CS2 HTTP log, and UPnP setup.
abstract interface class RconLogConfig {
  set bindPort(int value);
  set addressMode(RconLogAddressMode value);
  set gameId(String value);
  set appId(int value);

  /// Optional async hook called after local socket/HTTP bind and before sending `logaddress_add*`.
  /// Receives `(localIp, localPort, protocol)` (`'UDP'` or `'TCP'`), returns optional override advertise address.
  set beforeLogRegister(Future<String?> Function(String localIp, int localPort, String protocol)? hook);

  bool get isHttpLog;
  int get listeningPort;
  String get listeningProtocol;

  /// Re-sends the active `logaddress_add*` and `log on` registration (e.g. after map change).
  Future<void> relog();
}

/// Optional live-log telemetry & GoldSrc chat-logging hook implemented by [CoreRconLink].
abstract interface class RconLogTelemetry {
  int get droppedPackets;
  String get lastDroppedHost;
  set onLogDropped(void Function(int count, String host)? cb);
  set onLogNote(void Function(String note)? cb);

  /// Non-fatal GoldSrc `mp_logmessages` probe-then-set (e.g. after map change).
  Future<bool> ensureChatLogging();
}

/// Optional advanced ban / command-set hook implemented by [CoreRconLink].
abstract interface class RconBanAdvanced {
  RconSet get rconSet;
  Future<String> banId(RconPlayer p, int minutes, {bool kick = false, String reason = ''});
  Future<String> banIp(RconPlayer p, int minutes, {bool kick = false, String reason = ''});
  Future<String> addManualBan(String idOrIp, int minutes, {required bool byIp});
}

/// Optional manual unban hook for listless RCON games (such as ARK and Project Zomboid).
abstract interface class RconManualUnban {
  Future<String> unbanManual(String idOrIp, {required bool byIp});
}

/// Optional plan execution hook enforcing protocol-aware reply acknowledgements.
abstract interface class RconPlanRunner {
  Future<String> execPlan(RconCommandPlan plan);
}

/// The core's rcon client and live log behind [RconLink].
class CoreRconLink
    implements
        RconLink,
        RconLogAdvertise,
        RconLogConfig,
        RconLogServerIp,
        RconResolvedPeer,
        RconLogTelemetry,
        RconBanAdvanced,
        RconManualUnban,
        RconPlanRunner {
  CoreRconLink(
    this.client, {
    this.openLog,
    this.openLogOnPort,
    this.openHttpLog,
    this.advertiseAddress = '',
  });

  final RconClient client;
  final Future<LogSocket?> Function(String serverIp)? openLog;
  final Future<LogSocket?> Function(String serverIp, {int port})? openLogOnPort;
  final Future<HttpLogReceiver?> Function(String serverIp, {int port, String serverId})? openHttpLog;

  @override
  String advertiseAddress;
  @override
  String serverReportedIp = '';
  @override
  int bindPort = 0;
  @override
  RconLogAddressMode addressMode = RconLogAddressMode.lan;
  @override
  String gameId = '';
  @override
  int appId = 0;
  @override
  Future<String?> Function(String localIp, int localPort, String protocol)? beforeLogRegister;
  @override
  void Function(int count, String host)? onLogDropped;
  @override
  void Function(String note)? onLogNote;

  RconLiveLog? _log;
  int _logGen = 0;
  bool _closed = false;
  bool _isHttp = false;
  int _listeningPort = 0;
  String _listeningProtocol = 'udp';
  String _lastRegisterCmd = '';

  @override
  RconSet get rconSet => client.set;
  @override
  String get resolvedIp => client.resolvedIp ?? '';
  @override
  bool get isHttpLog => _isHttp;
  @override
  int get listeningPort => _listeningPort;
  @override
  String get listeningProtocol => _listeningProtocol;
  @override
  int get droppedPackets => _log?.dropped ?? 0;
  @override
  String get lastDroppedHost => _log?.lastDroppedHost ?? '';

  @override
  String get protocol => client.protocol;
  @override
  bool get hasKickChange => client.hasKickChange;
  @override
  bool get canLog => (protocol == 'HL' || protocol == 'HL2') && client.set.knowsStatus;
  @override
  void Function(String dir, String text)? get traffic => client.traffic;
  @override
  set traffic(void Function(String dir, String text)? f) => client.traffic = f;
  @override
  Future<String> connect() => client.connect();
  @override
  Future<String> exec(String command) => client.exec(command);
  @override
  Future<String> execPlan(RconCommandPlan plan) => client.execPlan(plan);
  @override
  Future<String> version() => client.version();
  @override
  Future<List<RconPlayer>> players() => client.players();
  @override
  Future<List<(String, String)>> mapFiles() => client.mapFiles();
  @override
  Future<List<RconBan>> bans() => client.bans();
  @override
  Future<String> kick(RconPlayer p, {String reason = ''}) => client.kick(p, reason: reason);
  @override
  Future<String> say(String text) => client.say(text);
  @override
  Future<String> ban(RconPlayer p, int minutes) => client.ban(p, minutes);
  @override
  Future<String> banId(RconPlayer p, int minutes, {bool kick = false, String reason = ''}) =>
      client.banId(p, minutes, kick: kick, reason: reason);
  @override
  Future<String> banIp(RconPlayer p, int minutes, {bool kick = false, String reason = ''}) =>
      client.banIp(p, minutes, kick: kick, reason: reason);

  @override
  Future<String> addManualBan(String idOrIp, int minutes, {required bool byIp}) async {
    final target = idOrIp.trim();
    if (target.isEmpty) {
      throw const RconError('Enter a SteamID or IP address to ban.');
    }
    if (minutes < 0) {
      throw const RconError(banMinutesHint);
    }
    final set = client.set;
    if (!set.banTime && minutes != 0) {
      throw const RconError('This game only supports permanent bans.');
    }
    final tpl = byIp ? set.cmd('banip') : set.cmd('banid');
    final allowed = byIp ? set.banIp : set.banId;
    if (!allowed || tpl.isEmpty) {
      throw RconError(byIp ? 'This game does not support IP bans.' : 'This game does not support ID bans.');
    }
    if (byIp && !isValidBanIpOrCidr(target)) {
      throw const RconError('Enter a valid IP address.');
    }
    if (!byIp && !isValidBanIdTarget(target, set)) {
      throw RconError(set.isNameBanTarget ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.');
    }
    final plan = client.planManualBanFor(target, minutes, byIp: byIp);
    if (plan == null) {
      throw RconError(byIp ? 'Enter a valid IP address.' : 'Enter a valid SteamID or GUID.');
    }
    return client.execPlan(plan);
  }

  @override
  Future<String> unbanManual(String idOrIp, {required bool byIp}) async {
    final target = idOrIp.trim();
    final set = client.set;
    if (target.isEmpty) {
      throw RconError(byIp ? 'Enter a valid IP address.' : (set.isNameBanTarget ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.'));
    }
    if (byIp && !isValidBanIpOrCidr(target)) {
      throw const RconError('Enter a valid IP address.');
    }
    if (!byIp && !isValidBanIdTarget(target, set)) {
      throw RconError(set.isNameBanTarget ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.');
    }
    final plan = client.planManualUnbanFor(target, byIp: byIp);
    if (plan == null) {
      throw const RconError('This game cannot lift bans from here.');
    }
    return client.execPlan(plan);
  }

  @override
  Future<String> unban(RconBan b) => client.unban(b);
  @override
  Future<String> changeLevel(String map, {bool kickAll = false}) => client.changeLevel(map, kickAll: kickAll);

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    if (!canLog) {
      throw const RconError(rconLogOnly);
    }
    if (_log != null) {
      await stopLog();
    }
    if (_closed) {
      throw const RconError(rconLostMessage);
    }
    final gen = ++_logGen;
    final ip = client.resolvedIp ?? await client.net.resolve(client.host, 5000);
    if (ip == null) {
      throw const RconError('Host not found.');
    }
    if (_closed || gen != _logGen) {
      throw const RconError(rconLostMessage);
    }

    final wantHttp = RconLiveLog.shouldUseHttpLog(gameId: gameId, appId: appId);
    final effectiveAdv = advertiseAddress.trim();
    if (wantHttp) {
      final HttpLogReceiver? recv;
      try {
        recv = openHttpLog != null
            ? await openHttpLog!(ip, port: bindPort, serverId: 'srv')
            : await openHttpLogServer(
                ip,
                port: bindPort,
                serverId: 'srv',
                serverReportedIp: serverReportedIp,
                advertiseAddress: addressMode == RconLogAddressMode.internet && effectiveAdv.isEmpty ? 'internet' : effectiveAdv,
              );
      } on LogPortInUseException catch (e) {
        throw RconLogPortInUseError(e.port);
      }
      if (recv == null) {
        throw const RconError('No local address reaches the server: could not start HTTP live log.');
      }
      if (_closed || gen != _logGen) {
        await recv.close();
        throw const RconError(rconLostMessage);
      }
      var adv = advertiseAddress.trim();
      final hook = beforeLogRegister;
      if (hook != null) {
        try {
          final override = await hook(recv.address, recv.port, 'TCP');
          if (override != null && override.trim().isNotEmpty) {
            adv = override.trim();
          }
        } on Object {
          await recv.close();
          rethrow;
        }
      }
      if (_closed || gen != _logGen) {
        await recv.close();
        throw const RconError(rconLostMessage);
      }
      final l = RconLiveLog.http(
        client,
        recv,
        matches: matches,
        advertiseAddress: adv,
        bindPort: bindPort,
        addressMode: addressMode,
        gameId: gameId.isNotEmpty ? gameId : 'cs2',
        appId: appId > 0 ? appId : 730,
      )..onLine = onLine;
      try {
        await l.start(serverIp: ip);
      } on Object {
        await recv.close();
        rethrow;
      }
      if (_closed || gen != _logGen) {
        await l.stop();
        throw const RconError(rconLostMessage);
      }
      _log = l;
      _isHttp = true;
      _listeningPort = recv.port;
      _listeningProtocol = 'tcp';
      _lastRegisterCmd = 'logaddress_add_http "${l.where}"\\nlog on';
      return l.where;
    }

    final LogSocket? s;
    final sockAdv = addressMode == RconLogAddressMode.internet && effectiveAdv.isEmpty ? 'internet' : effectiveAdv;
    try {
      if (bindPort > 0) {
        s = openLogOnPort != null
            ? await openLogOnPort!(ip, port: bindPort)
            : await openLogSocket(ip, port: bindPort, serverReportedIp: serverReportedIp, advertiseAddress: sockAdv);
      } else if (openLog != null && openLog != openLogSocket) {
        s = await openLog!(ip);
      } else if (openLogOnPort != null) {
        s = await openLogOnPort!(ip, port: 0);
      } else {
        s = await openLogSocket(ip, port: 0, serverReportedIp: serverReportedIp, advertiseAddress: sockAdv);
      }
    } on LogPortInUseException catch (e) {
      throw RconLogPortInUseError(e.port);
    }
    if (s == null) {
      throw const RconError('No local address reaches the server: no live log.');
    }
    if (_closed || gen != _logGen) {
      s.close();
      throw const RconError(rconLostMessage);
    }
    var adv = advertiseAddress.trim();
    final hook = beforeLogRegister;
    if (hook != null) {
      try {
        final override = await hook(s.address, s.port, 'UDP');
        if (override != null && override.trim().isNotEmpty) {
          adv = override.trim();
        }
      } on Object {
        s.close();
        rethrow;
      }
    }
    if (_closed || gen != _logGen) {
      s.close();
      throw const RconError(rconLostMessage);
    }
    final l = RconLiveLog(
      client,
      s,
      matches: matches,
      advertiseAddress: adv,
      bindPort: bindPort,
      addressMode: addressMode,
      gameId: gameId,
      appId: appId,
      serverReportedIp: serverReportedIp,
    )
      ..onLine = onLine
      ..onNote = onLogNote
      ..onDropped = onLogDropped;
    try {
      await l.start(serverIp: ip);
    } on Object {
      s.close();
      rethrow;
    }
    if (_closed || gen != _logGen) {
      await l.stop();
      throw const RconError(rconLostMessage);
    }
    _log = l;
    _isHttp = false;
    _listeningPort = s.port;
    _listeningProtocol = 'udp';
    final arg = client.protocol == 'HL2' ? l.where : l.where.replaceFirst(':', ' ');
    _lastRegisterCmd = 'logaddress_add $arg\\nlog on';
    return l.where;
  }

  @override
  Future<bool> ensureChatLogging() async {
    if (_closed || _log == null) {
      return false;
    }
    return _log!.ensureGoldSrcChatLogging();
  }

  @override
  Future<void> relog() async {
    if (_closed || _log == null || _lastRegisterCmd.isEmpty) {
      return;
    }
    await client.exec(_lastRegisterCmd);
    if (client.protocol == 'HL') {
      await _log?.ensureGoldSrcChatLogging();
    }
  }

  @override
  Future<void> stopLog() async {
    _logGen++;
    final l = _log;
    _log = null;
    _lastRegisterCmd = '';
    _isHttp = false;
    _listeningPort = 0;
    await l?.stop();
  }

  @override
  void close() {
    _closed = true;
    _logGen++;
    if (_log == null) {
      client.close();
      return;
    }
    unawaited(
      stopLog()
          .timeout(const Duration(seconds: 2), onTimeout: () {})
          .catchError((Object _) {})
          .whenComplete(client.close),
    );
  }
}
