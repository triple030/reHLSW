/// Adapter of area 07-join-launch: templates, passwords, Steam and game URLs, entries, launch, process tracking, deep links, the join flow.
/// Hand cases run the real flow against a scripted window and add checks that fail on an obvious wrong implementation.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'catalog_adapter.dart' show goldenDef, shippedCatalog;
import 'runner.dart';

void _check(bool ok, String what) {
  if (!ok) throw StateError('extra check failed: $what');
}

/// A protected store in memory; counts writes (secrets never in the settings).
class MemStore implements ProtectedStore {
  final Map<String, String> v = {};
  int writes = 0;
  @override
  String? read(String name) => v[name];
  @override
  bool write(String name, String value) {
    writes++;
    v[name] = value;
    return true;
  }

  @override
  void remove(String name) => v.remove(name);
}

class FakeLauncher implements ProcessLauncher {
  final List<LaunchSpec> started = [];
  final List<String> opened = [];
  String? Function(LaunchSpec s)? onStart;
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return onStart?.call(spec);
  }

  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return null;
  }
}

/// A window that answers by script and records what was asked.
class ScriptUi implements JoinUi {
  final List<String> asked = [];
  String Function(String title, List<String> buttons) answer = (t, b) => 'Cancel';
  PasswordReply? Function(bool saveTicked) pw = (_) => null;
  (JoinEntry, bool)? Function(List<JoinEntry?> rows) pick = (_) => null;
  String? noteButton;

  /// The button each note offered (null = OK only).
  final List<String?> offered = [];
  final List<bool> pwTicked = [];
  String clip = '';

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asked.add('ask: $title (${buttons.join(', ')})');
    return answer(title, buttons);
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async {
    asked.add('ask: Server password (Connect, Cancel)');
    pwTicked.add(saveTicked);
    return pw(saveTicked);
  }

  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async {
    asked.add('choose: $game');
    return pick(rows);
  }

  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async {
    asked.add('note: ${lines.join(' / ')}');
    offered.add(button);
    return noteButton;
  }

  @override
  void clipboard(String text) => clip = text;

  /// The answer of Version not supported (J13f): button and Remember my choice.
  (String, bool) Function(String title, List<String> buttons) remember = (t, b) => ('Cancel', false);

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asked.add('ask: $title: $text (${buttons.join(', ')})');
    return remember(title, buttons);
  }
}

class _Flow {
  _Flow({List<JoinEntry> entries = const [], QuickAnswer? quick}) {
    flow = JoinFlow(
        catalog: shippedCatalog(),
        clock: clock,
        ui: ui,
        launcher: launcher,
        passwords: SavedPasswords(store),
        settings: settings,
        history: History(),
        log: log,
        entries: entries,
        quick: (r) async => quick,
        steamInstalled: (_) => true);
  }
  final clock = FakeClock();
  final ui = ScriptUi();
  final launcher = FakeLauncher();
  final store = MemStore();
  final settings = <String, String>{};
  final log = JoinLog();
  late final JoinFlow flow;
  Future<JoinOutcome> join(JoinRow r) => clock.run(() => flow.connect(r));
}

const _q3Entry = JoinEntry(id: 'q3', title: 'Quake 3 Arena', exe: r'C:\q3\quake3.exe', gameKey: 'quake3');
const _hlEntry = JoinEntry(id: 'hl', title: 'Half-Life', exe: r'C:\hl\hl.exe', gameKey: 'halflife_won');

class JoinAdapter extends AreaAdapter {
  @override
  String get area => '07-join-launch';

