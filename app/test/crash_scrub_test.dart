// Crash report scrub: hostile cases of secret and path redaction,
// and the report stays useful (Dart frames kept, one file per report).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/crash_report.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  // every line holds one secret; the second field is what must be gone
  const leaks = <(String, String)>[
    ('GET https://bob:hunter2@example.com/list', 'hunter2'),
    ('irc://nick:Ircpw77@irc.example.net:6697/#lan', 'Ircpw77'),
    ('quake3.exe +set g_password Gpw123 +connect x', 'Gpw123'),
    ('et.exe +set cl_password ClPw44', 'ClPw44'),
    ('wolf.exe +net_clientRemoteConsolePassword RconQ9', 'RconQ9'),
    ('ut2004.exe 1.2.3.4?JoinPassword=JoinIt9', 'JoinIt9'),
    ('ventrilo://host/servername=x&serverpassword=VentPw1', 'VentPw1'),
    ('igi2.exe -start client(host/port=26001/psw=IgiPw2/name=x)', 'IgiPw2'),
    ('stalker.exe +gsa_pw StalkPw3', 'StalkPw3'),
    ('cod.exe +rcon login RconLog5', 'RconLog5'),
    ('steam key 0123456789abcdef0123456789ABCDEF in a line', '0123456789abcdef0123456789ABCDEF'),
    ('secret.irc AQAAANCMnd8BFdERjHoAwE/Cl+sBAAAAx7Lq2Wd9a0yGq8bK3f1pQwAAAAACAAAAAAAQZgAAAAEAACAAAABx', 'AQAAANCMnd8BFdERjHoAwE'),
    ('token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1MSJ9.c2lnbmF0dXJl', 'eyJzdWIiOiJ1MSJ9'),
    ('sent eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1MSJ9.c2lnbmF0dXJl to the bridge', 'eyJzdWIiOiJ1MSJ9'),
    ('PRIVMSG NickServ :IDENTIFY alex NsPw55', 'NsPw55'),
    ('/msg nickserv identify NsPw66', 'NsPw66'),
    ('PASS ServerPw8', 'ServerPw8'),
    ('mail from alex.meyer@example.org failed', 'alex.meyer@example.org'),
    (r'\\FILESRV\home$\Users\ameyer\reHLSW\settings.json', 'ameyer'),
    (r'C:\DOCUME~1\ameyer\APPLIC~1\reHLSW', 'ameyer'),
    (r'C:\Users\AMEYER~1\AppData\Roaming\reHLSW', 'AMEYER~1'),
    ('{"password":"JsonPw9","nick":"x"}', 'JsonPw9'),
    ("{'rcon_password': 'Rc on Pw'}", 'Rc on Pw'),
  ];

  for (final (line, secret) in leaks) {
    test('scrubbed: $line', () {
      final t = scrubReport(line);
      expect(t, isNot(contains(secret)), reason: t);
    });
  }

  test('the machine name and the Windows user anywhere (UNC, plain text)', () {
    final t = scrubReport(r'\\WORK-PC\share\x on WORK-PC by ameyer', ownNames: const ['WORK-PC', 'ameyer']);
    expect(t.toLowerCase(), isNot(contains('work-pc')));
    expect(t, isNot(contains('ameyer')));
  });

  test('usernames with spaces in Windows and Unix profile paths never leak later words', () {
    final t = scrubReport(
      r'C:\Users\John Doe\AppData\Roaming\reHLSW and /home/John Doe/.config/rehlsw',
      ownNames: const <String>['John Doe'],
    );
    expect(t, isNot(contains('John')));
    expect(t, isNot(contains('Doe')));
    expect(t, contains(r'C:\Users\[user]\AppData\Roaming\reHLSW'));
    expect(t, contains('/home/[user]/.config/rehlsw'));
  });

  test('Dart frames and error texts stay readable (the report must stay useful)', () {
    const frames = <String>[
      '#0      KeyedSubtree.build (package:flutter/src/widgets/basic.dart:12:5)',
      '#1      PasswordDialog.show (package:rehlsw/ui/servers/join_dialogs.dart:40:7)',
      '#2      SavedPasswords.load (package:rehlsw_core/src/join/passwords.dart:88:3)',
      '#3      TokenBucket.take (package:rehlsw_platform/src/common/rate.dart:9:1)',
      '#4      SecretStore.read (package:rehlsw_platform/src/security/secret_store.dart:51:12)',
      '#5      _KeyboardListenerState.build (package:flutter/src/widgets/keyboard_listener.dart:7:2)',
      '#6      ServersModel._readBytes (package:rehlsw/core/servers_model.dart:330:5)',
      '#7      _rootRunUnary (dart:async/zone.dart:1422:47)',
    ];
    for (final f in frames) {
      expect(scrubReport(f), f);
    }
    for (final e in const [
      'FormatException: Unexpected character (at character 5)',
      'Null check operator used on a null value',
      'RangeError (index): Invalid value: Not in inclusive range 0..3: 5',
      "type 'Null' is not a subtype of type 'String' in type cast",
      'SocketException: Connection refused (OS Error: refused, errno = 10061), port = 27960',
      '<asynchronous suspension>',
    ]) {
      expect(scrubReport(e), e);
    }
    expect(scrubReport('sha256 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 ok'),
        contains('9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08'));
  });

  test('a stray uncaught error writes its report only; an error that ends the start rolls a new version back (14 U28a)', () async {
    final fs = plat.MemFs();
    var at = DateTime(2026, 12, 2, 4, 0, 0);
    final reports = CrashReports(fs: fs, dataDir: '/user', version: '1.0.0', os: 'windows', now: () => at = at.add(const Duration(seconds: 1)));
    var rollBacks = 0;
    final hooks = CrashHooks(reports: reports, rollBack: () async {
      rollBacks++;
      return true;
    });
    // the old app rolled back on a terminating exception only; a good update must survive a stray socket error
    hooks.uncaught(StateError('a socket closed'), StackTrace.current);
    expect(rollBacks, 0);
    expect(fs.list('/user/logs'), hasLength(1));
    expect(await hooks.startFailed(StateError('the start failed'), StackTrace.current), isTrue);
    expect(rollBacks, 1);
    expect(fs.list('/user/logs'), hasLength(2));
    // a hook that throws never throws out of the error hook
    final bad = CrashHooks(reports: reports, rollBack: () async => throw StateError('x'));
    expect(await bad.startFailed(ArgumentError('y'), null), isFalse);
  });

  test('two reports in the same second are two files (the first is never written over)', () {
    final fs = plat.MemFs();
    final at = DateTime(2026, 12, 2, 4, 0, 0);
    final c = CrashReports(fs: fs, dataDir: '/user', version: '1.0.0', os: 'windows', now: () => at);
    final a = c.write(StateError('first'), StackTrace.current);
    final b = c.write(ArgumentError('second'), null);
    expect(a, isNotNull);
    expect(b, isNotNull);
    expect(a, isNot(b));
    expect(utf8.decode(fs.files[plat.MemFs.norm(a!)]!), contains('first'));
    expect(utf8.decode(fs.files[plat.MemFs.norm(b!)]!), contains('second'));
  });
}
