import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart' show AppJoinUi;
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/field.dart' show SkinField;
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_test.dart' show entry, entry2, q3;
import 'support.dart';

const ut = JoinEntry(id: 'ut', title: 'Unreal Tournament', exe: r'C:\Games\UT\System\UnrealTournament.exe', gameKey: 'ut99');
final duel = rec('Duel', '198.51.100.7', 27960);

Future<(FakeLauncher, FakeSystem, MemStore)> open(WidgetTester t, {List<JoinEntry> entries = const [entry], Stream<String>? links}) async {
  final net = FakeNet(internet: {q3: [duel]}, answers: {'198.51.100.7:27960': duel});
  final m = model(net: net);
  m.chooseGame(q3);
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  final l = FakeLauncher(), s = FakeSystem(), st = MemStore();
  await pumpApp(t, m, launcher: l, system: s, store: st, entries: entries, links: links);
  return (l, s, st);
}

Finder inList(String name) => find.descendant(of: find.byType(ServerList), matching: find.text(name));

Future<void> menu(WidgetTester t, String name) async {
  await t.tap(inList(name), buttons: kSecondaryButton);
  await t.pumpAndSettle();
}

Future<void> end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

String ownStatus(WidgetTester t) => t.widget<Text>(find.descendant(of: find.byKey(const ValueKey<String>('own-status')), matching: find.byType(Text)).first).data!;

void main() {
  testWidgets('row menu: Forget saved password removes it (J17)', (t) async {
    final (_, _, store) = await open(t);
    await menu(t, 'Duel');
    expect(find.text('Forget saved password'), findsNothing);
    await t.tapAt(const Offset(60, 40)); // inside the frame: the shadow margin is not the window's
    await t.pumpAndSettle();
    store.data[joinPasswordKey('198.51.100.7', 27960)] = 'secret';
    await menu(t, 'Duel');
    await t.tap(find.text('Forget saved password'));
    await t.pumpAndSettle();
    expect(store.data, isEmpty);
    await end(t);
  });

  testWidgets('Connect using other client: fitting entries, AVAILABLE GAMES, the pick starts (J14)', (t) async {
    final (launcher, _, _) = await open(t, entries: const [entry, entry2, ut]);
    await menu(t, 'Duel');
    await t.tap(find.text('Connect using other client...'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('choose:heading')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('choose:ut')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const ValueKey<String>('join-button:Start')));
    await t.pump();
    await t.pump();
    expect(launcher.started.single.file, ut.exe);
    expect(launcher.started.single.args.join(' '), contains('198.51.100.7:27960'));
    await end(t);
  });

  testWidgets('Choose executable...: a checked program file starts; anything else is refused', (t) async {
    final dir = Directory.systemTemp.createTempSync('rehlsw_exe');
    addTearDown(() => dir.deleteSync(recursive: true));
    final exe = File('${dir.path}${Platform.pathSeparator}myquake.exe')..writeAsStringSync('MZ');
    final txt = File('${dir.path}${Platform.pathSeparator}notes.txt')..writeAsStringSync('x');
    final (launcher, system, _) = await open(t, entries: const [entry, entry2]);
    system.picked = txt.path;
    await t.tap(inList('Duel'));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('join-button:Choose executable...')));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Choose a version')), findsOneWidget);
    expect(launcher.started, isEmpty);
    system.picked = exe.path;
    await t.tap(find.byKey(const ValueKey<String>('join-button:Choose executable...')));
    await t.pump();
    await t.pump();
    expect(launcher.started.single.file, exe.path);
    await end(t);
  });

  testWidgets('a started game is followed by its job: the window shows it while it runs (J12)', (t) async {
    final (launcher, system, _) = await open(t);
    await t.tap(inList('Duel'));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('button:connect')));
    await t.pump();
    await t.pump();
    expect(launcher.started.length, 1);
    expect(ownStatus(t), 'Playing Quake 3 Arena on 198.51.100.7:27960');
    await t.pump(const Duration(seconds: 2));
    expect(ownStatus(t), startsWith('Playing'));
    system.job.active = 0;
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.byKey(const ValueKey<String>('own-status')), findsNothing);
    expect(system.job.closed, isTrue);
    await end(t);
  });

  testWidgets('a rehlsw:// join link asks first (Join, Show server, Cancel), then joins (J11)', (t) async {
    final links = StreamController<String>();
    final (launcher, _, _) = await open(t, links: links.stream);
    links.add('rehlsw://join/198.51.100.7:27960?game=quake3');
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Connect to this server?')), findsOneWidget);
    expect(launcher.started, isEmpty);
    await t.tap(find.byKey(const ValueKey<String>('join-button:Connect')));
    await t.pump();
    await t.pump();
    await t.pump();
    expect(launcher.started.length, 1);
    // a bad link does nothing but say so
    links.add('rehlsw://join/0.0.0.0:1');
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('join-dialog:Connect to this server?')), findsNothing);
    await end(t);
    unawaited(links.close());
  });

  testWidgets('a 32 px game icon place without a 32 px picture: the 16 px picture at 16 px, smooth filtering (owner 2026-12-01)', (t) async {
    GameIcon.dir = '../assets/icons/games';
    await t.pumpWidget(const RehlswHost(child: GameIcon('quake3', size: 32)));
    final img = t.widget<Image>(find.byType(Image));
    expect((img.width, img.height, img.filterQuality, img.fit, img.isAntiAlias), (16.0, 16.0, FilterQuality.low, BoxFit.contain, true));
  });

  testWidgets('row menu: Copy server link puts rehlsw://join/... on clipboard', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(t);
    await menu(t, 'Duel');
    await t.tap(find.byKey(const ValueKey<String>('row-menu:copy-link')));
    await t.pumpAndSettle();
    expect(copied, 'rehlsw://join/198.51.100.7:27960?game=quake3');
    await end(t);
  });

  testWidgets('password dialog disposes its TextEditingController on connect and cancel', (t) async {
    await open(t);
    final ui = AppJoinUi(() => t.element(find.byType(ServerList).first), iconOf: (_) => 'quake3');
    const row = JoinRow(host: '198.51.100.7', port: 27960, game: q3, title: 'Duel', locked: true);

    final connectReply = ui.password(row, saveTicked: false);
    await t.pumpAndSettle();
    final connectController = t.widget<SkinField>(find.byKey(const ValueKey<String>('join-password'))).controller;
    connectController.text = 's3cr3t';
    await t.tap(find.byKey(const ValueKey<String>('join-button:Connect')));
    final got = await connectReply;
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect((got?.password, got?.save), ('s3cr3t', false));
    expect(() => connectController.addListener(() {}), throwsFlutterError);

    final cancelReply = ui.password(row, saveTicked: true);
    await t.pumpAndSettle();
    final cancelController = t.widget<SkinField>(find.byKey(const ValueKey<String>('join-password'))).controller;
    await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
    expect(await cancelReply, isNull);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(() => cancelController.addListener(() {}), throwsFlutterError);
    await end(t);
  });
}
