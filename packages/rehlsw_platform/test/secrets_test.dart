import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('16 X33 deleting a secret also removes the file of its old name', () {
    final fs = MemFs();
    const dir = '/home/u/.config/rehlsw/secrets';
    final key = utf8.encode('0123456789abcdef0123|u');
    final store = FileSecretStore(fs: fs, dir: dir, machineKey: () => key);
    const name = 'rconpw.10.0.0.5:27015';
    expect(FileSecretStore.fileName(name), isNot(FileSecretStore.safeName(name)));
    // a secret an older version saved under the lossy name
    fs.write('$dir/${FileSecretStore.safeName(name)}', FileSecretStore.wrap(utf8.encode('hunter2'), key));
    expect(store.get(name), 'hunter2');
    store.set(name, '');
    expect(store.get(name), '');
    expect(fs.exists('$dir/${FileSecretStore.safeName(name)}'), isFalse);
  });

  test('DpapiSecretStore uses app-specific entropy and falls back to legacy no-entropy blobs', () {
    if (!Platform.isWindows) return;
    const secret = '0123456789ABCDEF0123456789ABCDEF';
    final ini = <String, String>{};
    var saves = 0;
    final store = DpapiSecretStore(ini, () => saves++);

    // New saves use app-specific entropy and cannot be unprotected without it.
    store.set(SecretNames.steamKey, secret);
    expect(saves, 1);
    final rawBlob = base64.decode(ini['secret.${SecretNames.steamKey}']!);
    expect(Dpapi.unprotect(rawBlob, entropy: const <int>[]), isNull);
    expect(store.get(SecretNames.steamKey), secret);

    // Legacy blobs protected with no entropy remain readable and re-encrypt with app entropy on next save.
    final legacyBlob = Dpapi.protect(utf8.encode(secret), entropy: const <int>[])!;
    ini['secret.${SecretNames.steamKey}'] = base64.encode(legacyBlob);
    expect(Dpapi.unprotect(legacyBlob), isNull);
    expect(store.get(SecretNames.steamKey), secret);

    store.set(SecretNames.steamKey, secret);
    expect(saves, 2);
    final upgradedBlob = base64.decode(ini['secret.${SecretNames.steamKey}']!);
    expect(Dpapi.unprotect(upgradedBlob, entropy: const <int>[]), isNull);
    expect(store.get(SecretNames.steamKey), secret);
  });

  test('FileSecretStore.linuxDir respects explicit baseDir, XDG_CONFIG_HOME, and HOME fallback', () {
    expect(
      FileSecretStore.linuxDir(baseDir: '/portable/data/user', environment: const {'XDG_CONFIG_HOME': '/xdg', 'HOME': '/home/u'}),
      '/portable/data/user/secrets',
    );
    expect(
      FileSecretStore.linuxDir(environment: const {'XDG_CONFIG_HOME': '/var/cfg', 'HOME': '/home/u'}),
      '/var/cfg/rehlsw/secrets',
    );
    expect(
      FileSecretStore.linuxDir(environment: const {'XDG_CONFIG_HOME': 'relative/path', 'HOME': '/home/u'}),
      '/home/u/.config/rehlsw/secrets',
    );
    expect(
      FileSecretStore.linuxDir(environment: const {'HOME': '/home/u'}),
      '/home/u/.config/rehlsw/secrets',
    );
    expect(
      FileSecretStore.linuxDir(environment: const <String, String>{}),
      '',
    );
  });

  test('FileSecretStore isolates colliding plain-named secrets from hashed safeName fallback', () {
    final fs = MemFs();
    const dir = '/home/u/.config/rehlsw/secrets';
    final key = utf8.encode('0123456789abcdef0123|u');
    final store = FileSecretStore(fs: fs, dir: dir, machineKey: () => key);
    const plainName = 'rconpw.10.0.0.5_27015';
    const colonName = 'rconpw.10.0.0.5:27015';
    expect(FileSecretStore.safeName(colonName), plainName);

    store.set(plainName, 'plain-secret');
    expect(store.get(plainName), 'plain-secret');
    expect(store.get(colonName), '');

    store.set(colonName, '');
    expect(store.get(plainName), 'plain-secret');

    store.set(colonName, 'colon-secret');
    expect(store.get(plainName), 'plain-secret');
    expect(store.get(colonName), 'colon-secret');
  });

  test('migratePlainSteamKey preserves ini steam.key when secret store write fails readback', () {
    const keyHex = '0123456789ABCDEF0123456789ABCDEF';
    final failingIni = <String, String>{'steam.key': keyHex};
    expect(migratePlainSteamKey(failingIni, _FailingSecretStore()), isFalse);
    expect(failingIni['steam.key'], keyHex);

    final noMachineIdIni = <String, String>{'steam.key': keyHex};
    final noMachineStore = FileSecretStore(fs: MemFs(), dir: '/home/u/.config/rehlsw/secrets', machineKey: () => null);
    expect(migratePlainSteamKey(noMachineIdIni, noMachineStore), isFalse);
    expect(noMachineIdIni['steam.key'], keyHex);

    final okIni = <String, String>{'steam.key': keyHex};
    final okStore = FileSecretStore(
      fs: MemFs(),
      dir: '/home/u/.config/rehlsw/secrets',
      machineKey: () => utf8.encode('0123456789abcdef0123|u'),
    );
    expect(migratePlainSteamKey(okIni, okStore), isTrue);
    expect(okIni['steam.key'], '');
    expect(okStore.get(SecretNames.steamKey), keyHex);
  });
}

class _FailingSecretStore implements SecretStore {
  @override
  String get(String name) => '';

  @override
  void set(String name, String value) {}
}
