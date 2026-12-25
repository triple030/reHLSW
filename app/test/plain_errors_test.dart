// 16 X101: a failure shown to the user is a plain sentence, never an exception's text. The text goes to errors.log.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/add_game.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/new_game.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'add_game_flow_test.dart' show World, exeNamed, sha;
import 'rcon_band_test.dart' show FakeRcon;
import 'rcon_controller_test.dart' show row;
import 'support.dart';

const OSError _denied = OSError('Access is denied.', 5);

class _Denying extends MemLibFs {
  bool deny = false;

  @override
  void writeAtomic(String path, List<int> bytes) {
    if (deny) {
      throw FileSystemException('Cannot create file', path, _denied);
    }
    super.writeAtomic(path, bytes);
  }

  @override
  void delete(String path) {
    if (deny) {
      throw FileSystemException('Deletion failed', path, _denied);
    }
    super.delete(path);
  }
}

class _DenyMem extends plat.MemFs {
  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) => throw FileSystemException('Cannot create file', path, _denied);
}

class _Broken extends FakeRcon {
  _Broken(super.password, super.protocol);
  Object? onExec;
  Object? onConnect;

  @override
  Future<String> connect() async {
    if (onConnect != null) {
      throw onConnect!;
    }
    return super.connect();
  }

  @override
  Future<String> exec(String command) async {
    if (onExec != null) {
      throw onExec!;
    }
    return super.exec(command);
  }
}

void noRaw(String? s) {
  expect(s, isNotNull);
  for (final bad in ['FileSystemException', 'SocketException', 'Exception', 'Error:', 'OS Error', 'errno']) {
    expect(s, isNot(contains(bad)), reason: s);
  }
}

void main() {
  late List<String> logged;
  setUp(() {
    logged = <String>[];
    BoundLog.sink = logged.add;
  });
  tearDown(() => BoundLog.sink = null);

  test('16 X101: plainReason says the system reason of a file or socket error, never the class name', () {
    const fe = FileSystemException('Cannot create file', r'C:\g\x.yml', _denied);
    expect(plainReason(fe), r'Could not write C:\g\x.yml: Access is denied.');
    const se = SocketException('Connection failed', osError: OSError('No route to host', 10065));
    noRaw(plainReason(se));
    expect(plainReason(se), 'No route to host');
    noRaw(plainReason(TimeoutException('x')));
    noRaw(plainReason(const FormatException('bad number')));
    expect(plainReason(const FormatException('bad number')), 'bad number');
    noRaw(plainReason(const HttpException('Connection closed before full header was received')));
  });

  test('16 X101: New game: a refused write says the reason, not FileSystemException', () {
    final (def, err) = newGameDef(catalog, name: 'Plain Game', family: 0, masterType: 0, masters: '', extra: '', extra2: '', ports: '27015', join: '<ADDRPORT>');
    expect(err, isNull);
    final why = addUserGame(_DenyMem(), '/user', def!);
    noRaw(why);
    expect(why, contains('Access is denied.'));
    expect(logged.single, contains('FileSystemException'), reason: 'errors.log keeps the text');
  });

  test('16 X101: Add a game: write, export and remove failures are plain', () async {
    final fs = _Denying();
    final w = World(files: fs);
    fs.put('/games/hut/hut.exe', exeNamed('Hut Shooter'));
    final f = AddGameFlow(w.sys);
    await f.takeFile('/games/hut/hut.exe');
    await f.next();
    await f.next();
    f.downloadLink = 'https://files.hut.example/hut-1.0.zip';
    f.downloadSha = sha;
    f.address = '203.0.113.7:29070';
    await f.find();
    await f.next();
    await f.next();
    fs.deny = true;
    final w1 = await f.add();
    noRaw(w1);
    expect(w1, startsWith('The game could not be written'));
    fs.deny = false;
    expect(await f.add(), isNull);
    fs.deny = true;
    final key = f.addedKey;
    final x = AddGameFlow(w.sys);
    final e = x.export(key, '/out');
    noRaw(e);
    expect(e, startsWith('The game could not be exported'));
    final r = x.remove(key);
    noRaw(r);
    expect(r, startsWith('The game could not be removed'));
    expect(logged.where((l) => l.contains('FileSystemException')), isNotEmpty);
  });

  test('16 X101: Rcon: a socket error on connect or on a command says a sentence', () async {
    late _Broken link;
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) => link = _Broken(pw, set.protocol),
    )
      ..follow(row('Red Rail Arena', '127.0.0.1', 27960, 'Quake 3 Arena'))
      ..password = 'secret';
    await c.connect();
    expect(c.connected, isTrue);
    link.onExec = const SocketException('Send failed', osError: OSError('The network is down', 10050));
    await c.send('say hi');
    noRaw(c.status);
    expect(c.status, 'The command could not be sent.');
    expect(logged.single, contains('SocketException'));

    final c2 = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) => link = _Broken(pw, set.protocol)..onConnect = const SocketException('Connection failed'),
    )
      ..follow(row('Red Rail Arena', '127.0.0.1', 27960, 'Quake 3 Arena'))
      ..password = 'secret';
    await c2.connect();
    noRaw(c2.status);
    expect(c2.status, 'The connection could not be made.');
  });
}
