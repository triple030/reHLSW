import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/classic/px2003_menu.dart';
import 'package:rehlsw/ui/servers/info_window_2003.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/sources_window.dart';
import 'package:rehlsw/ui/settings/settings_2003.dart';
import 'package:rehlsw/ui/widgets/menus.dart';

/// 2003 Original, the further windows against the old app (13 S97b to S97h).
const int light = 0x889180FF, dark = 0x282E22FF, window = 0x4C5844FF, list = 0x3E4637FF, white = 0xFFFFFFFF, frame = 0x000001FF;

bool _loaded = false;

Future<void> loadFaces() async {
  if (_loaded) {
    return;
  }
  _loaded = true;
  for (final (fam, file) in const <(String, String)>[
    ('Px Tahoma 13', 'px-tahoma-13.ttf'),
    ('Px Tahoma 11', 'px-tahoma-11.ttf'),
    ('Px Tahoma 10', 'px-tahoma-10.ttf'),
  ]) {
    final loader = FontLoader(fam)..addFont(Future<ByteData>.value(ByteData.sublistView(File('fonts/$file').readAsBytesSync())));
    await loader.load();
  }
}

Widget themed(Widget child, {Key? key}) => Directionality(
  textDirection: TextDirection.ltr,
  child: RehlswTheme(
    colors: classic2003Original,
    metrics: RehlswMetrics.design,
    child: Align(
      alignment: Alignment.topLeft,
      child: RepaintBoundary(key: key, child: child),
    ),
  ),
);

/// The pixels of the boundary [key] as RGBA values, row by row, and its width.
Future<(List<int>, int)> pixels(WidgetTester tester, GlobalKey key) async {
  late List<int> out;
  late int width;
  await tester.runAsync(() async {
    final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    final data = (await image.toByteData())!;
    width = image.width;
    out = <int>[for (var i = 0; i < data.lengthInBytes; i += 4) data.getUint32(i)];
  });
  return (out, width);
}

