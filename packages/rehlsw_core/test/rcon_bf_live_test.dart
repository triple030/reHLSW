// 12 R14a: Battlefield 1942 and Vietnam rcon against real servers (LinuxGSM in Docker on 127.0.0.1, see tools/gameservers).
// Runs only with REHLSW_BF1942_TEST=host:port and REHLSW_BF1942_PW=file holding the rcon password (user admin), the same with
// REHLSW_BFV_TEST and REHLSW_BFV_PW for Battlefield Vietnam, never a foreign server. REHLSW_BF1942_FAILFIRST=1 makes every check fail once.
@Tags(['rcon-live'])
library;

import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final failFirst = (Platform.environment['REHLSW_BF1942_FAILFIRST'] ?? Platform.environment['LB_BF1942_FAILFIRST']) == '1';
  live('Battlefield 1942', 'BF1942', 'berlin', failFirst);
  live('Battlefield Vietnam', 'BFV', 'hue', failFirst);
}

void live(String game, String env, String map, bool failFirst) {
  String want(String s) => failFirst ? '$s (fail first)' : s;
  final target = Platform.environment['REHLSW_${env}_TEST'] ?? Platform.environment['LB_${env}_TEST'] ?? '';
  final pwFile = Platform.environment['REHLSW_${env}_PW'] ?? Platform.environment['LB_${env}_PW'] ?? '';
  final skip = target.isEmpty || pwFile.isEmpty ? 'REHLSW_${env}_TEST and REHLSW_${env}_PW not set' : null;

  RconClient client(String pw, {String user = 'admin'}) {
    final cat = shippedCatalog();
    final set = rconSetFor(cat, cat.byName(game))!.$1;
    final clock = SystemClock();
    final i = target.lastIndexOf(':');
    return RconClient(IoNetwork(clock), clock, target.substring(0, i), int.parse(target.substring(i + 1)), pw, set, user: user);
  }

  group(game, () {
    test('login, map list, echo and an empty player list', () async {
      final c = client(File(pwFile).readAsStringSync().trim());
      expect(c.set.username, isTrue, reason: want('$game logs in with a user name'));
      try {
        await c.connect();
        expect((await c.maps()).map((m) => m.toLowerCase()), contains(want(map)));
        expect((await c.exec('echo rehlsw')).trim(), want('rehlsw'));
        expect((await c.players()).length, failFirst ? 1 : 0);
      } finally {
        c.close();
      }
    });

    test('a wrong password is refused by the server', () async {
      final c = client('wrongpassword');
      try {
        await expectLater(c.connect(), throwsA(isA<RconError>().having((e) => e.message, 'message', want('Wrong Rcon user or password (letters only or digits only).'))));
      } finally {
        c.close();
      }
    });

    test('a user name or password over 32 characters is never sent', () {
      expect(() => client('a' * 33), throwsA(isA<RconError>().having((e) => e.message, 'message', want('User name and password: 32 characters at most.'))));
      expect(() => client('pw', user: ''), throwsA(isA<RconError>()));
    });
  }, skip: skip);
}