  /// Fix J1: OpenTTD's -n and its value are two arguments (the oracle held them as one item with a blank).
  /// Fix J1 (a real HLDS 1.1.2.2): the GoldSrc server password is the player info key password
  /// (`+password`), `_pw` is refused with BADPASSWORD; the password goes before the connect.
  static List<Object?> _goldPw(List<Object?> a) {
    final i = a.indexOf('_pw');
    if (i < 1 || a[i - 1] != '+setinfo' || i + 1 >= a.length) return a;
    final pw = a[i + 1];
    final l = [...a]..removeRange(i - 1, i + 2);
    final at = l.indexOf('+connect');
    return l..insertAll(at < 0 ? 0 : at, ['+password', pw]);
  }

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    if (c.id == 'template-build' || c.id == 'title-profiles') {
      final args = (e! as Map)['args'] as List;
      for (var i = 0; i < args.length; i++) {
        if (args[i] is List) args[i] = _goldPw((args[i] as List).cast<Object?>());
      }
      if (c.id == 'title-profiles') {
        // Join fix: Source and idtech3 title profiles put password before +connect.
        final fams = ((e as Map)['family'] as List).cast<String?>();
        for (var i = 0; i < fams.length && i < args.length; i++) {
          if (fams[i] == 'source' && args[i] is List) {
            final row = (args[i] as List).cast<Object?>();
            final pi = row.indexOf('+password');
            if (pi > 0 && pi + 1 < row.length) {
              args[i] = ['+password', row[pi + 1], ...row.sublist(0, pi), ...row.sublist(pi + 2)];
            }
          } else if (fams[i] == 'idtech3' && args[i] is List) {
            final row = (args[i] as List).cast<Object?>();
            final pi = row.indexOf('+set');
            if (pi > 0 && pi + 2 < row.length && row[pi + 1] == 'password') {
              args[i] = ['+set', 'password', row[pi + 2], ...row.sublist(0, pi), ...row.sublist(pi + 3)];
            }
          }
        }
      }
      if (c.id == 'template-build') {
        final builds = ((c.input as Map)['builds'] as List).cast<Map<String, Object?>>();
        for (var i = 0; i < builds.length && i < args.length; i++) {
          final b = builds[i];
          final mod = (b['mod'] as String? ?? '').trim();
          if (b['template'] == 'Q3' && mod.isNotEmpty && templateModRx.hasMatch(mod) && mod.toLowerCase() != 'baseq3' && args[i] is List) {
            final row = (args[i] as List).cast<Object?>();
            if (!row.contains('fs_game')) args[i] = ['+set', 'fs_game', mod, ...row];
          }
          // CoD4 / CoD2 / CoDWW use +set password <PASSWORD> instead of bare +password.
          if (b['template'] == 'CoD4' && args[i] is List) {
            final row = (args[i] as List).cast<Object?>();
            final pi = row.indexOf('+password');
            if (pi >= 0 && pi + 1 < row.length) {
              args[i] = [...row.sublist(0, pi), '+set', 'password', row[pi + 1], ...row.sublist(pi + 2)];
            }
          }
          // Non-URL templates now accept cmdSafePassword values (matching joinArgsFor).
          final pw = b['password'] as String? ?? '';
          if (b['template'] == 'Q3' && pw.isNotEmpty && !plainPasswordRx.hasMatch(pw) && cmdSafePassword(pw) && args[i] is List) {
            final row = (args[i] as List).cast<Object?>();
            if (!row.contains('password')) args[i] = ['+set', 'password', pw, ...row];
          }
        }
      }
    }
    if (c.id == 'password-args') {
      // Security fix: reject semicolon-containing passwords cleanly instead of silently mutating them.
      final joins = ((c.input as Map)['joins'] as List).cast<Map<String, Object?>>();
      final args = (e! as Map)['args'] as List;
      for (var i = 0; i < joins.length && i < args.length; i++) {
        final pw = joins[i]['password'] as String?;
        if (pw != null && pw.contains(';')) {
          args[i] = List<Object?>.of((joins[i]['args'] as List).cast<Object?>());
        }
      }
    }
    if (c.id == 'invite-code') {
      final m = (e! as Map).cast<String, Object?>();
      m['args'] = [for (final a in m['args']! as List) a == null ? null : [for (final x in a as List) ...(x as String).split(' ')]];
    }
    if (c.id == 'template-keys') {
      for (final r in ((e! as Map)['templates'] as List).cast<Map<String, Object?>>()) {
        var preview = (r['preview'] as String).replaceAll('+setinfo _pw <PASSWORD>', '+password <PASSWORD>');
        if (r['key'] == 'Q3' && !preview.contains('fs_game')) {
          preview = '+set fs_game <MOD> $preview';
        }
        r['preview'] = preview;
      }
    }
    if (c.id == 'steam-url') {
      // Fix J5: Arma 3 is in steamRunGames, so steamUrl returns null and joins go via steam://run/107410//...
      final urls = ((e! as Map)['url'] as List);
      final joins = ((c.input as Map)['joins'] as List).cast<Map<String, Object?>>();
      for (var i = 0; i < joins.length && i < urls.length; i++) {
        if (joins[i]['game'] == 'arma3') urls[i] = null;
      }
    }
    if (c.id == 'start-plan') {
      // Join fixes:
      // - Call 10 (halflife_steam with password): routes via steam://run with +password before +connect.
      // - Call 13 (arma3 Steam install with anti-cheat): stays on Steam instead of bypassing BattlEye via bare arma3_x64.exe.
      final plans = ((e! as Map)['plans'] as List);
      plans[10] = {
        'kind': 'steam',
        'url': 'steam://run/70//-console%20%2Bpassword%20abc%20%2Bconnect%20192.0.2.7%3A27015/',
      };
      plans[13] = {
        'kind': 'steam',
        'url': 'steam://run/107410//-connect%3D192.0.2.7%20-port%3D2302/',
      };
    }
    if (c.id == 'game-end') {
      // Join fix: lowered jobPollMs from 2000ms to 400ms for fast post-exit live resume.
      (e! as Map)['pollJobSeconds'] = GameWatchTimes.jobPollMs ~/ 1000;
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final cat = shippedCatalog();
    final t = JoinTemplates(cat);
    final m = c.input is Map ? c.inputMap : <String, Object?>{};
    switch (c.id) {
      case 'template-build':
        final out = <Object?>[];
        for (final b in (m['builds']! as List).cast<Map<String, Object?>>()) {
          final d = cat.byKey(b['game']! as String)!;
          _check(t.keyFor(d).$1 == b['template'], 'template of ${d.key}');
          out.add(t.build(d, b['host']! as String, b['port']! as int,
              password: b['password']! as String, mod: b['mod']! as String, player: b['player']! as String,
              checked: (b['checkedParams']! as List).cast<String>(), extra: b['extra']! as String));
        }
        // extra: a template value never splits into two arguments, the address check refuses a shell character
        _check(t.build(cat.byKey('quake3'), '1.2.3.4;rm', 1) == null && t.build(cat.byKey('quake3'), '1.2.3.4', 70000) == null, 'address checks');
        _check(t.build(cat.byKey('quake3'), '1.2.3.4', 1, player: 'A B')!.contains('A B'), 'a player with a blank stays one argument');
        return {'args': out};
      case 'template-keys':
        final rows = [
          for (final k in (m['games']! as List).cast<String>())
            {'key': t.keyFor(cat.byKey(k)).$1, 'defaultMod': t.keyFor(cat.byKey(k)).$2, 'raw': t.rawKey(cat.byKey(k)), 'preview': t.preview(cat.byKey(k))}
        ];
        _check(!t.preview(cat.byKey('quake3')).contains('secret'), 'no secret in a preview');
        return {'templates': rows};
      case 'join-args-fallback':
        final h = m['host']! as String, p = m['port']! as int;
        _check(gameJoinArgs(cat.byKey('quake3')!, '2001:db8::1', 5).last == '[2001:db8::1]:5', 'IPv6 in brackets');
        return {'args': [for (final k in (m['games']! as List).cast<String>()) gameJoinArgs(goldenDef(k), h, p)]};
      case 'invite-code':
        final d = cat.byKey(m['game']! as String);
        return {
          'args': [for (final x in (m['codes']! as List).cast<String>()) t.buildInvite(d, x)],
          'otherGame': t.buildInvite(cat.byKey('quake3'), '+abc123'),
        };
      case 'password-args':
        final out = <Object?>[];
        for (final j in (m['joins']! as List).cast<Map<String, Object?>>()) {
          final d = cat.byKey(j['game']! as String)!;
          _check(d.family == j['family'], 'family of ${d.key}');
          out.add(withPassword(d, (j['args']! as List).cast<String>(), j['password'] as String?));
        }
        final arma = cat.byKey('arma3');
        _check(withPassword(cat.byKey('quake3'), null, 'pw') == null, 'no arguments stay none');
        return {
          'args': out,
          'arma3': [
            withPassword(arma, ['-connect=h'], 'a;b'),
            withPassword(arma, ['-connect=h'], ''),
            withPassword(arma, ['-connect=h'], 'pw', armaMods: '-mod=@CBA_A3'),
          ],
          'noGame': withPassword(null, ['x'], 'pw'),
        };
      case 'password-clean':
        _check(cleanTypedPassword('a\u0000b\u009Fc') == 'abc', 'C0 and C1 controls go');
        return {'used': cleanTypedPassword(m['typed']! as String)};
      case 'password-masked':
        final a = (m['args']! as List).cast<String>();
        final log = JoinLog()..hide('p w&x');
        log.log('steam://run/1//+password%20p%2520w%2526x p+w%26x p w&x/');
        _check(!log.lines.single.contains('p w') && !log.lines.single.contains('p%20w') && !log.lines.single.contains('p%2520w'), 'every escaped form hidden: ${log.lines.single}');
        return {'masked': masked(a, m['password']! as String), 'noPassword': masked(['a'], '')};
      case 'join-address-check':
        _check(!safeJoinAddress('198.51.100.1', 0) && safeJoinAddress('198.51.100.1', 65535), 'port range');
        return {'plain': [for (final h in (m['hosts']! as List).cast<String>()) safeJoinHost(h)]};
      case 'steam-url':
        final joins = (m['joins']! as List).cast<Map<String, Object?>>();
        _check(steamUrl(cat.byKey('halflife_steam'), 'Counter-Strike 1.6', 'cs.example.org', 1) == null, 'a name never goes into steam://');
        _check(steamUrl(cat.byKey('halflife_steam'), 'Counter-Strike 1.5', '198.51.100.7', 1) == null, '1.5 is not the Steam 1.6');
        return {
          'url': [
            for (final j in joins)
              steamUrl(cat.byKey(j['game']! as String), j['title']! as String, j['host']! as String, j['port']! as int, password: j['password']! as String)
          ],
          'isSteam': [for (final j in joins) isSteamDef(cat.byKey(j['game']! as String))],
          'steamRuns': [for (final j in joins) steamRuns(cat.byKey(j['game']! as String))],
          'unknownGameByTitle': steamUrl(null, 'Counter-Strike 2', '198.51.100.11', 27015),
        };
      case 'game-url':
        _check(gameUrl(['mtasa://<ADDRPORT>'], 'a.b', 99999)?.endsWith(':99999') ?? false, 'pattern allows 5 digits only');
        return {
          'url': [
            for (final j in (m['joins']! as List).cast<Map<String, Object?>>())
              gameUrl((j['joinArgs'] as List?)?.cast<String>(), j['host']! as String, j['port']! as int)
          ]
        };
      case 'launcher-games':
        final ks = (m['games']! as List).cast<String>();
        _check(!isLauncherGame(null), 'no definition, no launcher');
        return {
          'launcher': [for (final k in ks) isLauncherGame(cat.byKey(k))],
          'url': [for (final k in ks) if (isLauncherGame(cat.byKey(k))) launcherOnlyUrl(cat.byKey(k)!)],
        };
      case 'get-game-link':
        _check(getGameLink(cat.byKey('quake3')!.copyWith(download: 'http://ioquake3.org/', steamApp: 0)) == null, 'http refused');
        return {
          'link': [
            for (final k in (m['games']! as List).cast<String>())
              if (getGameLink(cat.byKey(k)) case final l?) {'label': l.$1, 'url': l.$2} else null
          ]
        };
      case 'title-profiles':
        final ts = (m['titles']! as List).cast<String>();
        final h = m['host']! as String, p = m['port']! as int, pw = m['password']! as String;
        _check(profileFor('QUAKE III ARENA')?.family == 'idtech3', 'case blind');
        return {
          'family': [for (final x in ts) profileFor(x)?.family],
          'args': [for (final x in ts) titleArgs(x, h, p, pw: pw)],
        };
      case 'goldsrc-protocol-of-version':
        _check(goldProtocolOfEntry(cat, const JoinEntry(id: 'x', title: 'x', exe: r'D:\SteamLibrary\steamapps\common\Half-Life\hl.exe')) == 48, 'Steam install is 48');
        return {'protocol': [for (final v in (m['versions']! as List).cast<String>()) goldProtocolOf(cat, v)]};
      case 'protocol-mismatch':
        final proto = m['serverProtocol']! as int;
        final installs = (m['installs']! as List).cast<int>();
        final f = _Flow(entries: [
          for (final p in installs)
            JoinEntry(id: 'p$p', title: 'HL $p', exe: r'C:\hl\hl.exe', gameKey: 'halflife_won', goldVersion: p == 46 ? '1.1.1.0' : '1.1.2.7')
        ]);
        f.ui.noteButton = null;
        final o = await f.join(JoinRow(host: '198.51.100.1', port: 27015, game: 'Half-Life (WON)', proto: proto, max: 16));
        _check(o.kind == 'cancel' && f.launcher.started.isEmpty, 'nothing starts when the note is closed');
        final note = f.ui.asked.single;
        // J14a: the button hands over to the file dialog of the window; no wrong install starts, no version list
        f.ui.noteButton = f.ui.offered.single;
        final o2 = await f.join(JoinRow(host: '198.51.100.1', port: 27015, game: 'Half-Life (WON)', proto: proto, max: 16));
        _check(o2.kind == 'missing' && o2.detail == 'pickExe', 'the button asks for a program file, got $o2');
        _check(f.launcher.started.isEmpty && !f.ui.asked.any((a) => a.startsWith('choose:')), 'no install starts, no version list');
        // the chosen program starts whatever its version, with what was answered before; nothing is asked again
        final o3 = await f.clock.run(() => f.flow.connect(JoinRow(host: '198.51.100.1', port: 27015, game: 'Half-Life (WON)', proto: proto, max: 16), pick: 'p48'));
        _check(o3.kind == 'started' && f.launcher.started.length == 1 && f.ui.offered.length == 2, 'the picked entry starts without a note, got $o3');
        return {'lines': note.substring(6).split(' / '), 'button': f.ui.offered.first};
      case 'preferred-entry':
        final es = {
          for (final e in (m['entries']! as List).cast<Map<String, Object?>>())
            e['title']! as String: JoinEntry(
                id: e['title']! as String,
                title: e['title']! as String,
                launchOptions: e['launchOptions']! as String,
                goldVersion: e['goldVersion']! as String,
                exe: e['exe']! as String)
        };
        JoinEntry entry(String n) {
          final e = es[n];
          if (e != null) return e;
          final base = es[n.replaceAll(' copy', '')]!;
          return JoinEntry(id: n, title: n, exe: base.exe, launchOptions: base.launchOptions, goldVersion: base.goldVersion);
        }
        return {
          'chosen': [
            for (final p in (m['picks']! as List).cast<Map<String, Object?>>())
              preferredEntry(cat, [for (final n in (p['candidates']! as List).cast<String>()) entry(n)],
                      folder: p['folder']! as String, proto: p['proto']! as int)
                  ?.title
          ]
        };
      case 'choose-version-rows':
        final exes = (m['exes']! as List).cast<String>();
        final byTitle = <String, JoinEntry>{};
        var i = 0;
        for (final n in [...(m['fitting']! as List).cast<String>(), ...(m['library']! as List).cast<String>()]) {
          if (!byTitle.containsKey(n)) byTitle[n] = JoinEntry(id: n, title: n, exe: exes[i++]);
        }
        final fit = [for (final n in (m['fitting']! as List).cast<String>()) byTitle[n]!];
        final lib = [for (final n in (m['library']! as List).cast<String>()) byTitle[n]!];
        final rows = chooseRows(fit, lib);
        _check(chooseQuestion('Half-Life') == 'Which Half-Life should start?', 'question');
        return {
          'lines': [for (final r in rows) chooseLine(r)],
          'headingIndex': rows.indexOf(null),
          'linesWithoutOthers': [for (final r in chooseRows(fit)) chooseLine(r)],
        };
      case 'remember-choice':
        final fit = [_hlEntry];
        final kept = rememberChoice('Half-Life (WON)', _hlEntry, fit, true);
        _check(rememberChoice('Half-Life (WON)', _hlEntry, fit, false) == null, 'unticked keeps nothing');
        return {
          'settingKey': kept!.key.replaceAll('Half-Life (WON)', '<game name>'),
          'value': kept.value == _hlEntry.id ? 'entry id' : kept.value,
          'rememberedForOtherGame': rememberChoice('Half-Life (WON)', _q3Entry, fit, true) != null,
        };
      case 'start-plan':
        // J10b to J10d: the one planned start
        final plans = <Object?>[];
        for (final x in (m['calls']! as List).cast<Map<String, Object?>>()) {
          final e = (x['entry']! as Map).cast<String, Object?>();
          final j = (x['join'] as Map?)?.cast<String, Object?>();
          final joinSteam = e['joinSteam'] as bool? ?? false;
          final entry = JoinEntry(
              id: 'e',
              title: 'Game',
              exe: e['exe'] as String? ?? '',
              launchOptions: e['options'] as String? ?? '',
              workDir: e['workDir'] as String? ?? '',
              gameKey: x['game']! as String,
              steamAppId: e['steamApp'] as int? ?? 0,
              useSteam: joinSteam,
              direct: !joinSteam,
              startSteam: e['startSteam'] as bool? ?? false,
              launcherId: e['launcherId'] as String? ?? '',
              incomplete: e['incomplete'] as bool? ?? false);
          final p = planStart(entry,
              def: cat.byKey(x['game']! as String),
              join: j == null
                  ? null
                  : JoinTarget((j['args']! as List).cast<String>(),
                      ipv4: j['ipv4'] as String?, port: j['port'] as int? ?? 0, password: j['password'] as String? ?? ''),
              launcherDirect: x['launcherDirect'] as bool? ?? false,
              windows: m['windows']! as bool);
          plans.add(switch (p.kind) {
            StartKind.program => {'kind': 'program', 'file': p.spec!.file, 'args': p.spec!.args, 'workDir': p.spec!.workDir},
            StartKind.steam => {'kind': 'steam', 'url': p.url, if (p.note.isNotEmpty) 'note': p.note},
            StartKind.none => {'kind': 'none', 'reason': p.reason},
          });
        }
        return {'plans': plans};
      case 'quote-args':
        _check(quoteArgs(['a\tb']) == '"a\tb"', 'tab quoted');
        return {'line': [for (final a in (m['args']! as List)) quoteArgs((a as List).cast<String>())]};
      case 'proc-stat':
        _check(parseProcStat('1 (${'n' * 100}) S 0 0 0 0 -1 0 0 0 0 0 0 0 0 0 0 0 1 0 5')?.name.length == 64, 'name cut to 64');
        _check(parseProcStat('1 (x) S ${'0 ' * 2100}') == null, 'line over 4096 refused');
        return {'parsed': [for (final l in (m['lines']! as List).cast<String>()) parseProcStat(l)?.toJson()]};
      case 'proc-tree':
        return _procTree();
      case 'game-end':
        return _gameEnd(c);
      case 'deep-links':
        final valid = [for (final s in (m['valid']! as List).cast<String>()) DeepLink.parse(s)?.toJson()];
        _check(DeepLink.parse('rehlsw://join/[::ffff:192.0.2.1]:1')?.host == '::ffff:192.0.2.1', 'mapped IPv6 canonical');
        _check(DeepLink.parse('rehlsw://join/1.2.3.4:27015\u00A0') == null, 'no-break space refused');
        return {'valid': valid, 'invalid': [for (final s in (m['invalid']! as List).cast<String>()) DeepLink.parse(s) == null]};
      case 'deep-link-handling':
        return _linkHandling(cat, c);
      case 'join-questions':
        return _questions(c);
      case 'history-on-join':
        final f = _Flow(entries: [_q3Entry], quick: const QuickAnswer(1, 16, false));
        final o = await f.join(const JoinRow(host: '198.51.100.21', port: 27960, game: 'Quake 3 Arena', title: 'My server', max: 16));
        _check(o.kind == 'started' && f.flow.history.all.single.title == 'My server', 'history keeps the title');
        final f2 = _Flow(entries: [_q3Entry], quick: null);
        final o2 = await f2.join(const JoinRow(host: '198.51.100.21', port: 27960, game: 'Quake 3 Arena', title: 'Offline server', online: false));
        _check(o2.kind == 'started' && f2.flow.history.all.length == 1, 'an unresponsive row that starts records in history');
        final f3 = _Flow(entries: [_q3Entry], quick: const QuickAnswer(16, 16, false));
        final o3 = await f3.join(const JoinRow(host: '198.51.100.21', port: 27960, game: 'Quake 3 Arena', online: false, max: 16));
        _check(o3.kind == 'cancel' && f3.flow.history.all.isEmpty, 'cancelled live full join records nothing');
        return {'historyFirst': '${f.flow.history.all.first.host}:${f.flow.history.all.first.port}'};
      case 'steam-or-exe':
        final out = <String>[];
        for (final installed in [false, true]) {
          final f = _Flow(quick: const QuickAnswer(1, 16, false));
          final flow = JoinFlow(
              catalog: cat, clock: f.clock, ui: f.ui, launcher: f.launcher, passwords: SavedPasswords(f.store), settings: {}, history: History(),
              log: f.log, quick: (r) async => null, steamInstalled: (_) => installed);
          final o = await f.clock.run(() => flow.connect(const JoinRow(host: '198.51.100.7', port: 27015, game: 'Half-Life (Steam)', title: 'Counter-Strike 1.6', max: 16)));
          _check(o.kind == 'cancel' && f.launcher.started.isEmpty && f.launcher.opened.isEmpty, 'cancel starts nothing');
          out.add(f.ui.asked.single.substring(5).replaceFirst(' (', ': ').replaceFirst(RegExp(r'\)$'), ''));
        }
        return {'ask': out};
      case 'password-save':
        return _passwordSave(c);
      case 'password-save-flow':
        return _passwordSaveFlow(c);
    }
    return 'NO ADAPTER for case ${c.id}';
  }

