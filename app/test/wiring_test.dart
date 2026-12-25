// The start wiring of lib/main.dart that no other test reaches (BS1, BS2, BS14 were never wired, every suite stayed green):
// the scans get the Steam key and the backend's lists. Removing one of these lines fails here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/main.dart').readAsStringSync().replaceAll('\r\n', '\n');

  test('the real network of the program gets the Steam key (03 rule 48)', () {
    final i = src.indexOf('coreNet = CoreNet(');
    expect(i, greaterThan(0));
    expect(src.substring(i, src.indexOf('),', src.indexOf('steamKey:', i)) + 2), contains('steamKey: () => _steamKey(secretStore)'));
  });

  test('startup wires SecretStore logging and legacy plaintext steam.key migration (16 X33)', () {
    expect(src, contains('log: secretLog,'));
    expect(src, contains('if (plat.migratePlainSteamKey(env.settings.ini, secretStore))'));
  });

  test('no remote backend server list service is wired (local-only)', () {
    expect(src, isNot(contains('services.serverLists')));
  });

  // the same kind of lines, reached by no widget test either
  test('the uncaught error hook writes reports (15 B81a)', () {
    expect(src, contains('_crash = CrashHooks(reports: crashes, rollBack: services.uncaught);'));
  });

  test('no news flow or crash uploads are wired', () {
    expect(src, isNot(contains('NewsFlow')));
    expect(src, isNot(contains('sendCrash')));
  });

  test('edited user game files and language files are read again (01 rule 11c, 13 S65)', () {
    expect(src, contains('Timer.periodic(const Duration(seconds: 3), (_) => unawaited(games.watch.tickAsync()))'));
    expect(src, contains('Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(langs2.tickAsync()))'));
  });
}
