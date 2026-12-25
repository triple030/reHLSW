import 'dart:typed_data';

/// A strict dotted quad (four decimal parts 0 to 255, no leading zeros); null otherwise.
Uint8List? parseIPv4(String s) {
  final p = s.split('.');
  if (p.length != 4) return null;
  final out = Uint8List(4);
  for (var i = 0; i < 4; i++) {
    final x = p[i];
    if (x.isEmpty || x.length > 3 || (x.length > 1 && x[0] == '0')) return null;
    var v = 0;
    for (final c in x.codeUnits) {
      if (c < 48 || c > 57) return null;
      v = v * 10 + c - 48;
    }
    if (v > 255) return null;
    out[i] = v;
  }
  return out;
}

/// An IPv6 address (16 bytes); null for anything else (IPv4, names, scope ids).
Uint8List? parseIPv6(String s) {
  if (!s.contains(':') || s.contains('%') || s.length > 45) return null;
  try {
    return Uint8List.fromList(Uri.parseIPv6Address(s));
  } on FormatException {
    return null;
  }
}

/// The text form of an IPv6 address (RFC 5952: lower case, longest zero run as ::, IPv4 mapped as ::ffff:a.b.c.d).
String formatIPv6(List<int> b) {
  var mapped = true;
  for (var i = 0; i < 10; i++) {
    if (b[i] != 0) mapped = false;
  }
  if (mapped && b[10] == 0xff && b[11] == 0xff) return '::ffff:${b[12]}.${b[13]}.${b[14]}.${b[15]}';
  final g = [for (var i = 0; i < 8; i++) (b[i * 2] << 8) | b[i * 2 + 1]];
  var bestAt = -1, bestLen = 0;
  for (var i = 0; i < 8;) {
    if (g[i] != 0) {
      i++;
      continue;
    }
    var j = i;
    while (j < 8 && g[j] == 0) {
      j++;
    }
    if (j - i > bestLen) {
      bestAt = i;
      bestLen = j - i;
    }
    i = j;
  }
  if (bestLen < 2) bestAt = -1;
  final parts = <String>[];
  for (var i = 0; i < 8; i++) {
    if (i == bestAt) {
      parts.add(i == 0 ? ':' : '');
      i += bestLen - 1;
      if (i == 7) parts.add('');
      continue;
    }
    parts.add(g[i].toRadixString(16));
  }
  return parts.join(':');
}

bool _lan4(List<int> b) =>
    b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) || b[0] == 127;

/// An address of the own network (LAN party, 16 X73): IPv4 10/8, 172.16/12, 192.168/16, 169.254/16, loopback;
/// IPv6 ::1, unique local fc00::/7, link local fe80::/10, and IPv4 mapped forms of the IPv4 ranges. Names are never own network.
bool isLanHost(String? host) {
  final h = host ?? '';
  final v4 = parseIPv4(h);
  if (v4 != null) return _lan4(v4);
  final v6 = parseIPv6(h);
  if (v6 == null) return false;
  var zero = true;
  for (var i = 0; i < 15; i++) {
    if (v6[i] != 0) zero = false;
  }
  if (zero && v6[15] == 1) return true;
  if ((v6[0] & 0xfe) == 0xfc) return true;
  if (v6[0] == 0xfe && (v6[1] & 0xc0) == 0x80) return true;
  var mapped = true;
  for (var i = 0; i < 10; i++) {
    if (v6[i] != 0) mapped = false;
  }
  return mapped && v6[10] == 0xff && v6[11] == 0xff && _lan4(v6.sublist(12));
}
