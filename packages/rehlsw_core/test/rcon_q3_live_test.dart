// 12: Quake 3 rcon against real servers (LinuxGSM in Docker on 127.0.0.1, see tools/gameservers): Return to Castle
// Wolfenstein (iortcw 1.51c, rtcw.ps1) with REHLSW_RTCW_TEST=host:port and REHLSW_RTCW_PW=file holding the rcon password, Call of
// Duty 1.5 (cod.ps1) with REHLSW_COD_TEST and REHLSW_COD_PW, Call of Duty 2 1.3 (cod2.ps1) with REHLSW_COD2_TEST and REHLSW_COD2_PW, never
// a foreign server. REHLSW_Q3_FAILFIRST=1 makes every check fail once.
@Tags(['rcon-live'])
library;

import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final failFirst = (Platform.environment['REHLSW_Q3_FAILFIRST'] ?? Platform.environment['LB_Q3_FAILFIRST']) == '1';
  live('rtcw', 'RTCW', 'mp_beach', 'mp_ice', failFirst);
  live('callofduty', 'COD', 'mp_carentan', 'mp_harbor', failFirst);
  live('callofduty2', 'COD2', 'mp_leningrad', 'mp_toujane', failFirst);
}

void live(String key, String env, String map, String next, bool failFirst) {
  String want(String s) => failFirst ? '$s (fail first)' : s;
  final target = Platform.environment['REHLSW_${env}_TEST'] ?? Platform.environment['LB_${env}_TEST'] ?? '';
  final pwFile = Platform.environment['REHLSW_${env}_PW'] ?? Platform.environment['LB_${env}_PW'] ?? '';
  final skip = target.isEmpty || pwFile.isEmpty ? 'REHLSW_${env}_TEST and REHLSW_${env}_PW not set' : null;

  RconClient client(String pw) {
    final cat = shippedCatalog();
    final set = rconSetFor(cat, cat.byKey(key))!.$1;
    final clock = SystemClock();
    final i = target.lastIndexOf(':');
    return RconClient(IoNetwork(clock), clock, target.substring(0, i), int.parse(target.substring(i + 1)), pw, set);
  }

  group(key, () {
    test('status, map list and a map change by rcon', () async {
      final c = client(File(pwFile).readAsStringSync().trim());
      expect(c.protocol, want('Q3'));
      try {
        expect(await c.connect(), contains(want('map: ')));
        expect(parseRconMaps(await c.exec(c.set.cmd('listmaps'))), contains(want(map)));
        await c.exec(c.set.cmd('changemap').replaceAll('<ARG>', next));
        await Future<void>.delayed(const Duration(seconds: 6));
        expect(await c.exec('status'), contains(want('map: $next')));
      } finally {
        c.close();
      }
    });

    test('a wrong password says so', () async {
      final c = client('wrongpassword');
      try {
        await expectLater(c.connect(), throwsA(isA<RconError>().having((e) => e.message, 'message', want('Wrong Rcon password.'))));
      } finally {
        c.close();
      }
    });
  }, skip: skip);
}
