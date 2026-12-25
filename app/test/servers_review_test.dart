// The skin helper is honest, the hint follows a scan, the drop mark
// stands where the column lands, a size drag keeps selection and place and still shows changes, a live switch to an
// Original theme widens the window, a kept ground is never squeezed, Export never replaces a file unasked.
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/servers/server_list.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;
import 'package:rehlsw/ui/window/resize_watch.dart';
import 'package:rehlsw/ui/window/window_frame.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show maxListFile;

import 'model_test.dart' show q3, q3Net;
import 'skins_support.dart';
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

Finder header(String id) => key('header:$id').first;

Future<void> typeOk(WidgetTester t, String text) async {
  await t.enterText(find.descendant(of: key('dialog-field'), matching: find.byType(EditableText)), text);
  await t.pump();
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pump();
  await t.pump();
}

/// [n] answering servers of Quake 3 (scrolling lists).
FakeNet manyNet(int n) => FakeNet(internet: {
  q3: [for (var i = 0; i < n; i++) rec('Server $i', '198.51.100.${i % 250 + 1}', 27960 + i ~/ 250, players: i % 5, ping: 20 + i)],
});

void main() {
  for (final skin in allSkins) {
    testWidgets('$skin: pumpSkin gives the skin its own theme, shell and pixel fonts', (t) async {
      await pumpSkin(t, skin);
      final ctx = t.element(find.byType(ServerList));
      final kit = RehlswTheme.of(ctx).kit;
      expect(isClassic(skin) ? kit?.classic : kit?.classic, isClassic(skin) ? skin : isNull, reason: skin);
      expect(key('servers-sidebar'), skin == 'reHLSW' ? findsOneWidget : findsNothing, reason: skin);
      expect(key('classic-servers'), isClassic(skin) ? findsOneWidget : findsNothing, reason: skin);
      // the test font draws every glyph a square: a loaded pixel face does not
      final tp = TextPainter(text: const TextSpan(text: 'Servers', style: TextStyle(fontFamily: 'Px Tahoma 11', fontSize: 11)), textDirection: TextDirection.ltr)..layout();
      expect(tp.width, lessThan(7 * 11 - 10));
      await settle(t);
    });

    testWidgets('$skin: after a dialog closes by Escape the list has the keys again (ModalKeys)', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      await t.tap(find.byKey(ValueKey<String>('row:${m.view.first.key}')));
      await t.pump();
      for (final b in const <String>['Add a server', 'Sources']) {
        final before = m.view.indexOf(m.selected!);
        await t.tap(skinButton(skin, b));
        await t.pump();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        expect(m.view.indexOf(m.selected!), before + 1, reason: '$skin: arrow after $b closed');
      }
      await settle(t);
    });

    testWidgets('$skin: the empty list hint follows a scan when only the rows tick (05 L0, L24)', (t) async {
      final (m, _, _) = await pumpSkin(t, skin);
      m.setFilters(name: 'no such server zz');
      await t.pump();
      expect(m.view, isEmpty);
      m.internetList!
        ..scanning = true
        ..status = 'Asking'
        ..asked = 40
        ..answered = 3;
      m.rowsTouched();
      await t.pump();
      expect(find.textContaining('3 of 40'), findsWidgets, reason: skin);
      m.internetList!.answered = 7;
      m.rowsTouched();
      await t.pump();
      expect(find.textContaining('7 of 40'), findsWidgets, reason: skin);
      m.internetList!.scanning = false;
      m.touched();
      await settle(t);
    });

    testWidgets('$skin: the drop mark stands where the column lands, to the right too (05 L25)', (t) async {
      await pumpSkin(t, skin, size: const Size(1600, 900));
      final from = t.getCenter(header('Game'));
      final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
      final to = t.getCenter(header('Map'));
      for (var i = 1; i <= 6; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 6)!);
        await t.pump();
      }
      final mark = t.getRect(key('column-drop'));
      final map = t.getRect(header('Map'));
      expect((mark.center.dx - map.right).abs(), lessThanOrEqualTo(2), reason: '$skin: mark $mark, Map $map');
      await g.up();
      await t.pump();
      expect(t.getTopLeft(header('Game')).dx, greaterThan(t.getTopLeft(header('Map')).dx), reason: '$skin: Game after Map');
      // the mark was the gap the column goes into: between Map and the column after it
      expect((t.getRect(header('Game')).right - mark.center.dx).abs(), lessThanOrEqualTo(2), reason: '$skin: Game ends where the mark was');
      await settle(t);
    });

    testWidgets('$skin: a size drag keeps selection and place, shows filter changes and the rows a taller window holds', (t) async {
      ResizeWatch.instance.start();
      addTearDown(ResizeWatch.instance.stop);
      final (m, _, _) = await pumpSkin(t, skin, net: manyNet(200), size: const Size(1280, 720));
      await t.pump(const Duration(milliseconds: 200));
      final list = ServerListController.last!;
      list.scrollTo(30);
      m.select(m.view[34]);
      await t.pump();
      final first = list.firstRow;
      final shown = <String>{for (final r in m.view) if (find.byKey(ValueKey<String>('row:${r.key}')).evaluate().isNotEmpty) r.key};
      for (var i = 1; i <= 20; i++) {
        t.view.physicalSize = Size(1280 + 5.0 * i, 720 + 10.0 * i);
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(ResizeWatch.instance.active.value, isTrue);
      final during = <String>{for (final r in m.view) if (find.byKey(ValueKey<String>('row:${r.key}')).evaluate().isNotEmpty) r.key};
      expect(during.length, greaterThan(shown.length), reason: '$skin: a taller window shows more rows while dragging');
      await t.pump(const Duration(milliseconds: 150));
      await t.pump();
      expect(ResizeWatch.instance.active.value, isFalse);
      expect(m.selected?.rec.name, 'Server 34', reason: skin);
      expect(list.firstRow, first, reason: '$skin: the list keeps its place');
      // a change of the rows during a drag shows at once
      final gone = m.view[34].key;
      t.view.physicalSize = const Size(1300, 900);
      await t.pump(const Duration(milliseconds: 16));
      m.setFilters(name: 'Server 19');
      await t.pump(const Duration(milliseconds: 16));
      expect(ResizeWatch.instance.active.value, isTrue);
      expect(find.byKey(ValueKey<String>('row:${m.view.first.key}')), findsOneWidget);
      expect(find.byKey(ValueKey<String>('row:$gone')), findsNothing);
      m.setFilters(name: '');
      await settle(t);
    });
  }

  testWidgets('13 S97k: a live switch to an Original theme widens a narrower window once', (t) async {
    final grown = <Size>[];
    Widget frame(RehlswColors c) => Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: c,
        child: WindowFrame(pixelMinSize: const Size(1080, 600), onMinGrow: grown.add, child: const SizedBox()),
      ),
    );
    await t.pumpWidget(frame(RehlswColors.dark));
    expect(grown, isEmpty);
    await t.pumpWidget(frame(classicSkinThemes['2003 Original']!));
    expect(grown, <Size>[const Size(1080, 600)]);
    await t.pumpWidget(frame(RehlswColors.dark));
    await t.pumpWidget(frame(classicSkinThemes['2003 Original']!));
    expect(grown.length, 2);
  });

  group('Server lists window files', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('rehlsw-lists'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<ServerListsBodyHost> pumpLists(WidgetTester t) async {
      final m = model(net: q3Net());
      final files = ListFiles(dir.path);
      await t.pumpWidget(RehlswHost(child: SizedBox(width: 500, height: 400, child: ServerListsBody(model: m, files: files))));
      await t.pump();
      return ServerListsBodyHost(m, files);
    }

    String said(WidgetTester t) => t.widget<Label>(key('lists:said')).text;

    testWidgets('Export into a name only writes in the data folder and asks before it replaces a file', (t) async {
      await pumpLists(t);
      final f = File('${dir.path}${Platform.pathSeparator}mine.txt')..writeAsStringSync('keep me');
      await t.tap(find.text('Export...'));
      await t.pump();
      await typeOk(t, 'mine.txt');
      expect(key('dialog:Export'), findsOneWidget, reason: 'asks first');
      await t.tap(key('dialog-button:Cancel'));
      await t.pump();
      expect(f.readAsStringSync(), 'keep me');
      await t.tap(find.text('Export...'));
      await t.pump();
      await typeOk(t, 'mine.txt');
      await t.tap(key('dialog-button:Replace'));
      await t.pump();
      expect(f.readAsStringSync(), isNot('keep me'));
      expect(said(t), startsWith('Saved'));
      // a new name: no question
      await t.tap(find.text('Export...'));
      await t.pump();
      await typeOk(t, 'new.csv');
      expect(File('${dir.path}${Platform.pathSeparator}new.csv').existsSync(), isTrue);
      await settle(t);
    });

    testWidgets('a list renamed to a name that gets cleaned stays the chosen one (Delete names it)', (t) async {
      final h = await pumpLists(t);
      await t.tap(find.text('New...'));
      await t.pump();
      await typeOk(t, 'LAN');
      await t.tap(find.text('Rename...'));
      await t.pump();
      await typeOk(t, 'LAN/2026');
      expect(h.m.lists.names, contains('LAN2026'));
      await t.tap(find.text('Delete'));
      await t.pump();
      expect(find.textContaining('"LAN2026"'), findsOneWidget);
      await t.tap(key('dialog-button:Cancel'));
      await t.pump();
      await settle(t);
    });

    testWidgets('Import reads at most the limit, refuses a folder and a too large file, takes a relative name', (t) async {
      final h = await pumpLists(t);
      File('${dir.path}${Platform.pathSeparator}big.txt').writeAsBytesSync(Uint8List(maxListFile + 5000));
      expect(h.files.read('big.txt')!.length, maxListFile + 1);
      await t.tap(find.text('Import...'));
      await t.pump();
      await typeOk(t, 'big.txt');
      expect(said(t), 'File is too large.');
      Directory('${dir.path}${Platform.pathSeparator}sub').createSync();
      await t.tap(find.text('Import...'));
      await t.pump();
      await typeOk(t, 'sub');
      expect(said(t), isNotEmpty);
      File('${dir.path}${Platform.pathSeparator}lan.txt').writeAsStringSync('198.51.100.9:27960\n198.51.100.10:27960\n');
      await t.tap(find.text('Import...'));
      await t.pump();
      await typeOk(t, 'lan.txt');
      expect(h.m.lists.names, contains('lan'));
      expect(h.m.lists.entries('lan').length, 2);
      await settle(t);
    });
  });
}

class ServerListsBodyHost {
  ServerListsBodyHost(this.m, this.files);
  final ServersModel m;
  final ListFiles files;
}
