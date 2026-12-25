// 07 J13, J14a: a program file chosen during a join is added to the library as the Games window adds it and starts
// with the game's default parameters and the join arguments; the next join asks nothing.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const hlWon = 'Half-Life (WON)';
const hlDefaults = '-console -noforcemaccel -noforcemparms -noforcemspd';

/// The join's questions answered by script.
class ScriptUi implements JoinUi {
  final List<String> asked = <String>[];
  final List<String?> offered = <String?>[];
  String? noteButton;
  String answer = 'Cancel';
  (JoinEntry, bool)? Function(List<JoinEntry?> rows) pick = (_) => null;

  @override
  Future<String> ask(String title, String text, List<String> buttons) async {
    asked.add('ask: $title (${buttons.join(', ')})');
    return answer;
  }

  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async {
    asked.add('password');
    return const PasswordReply('fr4g', false);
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
  void clipboard(String text) {}

  (String, bool) Function(String title, List<String> buttons) remember = (t, b) => ('Cancel', false);

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async {
    asked.add('ask: $title: $text (${buttons.join(', ')})');
    return remember(title, buttons);
  }
}

class Rig {
  Rig(String folder, {List<LibraryEntry> entries = const [], String sierra = ''}) {
    exe = '$folder${Platform.pathSeparator}hl.exe';
    File(exe).writeAsStringSync('MZ');
    if (sierra.isNotEmpty) {
      fs.put('$folder${Platform.pathSeparator}sierra.inf', 'PatchVersion=$sierra\n'.codeUnits);
    }
    final lib = Library(fs, '/user')..entries.addAll(entries);
    library = AppLibrary(catalog, lib, fs: fs);
    system.picked = exe;
    join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: system, library: library);
  }

  final MemLibFs fs = MemLibFs();
  final ScriptUi ui = ScriptUi();
  final FakeLauncher launcher = FakeLauncher();
  final FakeSystem system = FakeSystem();
  late final String exe;
  late final AppLibrary library;
  late final JoinController join;

  ListRow row({int proto = 47, bool locked = false}) => ListRow(
    rec('LAN 1.1.2.0', '198.51.100.9', 27015, game: hlWon, password: locked).copyWith(proto: proto),
    query: const Endpoint('198.51.100.9', 27015),
  );

  List<LibraryEntry> get added => [for (final e in library.lib.entries) if (e.exePath == exe) e];
}

