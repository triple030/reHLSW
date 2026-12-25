// 03 rule 13b: a bare \EOT at a packet end ends that packet only; \EOF or \EOT with three zero bytes ends the list.
// Fixtures: real answers recorded (4 byte length, then the packet).
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

List<Uint8List> packets(String name) {
  final b = File('test/fixtures/masters/$name').readAsBytesSync();
  final out = <Uint8List>[];
  for (var o = 0; o + 4 <= b.length;) {
    final n = (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
    out.add(Uint8List.sublistView(b, o + 4, o + 4 + n));
    o += 4 + n;
  }
  return out;
}

/// Feeds the packets as the reader does; the index of the packet that ended the list (-1: none, the quiet gap ends it).
(List<Endpoint>, int) read(List<Uint8List> pk) {
  final res = <Endpoint>[];
  for (var i = 0; i < pk.length; i++) {
    if (!dpmasterTake(pk[i], res)) return (res, i);
  }
  return (res, -1);
}

void main() {
  test('id master (etmaster.idsoftware.com, protocol 84): five packets, each ends with a bare EOT', () {
    final pk = packets('etmaster-84.bin');
    expect(pk.length, 5);
    final (res, end) = read(pk);
    expect(res.length, 480);
    expect(res.toSet().length, 480);
    expect('${res.first}', '162.141.167.138:27963');
    expect('${res.last}', '76.9.253.229:60195');
    expect(end, -1);
  });

  test('Activision master (cod2master, protocol 118): EOT per packet, EOF on the last', () {
    final pk = packets('cod2master-118.bin');
    expect(pk.length, 4);
    final (res, end) = read(pk);
    expect(res.length, 373);
    expect('${res.first}', '103.73.65.171:28960');
    expect('${res.last}', '170.76.162.17:12030');
    expect(end, 3);
  });

  test('dpmaster end mark: EOT with three zero bytes ends the list', () {
    final d = [255, 255, 255, 255, ...'getserversResponse'.codeUnits, 0x5C, 1, 2, 3, 4, 0x6D, 0x38, 0x5C, ...'EOT'.codeUnits, 0, 0, 0];
    final res = <Endpoint>[];
    expect(dpmasterTake(d, res), isFalse);
    expect('$res', '[1.2.3.4:27960]');
  });

  test('an address starting E O F (69.79.70.x) is a server', () {
    final d = [255, 255, 255, 255, ...'getserversResponse'.codeUnits, 0x5C, 69, 79, 70, 9, 0x6D, 0x38, 0x5C, ...'EOF'.codeUnits];
    final res = <Endpoint>[];
    expect(dpmasterTake(d, res), isFalse);
    expect('$res', '[69.79.70.9:27960]');
  });
}
