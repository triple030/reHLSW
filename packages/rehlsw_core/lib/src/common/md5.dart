/// MD5 (RFC 1321) for ids only (server ids of the lists), never for security.
library;

import 'dart:typed_data';

final Uint32List _s = Uint32List.fromList(const [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
]);

// floor(abs(sin(i + 1)) * 2^32), the table of RFC 1321
final Uint32List _k = Uint32List.fromList(const [
  0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
  0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
  0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
  0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
  0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
  0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
  0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
  0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
]);

/// [start]: other four start words (PunkBuster UCON keys, 12 R14c); plain MD5 without.
Uint8List md5(List<int> input, {List<int>? start}) => (Md5Hasher(start: start)..add(input)).close();

/// MD5 in parts: only to check a download of a host that publishes nothing else (08 G29).
class Md5Hasher {
  Md5Hasher({List<int>? start})
      : _a0 = start == null ? 0x67452301 : start[0] & 0xffffffff,
        _b0 = start == null ? 0xefcdab89 : start[1] & 0xffffffff,
        _c0 = start == null ? 0x98badcfe : start[2] & 0xffffffff,
        _d0 = start == null ? 0x10325476 : start[3] & 0xffffffff;

  int _a0;
  int _b0;
  int _c0;
  int _d0;
  final Uint8List _buf = Uint8List(64);
  final Uint32List _m = Uint32List(16);
  int _n = 0;
  int _len = 0;
  bool _done = false;

  void add(List<int> data) {
    if (_done) throw StateError('closed');
    final len = data.length;
    if (len == 0) return;
    _len += len;
    var off = 0;
    if (_n > 0) {
      final need = 64 - _n;
      final take = len < need ? len : need;
      _buf.setRange(_n, _n + take, data, 0);
      _n += take;
      off += take;
      if (_n == 64) {
        _blockU8(_buf, 0);
        _n = 0;
      }
    }
    if (data is Uint8List) {
      while (off + 64 <= len) {
        _blockU8(data, off);
        off += 64;
      }
    } else {
      while (off + 64 <= len) {
        _blockList(data, off);
        off += 64;
      }
    }
    if (off < len) {
      final rem = len - off;
      _buf.setRange(0, rem, data, off);
      _n = rem;
    }
  }

  void _blockU8(Uint8List b, int o) {
    final m = _m;
    for (var i = 0; i < 16; i++) {
      final j = o + (i << 2);
      m[i] = b[j] | (b[j + 1] << 8) | (b[j + 2] << 16) | (b[j + 3] << 24);
    }
    _compress(m);
  }

  void _blockList(List<int> b, int o) {
    final m = _m;
    for (var i = 0; i < 16; i++) {
      final j = o + (i << 2);
      m[i] = (b[j] & 0xff) | ((b[j + 1] & 0xff) << 8) | ((b[j + 2] & 0xff) << 16) | ((b[j + 3] & 0xff) << 24);
    }
    _compress(m);
  }

  void _compress(Uint32List m) {
    var a = _a0, b = _b0, c = _c0, d = _d0;
    final k = _k, s = _s;
    for (var i = 0; i < 16; i++) {
      final f = (((b & c) | ((~b) & d)) + a + k[i] + m[i]) & 0xffffffff;
      a = d;
      d = c;
      c = b;
      final sh = s[i];
      b = (b + (((f << sh) | (f >>> (32 - sh))) & 0xffffffff)) & 0xffffffff;
    }
    for (var i = 16; i < 32; i++) {
      final g = (5 * i + 1) & 15;
      final f = (((d & b) | ((~d) & c)) + a + k[i] + m[g]) & 0xffffffff;
      a = d;
      d = c;
      c = b;
      final sh = s[i];
      b = (b + (((f << sh) | (f >>> (32 - sh))) & 0xffffffff)) & 0xffffffff;
    }
    for (var i = 32; i < 48; i++) {
      final g = (3 * i + 5) & 15;
      final f = ((b ^ c ^ d) + a + k[i] + m[g]) & 0xffffffff;
      a = d;
      d = c;
      c = b;
      final sh = s[i];
      b = (b + (((f << sh) | (f >>> (32 - sh))) & 0xffffffff)) & 0xffffffff;
    }
    for (var i = 48; i < 64; i++) {
      final g = (7 * i) & 15;
      final f = ((c ^ (b | (~d))) + a + k[i] + m[g]) & 0xffffffff;
      a = d;
      d = c;
      c = b;
      final sh = s[i];
      b = (b + (((f << sh) | (f >>> (32 - sh))) & 0xffffffff)) & 0xffffffff;
    }
    _a0 = (_a0 + a) & 0xffffffff;
    _b0 = (_b0 + b) & 0xffffffff;
    _c0 = (_c0 + c) & 0xffffffff;
    _d0 = (_d0 + d) & 0xffffffff;
  }

  Uint8List close() {
    if (_done) throw StateError('closed');
    final bits = _len * 8;
    _buf[_n++] = 0x80;
    if (_n > 56) {
      _buf.fillRange(_n, 64, 0);
      _blockU8(_buf, 0);
      _n = 0;
    }
    _buf.fillRange(_n, 56, 0);
    // in two halves: a shift sees 32 bits only on the web
    final lo = bits % 0x100000000, hi = bits ~/ 0x100000000;
    for (var i = 0; i < 4; i++) {
      _buf[56 + i] = (lo >>> (8 * i)) & 0xff;
      _buf[60 + i] = (hi >>> (8 * i)) & 0xff;
    }
    _blockU8(_buf, 0);
    _done = true;
    final out = ByteData(16)
      ..setUint32(0, _a0, Endian.little)
      ..setUint32(4, _b0, Endian.little)
      ..setUint32(8, _c0, Endian.little)
      ..setUint32(12, _d0, Endian.little);
    return out.buffer.asUint8List();
  }
}

/// Formats 16 bytes as a mixed-endian UUID string (first three groups little endian).
String guidText(List<int> b) {
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  return '${h(3)}${h(2)}${h(1)}${h(0)}-${h(5)}${h(4)}-${h(7)}${h(6)}-${h(8)}${h(9)}-${[for (var i = 10; i < 16; i++) h(i)].join()}';
}
