// 02 rule 44a a GameSpy 1 password is "True" or "1" wherever it comes (info, rules, status). Live: two
// UT99 servers sent \password\True in their \basic\\info\\rules\ answer; row, probe and details said "no password".
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

void main() {
  final d = Rig.catalog.byKey('ut99')!;

  test('an \\info\\ answer with password True or 1 is locked, False and 0 are not', () {
    for (final (v, want) in [('True', true), ('true', true), ('1', true), ('False', false), ('0', false)]) {
      final b = latin1.encode('\\hostname\\X\\hostport\\7777\\mapname\\DM-Deck16\\numplayers\\1\\maxplayers\\8\\password\\$v\\final\\\\queryid\\1.1');
      expect(Rig().q.parse(d, Uint8List.fromList(b), const Endpoint('198.51.100.1', 7778), 30)!.password, want, reason: v);
    }
  });

  test('the recorded UT99 answer (151.242.242.198:2256) through the details: password', () async {
    final r = Rig();
    final pk = [for (final h in jsonDecode(File('test/fixtures/ut99_password_live.json').readAsStringSync()) as List) hex(h as String)];
    r.fake.udpServer('151.242.242.198', 2256)
      ..onPrefix(latin1.encode('\\basic\\'), [pk[0]])
      ..onPrefix(latin1.encode('\\players\\'), pk.sublist(1));
    final l = await r.clock.run(() => r.q.live(d, '151.242.242.198', 2255, queryPort: 2256));
    expect(l.info!.password, isTrue);
    expect(l.rule('password'), 'True');
  });
}
