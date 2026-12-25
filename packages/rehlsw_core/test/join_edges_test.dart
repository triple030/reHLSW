// Join argument edges the goldens left open (mutation checks: these mutations survived).
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

final Catalog _cat = Catalog.build(DirCatalogFiles('../../data'));

Catalog _withDefault(String def) => Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - t.yml\n',
      'games/t.yml': 'games:\n  tgame:\n    title: T Game\n    query:\n      family: q3\n    join:\n      template: TT\n'
          'join-templates:\n  games:\n    TT:\n      name: TT\n      type: Parameter\n      file: t.exe\n      connect: [+connect, <CONNECTADDRPORT>]\n'
          '      default: "$def"\n',
    }));

void main() {
  test('08 G18: the template default parameters a new entry starts with: none when over 200 characters', () {
    final ok = _withDefault('+set r_mode 4');
    expect(JoinTemplates(ok).defaultOptions(ok.byKey('tgame')), '+set r_mode 4');
    final long = _withDefault('+set x ${'y' * 200}');
    expect(JoinTemplates(long).defaultOptions(long.byKey('tgame')), '');
  });

  test('07 J1: a switch and its value are two arguments in every template (Cube -x scripts are one by design)', () {
    final t = JoinTemplates(_cat);
    final glued = <String>[];
    for (final d in _cat.games) {
      for (final a in t.build(d, '1.2.3.4', 27015) ?? const <String>[]) {
        if (RegExp(r'^[-+][A-Za-z_]+ \S').hasMatch(a) && !a.startsWith('-x')) glued.add('${d.key}: "$a"');
      }
    }
    expect(glued, isEmpty);
  });

  test('07 J1, J2: OpenTTD joins an address and an invite code with -n and the value as two arguments', () {
    final t = JoinTemplates(_cat);
    final d = _cat.byKey('openttd');
    expect(t.build(d, '1.2.3.4', 3979), ['-n', '1.2.3.4:3979']);
    expect(t.buildInvite(d, '+abc123'), ['-n', '+abc123']);
  });

  test('07 J3: every Quake engine family (q3, q2, qw, d3) gets +set password before the arguments', () {
    for (final key in const ['quake3', 'quake2', 'quakeworld', 'doom3']) {
      final d = _cat.byKey(key)!;
      expect(withPassword(d, ['+connect', '1.2.3.4:27500'], 'pw'), ['+set', 'password', 'pw', '+connect', '1.2.3.4:27500'], reason: '$key (${d.family})');
    }
    final hl = _cat.byKey('halflife_won')!;
    expect(withPassword(hl, ['+connect', '1.2.3.4:27015'], 'pw'), ['+password', 'pw', '+connect', '1.2.3.4:27015']);
  });

  test('07 J3: a ; never makes a second console command, a password of only ; is none', () {
    final d = _cat.byKey('quake3')!;
    expect(withPassword(d, ['+connect', 'a:1'], 'p;quit'), ['+set', 'password', 'pquit', '+connect', 'a:1']);
    expect(withPassword(d, ['+connect', 'a:1'], ';;'), ['+connect', 'a:1']);
  });

  test('07 J1: a password outside letters, digits, _ and - never reaches the game file arguments or a steam link', () {
    final hl = _cat.byKey('halflife_won')!;
    final q3 = _cat.byKey('quake3')!;
    for (final pw in const ['a;quit', 'a b', 'a"b', r'a\b', '']) {
      expect(gameJoinArgs(hl, '1.2.3.4', 27015, pw: pw).join(' '), isNot(contains('password')), reason: pw);
      expect(gameJoinArgs(q3, '1.2.3.4', 27960, pw: pw).join(' '), isNot(contains('password')), reason: pw);
      expect(steamUrlByTitle('Counter-Strike 2', '1.2.3.4', 27015, password: pw), 'steam://connect/1.2.3.4:27015', reason: pw);
    }
    // GoldSrc takes +password (J1: a live HLDS refuses _pw)
    expect(gameJoinArgs(hl, '1.2.3.4', 27015, pw: 'ok_pw-1').join(' '), '+password ok_pw-1 +connect 1.2.3.4:27015');
    expect(steamUrlByTitle('Counter-Strike 2', '1.2.3.4', 27015, password: 'ok_pw-1'), 'steam://connect/1.2.3.4:27015/ok_pw-1');
  });

  test('07 J15: a host name goes into a command line only up to 253 characters', () {
    final label = 'a' * 63;
    final ok = [label, label, label, 'a' * 61].join('.'); // 253
    final long = [label, label, label, 'a' * 62].join('.'); // 254
    expect(ok.length, 253);
    expect(safeJoinHost(ok), isTrue);
    expect(safeJoinHost(long), isFalse);
    expect(safeJoinAddress(ok, 27015), isTrue);
    expect(safeJoinAddress(ok, 0), isFalse);
    expect(safeJoinAddress(ok, 65536), isFalse);
  });
}
