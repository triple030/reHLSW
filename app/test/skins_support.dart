// One Servers window per skin: the same scenario runs under reHLSW, 2003, 2005 and 2007 Original (13 S95).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rcon.dart' show RconOpen;
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/retro_servers.dart' show RetroServersView;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

/// The two non-retro skins of the Servers window.
const List<String> allSkins = <String>['reHLSW', '2003'];

/// The themes of reHLSW Retro, one Servers window shell (13 S100b, S100e).
const List<String> retroThemes = <String>['Retro Bright', 'Retro Dark'];

/// Every skin's Servers window shell: reHLSW, 2003, and reHLSW Retro (Retro Dark).
/// Theme, colour, and contrast tests use [retroThemes] to cover both Retro Bright and Retro Dark.
const List<String> everySkin = <String>[...allSkins, 'Retro Dark'];

/// A theme of reHLSW Retro (the one-window shell).
bool isRetro(String skin) => retroThemes.contains(skin);

bool isClassic(String skin) => skin != 'reHLSW' && !isRetro(skin);

bool _fontsIn = false;

/// The real faces (pixel Tahoma of the app, the system's Lucida Sans Unicode and Tahoma), so widths are true widths.
/// On non-Windows hosts where Windows system fonts are absent, bundled Roboto is loaded instead of Ahem fallback.
Future<void> loadFonts() async {
  if (_fontsIn) {
    return;
  }
  _fontsIn = true;
  final pub = File('pubspec.yaml').readAsLinesSync();
  String? fam;
  final assets = <String, List<String>>{};
  for (final l in pub) {
    final f = RegExp(r'^\s*- family:\s*(.+)$').firstMatch(l);
    final a = RegExp(r'^\s*- asset:\s*(fonts/.+\.ttf)$').firstMatch(l);
    if (f != null) {
      fam = f.group(1)!.trim();
    } else if (a != null && fam != null) {
      assets.putIfAbsent(fam, () => <String>[]).add(a.group(1)!.trim());
    }
  }
  for (final e in assets.entries) {
    final loader = FontLoader(e.key);
    var added = false;
    for (final p in e.value) {
      final f = File(p);
      if (f.existsSync()) {
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())));
        added = true;
      }
    }
    if (added) {
      await loader.load();
    }
  }
  final win = '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts';
  const fallback = <String>['fonts/roboto-regular.ttf', 'fonts/roboto-bold.ttf'];
  for (final (name, files) in const <(String, List<String>)>[
    ('Lucida Sans Unicode', <String>['l_10646.ttf']),
    ('Segoe UI', <String>['segoeui.ttf', 'segoeuib.ttf']),
    ('Tahoma', <String>['tahoma.ttf', 'tahomabd.ttf']),
    ('Lucida Console', <String>['lucon.ttf']),
  ]) {
    final loader = FontLoader(name);
    var added = false;
    for (final file in files) {
      final f = File('$win/$file');
      if (f.existsSync()) {
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())));
        added = true;
      }
    }
    if (!added) {
      for (final p in fallback) {
        final f = File(p);
        if (f.existsSync()) {
          loader.addFont(Future<ByteData>.value(ByteData.sublistView(f.readAsBytesSync())));
          added = true;
        }
      }
    }
    if (added) {
      await loader.load();
    }
  }
}

Future<void> faces(WidgetTester t) => t.runAsync(loadFonts);

/// Settings of [skin] on [m].
void useSkin(ServersModel m, String skin) {
  if (isRetro(skin)) {
    m.settings
      ..set('ui.skin', 'reHLSW Retro')
      ..set('ui.theme', skin);
  } else if (isClassic(skin)) {
    m.settings
      ..set('ui.skin', skin)
      ..set('ui.theme', '$skin Original');
  }
}

/// The Servers window of [skin] with the Quake 3 list (20 rows) at [size].
Future<(ServersModel, UiSettings, FakeNet)> pumpSkin(
  WidgetTester t,
  String skin, {
  Size size = const Size(1200, 800),
  FakeNet? net,
  void Function(UiSettings ui)? setUp,
  FakeLauncher? launcher,
  DateTime Function()? now,
  bool game = true,
  plat.Settings? settings,
  AppLibrary? library,
  RconOpen? rconOpen,
  MemStore? store,
}) async {
  final n = net ?? q3Net();
  final m = model(net: n, now: now, settings: settings);
  useSkin(m, skin);
  if (game) {
    m.chooseGame(q3);
  }
  await t.runAsync(() async {
    await loadFonts();
    await Future<void>.delayed(Duration.zero);
  });
  final ui = UiSettings(m.settings);
  setUp?.call(ui);
  await pumpApp(t, m, ui: ui, size: size, launcher: launcher, library: library, rconOpen: rconOpen, store: store);
  await t.pump();
  return (m, ui, n);
}

