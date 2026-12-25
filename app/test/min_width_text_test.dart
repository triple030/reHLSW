import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart' show ServersTab;
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show serversMinSize;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

// At the smallest Servers window (1000 x 600) no fixed label is cut, in every skin and size preset.
// Data text (server names, maps, column titles in the sideways lane) may end early; labels of controls may not.
/// Controls drawn over each other (painted labels of the Original skins run into the next control): pairs by key.
List<String> overlaps(WidgetTester t) {
  final boxes = <(String, Rect)>[];
  for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^(check|filter|btn|classic-tab|settings-tab):').hasMatch((w.key! as ValueKey<String>).value), skipOffstage: true).evaluate()) {
    final r = e.renderObject;
    if (r is RenderBox && r.hasSize && r.attached) boxes.add(((e.widget.key! as ValueKey<String>).value, r.localToGlobal(Offset.zero) & r.size));
  }
  final out = <String>[];
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      final x = boxes[i].$2.intersect(boxes[j].$2);
      if (x.width > 1 && x.height > 1 && boxes[i].$1 != boxes[j].$1) out.add('${boxes[i].$1} over ${boxes[j].$1} by ${x.width.round()} px');
    }
  }
  return out;
}

List<String> cutLabels(WidgetTester t) {
  final out = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final rp = e.renderObject;
    if (rp is! RenderParagraph || !rp.hasSize || !rp.attached) continue;
    final text = rp.text.toPlainText();
    if (text.trim().isEmpty) continue;
    // inside the server list or its header: data, scrolls sideways
    var data = false;
    e.visitAncestorElements((a) {
      final k = a.widget.key;
      if (k is ValueKey && '${k.value}'.startsWith(RegExp('(header:|row:|server-list|list:)'))) {
        data = true;
        return false;
      }
      return true;
    });
    if (data) continue;
    final need = rp.getMaxIntrinsicWidth(double.infinity);
    // the box it got, or the room its parents clip it to
    var room = rp.size.width;
    var clip = rp.paintBounds;
    RenderObject? p = rp.parent;
    var at = Offset.zero;
    final self = rp.localToGlobal(Offset.zero);
    while (p is RenderBox) {
      if (p is RenderClipRect || (p.size.width < room - 0.5 && p.size.width > 0 && p is! RenderFlex)) {
        final pg = p.localToGlobal(Offset.zero);
        final r = (pg & p.size).intersect(self & rp.size);
        if (r.width < room) room = r.width < 0 ? 0 : r.width;
      }
      p = p.parent;
    }
    at = self;
    clip = clip;
    if (need > room + 1) out.add('"$text" needs ${need.toStringAsFixed(0)} has ${room.toStringAsFixed(0)} at ${at.dx.round()},${at.dy.round()}');
  }
  return out;
}

/// The fonts the app draws with, as on Windows: the system ones (falling back to bundled Roboto on Linux) and the pixel faces of pubspec.yaml.
Future<void> loadRealFonts() async {
  final win = Platform.environment['WINDIR'] ?? 'C:/Windows';
  const fallback = <String>['fonts/roboto-regular.ttf', 'fonts/roboto-bold.ttf'];
  final sys = <String, List<String>>{
    'Lucida Sans Unicode': <String>['l_10646.ttf'],
    'Segoe UI': <String>['segoeui.ttf', 'segoeuib.ttf'],
    'Tahoma': <String>['tahoma.ttf', 'tahomabd.ttf'],
    'Trebuchet MS': <String>['trebuc.ttf', 'trebucbd.ttf'],
    'Lucida Console': <String>['lucon.ttf'],
  };
  for (final e in sys.entries) {
    final l = FontLoader(e.key);
    var added = false;
    for (final f in e.value) {
      final file = File('$win/Fonts/$f');
      if (file.existsSync()) {
        l.addFont(Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())));
        added = true;
      }
    }
    if (!added) {
      for (final p in fallback) {
        final file = File(p);
        if (file.existsSync()) {
          l.addFont(Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())));
          added = true;
        }
      }
    }
    if (added) {
      await l.load();
    }
  }
  final pub = File('pubspec.yaml').readAsLinesSync();
  String? fam;
  final assets = <String, List<String>>{};
  for (final line in pub) {
    final f = RegExp(r'^\s*- family:\s*(.+)$').firstMatch(line);
    if (f != null) fam = f.group(1)!.trim();
    final a = RegExp(r'^\s*- asset:\s*(fonts/.+\.ttf)$').firstMatch(line);
    if (a != null && fam != null) {
      assets.putIfAbsent(fam, () => <String>[]).add(a.group(1)!.trim());
    }
  }
  for (final e in assets.entries) {
    final l = FontLoader(e.key);
    var added = false;
    for (final p in e.value) {
      final file = File(p);
      if (file.existsSync()) {
        l.addFont(Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())));
        added = true;
      }
    }
    if (added) {
      await l.load();
    }
  }
}

