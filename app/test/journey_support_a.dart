// Journeys: a profile that lives across program starts. The settings go through the real settings.json
// (plat.SettingsStore on memory files, batched writes on fake timers), lists, history and cache through the same files,
// so a restart in a test reads what the first run really wrote.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart' show ChoiceBox;
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Interactive;
import 'package:rehlsw/ui/widgets/paint.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'skins_support.dart';
import 'support.dart';

/// The three looks every journey runs in at least (the task's minimum): one of each window shell.
const List<String> journeyLooks = <String>['reHLSW', '2003', 'Retro Dark'];

/// One profile folder and the program starts on it.
class Profile {
  final plat.MemFs fs = plat.MemFs();
  final plat.FakeClock clock = plat.FakeClock();
  final List<String> errors = <String>[];
  late plat.FakeTimers timers;
  late plat.SettingsStore store;
  int starts = 0;

  plat.Settings get settings => store.current;

  /// A program start: settings.json read, then the model on the same files.
  (ServersModel, UiSettings) start({FakeNet? net, DateTime Function()? now}) {
    starts++;
    timers = plat.FakeTimers(clock);
    store = plat.SettingsStore(fs: fs, dir: '/user', timers: timers, errorLine: errors.add, pause: (_) {})..load();
    final m = ServersModel(catalog: catalog, net: net ?? q3Net(), settings: store.current, fs: fs, userDir: '/user', save: store.saveSoon, now: now);
    return (m, UiSettings(store.current, save: store.saveSoon));
  }

  /// The batched write (13 S11): 700 ms after the last change. In a widget test: `await t.runAsync(p.idle)` (the fake
  /// timers wait on real zero timers between their steps).
  Future<void> idle() async {
    clock.advance(Duration.zero);
    await timers.advance(const Duration(seconds: 1));
  }

  /// The clean end (13 S43b): the settings are written now.
  void exit(ServersModel m) {
    m.flushCache();
    store.saveNow();
  }

  /// What settings.json holds now (the Ini part); empty when the file is not there.
  Map<String, String> onDisk() {
    final s = plat.SettingsStore(fs: fs, dir: '/user', timers: plat.FakeTimers(plat.FakeClock()), errorLine: (_) {}, pause: (_) {})..load();
    return Map<String, String>.of(s.current.ini);
  }

  /// The fixed fields of settings.json as read back (language, zoom step).
  plat.Settings diskSettings() =>
      (plat.SettingsStore(fs: fs, dir: '/user', timers: plat.FakeTimers(plat.FakeClock()), errorLine: (_) {}, pause: (_) {})..load()).current;
}

/// The pictures of the looks, loaded before the first window of a file is built.
Future<void> warmLooks(WidgetTester t) async {
  await t.runAsync(() async {
    await loadFonts();
  });
}

/// Sets [skin] (a name of `everySkin`) on [ui].
void setLook(UiSettings ui, String skin) {
  if (isRetro(skin)) {
    ui
      ..setSkin(plat.Skins.retro)
      ..setTheme(skin);
  } else {
    ui.setSkin(skin);
  }
}

/// The look [ui] shows, as a name of `everySkin`.
String lookOf(UiSettings ui) => ui.skin == plat.Skins.retro ? ui.theme : ui.skin;

/// The app on [m] and [ui] as the program builds its main window.
Future<void> pumpMain(
  WidgetTester t,
  ServersModel m,
  UiSettings ui, {
  Size size = const Size(1200, 800),
  bool startNotices = false,
  AppLibrary? library,
  MemStore? store,
  FakeLauncher? launcher,
  Stream<String>? links,
  Key? key,
}) async {
  GameIcon.dir = '../assets/icons/games';
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    RehlswApp(
      key: key,
      ui: ui,
      model: m,
      launcher: launcher ?? FakeLauncher(),
      store: store ?? MemStore(),
      system: FakeSystem(),
      startNotices: startNotices,
      library: library,
      links: links,
    ),
  );
  await t.pump();
}

/// Lets scans and their timers end, then draws.
Future<void> turn(WidgetTester t, [int ms = 20]) async {
  await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// The program ends: the tree goes, timers of notices and pictures run out.
Future<void> closeApp(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 5));
}

/// The calls the app made to the runner of the main window ("rehlsw/window"), newest last; answers null.
List<MethodCall> recordRunner(WidgetTester t, {Object? Function(MethodCall call)? answer}) {
  final calls = <MethodCall>[];
  const channel = MethodChannel('rehlsw/window');
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    return answer?.call(call);
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  return calls;
}

/// Every text a user can read now: Text widgets and pixel texts are not all reachable, so this is the Text part only.
Iterable<String> shownTexts(WidgetTester t) sync* {
  for (final e in find.byType(Text).evaluate()) {
    final w = e.widget as Text;
    yield w.data ?? w.textSpan?.toPlainText() ?? '';
  }
}

Finder get _menuLayer => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MenuLayer');

/// The rows of the open menus that take a click, in their order.
List<Element> openMenuRows() =>
    find.descendant(of: _menuLayer, matching: find.byType(Interactive)).evaluate().where((e) => (e.widget as Interactive).onTap != null).toList();

/// Picks [value] in the combo box with the key [box] as a user does: a click on the box, a click on the entry.
Future<void> chooseIn(WidgetTester t, String box, String value) async {
  final f = find.byKey(ValueKey<String>(box));
  final choices = t.widget<ChoiceBox>(f).choices;
  expect(choices, contains(value), reason: '$box offers $choices');
  await t.tap(f);
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  final rows = openMenuRows();
  expect(rows.length, choices.length, reason: 'the open list of $box');
  final row = find.byWidget(rows[choices.indexOf(value)].widget);
  // a long list (the Game box): the entry is scrolled into view first
  await t.ensureVisible(row);
  await t.pump();
  await t.tapAt(t.getCenter(row));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// The runner's side of a window in a test: a size its view asks for (`setSize`, 13 S19g) is given at once, as the
/// runner gives it (the view holds the window and its shadow margins 40, 28, 40, 56). [asked] gets every size asked.
void runnerGivesSizes(WidgetTester t, {List<Size>? asked}) {
  const channel = MethodChannel('rehlsw/window');
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    final a = call.arguments;
    if (call.method == 'setSize' && a is Map) {
      final size = Size((a['width'] as num).toDouble(), (a['height'] as num).toDouble());
      asked?.add(size);
      t.view.physicalSize = Size(size.width + 80, size.height + 84);
    }
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
}

/// The Settings window as the program builds it: its own view (the view holds the window and its shadow margins
/// 40, 28, 40, 56), opened with the size the Servers window gives it; the size it asks the runner for is given.
/// [saveNow] is the write of Apply (13 S11).
Future<void> pumpSettingsView(
  WidgetTester t,
  ServersModel m,
  UiSettings ui, {
  Size? window,
  MemStore? store,
  VoidCallback? saveNow,
  String shippedDir = '',
}) async {
  GameIcon.dir = '../assets/icons/games';
  final w = window ?? settingsSizeOf(ui);
  t.view.physicalSize = Size(w.width + 80, w.height + 84);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  runnerGivesSizes(t);
  await t.pumpWidget(
    RehlswApp(
      key: UniqueKey(),
      ui: ui,
      model: m,
      launcher: FakeLauncher(),
      store: store ?? MemStore(),
      window: 'settings',
      saveNow: saveNow,
      shippedDir: shippedDir,
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

/// The size the Settings window shows with when the Servers window opens it (servers_window_dialogs.dart _openSettings, 13 S19g).
Size settingsSizeOf(UiSettings ui) => SettingsWindow.visibleSizeFor(ui);
