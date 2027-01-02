/// dart:io parts of rcon: the UDP socket of the live log on the address that routes to the server.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../common/ip.dart';
import '../lan/lan_hosts.dart';
import '../lan/lan_net_io.dart';
import '../query/io_network.dart';
import '../common/datagram_sender.dart';
import '../query/record.dart';
import 'pb_ucon.dart';
import 'rcon_http_log.dart';
import 'rcon_session.dart';

export 'firewall_check.dart';
export 'rcon_http_log.dart';
export 'upnp_igd.dart';

/// Thrown when a requested fixed live-log bind port is already bound by another RCON session or process.
class LogPortInUseException implements Exception {
  const LogPortInUseException(this.port);
  final int port;

  @override
  String toString() => 'Log port $port is already in use by another RCON session.';
}

final Set<(String, int)> _activeLogBindings = <(String, int)>{};

bool _isAddrInUse(SocketException e) {
  final code = e.osError?.errorCode;
  if (code == 10048 || code == 98 || code == 48) return true;
  final msg = '${e.message} ${e.osError?.message ?? ''}'.toLowerCase();
  return msg.contains('in use') || msg.contains('only one usage') || msg.contains('already');
}

Future<List<String>> _allHostLocalIpv4() async {
  try {
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final seen = <String>{};
    final out = <String>[];
    for (final ni in list) {
      for (final a in ni.addresses) {
        if (seen.add(a.address)) out.add(a.address);
      }
    }
    return out;
  } on Object {
    return const <String>[];
  }
}

class _IoLogSocket implements CloseableLogSocket, LocalIpsLogSocket {
  _IoLogSocket(this.s, this.address, {List<String> localIps = const <String>[], this.onClose})
      : localIps = List<String>.unmodifiable(localIps) {
    _sub = s.listen((e) {
      if (e != RawSocketEvent.read) return;
      var added = false;
      for (var n = 0; n < 64; n++) {
        final d = safeReceive(s);
        if (d == null) break;
        if (_q.length < 4096) {
          _q.addLast((Uint8List.fromList(d.data), Endpoint(d.address.address, d.port)));
          added = true;
        }
      }
      if (added) _notifyWake();
    }, onError: (Object _) {}, onDone: () { // a socket error is no line
      if (!_closed) {
        _closed = true;
        onClose?.call();
      }
      _notifyWake();
    });
  }
  final RawDatagramSocket s;
  final void Function()? onClose;
  late final StreamSubscription<RawSocketEvent> _sub;
  @override
  final String address;
  @override
  final List<String> localIps;
  final Queue<(Uint8List, Endpoint)> _q = Queue<(Uint8List, Endpoint)>();
  final List<Completer<void>> _waiters = <Completer<void>>[];
  bool _closed = false;
  @override
  bool get isClosed => _closed;
  @override
  int get port => s.port;

  void _notifyWake() {
    if (_waiters.isEmpty) return;
    final list = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final w in list) {
      if (!w.isCompleted) {
        w.complete();
      }
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    if (_q.isNotEmpty) return _q.removeFirst();
    if (_closed || timeoutMs <= 0) return null;
    final sw = Stopwatch()..start();
    while (_q.isEmpty && !_closed) {
      final rem = timeoutMs - sw.elapsedMilliseconds;
      if (rem <= 0) break;
      final w = Completer<void>();
      _waiters.add(w);
      final timer = Timer(Duration(milliseconds: rem), () {
        _waiters.remove(w);
        if (!w.isCompleted) {
          w.complete();
        }
      });
      await w.future;
      timer.cancel();
      _waiters.remove(w);
    }
    return _q.isEmpty ? null : _q.removeFirst();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    s.close();
    unawaited(_sub.cancel());
    onClose?.call();
    _notifyWake();
  }
}

bool _isVirtualBoxHostOnly(List<int> b) => b[0] == 192 && b[1] == 168 && b[2] == 56;

bool _isUsableNonLoopbackV4(List<int> b) => b[0] != 0 && b[0] != 127 && b[0] < 224 && !(b[0] == 169 && b[1] == 254);