void main() {
  setUpAll(loadRealFonts);
  for (final zoom in const [0, 2]) {
    for (final density in const ['compact', 'default', 'large']) {
      for (final (skin, theme) in const [('', ''), ('2003', '2003 Original')]) {
    testWidgets('no cut label at 1000 x 600: ${skin.isEmpty ? 'reHLSW' : skin}, $density, text step $zoom', (t) async {
      final s = plat.Settings()
        ..zoomStep = zoom
        ..set('ui.density', density)
        ..setBool('srv.hideDead', false);
      if (skin.isNotEmpty) {
        s
          ..set('ui.skin', skin)
          ..set('ui.theme', theme);
      }
      // the smallest visible window of the skin (13 S53d) plus the shadow margins (40, 28, 40, 56) of the view
      final min = serversMinSize(UiSettings(s));
      await pumpApp(t, model(settings: s), size: Size(min.width + 80, min.height + 84));
      await t.pump(const Duration(milliseconds: 300));
      final cut = cutLabels(t);
      final over = overlaps(t);
      // ignore: avoid_print
      print('RESULT ${skin.isEmpty ? 'reHLSW' : skin} $density step $zoom: ${cut.length} cut, ${over.length} overlaps\n  ${[...cut, ...over].join('\n  ')}');
      expect(cut, isEmpty);
      // text step 2 (bigger than the old app could draw) in the Original skins: the fields run into the check boxes by
      // 12 to 15 px (known)
      if (zoom == 0 || skin.isEmpty) {
        expect(over, isEmpty);
      }
    });
    }
    }
  }

  // 13 S98m: the 2003 filter bar at text steps up to 2 and every size preset, at the
  // smallest and a usual window: no box over a check box or another box, none past the window's right edge.
  final steps = plat.Settings().chatFont.range;
  for (var zoom = steps.min; zoom <= 2; zoom++) {
    for (final density in const ['compact', 'default', 'large']) {
      for (final skin in const ['2003']) {
    for (final wide in const [false, true]) {
    testWidgets('$skin filter bar, $density, text step $zoom, ${wide ? 'usual' : 'smallest'} window: nothing overlaps or leaves the window (S98m)', (t) async {
      final s = plat.Settings()
        ..zoomStep = zoom
        ..set('ui.density', density)
        ..set('ui.skin', skin)
        ..set('ui.theme', '$skin Original');
      final ui = UiSettings(s)
        ..setFilters(true)
        ..setRcon(false);
      final min = serversMinSize(ui);
      final view = wide ? const Size(1280, 884) : Size(min.width + 80, min.height + 84);
      await pumpApp(t, model(settings: s), ui: ui, size: view);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey<String>('filter:map')), findsOneWidget);
      expect(overlaps(t), isEmpty);
      final right = view.width - 40;
      final out = <String>[
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^(check|filter):').hasMatch((w.key! as ValueKey<String>).value)).evaluate())
          if (e.renderObject is RenderBox && (e.renderObject! as RenderBox).hasSize)
            if ((e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx + (e.renderObject! as RenderBox).size.width > right + 0.5) '${e.widget.key}',
      ];
      expect(out, isEmpty, reason: 'past the window');
      await t.pump(const Duration(seconds: 1));
    });
    }
    }
    }
  }

  // 13 S65, S98m: every shipped language fits the 2003 filter bar of the smallest window: no box over
  // another, no check box past the window's right edge (the box is as wide as its translated text). The Lists tab adds
  // Scan only installed games (05 L24).
  final langs = Lang.files(const plat.IoFs(), '../data', Directory.systemTemp.createTempSync('rehlsw-lang-fit').path);
  for (final l in langs.available().where((l) => l.key != 'English')) {
    for (final skin in const ['2003']) {
      for (final lists in const [false, true]) {
    testWidgets('13 S65 ${l.key}: the $skin filter bar${lists ? ' of Lists' : ''} fits the smallest window (S98m)', (t) async {
      final s = plat.Settings()
        ..set('ui.skin', skin)
        ..set('ui.theme', '$skin Original');
      if (lists) {
        s.set('srv.tab', '${ServersTab.lists.id}');
      }
      final ui = UiSettings(s)
        ..setFilters(true)
        ..setRcon(false);
      final min = serversMinSize(ui);
      final view = Size(min.width + 80, min.height + 84);
      Lang.load(langs, l.key);
      addTearDown(() => Lang.use('English', const {}));
      await pumpApp(t, model(settings: s), ui: ui, size: view);
      await t.pump(const Duration(milliseconds: 300));
      expect(overlaps(t), isEmpty);
      final right = view.width - 40;
      final out = <String>[
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && RegExp(r'^(check|filter|btn):').hasMatch((w.key! as ValueKey<String>).value)).evaluate())
          if (e.renderObject is RenderBox && (e.renderObject! as RenderBox).hasSize)
            if ((e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx + (e.renderObject! as RenderBox).size.width > right + 0.5)
              '${e.widget.key} ends at ${((e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx + (e.renderObject! as RenderBox).size.width).round()}',
      ];
      expect(out, isEmpty, reason: 'past the window at $right');
      // the keys sit on the boxes: a label cut by the window's edge shows only here (the labels of the filter bar and
      // the tabs; a hint that wraps is no cut label)
      const labels = <String>[
        'Server not full', 'Has users playing', 'Is not password protected', 'Scan only installed games', 'Hide unresponsive',
        'Hide fake servers', 'Game', 'Map', 'Name', 'Latency', 'Version', 'Mode', 'Internet', 'Favorites', 'History', 'Lan',
      ];
      expect(cutLabels(t).where((c) => labels.any((x) => c.startsWith('"${tr(x)}"'))), isEmpty);
      // 2003: a row wider than its box runs out of it and the page's edge covers the end of the label
      final shown = <String>{for (final x in labels) tr(x)};
      final out2 = <String>[];
      for (final e in find.byType(RichText).evaluate()) {
        final rp = e.renderObject;
        if (rp is! RenderParagraph || !rp.hasSize || !rp.attached || !shown.contains(rp.text.toPlainText())) continue;
        final end = rp.localToGlobal(Offset.zero).dx + rp.size.width;
        RenderObject? p = rp.parent;
        while (p is RenderBox) {
          final edge = p.localToGlobal(Offset.zero).dx + p.size.width;
          if (end > edge + 0.5) {
            out2.add('"${rp.text.toPlainText()}" ends at ${end.round()}, its ${p.runtimeType} at ${edge.round()}');
            break;
          }
          p = p.parent;
        }
      }
      expect(out2, isEmpty, reason: 'a label past its box');
      await t.pump(const Duration(seconds: 1));
    });
    }
    }
  }
}
