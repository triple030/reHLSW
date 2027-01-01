import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:pointycastle/api.dart' as pc;
import 'package:pointycastle/block/aes.dart' as pc;
import 'package:pointycastle/block/modes/gcm.dart' as pc;
import 'package:pointycastle/digests/sha256.dart' as pc;
import 'package:pointycastle/ecc/api.dart' as pc;
import 'package:pointycastle/ecc/ecc_base.dart' as pc;
import 'package:pointycastle/ecc/ecc_fp.dart' as pc_fp;
import 'package:pointycastle/key_generators/api.dart' as pc;
import 'package:pointycastle/key_generators/ec_key_generator.dart' as pc;
import 'package:pointycastle/macs/hmac.dart' as pc;
import 'package:pointycastle/random/fortuna_random.dart' as pc;
import 'package:pointycastle/signers/ecdsa_signer.dart' as pc;

/// SHA-256 as lower case hex.
String sha256Hex(List<int> data) => c.sha256.convert(data).toString();

/// HMAC-SHA256.
Uint8List hmacSha256(List<int> key, List<int> data) => Uint8List.fromList(c.Hmac(c.sha256, key).convert(data).bytes);

/// HKDF-SHA256 (RFC 5869), at most 32 bytes of output (one block is all the platform needs).
Uint8List hkdfSha256(List<int> ikm, List<int> salt, List<int> info, int length) {
  if (length < 1 || length > 32) throw ArgumentError('length');
  final prk = hmacSha256(salt.isEmpty ? Uint8List(32) : salt, ikm);
  final t = hmacSha256(prk, [...info, 1]);
  return Uint8List.sublistView(t, 0, length);
}

Uint8List randomBytes(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
}

final BigInt _p256P = BigInt.parse('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff', radix: 16);
final pc.ECDomainParameters _p256 = _buildP256();
const List<int> _p256Oid = [0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07];

// FIPS 186-4 NIST P-256 (secp256r1) built directly with createPoint so AOT avoids decodePoint -> sqrt -> global registry.
pc.ECDomainParameters _buildP256() {
  final a = BigInt.parse('ffffffff00000001000000000000000000000000fffffffffffffffffffffffc', radix: 16);
  final b = BigInt.parse('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b', radix: 16);
  final gx = BigInt.parse('6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296', radix: 16);
  final gy = BigInt.parse('4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5', radix: 16);
  final n = BigInt.parse('ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551', radix: 16);
  final curve = pc_fp.ECCurve(_p256P, a, b);
  return pc.ECDomainParametersImpl('secp256r1', curve, curve.createPoint(gx, gy), n, BigInt.one);
}