/// Lets a test end with no timer left (notices, menus, tool tips).
Future<void> settle(WidgetTester t) async {
  await t.pump(const Duration(seconds: 5));
}

/// A button of the window by its label: reHLSW keys, the Windows skins' tool bar, else the classic SkinButton.
Finder skinButton(String skin, String label) {
  if (isRetro(skin)) {
    final tool = const <String, String>{
      'Connect': 'win-tool:connect',
      'Rcon': 'win-tool:rcon',
      'Quick refresh': 'win-tool:update',
      'Refresh all': 'win-tool:refresh',
      'Stop refresh': 'win-tool:refresh',
    }[label];
    if (tool != null) {
      return find.byKey(ValueKey<String>(tool));
    }
  }
  if (!isClassic(skin)) {
    final key = const <String, String>{
      'Change filters': 'button:filters',
      'Add a server': 'button:add',
      'Sources': 'button:sources',
      'Rcon': 'button:rcon',
      'Quick refresh': 'button:quick',
      'Refresh all': 'button:all',
      'Stop refresh': 'button:all',
      'Connect': 'button:connect',
    }[label];
    if (key != null) {
      return find.byKey(ValueKey<String>(key));
    }
  }
  return find.byWidgetPredicate((w) => w is SkinButton && w.label == label);
}

/// Does what the button [label] does in [skin]: a tap, or in a Windows skin its menu entry (13 S100b).
Future<void> skinAction(WidgetTester t, String skin, String label) async {
  final entry = isRetro(skin)
      ? const <String, (String, String)>{
          'Change filters': ('View', 'win-entry:filters'),
          'Add a server': ('Server list', 'win-entry:add'),
          'Sources': ('Server list', 'win-entry:sources'),
          'Lists': ('Server list', 'win-entry:lists'),
        }[label]
      : null;
  if (entry == null) {
    await t.tap(skinButton(skin, label));
    return;
  }
  await t.tap(find.byKey(ValueKey<String>('win-menu:${entry.$1}')));
  await t.pump();
  await t.tap(find.byKey(ValueKey<String>(entry.$2)));
}

/// Opens the list of [tab] in [skin]: its tab, or in a Windows skin the Server list box (13 S100b).
Future<void> chooseTab(WidgetTester t, String skin, ServersTab tab) async {
  if (isRetro(skin)) {
    await t.tap(find.byKey(const ValueKey<String>('win-source')));
    await t.pump();
    await t.tap(find.byKey(ValueKey<String>('win-source:${RetroServersView.sources[tab]}')));
    return;
  }
  await t.tap(skinTab(skin, tab));
}

/// The tab control of [tab] in [skin].
Finder skinTab(String skin, ServersTab tab) {
  if (!isClassic(skin)) {
    return find.byKey(ValueKey<String>('tab:${tab.label}'));
  }
  final name = switch (tab) {
    ServersTab.internet => 'Internet',
    ServersTab.lists => 'Favorites',
    ServersTab.history => 'History',
    ServersTab.lan => 'Lan',
  };
  return find.byKey(ValueKey<String>('classic-tab:$name'));
}

/// Opens the filters in [skin] when they are closed.
Future<void> openFilters(WidgetTester t, String skin, UiSettings ui) async {
  if (isRetro(skin)) {
    if (!ui.filters) {
      await skinAction(t, skin, 'Change filters');
      await t.pump();
      await t.pump();
    }
    return;
  }
  if (!ui.filters || ui.rcon) {
    await t.tap(skinButton(skin, 'Change filters'));
    await t.pump();
    await t.pump();
  }
}

/// What the footer's count line reads now, in any skin.
String footerText(WidgetTester t) {
  final f = find.byKey(const ValueKey<String>('count-line'));
  expect(f, findsWidgets);
  // a notice fading out stands under the new line: the last one is the line now
  final w = t.widgetList(f).last;
  if (w is Text) {
    return w.textSpan?.toPlainText() ?? w.data ?? '';
  }
  return '';
}

/// The footer notice now (05 L32): reHLSW puts it before the count line, the classic look under the page.
String noticeText(WidgetTester t) {
  final f = find.byKey(const ValueKey<String>('footer-note'));
  if (f.evaluate().isEmpty) {
    return footerText(t);
  }
  final w = t.widget(f);
  if (w is Label) {
    return w.text;
  }
  if (w is Text) {
    return w.data ?? w.textSpan?.toPlainText() ?? '';
  }
  return '';
}
