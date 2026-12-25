// 13 S52m: a dialog window closed by the system (Alt+F4, the taskbar) is its Escape, and its opener never waits for a
// window that is gone. 13 S52n: a dialog window keeps its size. 13 S56e: Enter presses a dialog's default button
// while no control has the focus. 13 S45c: the taskbar name of Server info is in the language in use.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart' show JobState;
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/classic/old_parts.dart' show OldButton, oldLook;
import 'package:rehlsw/ui/games/dialog_frame.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart' show showProgress, showUninstall;
import 'package:rehlsw/ui/games/games_window.dart';
import 'package:rehlsw/ui/servers/info_window.dart' show infoWindowTitle;
import 'package:rehlsw/ui/servers/servers_window.dart' show ServersWindow;
import 'package:rehlsw/ui/widgets/controls.dart' show DialogEscapes;
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw/ui/window/dialog_window.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/window_views.dart';

import 'library_test.dart' show library;
import 'servers_menus_test.dart' show menuRows;
import 'skins_support.dart';
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey<String>(k));

/// A further window of the engine as the runner makes it: its own view id, drawn into nothing.
class _View extends TestFlutterView {
  _View(ui.FlutterView view, this.id)
    : super(view: view, platformDispatcher: view.platformDispatcher as TestPlatformDispatcher, display: view.display as TestDisplay);

  final int id;

  @override
  int get viewId => id;

  @override
  void render(ui.Scene scene, {Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) {}
}

/// The runner in a test: `openWindow` makes a view (ids from 201), a view's `close` takes it away; every call kept with
/// its arguments.
class _Runner {
  _Runner(this.t);

  final WidgetTester t;
  final List<MethodCall> main = <MethodCall>[];
  final Map<int, List<MethodCall>> calls = <int, List<MethodCall>>{};
  final ValueNotifier<List<(_View, String)>> views = ValueNotifier<List<(_View, String)>>(<(_View, String)>[]);
  int _next = 201;

  void start() {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
      main.add(call);
      if (call.method != 'openWindow') {
        return null;
      }
      final id = _next++;
      final kind = (call.arguments as Map)['kind'] as String;
      _listen(id);
      views.value = <(_View, String)>[...views.value, (_View(t.view, id), kind)];
      return id;
    });
    addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
  }

  void _listen(int id) {
    final m = t.binding.defaultBinaryMessenger;
    final channel = MethodChannel('rehlsw/window/$id');
    m.setMockMethodCallHandler(channel, (call) async {
      (calls[id] ??= <MethodCall>[]).add(call);
      if (call.method == 'close') {
        drop(id);
      }
      return null;
    });
    addTearDown(() => m.setMockMethodCallHandler(channel, null));
  }

  /// The window of view [id] goes without asking the app (the runner before 13 S52m, the program's end).
  void drop(int id) => views.value = <(_View, String)>[
    for (final v in views.value)
      if (v.$1.id != id) v,
  ];

  /// Alt+F4 on the window of view [id] while the app answers it: the runner tells the app.
  Future<void> altF4(int id) => t.binding.defaultBinaryMessenger.handlePlatformMessage(
    'rehlsw/window/$id',
    const StandardMethodCodec().encodeMethodCall(const MethodCall('closeAsked', true)),
    (_) {},
  );

  Map<int, String> get open => <int, String>{for (final (v, k) in views.value) v.id: k};

  List<String> methods(int id) => <String>[for (final c in calls[id] ?? const <MethodCall>[]) c.method];
}

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// The Games window in the main view (the opener) and the further windows the runner made beside it.
Future<_Runner> _pump(WidgetTester t) async {
  await t.runAsync(loadFonts);
  t.view.physicalSize = const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  dialogWindows = true;
  NativeWindow.debugEngineId = 1;
  addTearDown(() {
    dialogWindows = false;
    NativeWindow.debugEngineId = null;
  });
  final r = _Runner(t)..start();
  final m = model();
  final settings = UiSettings(m.settings);
  final lib = library();
  Widget app({String window = '', String kind = ''}) => RehlswApp(
    ui: settings,
    model: m,
    launcher: FakeLauncher(),
    store: MemStore(),
    system: FakeSystem(),
    library: lib,
    window: window,
    dialogKind: kind,
  );
  await t.pumpWidget(
    wrapWithView: false,
    ListenableBuilder(
      listenable: r.views,
      builder: (context, _) => ViewCollection(
        views: <Widget>[
          View(view: t.view, child: app(window: 'games')),
          for (final (v, kind) in r.views.value)
            View(
              key: ValueKey<int>(v.id),
              view: v,
              child: app(window: 'dialog', kind: kind),
            ),
        ],
      ),
    ),
  );
  await _frames(t);
  return r;
}