String _subnetMatch(List<int> target, List<(String, String)> networks) {
  final targetNum = v4Number(target);
  var best = '';
  var bestMask = -1;
  for (final (a, m) in networks) {
    final ab = parseIPv4(a), mb = parseIPv4(m);
    if (ab == null || mb == null) continue;
    final maskNum = v4Number(mb);
    if ((v4Number(ab) & maskNum) == (targetNum & maskNum) && maskNum > bestMask) {
      bestMask = maskNum;
      best = a;
    }
  }
  return best;
}

String _pickPrimaryLan(List<(String, String)> networks, {String? defaultRouteIp}) {
  final def = defaultRouteIp?.trim() ?? '';
  if (def.isNotEmpty) {
    final db = parseIPv4(def);
    if (db != null && _isUsableNonLoopbackV4(db)) return def;
  }
  var fallback = '';
  for (final (a, _) in networks) {
    final ab = parseIPv4(a);
    if (ab == null || !_isUsableNonLoopbackV4(ab)) continue;
    if (!_isVirtualBoxHostOnly(ab)) return a;
    if (fallback.isEmpty) fallback = a;
  }
  return fallback;
}

/// Pure selection of the host IPv4 to advertise to [serverIp] given host [networks],
/// optional [serverReportedIp] from `status` (`tcp/ip` or `udp/ip`), and optional OS [defaultRouteIp].
/// When [serverIp] is loopback and [serverReportedIp] is a non-loopback address (for example a Docker
/// container or VM), returns the host's primary routable LAN IPv4 instead of `127.0.0.1`.
String selectOwnAddressFor(
  String serverIp,
  List<(String, String)> networks, {
  String? serverReportedIp,
  String? defaultRouteIp,
}) {
  final ip = parseIPv4(serverIp);
  if (ip == null) return '';
  if (ip[0] == 127) {
    final rep = serverReportedIp?.trim() ?? '';
    final repBytes = rep.isEmpty ? null : parseIPv4(rep);
    if (repBytes != null && _isUsableNonLoopbackV4(repBytes)) {
      final matched = _subnetMatch(repBytes, networks);
      if (matched.isNotEmpty) return matched;
      final primary = _pickPrimaryLan(networks, defaultRouteIp: defaultRouteIp);
      if (primary.isNotEmpty) return primary;
    }
    return '127.0.0.1';
  }
  final matched = _subnetMatch(ip, networks);
  if (matched.isNotEmpty) return matched;
  return _pickPrimaryLan(networks, defaultRouteIp: defaultRouteIp);
}

/// The own address of the network that holds [serverIp] (loopback for a local server unless [serverReportedIp]
/// indicates a non-loopback container/VM/LAN bind); empty when none.
Future<String> ownAddressFor(String serverIp, {String? serverReportedIp}) async {
  final ip = parseIPv4(serverIp);
  if (ip == null) return '';
  if (ip[0] == 127) {
    final rep = serverReportedIp?.trim() ?? '';
    final repBytes = rep.isEmpty ? null : parseIPv4(rep);
    if (repBytes == null || !_isUsableNonLoopbackV4(repBytes)) {
      return '127.0.0.1';
    }
  }
  final n = IoLanSearchNet(IoNetwork(SystemClock()));
  await n.refresh();
  final defaultRouteIp = await IoLanSearchNet.primaryLanIp(probeDest: ip[0] == 127 ? '1.1.1.1' : serverIp);
  return selectOwnAddressFor(
    serverIp,
    n.networks(),
    serverReportedIp: serverReportedIp,
    defaultRouteIp: defaultRouteIp,
  );
}

