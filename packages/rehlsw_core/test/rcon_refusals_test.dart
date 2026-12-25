/// 12 R12, R15: a wrong password never logs in. Every game with a built rcon set, against a fake
/// server that answers each refusal form its protocol family is known to send; the password never shows.
library;

import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

const List<int> _ff = [0xFF, 0xFF, 0xFF, 0xFF];
List<int> _b(String s) => s.codeUnits;

/// Refusal texts of the Quake engines (print answers): ioquake3, CoD 1 to 4, CoD4X, Quake 2 and qfusion, MoHAA,
/// mods with colours, the incorrect form, and an empty print.
const List<String> _q3Forms = [
  'Bad rconpassword.\n',
  'Bad rcon\n',
  'Bad rcon_password.\n',
  'Bad rcon password.\n',
  '^1Bad rconpassword.\n',
  'Invalid password.\n',
  'The password is incorrect.\n',
  '',
];

void main() {
  final cat = shippedCatalog();
  const pw = 'S3cretPw9';
  final games = [
    for (final g in cat.games)
      if (rconSetFor(cat, g) case (final s, _) when s.supported) (g, s),
  ];

  test('every built protocol family has a game in the table', () {
    expect({for (final (_, s) in games) s.protocol}, containsAll(['HL', 'HL2', 'Q3', 'MoHAA', 'D3']));
  });

  for (final (g, s) in games) {
    final p = s.protocol;
    if (p == 'BF' || p == 'BF2') continue;   // own logins: rcon_bf_live_test, rcon_bf2_live_test, rcon_test
    test('${g.key} ($p): every refusal form is a failed login, the password never shows', () async {
      final forms = switch (p) {
        'HL' => ['Bad rcon_password.\n', 'bad rcon_password\n', ''],
        'D3' => ['#str_104847', 'Invalid password\n', ''],
        'HL2' => ['-1'],
        _ => _q3Forms,
      };
      for (final form in forms) {
        final clock = FakeClock();
        final net = FakeNetwork(clock);
        if (p == 'HL2') {
          net.tcpServer('203.0.113.20', 27015, FakeTcpServer(answer: (pk) {
            final t = ByteData.sublistView(pk).getInt32(8, Endian.little);
            return t == 3 ? [...RconClient.sourcePacket(0, 0, ''), ...RconClient.sourcePacket(-1, 2, '')] : null;
          }));
        } else {
          final srv = net.udpServer('203.0.113.20', 27015);
          if (p == 'HL') srv.on([..._ff, ..._b('challenge rcon\n')], [[..._ff, ..._b('challenge rcon 77\n')]]);
          final reply = switch (p) {
            'HL' => form.isEmpty ? <int>[] : [..._ff, 0x6C, ..._b(form)],
            'D3' => form.isEmpty ? <int>[] : [0xFF, 0xFF, ..._b('print'), 0, 0, 0, 0, 0, ..._b(form), 0],
            'MoHAA' => [..._ff, 0x01, ..._b('print\n$form')],
            _ => [..._ff, ..._b('print\n$form')],
          };
          srv.onPrefix(_ff.sublist(0, 2), [if (reply.isNotEmpty) reply]);
        }
        final seen = <String>[];
        final c = RconClient(net, clock, '203.0.113.20', 27015, pw, s, user: s.username ? 'admin' : '')..traffic = (d, t) => seen.add('$d$t');
        String result;
        try {
          result = 'logged in: ${await clock.run(c.connect)}';
        } on RconError catch (e) {
          result = 'RconError: ${e.message}';
        } finally {
          c.close();
        }
        expect(result, startsWith('RconError'), reason: '${g.key} $p "${form.trim()}"');
        expect([result, ...seen].where((x) => x.contains(pw)), isEmpty, reason: 'password shown');
      }
    });
  }
}