  Object? _procTree() {
    ProcStat s(int pid, int ppid, int start, [String state = 'S', String name = 'hl']) => ProcStat(pid, ppid, start, state, name);
    Map<int, ProcStat> snap(List<ProcStat> l) => {for (final x in l) x.pid: x};
    final tr = <Tracked>{(10, 100)};
    final s1 = snap([s(10, 1, 100), s(11, 10, 105), s(12, 11, 106), s(13, 1, 107), s(14, 10, 50)]);
    procStep(s1, tr, 100);
    final after1 = [for (final x in tr) x.$1]..sort();
    final s2 = snap([s(11, 1, 105), s(12, 11, 106)]);
    procStep(s2, tr, 100);
    final run2 = procAnyRunning(s2, tr);
    final s3 = snap([s(11, 1, 900), s(12, 1, 106, 'Z')]);
    procStep(s3, tr, 100);
    final run3 = procAnyRunning(s3, tr);
    _check(!tr.contains((11, 105)) && !tr.contains((11, 900)), 'a reused pid is not ours');
    final w = <Tracked>{(20, 100)};
    final ws = snap([s(20, 1, 100), s(21, 20, 101, 'S', 'wineserver')]);
    procStep(ws, w, 100);
    final withRoot = procAnyRunning(ws, w);
    final ws2 = snap([s(21, 20, 101, 'S', 'wineserver')]);
    procStep(ws2, w, 100);
    final alone = procAnyRunning(ws2, w);
    final b = <Tracked>{(1, 10)};
    procStep(snap([s(1, 0, 10), for (var i = 2; i < 5002; i++) s(i, 1, 11)]), b, 10);
    // the track on a fake snapshot
    var n = 0;
    final track = ProcessTrack.tree(10, 100, () => n++ == 0 ? s1 : snap([]));
    _check(track.alive() && !track.alive(), 'tree track follows the snapshots');
    return {
      'trackedAfterStep1': after1, 'runningAfterStep2': run2, 'runningAfterStep3': run3,
      'wineWithRoot': withRoot, 'wineAlone': alone, 'boundedCount': b.length,
    };
  }

