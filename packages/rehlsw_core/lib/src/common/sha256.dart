/// SHA-256 (FIPS 180-4) without packages: fingerprints of LAN pictures.
library;

import 'dart:typed_data';

final Uint32List _k = Uint32List.fromList(const [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

/// The 32 byte digest of [data].
Uint8List sha256(List<int> data) => (Sha256Hasher()..add(data)).close();

String sha256Hex(List<int> data) => [for (final b in sha256(data)) b.toRadixString(16).padLeft(2, '0')].join();

/// RFC 2104 HMAC-SHA256 returning 32 raw bytes.
Uint8List hmacSha256(List<int> key, List<int> data) {
  const blockSize = 64;
  final k0 = Uint8List(blockSize);
  if (key.length > blockSize) {
    k0.setRange(0, 32, sha256(key));
  } else {
    for (var i = 0; i < key.length; i++) {
      k0[i] = key[i] & 0xff;
    }
  }
  final ipad = Uint8List(blockSize);
  final opad = Uint8List(blockSize);
  for (var i = 0; i < blockSize; i++) {
    ipad[i] = k0[i] ^ 0x36;
    opad[i] = k0[i] ^ 0x5c;
  }
  final inner = (Sha256Hasher()
        ..add(ipad)
        ..add(data))
      .close();
  return (Sha256Hasher()
        ..add(opad)
        ..add(inner))
      .close();
}

/// RFC 2104 HMAC-SHA256 as 64 lowercase hex characters.
String hmacSha256Hex(List<int> key, List<int> data) =>
    [for (final b in hmacSha256(key, data)) b.toRadixString(16).padLeft(2, '0')].join();

/// SHA-256 in parts (downloads of hundreds of MB).
class Sha256Hasher {
  int _h0 = 0x6a09e667;
  int _h1 = 0xbb67ae85;
  int _h2 = 0x3c6ef372;
  int _h3 = 0xa54ff53a;
  int _h4 = 0x510e527f;
  int _h5 = 0x9b05688c;
  int _h6 = 0x1f83d9ab;
  int _h7 = 0x5be0cd19;

  final Uint8List _buf = Uint8List(64);
  final Uint32List _w = Uint32List(64);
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
    final w = _w;
    for (var i = 0; i < 16; i++) {
      final j = o + (i << 2);
      w[i] = (b[j] << 24) | (b[j + 1] << 16) | (b[j + 2] << 8) | b[j + 3];
    }
    _compress(w);
  }

  void _blockList(List<int> b, int o) {
    final w = _w;
    for (var i = 0; i < 16; i++) {
      final j = o + (i << 2);
      w[i] = ((b[j] & 0xff) << 24) | ((b[j + 1] & 0xff) << 16) | ((b[j + 2] & 0xff) << 8) | (b[j + 3] & 0xff);
    }
    _compress(w);
  }

  void _compress(Uint32List w) {
    final k = _k;
    for (var i = 16; i < 64; i++) {
      final x0 = w[i - 15];
      final s0 = ((x0 >>> 7) | (x0 << 25)) ^ ((x0 >>> 18) | (x0 << 14)) ^ (x0 >>> 3);
      final x1 = w[i - 2];
      final s1 = ((x1 >>> 17) | (x1 << 15)) ^ ((x1 >>> 19) | (x1 << 13)) ^ (x1 >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h0, b = _h1, c = _h2, d = _h3, e = _h4, f = _h5, g = _h6, h = _h7;
    for (var i = 0; i < 64; i++) {
      final s1 = (((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7))) & 0xffffffff;
      final ch = ((e & f) ^ ((~e) & g)) & 0xffffffff;
      final t1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = (((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10))) & 0xffffffff;
      final maj = ((a & b) ^ (a & c) ^ (b & c)) & 0xffffffff;
      final t2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    _h0 = (_h0 + a) & 0xffffffff;
    _h1 = (_h1 + b) & 0xffffffff;
    _h2 = (_h2 + c) & 0xffffffff;
    _h3 = (_h3 + d) & 0xffffffff;
    _h4 = (_h4 + e) & 0xffffffff;
    _h5 = (_h5 + f) & 0xffffffff;
    _h6 = (_h6 + g) & 0xffffffff;
    _h7 = (_h7 + h) & 0xffffffff;
  }

  /// The digest; the hasher takes nothing more.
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
      _buf[56 + i] = (hi >>> ((3 - i) * 8)) & 0xff;
      _buf[60 + i] = (lo >>> ((3 - i) * 8)) & 0xff;
    }
    _blockU8(_buf, 0);
    _done = true;
    final out = Uint8List(32);
    final hs = [_h0, _h1, _h2, _h3, _h4, _h5, _h6, _h7];
    for (var i = 0; i < 8; i++) {
      out[4 * i] = hs[i] >>> 24;
      out[4 * i + 1] = (hs[i] >>> 16) & 0xff;
      out[4 * i + 2] = (hs[i] >>> 8) & 0xff;
      out[4 * i + 3] = hs[i] & 0xff;
    }
    return out;
  }
}
