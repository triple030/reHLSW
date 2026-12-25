/// Shared parts of the UDP master readers (03-masters): host resolving, quiet gap, the total limit, the entry cap.
library;

import 'dart:typed_data';

import '../query/family.dart';
import '../query/record.dart';

const int udpMasterCap = 20000, udpQuietMs = 2500;

/// 03 limits: every UDP reader ends after 15 s in all, also when a master keeps sending other packets.
const int udpTotalMs = 15000;

/// "host" or "host:port" to host and port (the default when none).
(String, int) splitHostPort(String s, int dflt) {
  final i = s.lastIndexOf(':');
  if (i > 0) {
    final n = int.tryParse(s.substring(i + 1));
    if (n != null && n > 0 && n < 65536) return (s.substring(0, i), n);
  }
  return (s, dflt);
}

/// The port of an internal entry host/port[+port][/arg], or the default.
int portOf(String entry, int dflt) {
  final p = entry.split('/');
  if (p.length > 1) {
    final n = int.tryParse(p[1].split('+')[0]);
    if (n != null && n > 0 && n < 65536) return n;
  }
  return dflt;
}

String ipv4Of(List<int> b, int o) => '${b[o]}.${b[o + 1]}.${b[o + 2]}.${b[o + 3]}';

/// Public IPv4 for list readers that keep public addresses only (Odamex, Zandronum, NWN).
bool publicV4(String ip) {
  final p = ip.split('.');
  if (p.length != 4) return false;
  final b = [for (final x in p) int.tryParse(x) ?? -1];
  if (b.any((x) => x < 0 || x > 255)) return false;
  return !(b[0] == 0 ||
      b[0] == 10 ||
      b[0] == 127 ||
      b[0] >= 224 ||
      (b[0] == 169 && b[1] == 254) ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 100 && b[1] >= 64 && b[1] <= 127));
}

/// Sends [request] to a master and hands every packet to [onPacket] until it returns false, [quietMs] pass without a packet,
/// or the total limit ends. The host through the master gate (03 rules 66, 67).
Future<void> udpMasterRead(QueryEnv env, String host, int port, List<int> request, bool Function(Uint8List b) onPacket,
    {int quietMs = udpQuietMs}) async {
  final ip = await env.masters.open(env.net, host, port);
  if (ip == null) return;
  final udp = await env.net.udp(ip, port);
  if (udp == null) return;
  try {
    final until = env.clock.nowMs() + udpTotalMs;
    await udp.send(request);
    while (true) {
      final left = until - env.clock.nowMs();
      if (left <= 0) return;
      final d = await udp.receive(left < quietMs ? left : quietMs);
      if (d == null) return;
      // the reader says when a packet is an answer of its protocol (rule 73a): any byte would count, so
      // junk from a master would read as "0 servers from the master"
      if (!onPacket(d)) return;
    }
  } finally {
    udp.close();
  }
}

/// Request and answer pages: [next] gives the next request from an answer, null ends; 15 s in all (03 limits).
Future<void> udpMasterPages(
  QueryEnv env,
  String host,
  int port,
  List<int> first,
  int pages,
  int pageMs,
  List<int>? Function(Uint8List answer) next, {
  bool Function()? cancelled,
}) async {
  if (cancelled?.call() ?? false) return;
  final ip = await env.masters.open(env.net, host, port);
  if (ip == null || (cancelled?.call() ?? false)) return;
  final udp = await env.net.udp(ip, port);
  if (udp == null) return;
  try {
    final until = env.clock.nowMs() + udpTotalMs;
    List<int>? req = first;
    for (var i = 0; i < pages && req != null; i++) {
      if (cancelled?.call() ?? false) return;
      final left = until - env.clock.nowMs();
      if (left <= 0) return;
      await udp.send(req);
      var d = await udp.receive(left < pageMs ? left : pageMs);
      if (cancelled?.call() ?? false) return;
      // Retry mid-list packet loss once only after the master has already proven alive on page 0.
      if (d == null && i > 0 && until - env.clock.nowMs() > 500) {
        final left2 = until - env.clock.nowMs();
        await udp.send(req);
        d = await udp.receive(left2 < pageMs ? left2 : pageMs);
        if (cancelled?.call() ?? false) return;
      }
      if (d == null) return;
      req = next(d);
    }
  } finally {
    udp.close();
  }
}

/// An endpoint from 4 address bytes and a port.
Endpoint ep4(List<int> b, int o, int port) => Endpoint(ipv4Of(b, o), port);