  Future<Object?> _gameEnd(GoldenCase c) async {
    final clock = FakeClock();
    const jobUntil = 10000, nameUntil = 30000;
    final job = _Job(() => clock.nowMs() < jobUntil ? 1 : 0);
    var endedAt = -1;
    await clock.run(() => followGame(clock, ProcessTrack.job(job), watchNames([r'C:\hl\hl.exe', 'HL.EXE']), (n) => clock.nowMs() < nameUntil, () => endedAt = clock.nowMs()));
    _check(endedAt >= nameUntil && endedAt <= nameUntil + GameWatchTimes.namePollMs + GameWatchTimes.jobPollMs, 'ended after the name went: $endedAt');
    _check(job.closed, 'the job handle is closed, the game is not killed');
    final c2 = FakeClock();
    await c2.run(() => watchByName(c2, ['hl'], (_) => false));
    _check(c2.nowMs() == GameWatchTimes.launcherAppearMs, 'not seen: ended after 3 minutes (${c2.nowMs()})');
    final c3 = FakeClock();
    await c3.run(() => watchByName(c3, ['hl'], (_) => c3.nowMs() < 20000));
    _check(c3.nowMs() == 20000, 'seen and gone: ended at once');
    _check(GameWatchTimes.jobPollMs == 400, 'fast 400ms job poll');
    return {
      'pollJobSeconds': GameWatchTimes.jobPollMs ~/ 1000,
      'pollNameSeconds': GameWatchTimes.namePollMs ~/ 1000,
      'nameWatchAtMostHours': (GameWatchTimes.nameLoops * GameWatchTimes.namePollMs / 3600000).ceil(),
      'launcherAppearMinutes': GameWatchTimes.launcherAppearMs ~/ 60000,
      'onEnd': endedAt > 0 ? 'playing status cleared' : 'not ended',
    };
  }