void main() {
  // the faces load once before any test: loaded inside a test, the engine's fonts change frame outlived that test's
  // tree and failed it ("an animation is still running"), whichever test came first in a random order
  setUpAll(loadFaces);

  testWidgets('S97b the button: 24 high, at least 80 wide, bevel, the default one inside a black line', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    await tester.pumpWidget(themed(const PxButton('Close', isDefault: true, onTap: _nothing), key: key));
    expect(tester.getSize(find.byType(PxButton)), const Size(80, 24));
    var (p, w) = await pixels(tester, key);
    int at(int x, int y) => p[y * w + x];
    expect(at(0, 0), frame);
    expect(at(79, 23), frame);
    expect(at(1, 1), light);
    expect(at(40, 1), light);
    expect(at(78, 22), dark);
    expect(at(3, 3), window);
    // the label: white pixels only between the rows 7 and 17 (baseline 16)
    final rows = <int>{for (var i = 0; i < p.length; i++) if (p[i] == white) i ~/ w};
    expect(rows, isNotEmpty);
    expect(rows.every((y) => y >= 6 && y <= 17), isTrue, reason: '$rows');

    await tester.pumpWidget(themed(const PxButton('Refresh', onTap: _nothing), key: key));
    (p, w) = await pixels(tester, key);
    expect(at(0, 0), light);
    expect(at(79, 23), dark);
    expect(at(79, 0), dark);
    expect(at(0, 23), dark);

    // a button that cannot act: no white, a dim label with the dark shadow
    await tester.pumpWidget(themed(const PxButton('Connect'), key: key));
    (p, w) = await pixels(tester, key);
    expect(p.contains(white), isFalse);
    expect(p.contains(0x75806FFF), isTrue);
    // a long label widens the button: 10 px each side
    await tester.pumpWidget(themed(const PxButton('Choose executable...', onTap: _nothing), key: key));
    expect(tester.getSize(find.byType(PxButton)).width, Px.measure('Choose executable...') + 20);
  });

  testWidgets('S97b the check box: 13 px sunken on the list colour, the white tick, the label 21 px in', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    await tester.pumpWidget(themed(PxCheck('Remember my choice', checked: true, onChanged: (_) {}), key: key));
    expect(tester.getSize(find.byType(PxCheck)).height, 16);
    final (p, w) = await pixels(tester, key);
    int at(int x, int y) => p[y * w + x];
    expect(at(0, 0), dark);
    expect(at(12, 12), light);
    expect(at(1, 1), list);
    // the tick: three steps down from 3, 5 and five up to 10, 3
    expect(at(3, 5), white);
    expect(at(5, 9), white);
    expect(at(10, 3), white);
    expect(at(2, 5), list);
    // nothing of the label before x 21
    for (var y = 0; y < 16; y++) {
      for (var x = 13; x < 21; x++) {
        expect(at(x, y), isNot(0xD8DED3FF));
      }
    }
  });

  testWidgets('S97b a read only field: 22 high, sunken, the text dim', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    await tester.pumpWidget(themed(const SizedBox(width: 120, height: 22, child: PxValue('q3dm17')), key: key));
    final (p, w) = await pixels(tester, key);
    int at(int x, int y) => p[y * w + x];
    expect(at(0, 0), dark);
    expect(at(119, 21), light);
    expect(at(2, 2), list);
    expect(p.contains(0xA0AA95FF), isTrue);
    expect(p.contains(white), isFalse);
  });

  testWidgets('S97b the small list: title row in the window colour between a light and a dark line, rows 17 apart', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    await tester.pumpWidget(
      themed(
        const SizedBox(
          width: 200,
          height: 100,
          child: PxList(
            headers: <String>['#', 'Player'],
            colX: <double>[0, 18],
            rows: <PxRow>[PxRow(<String>['1', 'Ben'], dimFirst: true), PxRow(<String>['2', 'Dana'], dimFirst: true)],
          ),
        ),
        key: key,
      ),
    );
    final (p, w) = await pixels(tester, key);
    int at(int x, int y) => p[y * w + x];
    expect(at(0, 0), dark);
    expect(at(100, 1), light);
    expect(at(100, 10), window);
    expect(at(100, 18), dark);
    expect(at(100, 19), list);
    // the first row's number is dim, its text between the rows 19 and 35
    final dims = <int>{for (var i = 0; i < p.length; i++) if (p[i] == 0xA0AA95FF) i ~/ w};
    expect(dims.every((y) => (y >= 19 && y < 36) || (y >= 36 && y < 53)), isTrue, reason: '$dims');
  });

  testWidgets('S97c Server info: fields, list and buttons at the old places', (tester) async {
    await loadFaces();
    tester.view.physicalSize = const Size(468, 543);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      themed(
        SizedBox(
          width: 468,
          height: 543,
          child: InfoBody2003(
            width: 468,
            height: 543,
            titleBar: 31,
            name: 'Frag Fest #1',
            game: 'Quake 3 Arena',
            address: '198.51.100.10:27960',
            map: 'q3dm17',
            players: '5 / 16',
            latency: '45',
            locked: false,
            pings: const <int>[45],
            lines: const <(String, String)>[('Limits', '15 min, 30 frags'), ('Friendly Fire', 'Unspecified')],
            playerRows: const <(String, String, String)>[('Ben', '31', '28')],
            playersHint: '',
            cvarsOpen: false,
            cvars: const <List<String>>[],
            cvarsHint: '',
            autoRetry: false,
            onAutoRetry: (_) {},
            onCvars: () {},
            onJoin: () {},
            onRefresh: () {},
            onClose: () {},
            nameRuns: (raw, {keepWhite = false}) => <(String, String?)>[(raw, null)],
          ),
        ),
      ),
    );
    Rect of(String k) => tester.getRect(find.byKey(ValueKey<String>(k))).shift(const Offset(0, 31));
    expect(of('info-field:Server'), const Rect.fromLTWH(88, 42, 352, 22));
    expect(of('info-field:Game').top, 70);
    expect(of('info-field:IP Address').top, 98);
    expect(of('info-field:Map').top, 126);
    expect(of('info-field:Players'), const Rect.fromLTWH(88, 154, 104, 22));
    expect(of('info-field:Latency'), const Rect.fromLTWH(266, 154, 72, 22));
    expect(of('table:info-players'), const Rect.fromLTRB(20, 306, 448, 496));
    expect(of('info:auto-retry').topLeft, const Offset(20, 508));
    expect(of('info:cvars').topLeft, const Offset(20, 538));
    expect(of('info:close'), const Rect.fromLTWH(360, 538, 80, 24));
    expect(of('info:refresh'), const Rect.fromLTWH(268, 538, 80, 24));
    expect(of('info:connect').right, 256);
  });

  test('S97c a detail value wraps by words, a further line has no label', () {
    final l = infoLines2003(const <(String, String)>[('Limits', 'a'), ('AddOns', '')], 340);
    expect(l, const <(String, String)>[('Limits', 'a'), ('AddOns', '')]);
  });

  testWidgets('S97d the list panel: sunken, the 17 px scroll bar inside the bevel only while the content is taller', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    Future<(List<int>, int)> shot(double content) async {
      await tester.pumpWidget(
        themed(
          SizedBox(width: 100, height: 120, child: PxPanel(contentHeight: (_) => content, builder: (context, pw) => const SizedBox())),
          key: key,
        ),
      );
      return pixels(tester, key);
    }

    var (p, w) = await shot(50);
    int at(int x, int y) => p[y * w + x];
    expect(at(0, 0), dark);
    expect(at(99, 119), light);
    expect(at(90, 60), list);
    (p, w) = await shot(500);
    // the bar: x 82 to 98, a raised button at each end, the thumb under the top one, the track below
    expect(at(82, 1), light);
    expect(at(98, 17), dark);
    expect(at(81, 60), list);
    expect(at(90, 19), light);
    expect(at(90, 100), 0x5A6A50FF);
    expect(at(98, 118), dark);
  });
  testWidgets('S97e a dialog: content inset 20, 40, 20, 16, buttons 20 px under it, the default button first', (tester) async {
    await loadFaces();
    tester.view.physicalSize = const Size(380, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      themed(
        SizedBox(
          width: 380,
          child: Dialog2003(
            title: 'Server password',
            hosted: true,
            onClose: () {},
            body: const Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                PxLines('This server needs a password:', key: ValueKey<String>('l1')),
                PxLines('Frag Fest #1', key: ValueKey<String>('l2'), size: 11),
              ],
            ),
            right: const <Widget>[
              PxButton('Cancel', key: ValueKey<String>('cancel'), onTap: _nothing),
              PxButton('Connect', key: ValueKey<String>('join'), isDefault: true, onTap: _nothing),
            ],
          ),
        ),
      ),
    );
    Rect of(String k) => tester.getRect(find.byKey(ValueKey<String>(k)));
    expect(of('l1'), const Rect.fromLTWH(20, 40, 340, 17));
    expect(of('l2'), const Rect.fromLTWH(20, 57, 340, 14));
    expect(of('cancel'), const Rect.fromLTWH(280, 91, 80, 24));
    expect(of('join').right, 272);
    expect(tester.getSize(find.byType(Dialog2003)).height, 131);
  });

  testWidgets('S97f Server sources: the old window, list from 88, note and buttons at the bottom', (tester) async {
    await loadFaces();
    tester.view.physicalSize = const Size(460, 380);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    String? toggled;
    await tester.pumpWidget(
      themed(
        Sources2003(
          game: 'Quake 3 Arena',
          rows: const <(String, bool, String, String, String)>[
            ('master.ioquake3.org', true, '18', '12', 'Master'),
            ('old-master.example.net', false, '', '', 'Off'),
          ],
          onToggle: (n, on) => toggled = '$n $on',
          note: '26 asked',
          onRefresh: () {},
          onClose: () {},
        ),
        key: key,
      ),
    );
    Rect of(String k) => tester.getRect(find.byKey(ValueKey<String>(k)));
    expect(tester.getSize(find.byType(Sources2003)), const Size(460, 380));
    expect(find.byKey(const ValueKey<String>('sources:service')), findsNothing);
    expect(of('sources:close'), const Rect.fromLTWH(360, 340, 80, 24));
    expect(of('sources:refresh').right, 352);
    expect(of('sources:note').top, 318);
    final (p, w) = await pixels(tester, key);
    int at(int x, int y) => p[y * w + x];
    // the list: sunken from 20, 64 to 440, 310; the dark line under its titles; the first check box at 28, 89
    expect(at(20, 64), dark);
    expect(at(439, 309), light);
    expect(at(100, 83), dark);
    expect(at(28, 89), dark);
    expect(at(40, 101), light);
    expect(at(31, 94), white);
    // the second row is off: an empty box
    expect(at(31, 114), list);
    await tester.tapAt(const Offset(100, 116));
    expect(toggled, 'old-master.example.net true');
  });

  testWidgets('S97g the menu: raised box, rows 20 high from 3, the etched line, the hot row on the list colour', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    await tester.pumpWidget(
      themed(
        Menu2003Box(
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Menu2003Row(entry: MenuEntry('Connect', onTap: () {}), hot: false, pressed: false, textX: 22),
                const Menu2003Separator(),
                Menu2003Row(entry: MenuEntry('Copy IP address', onTap: () {}, checked: true), hot: true, pressed: false, textX: 22),
              ],
            ),
          ),
        ),
        key: key,
      ),
    );
    final size = tester.getSize(find.byType(Menu2003Box));
    expect(size, Size(Px.measure('Copy IP address') + 44, 52));
    final (p, w) = await pixels(tester, key);
    int at(int x, int y) => p[y * w + x];
    expect(at(0, 0), light);
    expect(at(w - 1, 51), dark);
    expect(at(10, 25), dark);
    expect(at(10, 26), light);
    expect(at(3, 25), window);
    // the hot row: list colour from 3 px in, the gold mark at 9, 8 of the row
    expect(at(3, 29), list);
    expect(at(2, 29), window);
    expect(at(9, 37), 0xC4B550FF);
    // the first row at rest has no white, the hot one has
    expect(<int>[for (var y = 3; y < 23; y++) for (var x = 1; x < w - 1; x++) at(x, y)].contains(white), isFalse);
    expect(<int>[for (var y = 29; y < 49; y++) for (var x = 1; x < w - 1; x++) at(x, y)].contains(white), isTrue);
  });

  testWidgets('S97h a tab: 27 high, at least 73 wide, the chosen one from the top with gold text and open below', (tester) async {
    await loadFaces();
    final key = GlobalKey();
    Future<(List<int>, int)> shot(bool selected) async {
      await tester.pumpWidget(themed(Tab2003(label: 'Interface', selected: selected, onTap: () {}), key: key));
      return pixels(tester, key);
    }

    var (p, w) = await shot(true);
    int at(int x, int y) => p[y * w + x];
    expect(tester.getSize(find.byType(Tab2003)), const Size(73, 27));
    expect(Tab2003.widthOf('Supported Games'), Px.measure('Supported Games') + 14);
    expect(at(0, 0), light);
    expect(at(69, 0), light);
    expect(at(70, 0), 0);
    expect(at(71, 1), dark);
    expect(at(0, 26), light);
    expect(at(30, 26), 0);
    expect(at(72, 26), light);
    expect(p.contains(0xC4B550FF), isTrue);
    expect(p.contains(white), isFalse);
    (p, w) = await shot(false);
    expect(at(0, 0), 0);
    expect(at(0, 2), light);
    expect(at(70, 2), light);
    expect(at(30, 26), light);
    expect(p.contains(white), isTrue);
  });

  test('S97e dialog text wraps by words', () {
    expect(PxLines.wrap('one two', 10000, 13, 8), <String>['one two']);
    expect(PxLines.wrap('one\ntwo', 10000, 13, 8), <String>['one', 'two']);
    expect(PxLines.wrap('a b c', 10000, 13, 1), <String>['a b c']);
  });
}

void _nothing() {}
