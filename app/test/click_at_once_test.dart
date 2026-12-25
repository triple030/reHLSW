// Design rules "A click acts at once": pressed state, selection and action in the frame of the
// click, no wait for a possible double click; a selection reads no files and no registry.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'fixtures/owner_library.dart';
import 'join2_test.dart' show open, menu, ut;
import 'join_test.dart' show entry, entry2;
import 'model_test.dart' show q3Net;
import 'support.dart';

Finder key(String k) => find.byKey(ValueKey<String>(k));

/// Counts every call into the file system of the library.
class CountingFs implements LibFs {
  final MemLibFs fs = MemLibFs();
  int calls = 0;

  @override
  bool exists(String path) => ++calls > 0 && fs.exists(path);
  @override
  bool dirExists(String path) => ++calls > 0 && fs.dirExists(path);
  @override
  int? size(String path) => ++calls > 0 ? fs.size(path) : null;
  @override
  Uint8List? read(String path, {required int max}) => ++calls > 0 ? fs.read(path, max: max) : null;
  @override
  Uint8List? head(String path, int max) => ++calls > 0 ? fs.head(path, max) : null;
  @override
  List<String> files(String dir) => ++calls > 0 ? fs.files(dir) : const [];
  @override
  List<String> dirs(String dir) => ++calls > 0 ? fs.dirs(dir) : const [];
  @override
  void writeAtomic(String path, List<int> bytes) {
    calls++;
    fs.writeAtomic(path, bytes);
  }

  @override
  void mkdirs(String path) {
    calls++;
    fs.mkdirs(path);
  }

  @override
  void deleteTree(String path) {
    calls++;
    fs.deleteTree(path);
  }

  @override
  void delete(String path) {
    calls++;
    fs.delete(path);
  }

  @override
  void move(String from, String to) {
    calls++;
    fs.move(from, to);
  }

  @override
  LibFsWriter openWrite(String path) => ++calls > 0 ? fs.openWrite(path) : fs.openWrite(path);
  @override
  LibFsReader? openRead(String path) => ++calls > 0 ? fs.openRead(path) : null;
  @override
  String realPath(String path) => ++calls > 0 ? fs.realPath(path) : path;
  @override
  void markDownloaded(String path, {String? hostUrl}) {
    calls++;
    fs.markDownloaded(path, hostUrl: hostUrl);
  }
}

class CountingRegistry implements RegistryReader {
  int calls = 0;
  @override
  String? value(String key, String name, {bool view64 = true}) {
    calls++;
    return null;
  }

  @override
  List<String> subKeys(String key, {bool view64 = true, int max = 500}) {
    calls++;
    return const [];
  }
}

/// The row of [title] in Choose a version shows the selection colour.
bool selected(WidgetTester t, String title) {
  final label = find.text(title);
  final c = RehlswTheme.of(t.element(label));
  return find
      .ancestor(
        of: label,
        matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color == c.selection),
      )
      .evaluate()
      .isNotEmpty;
}