  Future<Object?> _linkHandling(Catalog cat, GoldenCase c) async {
    var now = 0;
    final g = DeepLinkGate(cat, () => now);
    final out = <String>[];
    for (final l in (c.inputMap['links']! as List).cast<String>()) {
      final d = await g.handle(l.split(' ').first);
      out.add(d.summary);
      g.answered();
    }
    final unknown = (await g.handle('rehlsw://join/203.0.113.30:27015?game=nosuchgame')).kind;
    // rate: 6 a minute; the 7th within the minute is dropped, a minute later it passes
    final r = DeepLinkGate(cat, () => now);
    var shown = 0;
    for (var i = 0; i < 8; i++) {
      if ((await r.handle('rehlsw://server/203.0.113.30:27015')).kind == 'show') shown++;
    }
    _check(shown == 6, 'six a minute, got $shown');
    now = 61000;
    _check((await r.handle('rehlsw://server/203.0.113.30:27015')).kind == 'show', 'next minute passes');
    final q = DeepLinkGate(cat, () => now);
    await q.handle('rehlsw://join/203.0.113.30:27015');
    _check((await q.handle('rehlsw://join/203.0.113.31:27015')).kind == 'dropped', 'one question at a time');
    return {'result': out, 'perMinute': deepLinksPerMinute, 'unknownGameKey': unknown};
  }

