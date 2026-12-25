// 12 R12a: Medal of Honor: Allied Assault rcon against a real 1.12 server (LinuxGSM in Docker on 127.0.0.1, see
// tools/gameservers/mohaa.ps1). Runs only with REHLSW_MOHAA_TEST=host:port and REHLSW_MOHAA_PW=file holding the rcon password,
// never a foreign server. REHLSW_MOHAA_FAILFIRST=1 makes every check fail once.
@Tags(['rcon-live'])
library;

import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final target = Platform.environment['REHLSW_MOHAA_TEST'] ?? Platform.environment['LB_MOHAA_TEST'] ?? '';
  final pwFile = Platform.environment['REHLSW_MOHAA_PW'] ?? Platform.environment['LB_MOHAA_PW'] ?? '';
  final skip = target.isEmpty || pwFile.isEmpty ? 'REHLSW_MOHAA_TEST and REHLSW_MOHAA_PW not set' : null;
  final failFirst = (Platform.environment['REHLSW_MOHAA_FAILFIRST'] ?? Platform.environment['LB_MOHAA_FAILFIRST']) == '1';
  String want(String s) => failFirst ? '$s (fail first)' : s;

  RconClient client(String pw) {
    final cat = shippedCatalog();
    final def = cat.games.firstWhere((g) => g.name.startsWith('Medal of Honor: Allied Assault'));
    final set = rconSetFor(cat, def)!.$1;
    final clock = SystemClock();
    final i = target.lastIndexOf(':');
    return RconClient(IoNetwork(clock), clock, target.substring(0, i), int.parse(target.substring(i + 1)), pw, set);
  }

  test('status, fdir maps (maps/ only: MoHAA lists no sub folders) and a map change by rcon', () async {
    final c = client(File(pwFile).readAsStringSync().trim());
    expect(c.protocol, want('MoHAA'));
    try {
      expect(await c.connect(), contains(want('map: ')));
      expect(parseRconMaps(await c.exec(c.set.cmd('listmaps'))), contains(want('m1l1')));
      await c.exec(c.set.cmd('changemap').replaceAll('<ARG>', 'dm/mohdm1'));
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(await c.exec('status'), contains(want('map: dm/mohdm1')));
    } finally {
      c.close();
    }
  }, skip: skip);

  test('a wrong password says so', () async {
    final c = client('wrongpassword');
    try {
      await expectLater(c.connect(), throwsA(isA<RconError>().having((e) => e.message, 'message', want('Wrong Rcon password.'))));
    } finally {
      c.close();
    }
  }, skip: skip);
}
