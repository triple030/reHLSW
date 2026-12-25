import 'dart:async';
import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:rehlsw_core/io.dart' show openHttpLogServer, openLogSocket;
import 'package:rehlsw_core/rehlsw_core.dart';

const String rconLogOnly = 'The live log works for GoldSrc and Source servers only.';
const String rconChoose = 'Choose a server in the list.';

/// Validates an IPv4 address, IPv6 address, or CIDR subnet (`ip/prefix`).
bool isValidBanIpOrCidr(String raw) {
  final t = raw.trim();
  if (t.isEmpty) {
    return false;
  }
  final slash = t.indexOf('/');
  if (slash < 0) {
    return parseIPv4(t) != null || InternetAddress.tryParse(t) != null;
  }
  final host = t.substring(0, slash);
  final prefixStr = t.substring(slash + 1);
  if (!RegExp(r'^\d{1,3}$').hasMatch(prefixStr)) {
    return false;
  }
  final prefix = int.parse(prefixStr);
  if (parseIPv4(host) != null) {
    return prefix >= 0 && prefix <= 32;
  }
  final addr = InternetAddress.tryParse(host);
  if (addr != null && addr.type == InternetAddressType.IPv6) {
    return prefix >= 0 && prefix <= 128;
  }
  return false;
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

/// Optional advanced ban / command-set hook implemented by [CoreRconLink].
abstract interface class RconBanAdvanced {
  RconSet get rconSet;
  Future<String> banId(RconPlayer p, int minutes, {bool kick = false, String reason = ''});
  Future<String> banIp(RconPlayer p, int minutes, {bool kick = false, String reason = ''});
  Future<String> addManualBan(String idOrIp, int minutes, {required bool byIp});
}

/// The core's rcon client and live log behind [RconLink].
class CoreRconLink implements RconLink, RconLogAdvertise, RconLogConfig, RconBanAdvanced {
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
  int bindPort = 0;
  @override
  RconLogAddressMode addressMode = RconLogAddressMode.lan;
  @override
  String gameId = '';
  @override
  int appId = 0;
  @override
  Future<String?> Function(String localIp, int localPort, String protocol)? beforeLogRegister;

  RconLiveLog? _log;
  bool _closed = false;
  bool _isHttp = false;
  int _listeningPort = 0;
  String _listeningProtocol = 'udp';
  String _lastRegisterCmd = '';

  @override
  RconSet get rconSet => client.set;
  @override
  bool get isHttpLog => _isHttp;
  @override
  int get listeningPort => _listeningPort;
  @override
  String get listeningProtocol => _listeningProtocol;

  @override
  String get protocol => client.protocol;
  @override
  bool get hasKickChange => client.hasKickChange;
  @override
  bool get canLog => protocol == 'HL' || protocol == 'HL2';
  @override
  void Function(String dir, String text)? get traffic => client.traffic;
  @override
  set traffic(void Function(String dir, String text)? f) => client.traffic = f;
  @override
  Future<String> connect() => client.connect();
  @override
  Future<String> exec(String command) => client.exec(command);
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
    var target = idOrIp.trim();
    if (target.isEmpty) {
      throw const RconError('Enter a SteamID or IP address to ban.');
    }
    if (minutes < 0) {
      throw const RconError(banMinutesHint);
    }
    final set = client.set;
    final secs = '${minutes * set.banTimeMult}';
    final time = minutes == 0 ? set.permBanTime : (protocol == 'BF3' ? 'seconds $secs' : secs);
    final tpl = byIp ? set.cmd('banip') : set.cmd('banid');
    final allowed = byIp ? set.banIp : set.banId;
    if (!allowed || tpl.isEmpty) {
      throw RconError(byIp ? 'This game does not support IP bans.' : 'This game does not support ID bans.');
    }
    if (byIp && !isValidBanIpOrCidr(target)) {
      throw const RconError('Enter a valid IP address.');
    }
    if (!byIp) {
      final parsedSteam = SteamId.tryParse(target);
      if (!rconBannableId(target) && parsedSteam == null) {
        throw const RconError('Enter a valid SteamID or GUID.');
      }
      // GoldSrc `banid` expects STEAM_0:Y:Z rather than SteamID64 or Steam3.
      if (protocol == 'HL' && parsedSteam != null) {
        target = parsedSteam.steam2;
      }
    }
    var out = await client.exec(rconFill(tpl, ban: target, time: time));
    final write = set.cmd(byIp ? 'banipwrite' : 'banidwrite');
    if (set.banSave && write.isNotEmpty) {
      out += await client.exec(write);
    }
    return out;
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
    final ip = await client.net.resolve(client.host, 5000);
    if (ip == null) {
      throw const RconError('Host not found.');
    }

    final wantHttp = RconLiveLog.shouldUseHttpLog(gameId: gameId, appId: appId);
    if (wantHttp) {
      final opener = openHttpLog ?? openHttpLogServer;
      final recv = await opener(ip, port: bindPort, serverId: 'srv');
      if (recv == null) {
        throw const RconError('No local address reaches the server: could not start HTTP live log.');
      }
      if (_closed) {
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
      if (_closed) {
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
      if (_closed) {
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
    if (bindPort > 0) {
      s = await (openLogOnPort ?? openLogSocket)(ip, port: bindPort);
    } else if (openLog != null) {
      s = await openLog!(ip);
    } else {
      s = await (openLogOnPort ?? openLogSocket)(ip, port: 0);
    }
    if (s == null) {
      throw const RconError('No local address reaches the server: no live log.');
    }
    if (_closed) {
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
    if (_closed) {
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
    )..onLine = onLine;
    try {
      await l.start(serverIp: ip);
    } on Object {
      s.close();
      rethrow;
    }
    if (_closed) {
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
  Future<void> relog() async {
    if (_closed || _log == null || _lastRegisterCmd.isEmpty) {
      return;
    }
    await client.exec(_lastRegisterCmd);
  }

  @override
  Future<void> stopLog() async {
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