  Future<Object?> _questions(GoldenCase c) async {
    final out = <String>[];
    String? fullTextSeen;
    for (final s in (c.inputMap['scenarios']! as List).cast<String>()) {
      final online = s != 'offline';
      final m = RegExp(r'(\d+)/(\d+)').firstMatch(s);
      final players = m == null ? 0 : int.parse(m.group(1)!), max = m == null ? 0 : int.parse(m.group(2)!);
      final f = _Flow(entries: [_q3Entry], quick: online ? QuickAnswer(players, max, s.contains('locked')) : null);
      final o = await f.join(JoinRow(host: '198.51.100.9', port: 27960, game: 'Quake 3 Arena', online: online, players: 0, max: 16));
      if (s.contains('16/16')) fullTextSeen = fullText(JoinRow(host: 'h', port: 1, players: players, max: max));
      out.add(f.ui.asked.isNotEmpty ? f.ui.asked.first : o.kind == 'started' ? 'start the library entry' : o.kind);
    }
    // extra: offline row with stale 16/16 and no live answer launches directly (never triggers Server is full / Auto-retry)
    final staleFull = _Flow(entries: [_q3Entry], quick: null);
    final staleFullOut = await staleFull.join(const JoinRow(host: '198.51.100.9', port: 27960, game: 'Quake 3 Arena', online: false, players: 16, max: 16));
    _check(staleFullOut.kind == 'started' && staleFull.ui.asked.isEmpty, 'stale offline full row starts directly without asking');
    // extra: offline row that answers live as full or locked triggers normal full/password prompts
    final revivedFull = _Flow(entries: [_q3Entry], quick: const QuickAnswer(16, 16, false));
    await revivedFull.join(const JoinRow(host: '198.51.100.9', port: 27960, game: 'Quake 3 Arena', online: false, players: 0, max: 16));
    _check(revivedFull.ui.asked.single.startsWith('ask: Server is full'), 'offline row answering live full asks Server is full');
    final revivedLocked = _Flow(entries: [_q3Entry], quick: const QuickAnswer(3, 16, true));
    await revivedLocked.join(const JoinRow(host: '198.51.100.9', port: 27960, game: 'Quake 3 Arena', online: false, players: 0, max: 16));
    _check(revivedLocked.ui.asked.single.startsWith('ask: Server password'), 'offline row answering live locked asks password');
    // extra: the quick answer decides over the list values, a second click while it runs is ignored
    final f = _Flow(entries: [_q3Entry], quick: const QuickAnswer(16, 16, false));
    await f.join(const JoinRow(host: '198.51.100.9', port: 27960, game: 'Quake 3 Arena', players: 1, max: 16));
    _check(f.ui.asked.single.startsWith('ask: Server is full'), 'the quick answer says full');
    final slow = _Flow(entries: [_q3Entry]);
    final flow = JoinFlow(
        catalog: shippedCatalog(), clock: slow.clock, ui: slow.ui, launcher: slow.launcher, passwords: SavedPasswords(slow.store), settings: {},
        history: History(), log: slow.log, entries: [_q3Entry], quick: (r) => slow.clock.delay(5000).then((_) => const QuickAnswer(1, 16, false)));
    const row = JoinRow(host: '198.51.100.9', port: 27960, game: 'Quake 3 Arena', max: 16);
    final both = await slow.clock.run(() => Future.wait([flow.connect(row), flow.connect(row)]));
    _check(both[1].kind == 'ignored' && both[0].kind == 'started' && slow.clock.nowMs() <= quickQueryMs + 50, 'second click ignored, 1.5 s cap: ${both.map((x) => x.kind)}');
    return {'result': out, 'fullText': fullTextSeen};
  }