LibraryEntry old() => LibraryEntry(id: '11111111-1111-4111-8111-111111111111')
  ..title = 'Half-Life 1.1.1.0'
  ..exePath = r'C:\Sierra\Half-Life\hl.exe'
  ..gameKey = 'halflife_won'
  ..goldVersion = '1.1.1.0';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('rehlsw_join_exe'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('no install speaks the protocol: Choose executable..., the file starts with defaults and join arguments and is in the library (07 J14a)', () async {
    final r = Rig(dir.path, entries: [old()]);
    r.ui.noteButton = 'Choose executable...';
    final out = await r.join.connect(r.row());
    expect(r.ui.offered, ['Choose executable...']);
    expect(r.ui.asked.where((a) => a.startsWith('choose:')), isEmpty, reason: 'no list of the installs that do not fit');
    expect(out.kind, 'started');
    final s = r.launcher.started.single;
    expect(s.file, r.exe);
    expect(s.args.join(' '), startsWith(hlDefaults));
    expect(s.args.join(' '), contains('+connect 198.51.100.9:27015'));
    // added as the Games window adds it: the game's entry with the template's default parameters, saved
    expect(r.added.single.gameKey, 'halflife_won');
    expect(r.added.single.launchOptions, hlDefaults);
    expect(r.added.single.manual, isTrue);
    expect(String.fromCharCodes(r.fs.read('/user/library.json', max: 1 << 20)!), contains('hl.exe'));
    r.join.dispose();
  });

  test('the next join starts the added program without a question', () async {
    final r = Rig(dir.path, entries: [old()], sierra: '1.1.2.0');
    r.ui.noteButton = 'Choose executable...';
    await r.join.connect(r.row());
    r.ui.asked.clear();
    r.launcher.started.clear();
    r.ui.noteButton = null;
    final out = await r.join.connect(r.row());
    expect(r.ui.asked, isEmpty);
    expect(out.kind, 'started');
    expect(r.launcher.started.single.file, r.exe);
    expect(r.added.length, 1, reason: 'not added twice');
    r.join.dispose();
  });

  test('the chosen program starts even when its version does not speak the protocol (07 J14a)', () async {
    final r = Rig(dir.path, entries: [old()], sierra: '1.1.1.0');
    r.ui.noteButton = 'Choose executable...';
    final out = await r.join.connect(r.row());
    expect(out.kind, 'started');
    expect(r.ui.offered.length, 1, reason: 'asked once, not again after the choice');
    expect(r.launcher.started.single.file, r.exe);
    expect(r.added.length, 1);
    r.join.dispose();
  });

  test('a password typed before the note is asked once and reaches the chosen program', () async {
    final r = Rig(dir.path, entries: [old()]);
    r.ui.noteButton = 'Choose executable...';
    final out = await r.join.connect(r.row(locked: true));
    expect(out.kind, 'started');
    expect(r.ui.asked.where((a) => a == 'password').length, 1);
    expect(r.launcher.started.single.args.join(' '), contains('fr4g'));
    r.join.dispose();
  });

  test('the note closed or no file chosen: nothing starts, nothing is added', () async {
    final r = Rig(dir.path, entries: [old()]);
    expect((await r.join.connect(r.row())).kind, 'cancel');
    r.ui.noteButton = 'Choose executable...';
    r.system.picked = null;
    expect((await r.join.connect(r.row())).kind, 'cancel');
    r.system.picked = '${dir.path}${Platform.pathSeparator}notes.txt';
    File(r.system.picked!).writeAsStringSync('x');
    expect((await r.join.connect(r.row())).kind, 'cancel');
    expect(r.launcher.started, isEmpty);
    expect(r.library.lib.entries.length, 1);
    r.join.dispose();
  });

  test('"Choose executable..." of Choose a version: the file is a library entry of the game with its default parameters', () async {
    final r = Rig(dir.path, entries: [old()]);
    final e = await r.join.chooseExe(hlWon);
    expect(e!.exe, r.exe);
    expect(e.gameKey, 'halflife_won');
    expect(e.launchOptions, hlDefaults);
    expect(r.added.single.id, e.id);
    expect(r.added.single.launchOptions, hlDefaults);
    // picked in the dialog of a running join: it starts with the defaults and the join arguments
    final r2 = Rig(dir.path, entries: [old(), old()..id = '22222222-2222-4222-8222-222222222222'..exePath = r'D:\HL\hl.exe']);
    r2.ui.pick = (_) => null;
    final picked = await r2.join.chooseExe(hlWon);
    r2.ui.pick = (_) => (picked!, false);
    final out = await r2.join.connect(r2.row(proto: 46));
    expect(out.kind, 'started');
    expect(r2.launcher.started.single.file, r2.exe);
    expect(r2.launcher.started.single.args.join(' '), startsWith(hlDefaults));
    r2.join.dispose();
  });

  test('without a library (tests, no data folder) the chosen file still starts with the default parameters', () async {
    final exe = '${dir.path}${Platform.pathSeparator}hl.exe';
    File(exe).writeAsStringSync('MZ');
    final ui = ScriptUi(), launcher = FakeLauncher(), system = FakeSystem()..picked = exe;
    final join = JoinController(model: model(), ui: ui, launcher: launcher, store: MemStore(), system: system);
    final e = await join.chooseExe(hlWon);
    expect(e!.launchOptions, hlDefaults);
    expect(e.title, hlWon);
    join.dispose();
  });
}