void main() {
  testWidgets('Interactive with a double click: pressed and the click action in the frame of the click', (t) async {
    var taps = 0, doubles = 0;
    var state = Pointer.rest;
    await t.pumpWidget(
      RehlswHost(
        child: Interactive(
          onTap: () => taps++,
          onDoubleTap: () => doubles++,
          builder: (_, s) {
            state = s;
            return const SizedBox(width: 100, height: 20);
          },
        ),
      ),
    );
    final at = t.getCenter(find.byType(Interactive));
    final g = await t.startGesture(at, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(state, Pointer.pressed, reason: 'pressed shows at once');
    await g.up();
    await t.pump();
    expect(taps, 1, reason: 'the click acts without waiting for a second one');
    expect(doubles, 0);
    // a second click within 500 ms is the double click; the first has already acted
    await t.pump(const Duration(milliseconds: 200));
    await t.tapAt(at, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect((taps, doubles), (1, 1));
    // a third click starts over
    await t.tapAt(at, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect((taps, doubles), (2, 1));
    // later than 500 ms: two single clicks
    await t.pump(const Duration(milliseconds: 600));
    await t.tapAt(at, kind: PointerDeviceKind.mouse);
    await t.pump();
    expect((taps, doubles), (3, 1));
    await g.removePointer();
  });

  testWidgets('Choose a version: a click selects in the same frame, Start takes it (07 J14)', (t) async {
    final (launcher, _, _) = await open(t, entries: const [entry, entry2, ut]);
    await menu(t, 'Duel');
    await t.tap(find.text('Connect using other client...'));
    await t.pumpAndSettle();
    expect(selected(t, 'Unreal Tournament'), isFalse);
    await t.tap(key('choose:ut'), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(selected(t, 'Unreal Tournament'), isTrue, reason: 'no wait for a double click');
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(key('join-button:Start'));
    await t.pump();
    await t.pump();
    expect(launcher.started.single.file, ut.exe);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('Choose a version: a double click starts the row', (t) async {
    final (launcher, _, _) = await open(t, entries: const [entry, entry2, ut]);
    await menu(t, 'Duel');
    await t.tap(find.text('Connect using other client...'));
    await t.pumpAndSettle();
    await t.tap(key('choose:ut'), kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(key('choose:ut'), kind: PointerDeviceKind.mouse);
    await t.pump();
    await t.pump();
    expect(key('join-dialog:Choose a version'), findsNothing);
    expect(launcher.started.single.file, ut.exe);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('Choose a version on a library like the owner\'s: selecting reads no file and no registry', (t) async {
    final fs = CountingFs(), reg = CountingRegistry();
    final lib = AppLibrary(catalog, Library(fs, '/user')..entries.addAll(ownerEntries()), fs: fs, registry: reg);
    final m = model(net: q3Net());
    m.togglePin('Half-Life (WON)');
    m.chooseGame('Half-Life (WON)');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    t.view.physicalSize = const Size(1200, 744);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RehlswApp(ui: UiSettings(m.settings), model: m, launcher: FakeLauncher(), store: MemStore(), system: FakeSystem(), library: lib));
    await t.pump();
    await t.tap(key('game:Half-Life (WON)'), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(key('game-menu:Launch'));
    await t.pumpAndSettle();
    expect(key('join-dialog:Choose a version'), findsOneWidget);
    expect(selected(t, 'Counter-Strike 1.5'), isTrue);
    final before = (fs.calls, reg.calls);
    for (final title in const ['Half-Life', 'Counter-Strike 1.5', 'Half-Life']) {
      await t.tap(find.text(title), kind: PointerDeviceKind.mouse);
      await t.pump();
      expect(selected(t, title), isTrue, reason: '$title selected in the frame of the click');
      await t.pump(const Duration(milliseconds: 600));
    }
    expect((fs.calls, reg.calls), before, reason: 'a selection is drawing only');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  test('no double tap recognizer beside a tap in the app (it holds every click back 300 ms)', () {
    // window title bars: drag and double click, no click action
    const allowed = <String>{'window_frame.dart'};
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      if (allowed.contains(f.uri.pathSegments.last)) {
        continue;
      }
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains('DoubleTapGestureRecognizer')) {
          bad.add('${f.path}:${i + 1}');
        }
        if (!lines[i].contains('onDoubleTap:')) {
          continue;
        }
        // the widget this argument belongs to: the nearest one opened above it
        var owner = '';
        for (var j = i; j >= 0 && owner.isEmpty; j--) {
          owner = RegExp(r'\b(Interactive|GestureDetector|InkWell|RawGestureDetector)\(').firstMatch(lines[j])?.group(1) ?? '';
        }
        if (owner != 'Interactive') {
          bad.add('${f.path}:${i + 1} ($owner)');
        }
      }
    }
    expect(bad, isEmpty);
  });
}
