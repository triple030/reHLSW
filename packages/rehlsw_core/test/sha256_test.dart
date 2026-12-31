/// RFC 4231 HMAC-SHA256 and FIPS 180-4 SHA-256 test vectors.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Uint8List _hex(String s) {
  final clean = s.replaceAll(RegExp(r'\s+'), '');
  final out = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

void main() {
  group('SHA-256 and RFC 4231 HMAC-SHA256', () {
    test('SHA-256 standard test vectors', () {
      expect(
        sha256Hex(const <int>[]),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('RFC 4231 Test Case 1', () {
      final key = Uint8List(20)..fillRange(0, 20, 0x0b);
      final data = utf8.encode('Hi There');
      expect(
        hmacSha256Hex(key, data),
        'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7',
      );
    });

    test('RFC 4231 Test Case 2', () {
      final key = utf8.encode('Jefe');
      final data = utf8.encode('what do ya want for nothing?');
      expect(
        hmacSha256Hex(key, data),
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
      );
    });

    test('RFC 4231 Test Case 3', () {
      final key = Uint8List(20)..fillRange(0, 20, 0xaa);
      final data = Uint8List(50)..fillRange(0, 50, 0xdd);
      expect(
        hmacSha256Hex(key, data),
        '773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe',
      );
    });

    test('RFC 4231 Test Case 4', () {
      final key = _hex('0102030405060708090a0b0c0d0e0f10111213141516171819');
      final data = Uint8List(50)..fillRange(0, 50, 0xcd);
      expect(
        hmacSha256Hex(key, data),
        '82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b',
      );
    });

    test('RFC 4231 Test Case 6 (key longer than 64-byte block)', () {
      final key = Uint8List(131)..fillRange(0, 131, 0xaa);
      final data = utf8.encode('Test Using Larger Than Block-Size Key - Hash Key First');
      expect(
        hmacSha256Hex(key, data),
        '60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54',
      );
    });

    test('RFC 4231 Test Case 7 (key and data longer than 64-byte block)', () {
      final key = Uint8List(131)..fillRange(0, 131, 0xaa);
      final data = utf8.encode(
        'This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.',
      );
      expect(
        hmacSha256Hex(key, data),
        '9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2',
      );
    });
  });
}