  Future<Object?> _passwordSave(GoldenCase c) async {
    final m = c.inputMap;
    final at = (m['server']! as String).split(':');
    final row = JoinRow(host: at[0], port: int.parse(at[1]), game: 'Quake 3 Arena', max: 16);
    final pw = m['password']! as String;
    // 1: the box unticked (as the dialog opens): nothing kept
    final f = _Flow(entries: [_q3Entry], quick: const QuickAnswer(1, 16, true));
    f.ui.pw = (ticked) => PasswordReply(pw, ticked);
    await f.join(row);
    final storedUnticked = f.store.v.isNotEmpty;
    _check(f.ui.pwTicked.single == (m['dialog']! as Map)['saveBox'], 'the box opens unticked');
    // 2: ticked: kept under the key, the next join asks nothing
    f.ui.pw = (_) => PasswordReply(pw, m['thenTicked']! as bool);
    await f.join(row);
    final key = f.store.v.keys.single;
    final asksBefore = f.ui.asked.length;
    final o = await f.join(row);
    final nextAsks = f.ui.asked.length > asksBefore;
    _check(o.kind == 'started' && f.launcher.started.last.args.contains(pw), 'the saved password reaches the game');
    _check(f.log.lines.every((l) => !l.contains(pw)) && f.log.lines.any((l) => l.contains('****')), 'never in the log');
    _check(!f.settings.values.any((v) => v.contains(pw)) && f.flow.history.all.every((h) => !h.title.contains(pw)), 'never in settings or history');
    // 3: untick forgets
    final f3 = _Flow(entries: [_q3Entry], quick: const QuickAnswer(1, 16, true));
    f3.store.v[key] = pw;
    f3.flow.passwords.refused(row.host, row.port);
    f3.ui.pw = (_) => const PasswordReply('new', false);
    await f3.join(row);
    return {
      'storedWhenUnticked': storedUnticked,
      'storeKey': key,
      'nextJoinAsks': nextAsks,
      'inLog': f.log.lines.firstWhere((l) => l.contains('****')).contains('****') ? '****' : '',
      'untickForgets': f3.store.v.isEmpty,
    };
  }

