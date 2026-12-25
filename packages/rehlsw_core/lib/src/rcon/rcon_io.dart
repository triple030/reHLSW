/// dart:io parts of rcon: the UDP socket of the live log on the address that routes to the server.
library;

import 'dart:async';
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

class _IoLogSocket implements CloseableLogSocket {
  _IoLogSocket(this.s, this.address) {
    _sub = s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = safeReceive(s);
      if (d != null && _q.length < 4096) {
        _q.add((Uint8List.fromList(d.data), Endpoint(d.address.address, d.port)));
        _wake?.complete();
        _wake = null;
      }
    }, onError: (Object _) {}, onDone: () { // a socket error is no line
      _closed = true;
      _wake?.complete();
      _wake = null;
    });
  }
  final RawDatagramSocket s;
  late final StreamSubscription<RawSocketEvent> _sub;
  @override
  final String address;
  final List<(Uint8List, Endpoint)> _q = [];
  Completer<void>? _wake;
  bool _closed = false;
  @override
  bool get isClosed => _closed;
  @override
  int get port => s.port;

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    if (_q.isEmpty) {
      if (_closed) return null;
      final w = _wake ??= Completer<void>();
      await w.future.timeout(Duration(milliseconds: timeoutMs), onTimeout: () {});
    }
    return _q.isEmpty ? null : _q.removeAt(0);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_sub.cancel());
    s.close();
    _wake?.complete();
    _wake = null;
  }
}

/// The own address of the network that holds [serverIp] (loopback for a local server); empty when none.
Future<String> ownAddressFor(String serverIp) async {
  final ip = parseIPv4(serverIp);
  if (ip == null) return '';
  var mine = '';
  if (ip[0] == 127) {
    mine = '127.0.0.1';
  } else {
    final n = IoLanSearchNet(IoNetwork(SystemClock()));
    await n.refresh();
    for (final (a, m) in n.networks()) {
      final ab = parseIPv4(a), mb = parseIPv4(m);
      if (ab == null || mb == null) continue;
      if (v4Number(ab) & v4Number(mb) == v4Number(ip) & v4Number(mb)) mine = a;
    }
    if (mine.isEmpty && n.networks().isNotEmpty) mine = n.networks().first.$1;
  }
  return mine;
}

/// A UDP live-log socket on [port] (0 = OS-assigned free port); its address is the own one of the network that holds [serverIp].
Future<LogSocket?> openLogSocket(String serverIp, {int port = 0}) async {
  if (port < 0 || port > 65535) return null;
  final mine = await ownAddressFor(serverIp);
  if (mine.isEmpty) return null;
  try {
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port);
    return _IoLogSocket(s, mine);
  } on SocketException {
    return null;
  }
}

/// An HTTP/1.1 CS2 live-log receiver on [port] (0 = OS-assigned free port); its advertised address routes to [serverIp].
Future<RconHttpLogServer?> openHttpLogServer(
  String serverIp, {
  int port = 0,
  String serverId = 'srv',
  bool filterSourceIp = false,
}) async {
  if (port < 0 || port > 65535) return null;
  final mine = await ownAddressFor(serverIp);
  if (mine.isEmpty) return null;
  try {
    return await RconHttpLogServer.bind(
      advertiseHost: mine,
      port: port,
      serverId: serverId,
      allowedHost: filterSourceIp ? serverIp : '',
    );
  } on SocketException {
    return null;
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