/// A UDP live-log socket on [port] (0 = OS-assigned free port); its address is the own one of the network that holds [serverIp].
/// Throws [LogPortInUseException] when [port] > 0 is already bound by another RCON session or process.
Future<LogSocket?> openLogSocket(
  String serverIp, {
  int port = 0,
  String? serverReportedIp,
  String advertiseAddress = '',
}) async {
  if (port < 0 || port > 65535) return null;
  final mine = await ownAddressFor(serverIp, serverReportedIp: serverReportedIp);
  if (mine.isEmpty) return null;
  if (port > 0 && !_activeLogBindings.add(('udp', port))) {
    throw LogPortInUseException(port);
  }
  final bindAddr =
      (mine == '127.0.0.1' && advertiseAddress.trim().isEmpty) ? InternetAddress.loopbackIPv4 : InternetAddress.anyIPv4;
  RawDatagramSocket? boundSocket;
  var boundPort = port;
  try {
    final localIpsFuture = _allHostLocalIpv4();
    final s = await RawDatagramSocket.bind(bindAddr, port, reuseAddress: false);
    boundSocket = s;
    boundPort = s.port;
    if (port == 0) {
      _activeLogBindings.add(('udp', boundPort));
    }
    final localIps = await localIpsFuture;
    boundSocket = null;
    return _IoLogSocket(
      s,
      mine,
      localIps: localIps,
      onClose: () => _activeLogBindings.remove(('udp', boundPort)),
    );
  } on SocketException catch (e) {
    boundSocket?.close();
    if (port > 0 || boundPort > 0) _activeLogBindings.remove(('udp', boundPort));
    if (port > 0 && _isAddrInUse(e)) {
      throw LogPortInUseException(port);
    }
    return null;
  } on Object {
    boundSocket?.close();
    if (port > 0 || boundPort > 0) _activeLogBindings.remove(('udp', boundPort));
    rethrow;
  }
}

/// An HTTP/1.1 CS2 live-log receiver on [port] (0 = OS-assigned free port); its advertised address routes to [serverIp].
/// Throws [LogPortInUseException] when [port] > 0 is already bound by another RCON session or process.
Future<RconHttpLogServer?> openHttpLogServer(
  String serverIp, {
  int port = 0,
  String serverId = 'srv',
  bool filterSourceIp = false,
  String? serverReportedIp,
  String advertiseAddress = '',
}) async {
  if (port < 0 || port > 65535) return null;
  final mine = await ownAddressFor(serverIp, serverReportedIp: serverReportedIp);
  if (mine.isEmpty) return null;
  if (port > 0 && !_activeLogBindings.add(('tcp', port))) {
    throw LogPortInUseException(port);
  }
  final bindAddr =
      (mine == '127.0.0.1' && advertiseAddress.trim().isEmpty) ? InternetAddress.loopbackIPv4 : InternetAddress.anyIPv4;
  try {
    late final int boundPort;
    final srv = await RconHttpLogServer.bind(
      advertiseHost: mine,
      bindAddress: bindAddr,
      port: port,
      serverId: serverId,
      allowedHost: filterSourceIp ? serverIp : '',
      onClose: () => _activeLogBindings.remove(('tcp', boundPort)),
    );
    boundPort = srv.port;
    if (port == 0) {
      _activeLogBindings.add(('tcp', boundPort));
    }
    return srv;
  } on SocketException catch (e) {
    if (port > 0) _activeLogBindings.remove(('tcp', port));
    if (port > 0 && _isAddrInUse(e)) {
      throw LogPortInUseException(port);
    }
    return null;
  } on Object {
    if (port > 0) _activeLogBindings.remove(('tcp', port));
    rethrow;
  }
}

class _IoUconSocket extends _IoLogSocket implements UconSocket {
  _IoUconSocket(super.s, super.address) : _tx = DatagramSender(s);
  final DatagramSender _tx;

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    final ip = InternetAddress.tryParse(to.host);
    if (ip != null && ip.type == InternetAddressType.IPv4) await _tx.send(b, ip, to.port); // an IPv4 socket (02 rule 93a)
  }
}

/// The socket of PunkBuster UCON (12 R14c): as the log socket, and it sends.
Future<UconSocket?> openUconSocket(String serverIp) async {
  final mine = await ownAddressFor(serverIp);
  if (mine.isEmpty) return null;
  try {
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    return _IoUconSocket(s, mine);
  } on SocketException {
    return null;
  }
}
