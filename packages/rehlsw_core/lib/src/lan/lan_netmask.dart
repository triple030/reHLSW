/// The masks of the own IPv4 networks (09-lan N49, N50), read from what the system tells: the Windows table of GetIpAddrTable,
/// the Linux routing table /proc/net/route. Parsing only; the reading is in io.dart. Bounded: 256 rows.
library;

import 'dart:typed_data';

const int maxNetRows = 256;

bool _usable(int a) => a != 0 && (a >> 24) != 127 && (a >> 24) != 0;
String _v4(int a) => '${(a >> 24) & 255}.${(a >> 16) & 255}.${(a >> 8) & 255}.${a & 255}';

/// A mask of contiguous ones from the top (255.255.252.0 yes, 255.0.255.0 no).
bool validMask(int m) {
  if (m == 0) return false;
  final inv = ~m & 0xffffffff;
  return inv & (inv + 1) == 0;
}

/// MIB_IPADDRTABLE: dwNumEntries, then rows of 24 bytes (dwAddr, dwIndex, dwMask, dwBCastAddr, dwReasmSize, two shorts); addresses
/// in network order. (address, mask) of every usable row.
List<(String, String)> parseIpAddrTable(Uint8List b) {
  if (b.length < 4) return const [];
  final bd = ByteData.sublistView(b);
  final n = bd.getUint32(0, Endian.little);
  final out = <(String, String)>[];
  for (var i = 0; i < n && i < maxNetRows && 4 + 24 * i + 24 <= b.length; i++) {
    final o = 4 + 24 * i;
    final addr = bd.getUint32(o, Endian.big), mask = bd.getUint32(o + 8, Endian.big);
    if (_usable(addr) && validMask(mask)) out.add((_v4(addr), _v4(mask)));
  }
  return out;
}

/// The mask of each own address from /proc/net/route (Destination and Mask in hex, little endian): the narrowest route whose
/// network holds the address; an address without one gets none.
List<(String, String)> masksFromProcRoute(String route, List<String> own) {
  final routes = <(int, int)>[];
  for (final line in route.split('\n').skip(1).take(maxNetRows)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 8) continue;
    final d = int.tryParse(f[1], radix: 16), m = int.tryParse(f[7], radix: 16);
    if (d == null || m == null || f[1].length != 8 || f[7].length != 8) continue;
    int swap(int x) => ((x & 0xff) << 24) | ((x >> 8 & 0xff) << 16) | ((x >> 16 & 0xff) << 8) | (x >> 24 & 0xff);
    final dd = swap(d), mm = swap(m);
    if (dd != 0 && validMask(mm)) routes.add((dd, mm));
  }
  final out = <(String, String)>[];
  for (final ip in own.take(maxNetRows)) {
    final p = ip.split('.');
    if (p.length != 4) continue;
    final b = p.map(int.tryParse).toList();
    if (b.any((x) => x == null || x < 0 || x > 255)) continue;
    final a = (b[0]! << 24) | (b[1]! << 16) | (b[2]! << 8) | b[3]!;
    if (!_usable(a)) continue;
    int? best;
    for (final (d, m) in routes) {
      if (a & m == d && (best == null || m > best)) best = m;
    }
    if (best != null) out.add((ip, _v4(best)));
  }
  return out;
}
