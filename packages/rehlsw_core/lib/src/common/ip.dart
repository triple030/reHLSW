/// IP address texts without dart:io: strict parsing, canonical IPv6 text, private and own network ranges.
library;

/// A dotted quad to 4 bytes; null otherwise (no short or octal forms).
List<int>? parseIPv4(String s) {
  final p = s.split('.');
  if (p.length != 4) return null;
  final b = <int>[];
  for (final x in p) {
    if (x.isEmpty || x.length > 3 || !x.codeUnits.every((c) => c >= 0x30 && c <= 0x39)) return null;
    final n = int.parse(x);
    if (n > 255) return null;
    b.add(n);
  }
  return b;
}

/// An IPv6 text (also with a dotted IPv4 tail) to 16 bytes; null otherwise (no zone, no brackets).
List<int>? parseIPv6(String s) {
  if (!s.contains(':') || s.length > 45 || s.contains('%') || s.contains('[')) return null;
  try {
    return Uri.parseIPv6Address(s);
  } on FormatException {
    return null;
  }
}

/// The canonical text of 16 bytes (RFC 5952: lower case, the longest run of two or more zero groups as ::, IPv4 mapped as ::ffff:a.b.c.d).
String formatIPv6(List<int> b) {
  final g = [for (var i = 0; i < 8; i++) (b[2 * i] << 8) | b[2 * i + 1]];
  if (g.sublist(0, 5).every((x) => x == 0) && g[5] == 0xffff) return '::ffff:${b[12]}.${b[13]}.${b[14]}.${b[15]}';
  var best = -1, bestLen = 0;
  for (var i = 0; i < 8;) {
    if (g[i] != 0) {
      i++;
      continue;
    }
    var j = i;
    while (j < 8 && g[j] == 0) {
      j++;
    }
    if (j - i > bestLen && j - i >= 2) {
      best = i;
      bestLen = j - i;
    }
    i = j;
  }
  String hx(int x) => x.toRadixString(16);
  if (best < 0) return g.map(hx).join(':');
  final left = g.sublist(0, best).map(hx).join(':');
  final right = g.sublist(best + bestLen).map(hx).join(':');
  return '$left::$right';
}

/// An IPv4 or IPv6 text in its canonical form; null when it is no address.
String? canonicalIp(String s) {
  final v4 = parseIPv4(s);
  if (v4 != null) return v4.join('.');
  final v6 = parseIPv6(s);
  return v6 == null ? null : formatIPv6(v6);
}

/// IPv4 bytes of an IPv4 text or an IPv4 mapped IPv6 text.
List<int>? v4OfAny(String s) {
  final v4 = parseIPv4(s);
  if (v4 != null) return v4;
  final v6 = parseIPv6(s);
  if (v6 == null || !v6.sublist(0, 10).every((x) => x == 0) || v6[10] != 0xff || v6[11] != 0xff) return null;
  return v6.sublist(12);
}

/// The private IPv4 ranges of a LAN: 10/8, 172.16/12, 192.168/16, 169.254/16 (link local only when [linkLocal]).
bool privateV4(List<int> b, {bool linkLocal = true}) =>
    b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (linkLocal && b[0] == 169 && b[1] == 254);

bool _isOwnV4(List<int> b) =>
    privateV4(b) || b[0] == 127 || b[0] == 0 || (b[0] == 100 && b[1] >= 64 && b[1] <= 127) || b[0] >= 224;

int? _parseLoosePart(String x) {
  if (x.isEmpty || x.length > 12) return null;
  if (x.length > 2 && x.codeUnitAt(0) == 0x30 && (x.codeUnitAt(1) == 0x78 || x.codeUnitAt(1) == 0x58)) {
    final hex = x.substring(2);
    if (hex.length > 8 || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) return null;
    return int.tryParse(hex, radix: 16);
  }
  if (x.length > 1 && x.codeUnitAt(0) == 0x30) {
    if (!RegExp(r'^[0-7]+$').hasMatch(x)) return null;
    return int.tryParse(x, radix: 8);
  }
  if (!RegExp(r'^[0-9]+$').hasMatch(x)) return null;
  return int.tryParse(x, radix: 10);
}