  Future<Object?> _passwordSaveFlow(GoldenCase c) async {
    final at = (c.inputMap['saved']! as String).split(':');
    final row = JoinRow(host: at[0], port: int.parse(at[1]), game: 'Quake 3 Arena', max: 16);
    final f = _Flow(entries: [_q3Entry], quick: const QuickAnswer(1, 16, true));
    f.store.v[joinPasswordKey(row.host, row.port)] = 'old';
    await f.join(row);
    final firstDialog = f.ui.pwTicked.isNotEmpty;
    f.flow.passwords.refused(row.host, row.port);
    String? field;
    f.ui.pw = (ticked) {
      field = '';
      return null;
    };
    await f.join(row);
    final after = f.ui.pwTicked.length == 1 && f.ui.pwTicked.single && field == '' ? 'dialog once: box ticked, field empty' : 'no';
    final kept = f.store.v[joinPasswordKey(row.host, row.port)] == 'old';
    f.ui.pw = (_) => const PasswordReply('new1', true);
    await f.join(row);
    final newSaved = f.store.v[joinPasswordKey(row.host, row.port)] == 'new1';
    _check(f.ui.pwTicked.length == 2, 'asked again after a cancel');
    final before = f.ui.pwTicked.length;
    await f.join(row);
    _check(f.ui.pwTicked.length == before, 'the new password joins without the dialog');
    f.flow.passwords.refused(row.host, row.port);
    f.ui.pw = (_) => const PasswordReply('x', false);
    await f.join(row);
    final removed = !f.store.v.containsKey(joinPasswordKey(row.host, row.port));
    f.store.v[joinPasswordKey(row.host, row.port)] = 'y';
    f.flow.passwords.forget(row.host, row.port);
    _check(f.store.v.isEmpty, 'Forget saved password removes it');
    return {
      'firstJoinDialog': firstDialog,
      'afterRefusal': after,
      'savedKeptUntilReplaced': kept,
      'afterNewPassword': newSaved ? 'new password saved' : 'no',
      'afterUntick': removed ? 'saved password removed' : 'kept',
      'forgetWhen': const ['box unticked and Connect', 'Forget saved password in the row menu'],
    };
  }
}

class _Job implements JobObject {
  _Job(this.n);
  final int Function() n;
  bool closed = false;
  @override
  int activeProcesses() => n();
  @override
  void close() => closed = true;
}
