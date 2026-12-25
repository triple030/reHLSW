// 12 R14b: Battlefield 2 rcon against a real 1.5 server (image lanlords/bf2 in Docker on 127.0.0.1, see tools/gameservers/bf2.ps1).
// Runs only with REHLSW_BF2_TEST=host:port and REHLSW_BF2_PW=file holding the rcon password, never a foreign server.
// REHLSW_BF2_FAILFIRST=1 makes every check fail once.
@Tags(['rcon-live'])
library;

import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final target = Platform.environment['REHLSW_BF2_TEST'] ?? Platform.environment['LB_BF2_TEST'] ?? '';
  final pwFile = Platform.environment['REHLSW_BF2_PW'] ?? Platform.environment['LB_BF2_PW'] ?? '';
  final skip = target.isEmpty || pwFile.isEmpty ? 'REHLSW_BF2_TEST and REHLSW_BF2_PW not set' : null;
  final failFirst = (Platform.environment['REHLSW_BF2_FAILFIRST'] ?? Platform.environment['LB_BF2_FAILFIRST']) == '1';
  String want(String s) => failFirst ? '$s (fail first)' : s;

  RconClient client(String pw) {
    final cat = shippedCatalog();
    final set = rconSetFor(cat, cat.byName('Battlefield 2'))!.$1;
    final clock = SystemClock();
    final i = target.lastIndexOf(':');
    return RconClient(IoNetwork(clock), clock, target.substring(0, i), int.parse(target.substring(i + 1)), pw, set);
  }

  test('login, own words and console commands, map list, an empty player list', () async {
    final c = client(File(pwFile).readAsStringSync().trim());
    expect(c.set.username, isFalse, reason: want('BF2 logs in without a user name'));
    try {
      expect(await c.connect(), failFirst ? 'x' : '');
      expect(await c.exec('users'), startsWith(want('active rcon users:')));
      expect((await c.exec('sv.serverName')).trim(), want('reHLSW BF2 test'));
      expect((await c.exec('exec echo rehlsw')).trim(), want('rehlsw'));
      expect((await c.exec('echo rehlsw')).trim(), want("unknown command: 'echo'"));
      expect(await c.maps(), contains(want('strike_at_karkand')));
      expect((await c.players()).length, failFirst ? 1 : 0);
      expect((await c.exec('game.listMaps')).trim(), want('Unknown object or method!'));
    } finally {
      c.close();
    }
  }, skip: skip);

  test('change level by name: the index of mapList.list, then the server runs it', () async {
    final c = client(File(pwFile).readAsStringSync().trim());
    try {
      if (!(await c.maps()).contains('gulf_of_oman')) await c.exec('mapList.append gulf_of_oman gpm_cq 32');
      final want1 = '${bf2MapIndex(await c.exec('mapList.list'), 'gulf_of_oman')}';
      await c.changeLevel('gulf_of_oman');
      var now = '';
      for (var i = 0; i < 60 && now != want1; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        now = (await c.exec('admin.currentLevel')).trim();
      }
      expect(now, want(want1));
      // a change while the server still loads the level is ignored by it: back to the first map once it is up
      await Future<void>.delayed(const Duration(seconds: 15));
      await c.changeLevel('strike_at_karkand');
      for (var i = 0; i < 60 && now != '0'; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        now = (await c.exec('admin.currentLevel')).trim();
      }
      expect(now, want('0'));
    } finally {
      c.close();
    }
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('a wrong password is refused by the server', () async {
    final c = client('wrongpassword');
    try {
      await expectLater(c.connect(), throwsA(isA<RconError>().having((e) => e.message, 'message', want('Wrong Rcon password.'))));
    } finally {
      c.close();
    }
  }, skip: skip);
}