bool _containsBytes(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

/// The fixed DER head of a P-256 SubjectPublicKeyInfo (id-ecPublicKey, prime256v1, BIT STRING of 66 bytes).
const List<int> _spkiHead = [
  0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, //
  0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
];

BigInt _big(List<int> b) {
  var v = BigInt.zero;
  for (final x in b) {
    v = (v << 8) | BigInt.from(x);
  }
  return v;
}

Uint8List _bytes32(BigInt v) {
  final out = Uint8List(32);
  var x = v;
  for (var i = 31; i >= 0; i--) {
    out[i] = (x & BigInt.from(0xff)).toInt();
    x = x >> 8;
  }
  return out;
}

/// A P-256 public key from base64 SubjectPublicKeyInfo; null when it is anything else.
pc.ECPublicKey? p256PublicKey(String spkiBase64) {
  Uint8List der;
  try {
    der = base64.decode(spkiBase64);
  } on FormatException {
    return null;
  }
  if (der.length != 91 || der[26] != 0x04) return null;
  for (var i = 0; i < _spkiHead.length; i++) {
    if (der[i] != _spkiHead[i]) return null;
  }
  try {
    final x = _big(der.sublist(27, 59));
    final y = _big(der.sublist(59, 91));
    if (x < BigInt.zero || x >= _p256P || y < BigInt.zero || y >= _p256P) return null;
    final a = _p256.curve.a!.toBigInteger()!;
    final b = _p256.curve.b!.toBigInteger()!;
    final lhs = (y * y) % _p256P;
    final rhs = (((x * x) % _p256P) * x + a * x + b) % _p256P;
    if (lhs != rhs) return null;
    final q = _p256.curve.createPoint(x, y);
    if (q.isInfinity) return null;
    return pc.ECPublicKey(q, _p256);
  } on Object {
    return null;
  }
}

/// Shamir's trick for k*p + l*q on P-256 without pulling in ECDSASigner / PointyCastle's global registry.
pc.ECPoint? _sumOfTwoMultiplies(pc.ECPoint p, BigInt k, pc.ECPoint q, BigInt l) {
  final m = k.bitLength > l.bitLength ? k.bitLength : l.bitLength;
  final z = p + q;
  var r = p.curve.infinity;
  for (var i = m - 1; i >= 0; --i) {
    r = r!.twice();
    final bk = ((k >> i) & BigInt.one) != BigInt.zero;
    final bl = ((l >> i) & BigInt.one) != BigInt.zero;
    if (bk) {
      r = bl ? r! + z : r! + p;
    } else if (bl) {
      r = r! + q;
    }
  }
  return r;
}

/// ECDSA P-256 over SHA-256 of [data], signature in IEEE P1363 form (r and s, 32 bytes each) as the old app writes it (14 U2).
bool verifyP256(List<int> data, List<int> sig, String spkiBase64) {
  if (sig.length != 64) return false;
  final key = p256PublicKey(spkiBase64);
  if (key == null) return false;
  final r = _big(sig.sublist(0, 32)), s = _big(sig.sublist(32));
  final n = _p256.n;
  if (r <= BigInt.zero || s <= BigInt.zero || r >= n || s >= n) return false;
  try {
    final e = _big(c.sha256.convert(data).bytes);
    final invS = s.modInverse(n);
    final u1 = (e * invS) % n;
    final u2 = (r * invS) % n;
    final point = _sumOfTwoMultiplies(_p256.G, u1, key.Q!, u2);
    if (point == null || point.isInfinity) return false;
    return (point.x!.toBigInteger()! % n) == r;
  } on Object {
    return false;
  }
}

/// A P-256 private key: PEM of PKCS#8 ("PRIVATE KEY") or SEC1 ("EC PRIVATE KEY"); null otherwise.
pc.ECPrivateKey? p256PrivateKeyFromPem(String pem) {
  final m = RegExp(r'-----BEGIN (EC )?PRIVATE KEY-----([A-Za-z0-9+/=\s]+)-----END (EC )?PRIVATE KEY-----').firstMatch(pem);
  if (m == null || m.group(1) != m.group(3)) return null;
  Uint8List der;
  try {
    der = base64.decode(m.group(2)!.replaceAll(RegExp(r'\s'), ''));
  } on FormatException {
    return null;
  }
  if (!_containsBytes(der, _p256Oid)) return null;
  // ECPrivateKey ::= SEQUENCE { version 1, privateKey OCTET STRING (32) ... }: find INTEGER 1 followed by OCTET STRING of 32 bytes.
  for (var i = 0; i + 37 <= der.length; i++) {
    if (der[i] == 0x02 && der[i + 1] == 0x01 && der[i + 2] == 0x01 && der[i + 3] == 0x04 && der[i + 4] == 0x20) {
      final d = _big(der.sublist(i + 5, i + 37));
      if (d <= BigInt.zero || d >= _p256.n) return null;
      return pc.ECPrivateKey(d, _p256);
    }
  }
  return null;
}

/// Base64 SubjectPublicKeyInfo of the public half of [key].
String p256PublicKeyBase64(pc.ECPrivateKey key) {
  final q = (_p256.G * key.d)!;
  return base64.encode([..._spkiHead, 0x04, ..._bytes32(q.x!.toBigInteger()!), ..._bytes32(q.y!.toBigInteger()!)]);
}

/// A signature in P1363 form (deterministic k, RFC 6979): for the release tool and the tests.
Uint8List signP256(List<int> data, pc.ECPrivateKey key) {
  final s = pc.ECDSASigner(pc.SHA256Digest(), pc.HMac(pc.SHA256Digest(), 64))..init(true, pc.PrivateKeyParameter<pc.ECPrivateKey>(key));
  final sig = s.generateSignature(Uint8List.fromList(data)) as pc.ECSignature;
  return Uint8List.fromList([..._bytes32(sig.r), ..._bytes32(sig.s)]);
}

/// A fresh P-256 private key (tests only: the release key is made once and kept offline).
pc.ECPrivateKey newP256Key() {
  final r = pc.FortunaRandom()..seed(pc.KeyParameter(randomBytes(32)));
  final g = pc.ECKeyGenerator()..init(pc.ParametersWithRandom(pc.ECKeyGeneratorParameters(_p256), r));
  return g.generateKeyPair().privateKey;
}

/// The signed envelope of the update list: {"payload": base64, "sig": base64[, "keyId": id]}.
String signedEnvelope(List<int> payload, pc.ECPrivateKey key, {String? keyId}) => jsonEncode({
      'payload': base64.encode(payload),
      'sig': base64.encode(signP256(payload, key)),
      if (keyId != null && keyId.isNotEmpty) 'keyId': keyId,
    });

/// AES-256-GCM, 16 byte tag appended to the ciphertext; null when the tag does not match.
Uint8List? aesGcm(bool encrypt, List<int> key, List<int> nonce, List<int> data, List<int> aad) {
  try {
    final g = pc.GCMBlockCipher(pc.AESEngine())
      ..init(encrypt, pc.AEADParameters(pc.KeyParameter(Uint8List.fromList(key)), 128, Uint8List.fromList(nonce), Uint8List.fromList(aad)));
    return g.process(Uint8List.fromList(data));
  } on Object {
    return null;
  }
}

/// Lower case hex of bytes.
String hexOf(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