/// The context of the opener (the Games window in the main view).
BuildContext _opener(WidgetTester t) => t.element(find.byType(GamesWindow));

/// A question with a default OK and Cancel, as the Games dialogs place them; the answer, null when cancelled.
Future<String?> _question(BuildContext context) => showWindowDialog<String>(
  context,
  name: 'question',
  width: 360,
  height: 150,
  title: 'Remove from library',
  body: (ctx, close) {
    final p = Place(ctx);
    return Stack(
      children: <Widget>[
        p.button(110, 200, 110, 'OK', primary: true, onTap: () => close('ok')),
        p.button(210, 300, 110, 'Cancel', onTap: () => close('cancel')),
      ],
    );
  },
);

Future<void> _end(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 3));
}

void main() {
  testWidgets('13 S52m: Alt+F4 on a dialog window is its Escape: Cancel, the window closes, the opener waits no longer', (t) async {
    final r = await _pump(t);
    String? answer = 'waiting';
    var answered = false;
    unawaited(
      _question(_opener(t)).then((a) {
        answer = a;
        answered = true;
      }),
    );
    await _frames(t);
    final id = r.open.keys.single;
    expect(r.methods(id), contains('askClose'), reason: 'a dialog window answers a close by the system itself');
    expect(r.calls[id]!.firstWhere((c) => c.method == 'askClose').arguments, isTrue);
    expect(DialogEscapes.countOf(id), 1, reason: 'its dialog takes the Escape');
    await r.altF4(id);
    await _frames(t);
    expect(answered, isTrue, reason: 'the opener does not wait for a window that is gone');
    expect(answer, isNull, reason: 'Cancel');
    expect(r.methods(id), contains('close'));
    expect(r.open, isEmpty);
    await _end(t);
  });

  testWidgets('13 S52m: a dialog window gone without asking (its view removed) is Cancel; its opener waits no longer', (t) async {
    final r = await _pump(t);
    String? answer = 'waiting';
    var answered = false;
    unawaited(
      _question(_opener(t)).then((a) {
        answer = a;
        answered = true;
      }),
    );
    await _frames(t);
    r.drop(r.open.keys.single);
    await _frames(t);
    expect(answered, isTrue, reason: 'the opener does not wait forever');
    expect(answer, isNull);
    // the opener takes input again: a second question opens its own window
    unawaited(_question(_opener(t)).then((_) {}));
    await _frames(t);
    expect(r.open.length, 1);
    await _end(t);
  });

  testWidgets('13 S52m: Alt+F4 on a running install window cancels the job and the window stays; once done it closes', (t) async {
    final r = await _pump(t);
    final job = JobState()..status = 'Downloading ...';
    var closed = false;
    unawaited(showProgress(_opener(t), 'Quake III Arena', job).then((_) => closed = true));
    await _frames(t);
    final id = r.open.keys.single;
    await r.altF4(id);
    await _frames(t);
    expect(job.cancelled, isTrue, reason: 'as its Cancel button: the job stops');
    expect(r.open.keys, <int>[id], reason: 'the window stays and tells the outcome');
    expect(closed, isFalse);
    job.finish(problem: 'Cancelled.');
    await _frames(t);
    await r.altF4(id);
    await _frames(t);
    expect(r.open, isEmpty, reason: 'done: Alt+F4 is its Close');
    expect(closed, isTrue);
    await _end(t);
  });

  testWidgets('13 S52m 08 GD9b: Alt+F4 and Cancel on a running uninstall window stop the job and the window stays; once done Close closes it', (t) async {
    final r = await _pump(t);
    final job = JobState()..status = 'Removing maps';
    var closed = false;
    unawaited(showUninstall(_opener(t), 'Quake III Arena', job).then((_) => closed = true));
    await _frames(t);
    final id = r.open.keys.single;
    await r.altF4(id);
    await _frames(t);
    expect(job.cancelled, isTrue, reason: 'as its Cancel button: the uninstall stops');
    expect(r.open.keys, <int>[id], reason: 'the window stays and tells the outcome');
    expect(closed, isFalse);
    job.finish(problem: 'Cancelled.');
    await _frames(t);
    expect(find.byKey(const ValueKey<String>('dialog-button:Cancel')), findsNothing);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Close')));
    await _frames(t);
    expect((r.open.isEmpty, closed), (true, true));

    final second = JobState()..status = 'Removing maps';
    unawaited(showUninstall(_opener(t), 'Quake III Arena', second));
    await _frames(t);
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
    await _frames(t);
    expect((second.cancelled, r.open.length), (true, 1), reason: 'Cancel stops the job, it does not hide the window');
    second.finish(problem: 'Cancelled.');
    await _frames(t);
    await r.altF4(r.open.keys.single);
    await _frames(t);
    expect(r.open, isEmpty);
    await _end(t);
  });

  testWidgets('13 S52n: a dialog window has no size band; the Games window keeps its band', (t) async {
    final r = await _pump(t);
    unawaited(_question(_opener(t)).then((_) {}));
    await _frames(t);
    final id = r.open.keys.single;
    final frame = r.calls[id]!.lastWhere((c) => c.method == 'setFrame').arguments as Map;
    expect(frame['grip'], 0, reason: 'a dialog keeps the size its dialog gives it');
    final games = r.main.lastWhere((c) => c.method == 'setFrame').arguments as Map;
    expect(games['grip'], greaterThan(0), reason: 'the Games window is sizable');
    await r.altF4(id);
    await _frames(t);
    await _end(t);
  });

  for (final skin in const <String>['reHLSW', '2003', '2005', 'Windows XP Blue']) {
    testWidgets('13 S56e $skin: Enter presses the default button while no control has the focus; on Cancel Enter is Cancel', (t) async {
      await pumpSkin(t, skin, size: const Size(1200, 800));
      final ctx = t.element(find.byType(ServersWindow));
      String? a;
      unawaited(_question(ctx).then((x) => a = x));
      await _frames(t);
      expect(_key('dialog-button:OK'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await _frames(t);
      expect(a, 'ok', reason: 'Enter right after the dialog opened is its default button');
      a = null;
      unawaited(_question(ctx).then((x) => a = x));
      await _frames(t);
      // Tab to Cancel: Enter does what the focused button does
      for (var i = 0; i < 6 && a == null; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
        final f = FocusManager.instance.primaryFocus?.context;
        final onCancel = f != null && find.descendant(of: _key('dialog-button:Cancel'), matching: find.byElementPredicate((e) => identical(e, f))).evaluate().isNotEmpty;
        if (onCancel) {
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await _frames(t);
        }
      }
      expect(a, 'cancel');
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }

  testWidgets('13 S56e 2003: Enter presses the old default button; a default button that is off does nothing', (t) async {
    await pumpSkin(t, '2003', size: const Size(1200, 800));
    final ctx = t.element(find.byType(ServersWindow));
    expect(oldLook(ctx), '2003');
    var pressed = 0;
    var off = true;
    late StateSetter set;
    String? a;
    final shown = showWindowDialog<String>(
      ctx,
      name: 'old',
      width: 360,
      height: 150,
      title: 'Server sources',
      body: (c, close) => StatefulBuilder(
        builder: (c, s) {
          set = s;
          return Stack(
            children: <Widget>[
              Positioned(left: 100, top: 100, child: OldButton('Close', look: '2003', isDefault: true, onTap: off ? null : () => pressed++)),
              Positioned(left: 200, top: 100, child: OldButton('Cancel', look: '2003', onTap: () => close('cancel'))),
            ],
          );
        },
      ),
    );
    unawaited(shown.then((x) => a = x));
    await _frames(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(t);
    expect(pressed, 0, reason: 'the default button is off');
    expect(a, isNull, reason: 'Enter pressed no other button');
    set(() => off = false);
    await _frames(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(t);
    expect(pressed, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await _frames(t);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  group('13 S45c', () {
    tearDown(() => Lang.use('English', const {}));

    testWidgets('13 S45c: open windows take their taskbar name in a new language; a server name stays as it is', (t) async {
      final m = t.binding.defaultBinaryMessenger;
      final opened = <Map<Object?, Object?>>[];
      final titles = <int, List<Object?>>{};
      var next = 401;
      m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
        if (call.method != 'openWindow') {
          return null;
        }
        opened.add(call.arguments as Map<Object?, Object?>);
        final id = next++;
        final ch = MethodChannel('rehlsw/window/$id');
        m.setMockMethodCallHandler(ch, (c) async {
          if (c.method == 'setTitle') {
            (titles[id] ??= <Object?>[]).add(c.arguments);
          }
          return null;
        });
        addTearDown(() => m.setMockMethodCallHandler(ch, null));
        return id;
      });
      addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
      NativeWindow.debugEngineId = 1;
      addTearDown(() => NativeWindow.debugEngineId = null);
      final a = await NativeWindow.instance.openWindow('settings', const Size(500, 500), centre: true, title: 'Settings');
      final b = await NativeWindow.instance.openWindow(
        'info:9',
        const Size(500, 500),
        centre: true,
        title: 'Server info - {server}',
        fill: const <String, String>{'server': 'Settings {server}'},
      );
      expect(opened.map((x) => x['title']), <String>['Settings', 'Server info - Settings {server}']);
      Lang.use('German', const <String, String>{'Settings': 'Einstellungen', 'Server info - {server}': 'Serverinfo - {server}'});
      await t.pump();
      expect(titles[a], <Object?>['Einstellungen']);
      expect(titles[b], <Object?>['Serverinfo - Settings {server}'], reason: 'the name is never translated nor read as a placeholder');
      // a window gone is named no more
      WindowViews.instance.viewsAre(<int>[a!, b!]);
      WindowViews.instance.viewsAre(<int>[b]);
      Lang.use('English', const {});
      await t.pump();
      expect(titles[a], <Object?>['Einstellungen']);
      expect(titles[b]!.last, 'Server info - Settings {server}');
      WindowViews.instance.viewsAre(const <int>[]);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('13 S45c: the taskbar name of Server info is in the language in use, the server name as it is', (t) async {
      final opened = <Map<Object?, Object?>>[];
      final m = t.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
        if (call.method == 'openWindow') {
          opened.add(call.arguments as Map<Object?, Object?>);
          return 301;
        }
        return null;
      });
      addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), null));
      NativeWindow.debugEngineId = 1;
      addTearDown(() => NativeWindow.debugEngineId = null);
      MenuShots.on = true;
      addTearDown(() => MenuShots.on = false);
      final (sm, _, _) = await pumpSkin(t, 'reHLSW', size: const Size(1400, 1000));
      Lang.use('German', const <String, String>{'Server info - {server}': 'Serverinfo - {server}', 'Server info': 'Serverinfo'});
      await t.pump();
      final row = sm.view.first;
      final g = await t.startGesture(t.getCenter(_key('row:${row.key}')), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await g.up();
      await _frames(t);
      final names = <String>[
        for (final e in MenuShots.text.split('\n'))
          for (final x in e.split('\t').last.split(' | '))
            if (x != '-' && !x.startsWith('~')) x,
      ];
      expect(names, isNotEmpty);
      final i = names.indexWhere((x) => x == 'Serverinfo...' || x == 'Server info...');
      expect(i, greaterThanOrEqualTo(0), reason: '$names');
      await t.tapAt(t.getCenter(find.byWidget(menuRows()[i].widget)));
      await _frames(t);
      final info = opened.where((a) => '${a['kind']}'.startsWith('info:')).toList();
      expect(info, hasLength(1));
      expect(info.single['title'], 'Serverinfo - ${row.rec.name}', reason: 'the words translated, the name kept');
      expect(infoWindowTitle(row), 'Serverinfo - ${row.rec.name}');
      await t.pumpWidget(const SizedBox());
      await settle(t);
      WindowViews.instance.debugForgetOptions();
    });

    testWidgets('chained runInDialogWindow closes window #1 before openWindow is called for window #2', (t) async {
      final events = <String>[];
      final r = await _pump(t);
      final m = t.binding.defaultBinaryMessenger;
      var nextId = 401;
      m.setMockMethodCallHandler(const MethodChannel('rehlsw/window'), (call) async {
        r.main.add(call);
        if (call.method != 'openWindow') {
          return null;
        }
        final id = nextId++;
        final kind = (call.arguments as Map)['kind'] as String;
        events.add('open:$id');
        final ch = MethodChannel('rehlsw/window/$id');
        m.setMockMethodCallHandler(ch, (c) async {
          (r.calls[id] ??= <MethodCall>[]).add(c);
          if (c.method == 'close') {
            events.add('close:$id');
            r.drop(id);
          }
          return null;
        });
        addTearDown(() => m.setMockMethodCallHandler(ch, null));
        r.views.value = <(_View, String)>[...r.views.value, (_View(t.view, id), kind)];
        return id;
      });

      final opener = t.element(find.byType(GamesWindow));
      final gate1 = Completer<void>();
      final gate2 = Completer<void>();
      final chain = () async {
        await runInDialogWindow(
          opener,
          title: 'First',
          size: const Size(380, 170),
          run: (_) => gate1.future,
        );
        await runInDialogWindow(
          opener,
          title: 'Second',
          size: const Size(392, 332),
          run: (_) => gate2.future,
        );
      }();

      await _frames(t);
      expect(events, ['open:401']);
      gate1.complete();
      await _frames(t);
      expect(events, ['open:401', 'close:401', 'open:402']);
      gate2.complete();
      await _frames(t);
      await chain;
      expect(events, ['open:401', 'close:401', 'open:402', 'close:402']);
      expect(r.open, isEmpty);

      await t.pumpWidget(const SizedBox());
      await settle(t);
      WindowViews.instance.debugForgetOptions();
    });
  });
}