/// Parses shorthand, octal, and hex IPv4 forms (`127.1`, `0x7f000001`, `0177.0.0.1`) per inet_aton.
List<int>? _parseLooseIPv4(String s) {
  final t = s.endsWith('.') && s.length > 1 ? s.substring(0, s.length - 1) : s;
  if (t.isEmpty || t.length > 48) return null;
  final parts = t.split('.');
  if (parts.length > 4) return null;
  final nums = <int>[];
  for (final x in parts) {
    final n = _parseLoosePart(x);
    if (n == null || n < 0) return null;
    nums.add(n);
  }
  for (var i = 0; i < nums.length - 1; i++) {
    if (nums[i] > 255) return null;
  }
  final last = nums.last;
  return switch (nums.length) {
    1 => last <= 0xFFFFFFFF ? [(last >> 24) & 0xFF, (last >> 16) & 0xFF, (last >> 8) & 0xFF, last & 0xFF] : null,
    2 => last <= 0xFFFFFF ? [nums[0], (last >> 16) & 0xFF, (last >> 8) & 0xFF, last & 0xFF] : null,
    3 => last <= 0xFFFF ? [nums[0], nums[1], (last >> 8) & 0xFF, last & 0xFF] : null,
    4 => last <= 0xFF ? nums : null,
    _ => null,
  };
}

/// An address of this computer or the own network (16 X73): private ranges, loopback, 0.0.0.0/8, CGNAT 100.64.0.0/10,
/// multicast/broadcast (224.0.0.0/4, 240.0.0.0/4, 255.255.255.255, ff00::/8), shorthand/octal/hex IPv4 forms,
/// IPv6 ::, ::1, ::x.x.x.x (IPv4-compatible), fc00::/7, fe80::/10, 6to4 (2002::/16), Teredo (2001:0::/32),
/// NAT64 (64:ff9b::/96, 64:ff9b:1::/48), and mapped forms.
bool isOwnNetwork(String host) {
  final h0 = host.startsWith('[') && host.endsWith(']') ? host.substring(1, host.length - 1) : host;
  final pct = h0.indexOf('%');
  final h = pct >= 0 ? h0.substring(0, pct) : h0;
  final v4 = v4OfAny(h);
  if (v4 != null && _isOwnV4(v4)) return true;
  final loose = _parseLooseIPv4(h);
  if (loose != null && _isOwnV4(loose)) return true;
  final v6 = parseIPv6(h);
  if (v6 == null) return false;
  // Unspecified (::), loopback (::1), and deprecated IPv4-compatible (::x.x.x.x)
  if (v6.sublist(0, 12).every((x) => x == 0)) return true;
  // IPv4-translated (::ffff:0:x.x.x.x)
  if (v6.sublist(0, 8).every((x) => x == 0) && v6[8] == 0xff && v6[9] == 0xff && v6[10] == 0 && v6[11] == 0 && _isOwnV4(v6.sublist(12))) return true;
  // Multicast (ff00::/8), ULA (fc00::/7), link-local (fe80::/10)
  if (v6[0] == 0xff || (v6[0] & 0xfe) == 0xfc || (v6[0] == 0xfe && (v6[1] & 0xc0) == 0x80)) return true;
  // 6to4 (2002::/16)
  if (v6[0] == 0x20 && v6[1] == 0x02) return true;
  // Teredo (2001:0::/32)
  if (v6[0] == 0x20 && v6[1] == 0x01 && v6[2] == 0x00 && v6[3] == 0x00) return true;
  // NAT64 well-known prefix (64:ff9b::/96) and local-use prefix (64:ff9b:1::/48)
  if (v6[0] == 0x00 && v6[1] == 0x64 && v6[2] == 0xff && v6[3] == 0x9b) {
    if (v6.sublist(4, 12).every((x) => x == 0)) return true;
    if (v6[4] == 0x00 && v6[5] == 0x01) return true;
  }
  return false;
}
