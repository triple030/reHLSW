/// Audit findings in `lib/src/join`, written as tests that are skipped while the finding is open. Run them with
/// QA_FINDINGS=1: each one fails on the code it was written against.
library;

import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedData;

Object finding(String why) => Platform.environment['QA_FINDINGS'] == '1' ? false : 'finding (join lane, audit 2026-12-07): $why';

void main() {
  test('07 J3a audit S-50: a password holds no character a program reading its command line as ANSI text folds into a quote or a plus', () {
    // U+FF02 FULLWIDTH QUOTATION MARK and U+FF0B FULLWIDTH PLUS SIGN: the best fit of Windows makes them " and +
    final q = String.fromCharCode(0xFF02), plus = String.fromCharCode(0xFF0B);
    expect(cmdSafePassword('x$q ${plus}exec evil.cfg'), isFalse);
    expect(cmdSafePassword('x${String.fromCharCode(0x2033)}'), isFalse, reason: 'U+2033 DOUBLE PRIME folds into a quote too');
    expect(cmdSafePassword('geheim 123'), isTrue);
  });

  test('07 J3a, J21 audit S-51: the join log hides the password in the form the arguments carry it (a ; is taken out of it)', () {
    final log = JoinLog()..hide('ab;cd');
    expect(log.redact('start game.exe +password abcd +connect 1.2.3.4:27015').contains('abcd'), isFalse);
  });

  test('07 J3a, J2 audit S-52: a template of the user file named like another game does not become that game\'s join', () {
    // the game file reader refuses such a template (audit S-25); the fallback by name in keyFor still takes any
    // template, also one a program wrote into games_user.yml
    final base = Catalog.build(MapCatalogFiles(shippedData(), const {'games_user.yml': ''}));
    final other = base.games.firstWhere((d) => JoinTemplates(base).keyFor(d).$1.isEmpty && d.name.length > 3 && !d.name.contains(':') && !d.name.contains('"'));
    final user = 'join-templates:\n  games:\n    own_zzgame:\n      name: "${other.name}"\n      type: Parameter\n      connect: [+exec, x.cfg, +connect, <CONNECTADDRPORT>]\n';
    final c = Catalog.build(MapCatalogFiles(shippedData(), {'games_user.yml': user}));
    expect(JoinTemplates(c).keyFor(c.byKey(other.key)).$1, isNot('own_zzgame'), reason: other.name);
  });

  test('withPassword enforces sanitization directly for Arma 3, Unreal URLs, and console-family games', () {
    final c = Catalog.build(MapCatalogFiles(shippedData()));
    final arma3 = c.byKey('arma3')!;
    final ut99 = c.byKey('ut99')!;
    final q3 = c.byKey('quake3')!;
    final hl = c.byKey('halflife_won')!;

    // Arma 3 keeps safe passwords (incl. a;b) and drops command-breaking, control, or best-fit passwords.
    expect(withPassword(arma3, ['-connect=1.2.3.4'], 'a;b'), ['-connect=1.2.3.4', '-password=a;b']);
    expect(withPassword(arma3, ['-connect=1.2.3.4'], 'a+quit'), ['-connect=1.2.3.4']);
    expect(withPassword(arma3, ['-connect=1.2.3.4'], '-mod=evil'), ['-connect=1.2.3.4']);
    expect(withPassword(arma3, ['-connect=1.2.3.4'], 'pw\r\n-init=evil'), ['-connect=1.2.3.4']);
    expect(withPassword(arma3, ['-connect=1.2.3.4'], 'pw${String.fromCharCode(0xFF02)}'), ['-connect=1.2.3.4']);

    // Unreal URL strips &, ?, #, spaces, and control characters and drops unsafe characters.
    expect(withPassword(ut99, ['1.2.3.4:7777'], 'pw?Spectator=1&Name=x#y'), ['1.2.3.4:7777?password=pwSpectator=1Name=xy']);
    expect(withPassword(ut99, ['1.2.3.4:7777'], '???& #'), ['1.2.3.4:7777']);
    expect(withPassword(ut99, ['1.2.3.4:7777'], 'a+quit'), ['1.2.3.4:7777']);

    // Console-family games reject +, \, leading -, quotes, control chars, and best-fit folding chars.
    expect(withPassword(q3, ['+connect', '1.2.3.4:27960'], 'a+quit'), ['+connect', '1.2.3.4:27960']);
    expect(withPassword(hl, ['+connect', '1.2.3.4:27015'], '-exec'), ['+connect', '1.2.3.4:27015']);
    expect(withPassword(hl, ['+connect', '1.2.3.4:27015'], 'pw\x00bad'), ['+connect', '1.2.3.4:27015']);
    expect(withPassword(hl, ['+connect', '1.2.3.4:27015'], 'p@ss.w!rd'), ['+password', 'p@ss.w!rd', '+connect', '1.2.3.4:27015']);
  });

  test('password-mode dashAfter appends -password <pw> after join args and redacts passwords in logs', () {
    final c = Catalog.build(MapCatalogFiles(shippedData()));
    final templates = JoinTemplates(c);
    final ams2 = c.byKey('automobilista2')!;
    final nmrih = c.byKey('nmrih')!;

    expect(PasswordModes.valid('dashAfter'), isTrue);
    expect(ams2.passwordMode, 'dashAfter');
    expect(ams2.steamRun, isTrue);

    // Without password: only -connect <ip>:<gameport>, never an empty -password flag.
    expect(withPassword(ams2, ['-connect', '1.2.3.4:27015'], ''), ['-connect', '1.2.3.4:27015']);
    expect(withPassword(ams2, ['-connect', '1.2.3.4:27015'], null), ['-connect', '1.2.3.4:27015']);
    expect(
      joinArgsFor(templates, ams2, '1.2.3.4', 27015, qport: 27016),
      ['-connect', '1.2.3.4:27015'],
    );

    // With password: -password <pw> appended after -connect <ip>:<gameport> (reiza v1.6.5 syntax).
    expect(
      withPassword(ams2, ['-connect', '1.2.3.4:27015'], 'race42'),
      ['-connect', '1.2.3.4:27015', '-password', 'race42'],
    );
    expect(
      joinArgsFor(templates, ams2, '1.2.3.4', 27015, qport: 27016, password: 'race 42'),
      ['-connect', '1.2.3.4:27015', '-password', 'race 42'],
    );

    // Semicolons and unsafe command-breaking passwords are rejected cleanly (never silently mutated).
    expect(
      withPassword(ams2, ['-connect', '1.2.3.4:27015'], 'ab;cd'),
      ['-connect', '1.2.3.4:27015'],
    );
    expect(withPassword(ams2, ['-connect', '1.2.3.4:27015'], 'a+quit'), ['-connect', '1.2.3.4:27015']);
    expect(withPassword(ams2, ['-connect', '1.2.3.4:27015'], '-exec'), ['-connect', '1.2.3.4:27015']);
    expect(withPassword(ams2, ['-connect', '1.2.3.4:27015'], 'pw\r\n-bad'), ['-connect', '1.2.3.4:27015']);

    // Log redaction hides both raw and URI-escaped passwords (including stripped semicolons).
    final args = joinArgsFor(templates, ams2, '1.2.3.4', 27015, qport: 27016, password: 'race 42');
    expect(masked(args, 'race 42'), ['-connect', '1.2.3.4:27015', '-password', '****']);
    final runUrl = steamRunUrl(ams2.steamApp, args)!;
    final log = JoinLog()
      ..hide('race 42')
      ..hide('ab;cd');
    log.log('Join (Steam): $runUrl');
    log.log('Join: -connect 1.2.3.4:27015 -password abcd');
    expect(log.lines[0], isNot(contains('race')));
    expect(log.lines[0], contains('****'));
    expect(log.lines[1], isNot(contains('abcd')));
    expect(log.lines[1], contains('-password ****'));

    // nmrih uses standard Source password-mode plus: steam://connect without pw, steam://run / -applaunch with pw.
    expect(nmrih.passwordMode, 'plus');
    expect(nmrih.steamRun, isFalse);
    expect(steamUrl(nmrih, nmrih.name, '1.2.3.4', 27015), 'steam://connect/1.2.3.4:27015');
    expect(
      joinArgsFor(templates, nmrih, '1.2.3.4', 27015, password: 'zomb1'),
      ['+password', 'zomb1', '+connect', '1.2.3.4:27015'],
    );
  });

  test('non-URL templates keep punctuation passwords (clan.war, p@ss!), STALKER rejects / and ), and SA-MP uses omp-launcher flags', () {
    final c = Catalog.build(MapCatalogFiles(shippedData()));
    final templates = JoinTemplates(c);
    final q3 = c.byKey('quake3')!;
    final hl = c.byKey('halflife_won')!;
    final stalker = c.byKey('stalker')!;
    final samp = c.byKey('samp')!;

    for (final pw in const ['clan.war', 'p@ss!']) {
      expect(templates.build(q3, '1.2.3.4', 27960, password: pw), ['+set', 'password', pw, '+connect', '1.2.3.4:27960'], reason: 'q3 $pw');
      expect(templates.build(hl, '1.2.3.4', 27015, password: pw), ['+password', pw, '+connect', '1.2.3.4:27015'], reason: 'hl $pw');
      expect(
        templates.build(stalker, '1.2.3.4', 5445, password: pw),
        ['-start', 'client(1.2.3.4/port=5445/psw=$pw/name=Player)'],
        reason: 'stalker $pw',
      );
    }

    // STALKER client(.../...) syntax must reject '/' and ')' so password cannot inject parameters (omits /psw= when invalid/empty).
    expect(
      templates.build(stalker, '1.2.3.4', 5445, password: 'bad/name=evil'),
      ['-start', 'client(1.2.3.4/port=5445/name=Player)'],
    );
    expect(
      templates.build(stalker, '1.2.3.4', 5445, password: 'bad)extra'),
      ['-start', 'client(1.2.3.4/port=5445/name=Player)'],
    );

    // SA-MP / open.mp launcher flags and executable name.
    expect(templates.exeFor(samp), ('omp-launcher.exe', ''));
    expect(
      templates.build(samp, '1.2.3.4', 7777, password: 'p@ss!'),
      ['--password', 'p@ss!', '--host', '1.2.3.4', '--port', '7777'],
    );
  });

  test('installed client connectArgs preserve template mod and extra args, accept safe punctuation passwords, and suppress GZDoom +password', () {
    final c = Catalog.build(MapCatalogFiles(shippedData()));
    final templates = JoinTemplates(c);

    // OpenArena & Quake 2 downloaded clients keep +set fs_game / +set game and extra args.
    final oa = c.byKey('openarena')!;
    expect(
      joinArgsFor(templates, oa, '198.51.100.10', 27960, mod: 'osp', extra: '+set r_fullscreen 0', connectArgs: '+connect <ADDRPORT>'),
      ['+set', 'r_fullscreen', '0', '+set', 'fs_game', 'osp', '+connect', '198.51.100.10:27960'],
    );
    final q2 = c.byKey('quake2')!;
    expect(
      joinArgsFor(templates, q2, '198.51.100.10', 27910, mod: 'action', extra: '+set vid_fullscreen 0', connectArgs: '+connect <ADDRPORT>'),
      ['+set', 'vid_fullscreen', '0', '+set', 'game', 'action', '+connect', '198.51.100.10:27910'],
    );

    // dhewm3 / OpenMoHAA / Odamex / Zandronum keep punctuation passwords like p@ss! and preserve mod/extra.
    final d3 = c.byKey('doom3')!;
    expect(
      joinArgsFor(templates, d3, '198.51.100.10', 27666, mod: 'lms4', password: 'p@ss!', connectArgs: '+set password <PASSWORD> +connect <ADDRPORT>'),
      ['+set', 'fs_game', 'lms4', '+set', 'password', 'p@ss!', '+connect', '198.51.100.10:27666'],
    );
    final doom = c.byKey('doom')!;
    expect(
      joinArgsFor(templates, doom, '198.51.100.10', 10666, password: 'p@ss!', connectArgs: '-connect <ADDRPORT> <PASSWORD>'),
      ['-connect', '198.51.100.10:10666', 'p@ss!'],
    );
    expect(
      joinArgsFor(templates, doom, '198.51.100.10', 10666, password: 'p@ss!', connectArgs: '-connect <ADDRPORT> +cl_password <PASSWORD> +cl_joinpassword <PASSWORD>'),
      ['-connect', '198.51.100.10:10666', '+cl_password', 'p@ss!', '+cl_joinpassword', 'p@ss!'],
    );

    // GZDoom / UZDoom / LZDoom (-join) never receive bogus +password.
    expect(
      joinArgsFor(templates, doom, '198.51.100.10', 10666, password: 'secret'),
      ['-join', '198.51.100.10:10666'],
    );
    expect(
      joinArgsFor(templates, doom, '198.51.100.10', 10666, password: 'secret', connectArgs: '-join <ADDRPORT>'),
      ['-join', '198.51.100.10:10666'],
    );

    // Quoted literals in connectArgs survive tokenization, and templates accept IPv6 + long hostnames.
    expect(clientConnectArgs('+set name "Player One" +connect <ADDRPORT>', '1.2.3.4:27960', ''), ['+set', 'name', 'Player One', '+connect', '1.2.3.4:27960']);
    final q3 = c.byKey('quake3')!;
    expect(templates.build(q3, '2001:db8::1', 27960), ['+connect', '[2001:db8::1]:27960']);
    final longHost = '${'a' * 50}.${'b' * 50}.example.com';
    expect(templates.build(q3, longHost, 27960), ['+connect', '$longHost:27960']);

    // Paths with spaces and Umlauts round-trip cleanly through launchSpec and quoteArgs.
    const entry = JoinEntry(id: 'u1', title: 'HL', exe: r'C:\Users\Jürgen\My Games\hl.exe', launchOptions: '-game cstrike');
    final spec = launchSpec(entry, const ['+connect', '198.51.100.10:27015'], windows: true);
    expect(spec.file, r'C:\Users\Jürgen\My Games\hl.exe');
    expect(spec.workDir, r'C:\Users\Jürgen\My Games');
    expect(splitOptions(quoteArgs([spec.file, ...spec.args])), [spec.file, ...spec.args]);
  });
}
