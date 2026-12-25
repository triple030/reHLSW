/// Addresses of the LAN search and sweep (09-lan N39, N50, N52): subnet hosts, remembered computers and servers, the deep scan pace.
library;

import '../common/ip.dart';
import '../query/record.dart';

int v4Number(List<int> b) => (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
String v4Text(int a) => '${(a >> 24) & 255}.${(a >> 16) & 255}.${(a >> 8) & 255}.${a & 255}';

/// The other addresses of the subnet of [ip] (no network, broadcast or own address); never wider than a /[widest] network (16 to 30).
Iterable<int> subnetHosts(String ip, String mask, int widest) sync* {
  final b = parseIPv4(ip), m = parseIPv4(mask);
  if (b == null || m == null) return;
  final me = v4Number(b);
  final w = widest.clamp(16, 30);
  final msk = (v4Number(m) | ((0xffffffff << (32 - w)) & 0xffffffff)) & 0xffffffff;
  final net = me & msk, last = net | (~msk & 0xffffffff);
  for (var a = net + 1; a < last; a++) {
    if (a != me) yield a;
  }
}

/// A private IPv4 of a LAN computer (10/8, 172.16/12, 192.168/16); null otherwise.
String? lanPrivateV4(String h) {
  final b = parseIPv4(h);
  return b != null && privateV4(b, linkLocal: false) ? b.join('.') : null;
}

/// A local or virtual-LAN IPv4 address: RFC 1918, loopback, link-local (169.254/16), CGNAT/Tailscale (100.64/10),
/// Hamachi (25/8), and Radmin VPN (26/8); null otherwise.
String? lanReachableV4(String h, {bool includeVpn = true}) {
  final b = parseIPv4(h);
  if (b == null) return null;
  if (privateV4(b, linkLocal: true) || b[0] == 127) return b.join('.');
  if (includeVpn) {
    if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return b.join('.'); // Tailscale / CGNAT
    if (b[0] == 25 || b[0] == 26) return b.join('.'); // Hamachi / Radmin VPN
  }
  return null;
}

/// "family@ip:port" of lan.knownServers; null when the family is empty, the address not private IPv4 or the port out of range.
(String, Endpoint)? parseKnownServer(String e) {
  final at = e.indexOf('@'), c = e.lastIndexOf(':');
  if (at <= 0 || c <= at) return null;
  final ps = e.substring(c + 1);
  final port = ps.isNotEmpty && ps.length <= 6 && ps.codeUnits.every((x) => x >= 0x30 && x <= 0x39) ? int.parse(ps) : -1;
  if (port < 1 || port > 65535) return null;
  final ip = lanPrivateV4(e.substring(at + 1, c));
  return ip == null ? null : (e.substring(0, at), Endpoint(ip, port));
}

const int knownHostsMax = 32, knownServersMax = 200, deepHostsMax = 8, deepEveryMs = 600000;

/// Remembered computers and servers of the LAN search, newest last (settings lan.knownHosts, lan.knownServers).
class LanKnown {
  LanKnown({String hosts = '', String servers = ''}) {
    for (final h in hosts.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).take(knownHostsMax)) {
      final p = lanPrivateV4(h);
      if (p != null && !this.hosts.contains(p)) this.hosts.add(p);
    }
    for (final s in servers.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).take(knownServersMax)) {
      if (parseKnownServer(s) != null && !this.servers.contains(s)) this.servers.add(s);
    }
  }
  final List<String> hosts = [];
  final List<String> servers = [];
  final Map<String, int> _deepAt = {};

  String get hostsSetting => hosts.join(',');
  String get serversSetting => servers.join(',');

  void rememberHosts(Iterable<String> found) {
    for (final h in found.toSet()) {
      final p = lanPrivateV4(h);
      if (p == null) continue;
      hosts.remove(p);
      hosts.add(p);
    }
    while (hosts.length > knownHostsMax) {
      hosts.removeAt(0);
    }
  }

  void rememberServers(Iterable<(String, String, int)> found) {
    for (final (fam, host, port) in found) {
      final e = '$fam@$host:$port';
      if (fam.isEmpty || fam.contains('@') || fam.contains(',') || parseKnownServer(e) == null) continue;
      servers.remove(e);
      servers.add(e);
    }
    while (servers.length > knownServersMax) {
      servers.removeAt(0);
    }
  }

  List<Endpoint> serversOf(String family) => [
        for (final s in servers)
          if (parseKnownServer(s) case (final f, final ep) when f == family) ep
      ];

  /// True once per 10 minutes and computer: then it is asked on every port.
  bool deepDue(String host, int nowMs) {
    final t = _deepAt[host];
    if (t != null && nowMs - t < deepEveryMs) return false;
    _deepAt[host] = nowMs;
    return true;
  }
}
