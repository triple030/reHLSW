// 12 R14c: PunkBuster UCON against a real PunkBuster server (Battlefield Vietnam in Docker on 127.0.0.1, tools/gameservers/bfv.ps1).
// Runs only with REHLSW_PBUCON_TEST=host:port (the game port), REHLSW_PBUCON_PW=file holding the UCON password (user rehlsw) and
// REHLSW_PBUCON_SELF=the IP the server reaches this computer on (Docker Desktop: 192.168.65.254), never a foreign server.
// REHLSW_PBUCON_FAILFIRST=1 makes every check fail once.
@Tags(['rcon-live'])
library;

import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final target = Platform.environment['REHLSW_PBUCON_TEST'] ?? Platform.environment['LB_PBUCON_TEST'] ?? '';
  final pwFile = Platform.environment['REHLSW_PBUCON_PW'] ?? Platform.environment['LB_PBUCON_PW'] ?? '';
  final selfIp = Platform.environment['REHLSW_PBUCON_SELF'] ?? Platform.environment['LB_PBUCON_SELF'] ?? '';
  final skip = target.isEmpty || pwFile.isEmpty || selfIp.isEmpty ? 'REHLSW_PBUCON_TEST, REHLSW_PBUCON_PW and REHLSW_PBUCON_SELF not set' : null;
  final failFirst = (Platform.environment['REHLSW_PBUCON_FAILFIRST'] ?? Platform.environment['LB_PBUCON_FAILFIRST']) == '1';
  String want(String s) => failFirst ? '$s (fail first)' : s;

  Future<PbUcon> client(String user, String pw) async {
    final i = target.lastIndexOf(':');
    final host = target.substring(0, i);
    final sock = (await openUconSocket(host))!;
    return PbUcon(sock, SystemClock(), Endpoint(host, int.parse(target.substring(i + 1))), user, pw, self: '$selfIp:${sock.port}');
  }

  test('connect, version and the player list of the real server', () async {
    final c = await client('rehlsw', File(pwFile).readAsStringSync().trim());
    try {
      await c.connect();
      expect(c.connected, isTrue);
      final v = await c.exec('pb_sv_ver');
      expect(v.split('\n').first, want('PBSV: PB UCON "rehlsw"@${c.self} [pb_sv_ver]'));
      expect(v, contains(want('PBSV: PunkBuster Server (v1.458')));
      expect(await c.exec('pb_sv_plist'), contains(want('PBSV: End of Player List (0 Players)')));
    } finally {
      c.close();
    }
  }, skip: skip);

  test('a wrong password is found in the challenge answer', () async {
    final c = await client('rehlsw', 'wrongpassword');
    try {
      await expectLater(c.connect(), throwsA(isA<RconError>().having((e) => e.message, 'message', want('Wrong Rcon password.'))));
    } finally {
      c.close();
    }
  }, skip: skip);

  test('an unknown user gets no answer', () async {
    final c = await client('nobody', 'whatever');
    try {
      await expectLater(c.connect(), throwsA(isA<RconError>().having((e) => e.message, 'message', startsWith(want('No answer from PunkBuster')))));
    } finally {
      c.close();
    }
  }, skip: skip);
}
