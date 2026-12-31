import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

const q3 = 'Quake 3 Arena';
const entry = JoinEntry(id: 'q3a', title: 'Quake 3 Arena', exe: r'C:\Games\Quake3\quake3.exe', gameKey: 'quake3');
const entry2 = JoinEntry(id: 'ioq3', title: 'ioquake3', exe: r'C:\Games\ioq3\ioquake3.x86_64.exe', gameKey: 'quake3');

Future<ServersModel> listed(WidgetTester t, FakeNet net, {FakeLauncher? launcher, MemStore? store, List<JoinEntry> entries = const [entry]}) async {
  final m = model(net: net);
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  await pumpApp(t, m, launcher: launcher, store: store, entries: entries);
  return m;
}

Finder inList(String name) => find.descendant(of: find.byType(ServerList), matching: find.text(name));

Future<void> connect(WidgetTester t, String name) async {
  await t.tap(inList(name));
  await t.pump();
  await t.tap(find.byKey(const ValueKey<String>('button:connect')));
  await t.pump();
  await t.pump();
}

String startedExe(LaunchSpec spec) =>
    !Platform.isWindows && spec.file == 'wine' && spec.args.isNotEmpty ? spec.args.first : spec.file;

void main() {
  testWidgets('locked server: the password dialog, Save password keeps it, the game starts with it, History records (J16, J17)', (t) async {
    final locked = rec('Clan Base CTF', '198.51.100.5', 27960, password: true);
    final net = FakeNet(internet: {q3: [locked]}, answers: {'198.51.100.5:27960': locked});
    final launcher = FakeLauncher();
    final store = MemStore();
    final m = await listed(t, net, launcher: launcher, store: store);
    await connect(t, 'Clan Base CTF');
    expect(find.byKey(const ValueKey<String>('join-dialog:Server password')), findsOneWidget);
    expect(find.text('This server needs a password:'), findsOneWidget);
    await t.enterText(find.descendant(of: find.byKey(const ValueKey<String>('join-password')), matching: find.byType(EditableText)), 'fr4gn1ght');
    await t.tap(find.byKey(const ValueKey<String>('join-save')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('join-button:Connect')));
    await t.pump();
    await t.pump();
    expect(startedExe(launcher.started.single), entry.exe);
    expect(launcher.started.single.args, containsAllInOrder(['+set', 'password', 'fr4gn1ght']));
    expect(launcher.started.single.args.join(' '), contains('198.51.100.5:27960'));
    expect(store.data[joinPasswordKey('198.51.100.5', 27960)], 'fr4gn1ght');
    expect(m.history.all.single.host, '198.51.100.5');
    expect(m.note, startsWith('Started Quake 3 Arena'));
    // the next join uses the saved password without the dialog
    await t.pump(const Duration(seconds: 2));
    // (test pointer events carry no time stamps: a second tap on the row would count as a double click)
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Server password')), findsNothing);
    expect(launcher.started.length, 2);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('full server, Auto-retry ticked: waits without asking, joins when a slot is free (S12)', (t) async {
    final full = rec('Midnight Duel', '198.51.100.6', 27960, players: 16, max: 16);
    final net = FakeNet(internet: {q3: [full]}, answers: {'198.51.100.6:27960': full});
    final launcher = FakeLauncher();
    final m = await listed(t, net, launcher: launcher);
    await connect(t, 'Midnight Duel');
    expect(find.byKey(const ValueKey<String>('join-dialog:Server is full')), findsNothing);
    expect(m.note, 'Server is full - joining when a slot is free');
    expect(launcher.started, isEmpty);
    await t.pump(const Duration(seconds: 3));
    expect(launcher.started, isEmpty);
    net.answers['198.51.100.6:27960'] = rec('Midnight Duel', '198.51.100.6', 27960, players: 15, max: 16);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(launcher.started.length, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('full server, Auto-retry unticked: the "Server is full" question (J16)', (t) async {
    final full = rec('Midnight Duel', '198.51.100.6', 27960, players: 16, max: 16);
    final net = FakeNet(internet: {q3: [full]}, answers: {'198.51.100.6:27960': full});
    final launcher = FakeLauncher();
    await listed(t, net, launcher: launcher);
    // Auto-retry is a check entry of the Connect menu (05 L0)
    await t.tap(find.byKey(const ValueKey<String>('button:connect')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Auto-retry'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('retry-badge')), findsNothing);
    await connect(t, 'Midnight Duel');
    expect(find.byKey(const ValueKey<String>('join-dialog:Server is full')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Join anyway')));
    await t.pump();
    await t.pump();
    expect(launcher.started.length, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('two installs: Choose a version, Remember my choice keeps the pick (J13, J14)', (t) async {
    final s = rec('Duel', '198.51.100.7', 27960);
    final net = FakeNet(internet: {q3: [s]}, answers: {'198.51.100.7:27960': s});
    final launcher = FakeLauncher();
    final m = await listed(t, net, launcher: launcher, entries: const [entry, entry2]);
    // double click joins too
    await t.tap(inList('Duel'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(inList('Duel'));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);
    expect(find.text('Which Quake 3 Arena should start?'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('choose:ioq3')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const ValueKey<String>('choose:remember')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
    await t.pump();
    await t.pump();
    expect(startedExe(launcher.started.single), entry2.exe);
    expect(m.settings.get('join.pick.$q3'), 'ioq3');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('no install of the game: Game required, nothing starts (J13)', (t) async {
    final s = rec('Duel', '198.51.100.7', 27960);
    final net = FakeNet(internet: {q3: [s]}, answers: {'198.51.100.7:27960': s});
    final launcher = FakeLauncher();
    final m = await listed(t, net, launcher: launcher, entries: const []);
    await connect(t, 'Duel');
    expect(launcher.started, isEmpty);
    expect(find.byKey(const ValueKey<String>('join-dialog:Game required')), findsOneWidget);
    expect(m.note, isEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  test('RedM join URL scheme is allowlisted in IoProcessLauncher.schemes', () async {
    expect(IoProcessLauncher.schemes, contains('redm'));
    expect(IoProcessLauncher.schemes, contains('fivem'));
    final launched = <(String, List<String>)>[];
    final launcher = IoProcessLauncher(
      isLinux: true,
      isWindows: false,
      startProcess: (exe, args, {workingDirectory, environment, includeParentEnvironment = true, runInShell = false, mode = ProcessStartMode.normal}) async {
        launched.add((exe, args));
        throw const ProcessException('xdg-open', <String>[], 'stub', 2);
      },
    );
    final err = await launcher.open('redm://connect/198.51.100.10:30120');
    // Must pass scheme allowlist validation (never "Not a known link").
    expect(err, isNot(contains('Not a known link')));
    expect(launched, hasLength(1));
    expect(launched.single.$1, endsWith('xdg-open'));
    expect(launched.single.$2, <String>['redm://connect/198.51.100.10:30120']);
  });

  testWidgets('Auto-retry pauses polling while Minimize (no traffic) is active and resumes on restore', (t) async {
    final full = rec('Midnight Duel', '198.51.100.6', 27960, players: 16, max: 16);
    final net = FakeNet(internet: {q3: [full]}, answers: {'198.51.100.6:27960': full});
    final launcher = FakeLauncher();
    final m = await listed(t, net, launcher: launcher);
    await connect(t, 'Midnight Duel');
    expect(m.note, 'Server is full - joining when a slot is free');
    final probedBeforePause = net.probed.length;

    m.setMinimizedNoTraffic(true);
    net.answers['198.51.100.6:27960'] = rec('Midnight Duel', '198.51.100.6', 27960, players: 15, max: 16);
    await t.pump(const Duration(seconds: 6));
    expect(net.probed.length, probedBeforePause, reason: 'No auto-retry traffic while minimized no-traffic');
    expect(launcher.started, isEmpty);

    m.setMinimizedNoTraffic(false);
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    await t.pump();
    expect(launcher.started, hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  test('exeOk enforces POSIX execute bit on Linux and accepts .exe and executable binaries', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_exeok_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final txt = File('${tmp.path}${Platform.pathSeparator}notes.txt')..writeAsStringSync('hello');
    final exe = File('${tmp.path}${Platform.pathSeparator}hl.exe')..writeAsStringSync('MZ');
    final bin = File('${tmp.path}${Platform.pathSeparator}ioquake3')..writeAsBytesSync(const <int>[0x7F, 0x45, 0x4C, 0x46]);
    final plain = File('${tmp.path}${Platform.pathSeparator}launcher')..writeAsStringSync('plain');

    expect(exeOk(txt.path, windows: true), isFalse);
    expect(exeOk(exe.path, windows: true), isTrue);
    expect(exeOk(bin.path, windows: true), isFalse);

    expect(exeOk(exe.path, windows: false), isTrue);
    expect(exeOk(txt.path, windows: false), isFalse);
    expect(exeOk(plain.path, windows: false, isExecutable: (_) => false), isFalse);
    expect(exeOk(plain.path, windows: false, isExecutable: (_) => true), isTrue);

    if (Platform.isWindows) {
      expect(exeOk(bin.path, windows: false), isTrue);
    } else {
      Process.runSync('chmod', <String>['0644', bin.path, plain.path]);
      expect(exeOk(bin.path, windows: false), isFalse, reason: 'mode 0644 ELF without +x must be rejected on POSIX');
      expect(exeOk(plain.path, windows: false), isFalse);
      Process.runSync('chmod', <String>['+x', bin.path, plain.path]);
      expect(exeOk(bin.path, windows: false), isTrue);
      expect(exeOk(plain.path, windows: false), isTrue);
    }
  });
}
