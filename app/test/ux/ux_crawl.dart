// The UX crawler (13 S56a, design rules): operates every listed element of a scene once and judges what it sees.
// A defect is a line "look, window, element, check"; the known ones live in ux_known.tsv with their finding id.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/main.dart' show serversMinSize;
import 'package:rehlsw/ui/widgets/menus.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import '../skins_support.dart' show isRetro;
import 'ux_inventory.dart';
import 'ux_world.dart';

/// What the crawler found wrong at one element.
class UxDefect {
  UxDefect(this.look, this.window, this.element, this.check, this.detail);
  final String look, window, element, check, detail;
  String get key => '$look\t$window\t$element\t$check';
  @override
  String toString() => '$look | $window | $element | $check | $detail';
}

/// A line of ux_known.tsv: a finding (id UX-nn) or an explained case (id OK).
class UxKnown {
  UxKnown(this.id, this.severity, this.look, this.window, this.element, this.check, this.note);
  final String id, severity, look, window, element, check, note;
  String get key => '$look\t$window\t$element\t$check';
  bool get finding => id.startsWith('UX-');
}

/// The known defects, by key. A line with the look `*` stands for every look. [path]: another file of the same
/// columns (`ux_fixed.tsv`: the lines of fixed findings that must stay gone).
Map<String, UxKnown> uxKnown([String path = 'test/ux/ux_known.tsv']) {
  final f = File(path);
  final out = <String, UxKnown>{};
  if (!f.existsSync()) {
    return out;
  }
  for (final l in f.readAsLinesSync().skip(1)) {
    final p = l.split('\t');
    if (p.length < 6 || l.startsWith('#')) {
      continue;
    }
    final k = UxKnown(p[0], p[1], p[2], p[3], p[4], p[5], p.length > 6 ? p[6] : '');
    out[k.key] = k;
  }
  return out;
}

/// The largest text step (13 S30).
final int uxMaxText = plat.Settings().chatFont.range.max;

final RegExp _libPlace = RegExp(r'(?:package:rehlsw/|/app/lib/)([\w/]+\.dart)[: ](\d+)');

String _first(Object? e) {
  final s = '$e'.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith(String.fromCharCode(0x2550))).take(2).join(' / ');
  // where in the app: the first frame of a thrown error, the widget a layout error names
  final place = _libPlace.firstMatch('${e is Error ? e.stackTrace : ''}') ?? _libPlace.firstMatch(e is FlutterError ? e.toStringDeep() : '');
  final at = place == null ? '' : ' (${place.group(1)}:${place.group(2)})';
  return '${s.length > 200 ? '${s.substring(0, 200)}...' : s}$at';
}

/// One look's crawl: scenes opened, elements operated, defects and inventory rows collected.
class UxRun {
  UxRun(this.t, this.look, {this.out, this.part = '', List<String>? fx, List<String>? log}) : fx = fx ?? <String>[], log = log ?? <String>[];

  /// The part of the look's crawl (its files carry it).
  final String part;
  final WidgetTester t;
  final String look;

  /// Where the inventory, the defects and the pictures of defects go (null: nowhere).
  final String? out;
  final List<String> fx;
  final List<String> log;
  final List<UxDefect> defects = <UxDefect>[];

  /// window, element, kind, label, state.
  final List<List<String>> rows = <List<String>>[];

  /// Elements of the Servers window operated already (its tabs and bands share most of them).
  final Set<String> seen = <String>{};
  UxWorld? _world;
  UxScene? _scene;
  Uint8List _basePic = Uint8List(0);
  String _baseDigest = '';
  int _baseOpen = 1;
  bool _baseStandIn = false;
  bool _clean = false;
  int steps = 0, opens = 0;
  final Set<String> _defectKeys = <String>{};

  /// The element being operated (an error at Esc afterwards is its defect).
  String _doing = '(window)';

  /// Where a right click opened the menu of a painted list (element name to point).
  final Map<String, Offset> _rightAt = <String, Offset>{};

  UxWorld get world => _world!;

  void _defect(UxScene s, String element, String check, String detail) {
    final d = UxDefect(look, s.window, uxAscii(element), check, detail);
    if (_defectKeys.add(d.key)) {
      defects.add(d);
    }
  }

  FlutterExceptionHandler? _oldOnError;
  final List<FlutterErrorDetails> _details = <FlutterErrorDetails>[];

  /// Keeps every Flutter error with its place (of several at once the binding tells only their number). Call
  /// [unhook] before the test's own expects.
  void hook() {
    final old = _oldOnError = FlutterError.onError;
    FlutterError.onError = (d) {
      _details.add(d);
      old?.call(d);
    };
  }

  void unhook() {
    if (_oldOnError != null) {
      FlutterError.onError = _oldOnError;
      _oldOnError = null;
    }
  }

  /// The error [e] in one line; of several at once: their number and the first one, with its place in the app.
  String _told(Object? e) {
    final line = _first(e);
    if (_details.isEmpty || line.contains('.dart:')) {
      return line;
    }
    final d = _details.first;
    // (the widget a layout error names stands in the details' text: "The relevant error-causing widget was")
    final more = d.toString();
    final place = _libPlace.firstMatch('${d.stack}') ?? _libPlace.firstMatch(more);
    final head = '$e'.startsWith('Multiple exceptions') ? '${_details.length} errors, the first: ${_first(d.exception)}' : line;
    final first = place == null || head.contains('.dart:') ? head : '$head (${place.group(1)}:${place.group(2)})';
    // the other places of several errors at once, each once
    final others = <String>{};
    for (final o in _details.skip(1)) {
      final p = _libPlace.firstMatch('${o.stack}') ?? _libPlace.firstMatch(o.toString());
      if (p != null) {
        others.add('${p.group(1)}:${p.group(2)}');
      }
    }
    if (place != null) {
      others.remove('${place.group(1)}:${place.group(2)}');
    }
    return others.isEmpty ? first : '$first; also at ${others.take(5).join(', ')}';
  }

  /// Exceptions, Flutter errors and error log lines since the last call.
  Future<void> _errors(UxScene s, String element, String at, {String check = 'error'}) async {
    for (var i = 0; i < 4; i++) {
      final e = t.takeException();
      if (e == null) {
        break;
      }
      _defect(s, element, check, '$at: ${_told(e)}');
      _clean = false;
    }
    _details.clear();
    if (log.isNotEmpty) {
      _defect(s, element, 'log', '$at: ${_first(log.first)}');
      log.clear();
    }
  }

  /// The scene open and untouched: the one in use when it is clean, else a new one.
  Future<UxInventory> _fresh(UxScene s) async {
    if (_world != null && _clean && identical(_scene, s)) {
      return uxInventory(t);
    }
    await close();
    _world = await uxOpen(t, look, s, fx, log);
    _scene = s;
    opens++;
    await _errors(s, '(window)', 'open');
    _basePic = await uxShot(t);
    _baseDigest = world.digest();
    final inv = uxInventory(t);
    _baseOpen = inv.open;
    _baseStandIn = inv.standIns.isNotEmpty;
    _clean = true;
    return inv;
  }

  /// Starts and links the fake launcher took (07): the crawler's joins and launches end there, never in a process.
  int launched = 0;

  Future<void> close() async {
    if (_world != null) {
      launched += world.launcher.started.length + world.launcher.opened.length;
      await uxClose(t, _world);
      final s = _scene;
      if (s != null) {
        await _errors(s, '(window)', 'close');
      }
      _world = null;
      _scene = null;
    }
    _clean = false;
  }

  /// Closes what a step opened; the scene is clean again when picture and state are the ones of its start.
  Future<void> _restore() async {
    if (_world == null) {
      return;
    }
    for (var i = 0; i < 3; i++) {
      final inv = uxInventory(t);
      if (inv.open <= _baseOpen && inv.menus.isEmpty) {
        break;
      }
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await uxSettle(t);
    }
    final e = t.takeException();
    if (e != null && _scene != null) {
      _defect(_scene!, _doing, 'error', 'Esc after it: ${_told(e)}');
    }
    _details.clear();
    final inv = uxInventory(t);
    _clean = e == null && inv.open == _baseOpen && inv.menus.isEmpty && world.digest() == _baseDigest && uxDiff(await uxShot(t), _basePic) == 0;
    log.clear();
  }

  Future<void> _tap(Offset at) async {
    await t.tapAt(at);
    await uxSettle(t);
    steps++;
  }

  Future<void> _rightClick(Offset at) async {
    final g = await t.startGesture(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.up();
    await g.removePointer();
    await uxSettle(t);
    steps++;
  }

  Future<void> _picture(UxScene s, String element, String check) async {
    final dir = out;
    if (dir == null) {
      return;
    }
    final png = await uxShot(t, png: true);
    final name = '${lookFile(look)}--${s.window}--${element.replaceAll(RegExp('[^A-Za-z0-9]+'), '_')}--$check';
    final f = File('$dir/defects/${name.length > 150 ? name.substring(0, 150) : name}.png');
    await t.runAsync(() async {
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(png);
    });
  }

  static String _id(UxEl e) => '${e.kind}|${e.name.replaceAll(RegExp(r'#\d+$'), '')}|${e.label}';

  /// The elements of [s] that are its own: over the Servers window for an overlay scene, not operated before else.
  List<UxEl> _own(UxScene s, UxInventory inv) => <UxEl>[
    for (final e in inv.all)
      if (s.again.isNotEmpty ? s.again.contains(e.kind) : (s.overlay ? e.layer > inv.mainLayer : !seen.contains(_id(e)))) e,
  ];

  /// [e] belongs to the scene's window: what lies over the Servers window for a window over it, else the Servers window.
  bool _mine(UxScene s, Element e, UxInventory inv) => !s.overlay || inv.layerOf(e) > inv.mainLayer;

  /// Crawls one scene. [only]: just these elements (names), no scene checks unless it holds "(window)".
  Future<void> scene(UxScene s, {Set<String>? only}) async {
    var inv = await _fresh(s);
    final own = _own(s, inv);
    if (s.overlay && own.isEmpty) {
      _defect(s, '(window)', 'no-window', 'the check run state ${s.show} opened nothing');
      return;
    }
    final perGroup = <String, int>{};
    final todo = <String>[];
    for (final e in own) {
      final state = !e.enabled ? 'disabled' : (e.point == null ? 'hidden' : 'enabled');
      if (only == null && s.again.isEmpty) {
        rows.add(<String>[s.window, e.name, e.kind, e.label, state]);
      }
      if (!e.enabled || e.point == null) {
        continue;
      }
      // data rows and repeated parts: the first ones stand for all
      final keyed = !e.name.contains(RegExp(r'^[a-z-]+[:@]')) || e.name.contains(RegExp(r'^(row|game|recent|header|resize|star):'));
      final String group;
      if (e.kind == 'row' || e.kind == 'game' || e.name.startsWith(RegExp('(recent|star|resize):'))) {
        group = e.name.split(':').first;
      } else if (const <String>{'pointer', 'gesture', 'interactive', 'keytap'}.contains(e.kind) && !keyed) {
        group = '${e.owner?.name}|${e.kind}|${e.type}';
      } else {
        group = '${e.kind}|${e.name.replaceAll(RegExp(r'#\d+$'), '')}';
      }
      final n = perGroup[group] = (perGroup[group] ?? 0) + 1;
      if (n > 2 && only == null) {
        continue;
      }
      todo.add(e.name);
    }
    if (s.again.isEmpty && (only == null || only.contains('(window)'))) {
      await _sceneChecks(s, inv, own);
    }
    for (final name in todo) {
      if (only != null && !only.contains(uxAscii(name))) {
        continue;
      }
      await _operate(s, name);
    }
    if (!s.overlay && only == null && s.again.isEmpty) {
      inv = await _fresh(s);
      seen.addAll(<String>[for (final e in inv.all) _id(e)]);
    }
  }

  Future<void> _sceneChecks(UxScene s, UxInventory inv, List<UxEl> own) async {
    // labels at the default size
    for (final c in uxCutLabels(t, (e) => _mine(s, e, inv))) {
      _defect(s, _cutName(c), 'cut', c);
    }
    _overlaps(s, own, 'overlap');
    // the keyboard alone (13 S56a): Tab reaches every control
    final ownSet = <UxEl>{...own};
    final reached = <FocusNode>{};
    var last = 0;
    for (var i = 0; i < 300 && i - last < 45; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final f = FocusManager.instance.primaryFocus;
      if (f != null && reached.add(f)) {
        last = i;
      }
    }
    await _errors(s, '(window)', 'tab walk');
    final again = uxInventory(t);
    for (final e in again.all) {
      final first = inv.byName(e.name);
      if (first == null || !ownSet.contains(first) || !e.enabled || e.point == null || !uxTabKinds.contains(e.kind)) {
        continue;
      }
      if (e.focus == null) {
        _defect(s, e.name, 'no-key', 'no keyboard stop: ${e.kind} "${e.label}" takes clicks only');
      } else if (!reached.contains(e.focus)) {
        _defect(s, e.name, 'no-tab', 'Tab never reaches ${e.kind} "${e.label}"');
      }
    }
    // a real window of the app (Games, Settings, Server info): Esc there is the runner's
    final standIn = inv.standIns.any((l) => l > inv.mainLayer);
    _clean = false;
    if (s.overlay) {
      // Enter must not break it; Esc closes it
      inv = await _fresh(s);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await uxSettle(t);
      await _errors(s, '(window)', 'Enter');
      _clean = false;
      inv = await _fresh(s);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await uxSettle(t);
      await _errors(s, '(window)', 'Esc');
      if (!standIn && uxInventory(t).open >= inv.open) {
        _defect(s, '(window)', 'esc', 'Esc does not close the window');
      }
      _clean = false;
    }
    // the smallest window and the largest text step
    final variants = <(String, Size, int)>[
      if (!s.overlay) ('cut-min', _minSize(), 0),
      ('cut-big', uxSize, uxMaxText),
    ];
    for (final (check, size, step) in variants) {
      await close();
      _world = await uxOpen(t, look, s, fx, log, size: size, textStep: step);
      _scene = s;
      opens++;
      final had = defects.length;
      await _errors(s, '(window)', 'open', check: check == 'cut-min' ? 'error-min' : 'error-big');
      final before = <String>{for (final d in defects) if (d.window == s.window && d.check == 'cut') d.element};
      final v = uxInventory(t);
      for (final c in uxCutLabels(t, (e) => _mine(s, e, v))) {
        if (!before.contains(_cutName(c))) {
          _defect(s, _cutName(c), check, c);
        }
      }
      _overlaps(
        s,
        <UxEl>[for (final e in v.all) if (_mine(s, e.element, v)) e],
        check == 'cut-min' ? 'overlap-min' : 'overlap-big',
      );
      if (defects.length > had) {
        await _picture(s, '(window)', check);
      }
      _clean = false;
    }
    await close();
    t.view.physicalSize = uxSize;
  }

  Size _minSize() {
    final probe = plat.Settings();
    if (look != 'reHLSW') {
      final retro = isRetro(look);
      probe
        ..set('ui.skin', retro ? 'reHLSW Retro' : look)
        ..set('ui.theme', retro ? look : '$look Original');
    }
    final min = serversMinSize(UiSettings(probe));
    // the visible window plus the shadow margins of the view
    return Size(min.width + 80, min.height + 84);
  }

  static String _cutName(String c) {
    final m = RegExp('^"(.*?)" (needs|has more)', dotAll: true).firstMatch(c);
    final text = (m?.group(1) ?? c).replaceAll(RegExp(r'\s+'), ' ');
    return 'text:${text.length > 40 ? text.substring(0, 40) : text}';
  }

  /// Controls drawn over each other: two leaf controls of one layer that share more than a sliver.
  void _overlaps(UxScene s, List<UxEl> els, String check) {
    final leaf = <UxEl>[
      for (final e in els)
        if (e.point != null && uxLeaf.contains(e.kind) && e.kind != 'splitter' && e.kind != 'scrollbar' && e.kind != 'column') e,
    ];
    for (var i = 0; i < leaf.length; i++) {
      for (var j = i + 1; j < leaf.length; j++) {
        final a = leaf[i], b = leaf[j];
        if (a.layer != b.layer) {
          continue;
        }
        final x = a.rect.intersect(b.rect);
        if (x.width > 2 && x.height > 2) {
          _defect(s, '${a.name} / ${b.name}', check, '${a.name} and ${b.name} overlap by ${x.width.round()} x ${x.height.round()} px');
        }
      }
    }
  }

  Future<void> _operate(UxScene s, String name) async {
    _doing = name;
    var inv = await _fresh(s);
    var el = inv.byName(name);
    if (el == null || el.point == null) {
      _defect(s, name, 'unstable', 'not there in a second run of the same scene');
      return;
    }
    final kind = el.kind;
    final layers0 = inv.layers;
    final open0 = inv.open;
    final focus0 = FocusManager.instance.primaryFocus;
    if (kind == 'splitter' || kind == 'slider' || kind == 'scrollbar' || kind == 'drag') {
      await t.dragFrom(el.point!, const Offset(14, 14));
      await uxSettle(t);
      steps++;
      await _errors(s, name, 'drag');
      await _restore();
      return;
    }
    // a click
    await _tap(el.point!);
    await _errors(s, name, 'click');
    var now = uxInventory(t);
    final happened = uxDiff(await uxShot(t), _basePic) != 0 || world.digest() != _baseDigest || now.open != open0 || now.menus.isNotEmpty;
    if (!happened && !uxPassive.contains(kind)) {
      // the chosen tab, page or game: a click on another one first, then it must act
      var chosen = false;
      if (const <String>{'tab', 'nav', 'segment', 'radio', 'game', 'row'}.contains(kind)) {
        final other = inv.all.where((o) => o.kind == kind && o.name != name && o.enabled && o.layer == el!.layer && o.point != null).firstOrNull;
        if (other != null) {
          await _tap(other.point!);
          final pic = await uxShot(t);
          final d = world.digest();
          final me = uxInventory(t).byName(name);
          if (me?.point != null) {
            await _tap(me!.point!);
            chosen = uxDiff(await uxShot(t), pic) != 0 || world.digest() != d;
          }
          await _errors(s, name, 'click after ${other.name}');
          _clean = false;
        }
      }
      if (!chosen) {
        _defect(s, name, 'dead', 'a click changes nothing: $kind "${el.label}"');
      }
    }
    if (kind == 'field') {
      final field = find.descendant(of: find.byElementPredicate((e) => identical(e, el!.element)), matching: find.byType(EditableText));
      final self = el.element.widget is EditableText ? find.byElementPredicate((e) => identical(e, el!.element)) : field;
      if (self.evaluate().isNotEmpty && !(self.evaluate().first.widget as EditableText).readOnly) {
        await t.enterText(self.first, 'abc 123');
        await uxSettle(t);
        await _errors(s, name, 'typing');
      }
    }
    final menus = <(String, UxMenu)>[];
    final opened = now.open > open0 || now.menus.isNotEmpty;
    if (opened) {
      if (now.menus.isNotEmpty) {
        menus.add(('click', now.menus.last));
      }
      final children = now.menus.isNotEmpty ? const <UxEl>[] : <UxEl>[for (final e in now.all) if (e.layer > layers0) e];
      for (final c in children) {
        rows.add(<String>[s.window, '$name > ${c.name}', c.kind, c.label, !c.enabled ? 'disabled' : (c.point == null ? 'hidden' : 'enabled')]);
      }
      // Esc closes it and the focus is where it was
      final standIn = now.standIns.any((l) => l > layers0);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await uxSettle(t);
      await _errors(s, name, 'Esc');
      now = uxInventory(t);
      if (standIn) {
        // a real window in the app: Esc and a second click are the runner's there
      } else if (now.open > open0 || now.menus.isNotEmpty) {
        _defect(s, name, 'esc', 'what the click opened stays open after Esc');
        await _picture(s, name, 'esc');
      } else if (!identical(FocusManager.instance.primaryFocus, focus0)) {
        _defect(s, name, 'focus', 'after Esc the focus is not where it was before the click');
      }
      await _restore();
      // a second click on the opener: never a second copy
      inv = await _fresh(s);
      el = inv.byName(name);
      if (el?.point != null && !standIn) {
        await _tap(el!.point!);
        final one = uxInventory(t);
        await _tap(el.point!);
        final two = uxInventory(t);
        await _errors(s, name, 'second click');
        if (two.open > one.open || two.menus.length > one.menus.length) {
          _defect(s, name, 'twice', 'a second click opens a second copy (${one.open - open0} then ${two.open - open0} layers)');
          await _picture(s, name, 'twice');
        }
      }
      await _restore();
      if (s.deep && children.isNotEmpty) {
        await _dialog(s, name, <String>[for (final c in children) if (c.enabled && c.point != null && (c.kind == 'button' || c.kind == 'caption')) c.name]);
      }
    } else {
      await _restore();
    }
    // the keyboard: Enter on the control does what the click did
    if (uxTabKinds.contains(kind) && kind != 'field') {
      inv = await _fresh(s);
      el = inv.byName(name);
      final node = el?.focus;
      if (el != null && node != null) {
        node.requestFocus();
        await t.pump();
        final pic0 = await uxShot(t);
        final d0 = world.digest();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await uxSettle(t);
        steps++;
        await _errors(s, name, 'Enter');
        now = uxInventory(t);
        final byKey = uxDiff(await uxShot(t), pic0) != 0 || world.digest() != d0 || now.open != open0 || now.menus.isNotEmpty;
        if (happened && !byKey) {
          _defect(s, name, 'key-dead', 'Enter on the focused control does nothing, a click does');
        }
        if (now.open > open0 || now.menus.isNotEmpty) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await uxSettle(t);
          now = uxInventory(t);
          if (now.open <= open0 && now.menus.isEmpty && !identical(FocusManager.instance.primaryFocus, node)) {
            _defect(s, name, 'focus-key', 'opened by Enter and closed by Esc: the focus does not return to the control');
          }
        }
        await _restore();
      }
    }
    // a double click where one is offered
    if (el != null && (el.doubleTap || kind == 'row')) {
      inv = await _fresh(s);
      el = inv.byName(name);
      if (el?.point != null) {
        await t.tapAt(el!.point!);
        await t.pump(const Duration(milliseconds: 60));
        await _tap(el.point!);
        await _errors(s, '$name (double click)', 'double click');
        rows.add(<String>[s.window, '$name (double click)', 'double-click', el.label, 'enabled']);
        await _restore();
      }
    }
    // a right click where one is offered, and on rows and lists
    if (el != null && (el.secondary || const <String>{'row', 'area', 'pointer', 'game', 'column', 'list'}.contains(kind))) {
      inv = await _fresh(s);
      el = inv.byName(name);
      if (el?.point != null) {
        final secondary = el!.secondary;
        await _rightClick(el.point!);
        await _errors(s, name, 'right click');
        now = uxInventory(t);
        _rightAt.remove(name);
        if (now.menus.isEmpty && now.open == open0 && !secondary && const <String>{'area', 'pointer', 'list'}.contains(kind) && el.rect.height > 60) {
          // a painted list is one part: its rows have their menu where they are drawn, the first ones at the top
          for (final dy in const <double>[10, 34]) {
            final at = Offset(el.rect.left + (el.rect.width < 80 ? el.rect.width / 2 : 40), el.rect.top + dy);
            await _rightClick(at);
            await _errors(s, name, 'right click on the first row');
            now = uxInventory(t);
            if (now.menus.isNotEmpty || now.open != open0) {
              _rightAt[name] = at;
              break;
            }
          }
        }
        if (now.menus.length > 1) {
          _defect(s, '$name (right click)', 'two-menus', 'one right click opens ${now.menus.length} menus at once: ${now.menus.map((m) => m.entries.map((e) => e.label ?? '-').take(3).join(', ')).join(' | ')}');
          await _picture(s, name, 'two-menus');
          for (var i = 1; i < now.menus.length; i++) {
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await uxSettle(t);
          }
          _clean = false;
        } else if (now.menus.isNotEmpty) {
          menus.add(('right', now.menus.last));
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await uxSettle(t);
          if (uxInventory(t).menus.isNotEmpty) {
            _defect(s, '$name (right click)', 'esc', 'the menu stays open after Esc');
          }
        } else if (secondary && now.open == open0 && world.digest() == _baseDigest) {
          _defect(s, '$name (right click)', 'dead', 'a right click is taken but changes nothing');
        }
        await _restore();
      }
    }
    for (final (how, menu) in menus) {
      await _menu(s, name, how, menu);
    }
  }

  /// The buttons of a dialog [opener] opened, and Enter.
  Future<void> _dialog(UxScene s, String opener, List<String> buttons) async {
    Future<UxInventory?> open() async {
      final inv = await _fresh(s);
      final el = inv.byName(opener);
      if (el?.point == null) {
        return null;
      }
      await _tap(el!.point!);
      return uxInventory(t);
    }

    for (final b in buttons) {
      final inv = await open();
      final el = inv?.byName(b);
      if (inv == null || el?.point == null) {
        continue;
      }
      final pic0 = await uxShot(t);
      final d0 = world.digest();
      await _tap(el!.point!);
      await _errors(s, '$opener > $b', 'click');
      final now = uxInventory(t);
      if (uxDiff(await uxShot(t), pic0) == 0 && world.digest() == d0 && now.open == inv.open) {
        _defect(s, '$opener > $b', 'dead', 'a click changes nothing: ${el.kind} "${el.label}"');
      }
      await _restore();
    }
    if (await open() != null) {
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await uxSettle(t);
      await _errors(s, '$opener > (Enter)', 'Enter');
      await _restore();
    }
  }

  /// An entry with something to do.
  static bool _row(MenuEntry e) => e.label != null && e.enabled && !e.heading && (e.onTap != null || e.submenu != null);

  /// An entry whose row takes a click (the menu closes at any enabled entry).
  static bool _clicks(MenuEntry e) => e.label != null && e.enabled;

  /// Lists the entries of a menu and runs every enabled one (a long list: the first, a middle and the last).
  Future<void> _menu(UxScene s, String opener, String how, UxMenu menu) async {
    final leaves = <List<int>>[];
    void list(List<MenuEntry> entries, String at, List<int> path, int depth) {
      final live = <int>[];
      for (var i = 0; i < entries.length; i++) {
        final e = entries[i];
        if (e.label == null) {
          continue;
        }
        final name = '$at > ${e.label}';
        final kind = e.heading ? 'menu-heading' : (e.submenu != null ? 'menu-sub' : (e.checked != null ? 'menu-check' : 'menu-entry'));
        rows.add(<String>[s.window, name, kind, e.label!, e.enabled ? 'enabled' : 'disabled']);
        if (e.submenu != null && e.enabled && depth < 2) {
          list(e.submenu!, name, <int>[...path, i], depth + 1);
        } else if (_row(e)) {
          live.add(i);
        }
        // (the current value of a list of choices has nothing to do)
        if (e.enabled && !e.heading && e.onTap == null && e.submenu == null && !e.selected && e.checked != true) {
          _defect(s, name, 'dead', 'an enabled menu entry without an action');
        }
      }
      final pick = live.length <= 24 ? live : <int>[live.first, live[1], live[live.length ~/ 2], live.last];
      for (final i in pick) {
        leaves.add(<int>[...path, i]);
      }
    }

    final at = how == 'right' ? '$opener (right click)' : opener;
    list(menu.entries, at, const <int>[], 0);
    if (!s.deep) {
      return;
    }
    for (final path in leaves) {
      final inv = await _fresh(s);
      final el = inv.byName(opener);
      if (el?.point == null) {
        return;
      }
      how == 'right' ? await _rightClick(_rightAt[opener] ?? el!.point!) : await _tap(el!.point!);
      var entries = uxInventory(t).menus.lastOrNull?.entries;
      if (entries == null) {
        _defect(s, at, 'unstable', 'the menu did not open again');
        await _restore();
        return;
      }
      var name = at;
      var known = <Element>{};
      var ok = true;
      // the value a box shows already: choosing it again changes nothing
      var chosen = false;
      for (var d = 0; d < path.length && ok; d++) {
        final i = path[d];
        if (i >= entries!.length) {
          ok = false;
          break;
        }
        name = '$name > ${entries[i].label}';
        chosen = entries[i].selected || entries[i].checked == true;
        final layer = uxInventory(t).menus.lastOrNull?.element;
        final panel = layer == null ? const <Element>[] : <Element>[for (final r in uxMenuRows(layer)) if (!known.contains(r)) r];
        final live = <int>[for (var k = 0; k < entries.length; k++) if (_clicks(entries[k])) k];
        final at = live.indexOf(i);
        if (panel.length != live.length || at < 0) {
          _defect(s, name, 'menu-rows', 'the menu shows ${panel.length} rows that take a click for ${live.length} enabled entries');
          ok = false;
          break;
        }
        known = <Element>{...known, ...panel};
        final row = panel[at];
        await Scrollable.ensureVisible(row, alignment: 0.5);
        await t.pump();
        final box = row.renderObject! as RenderBox;
        await _tap(box.localToGlobal(box.size.center(Offset.zero)));
        entries = entries[i].submenu;
      }
      if (ok) {
        _doing = name;
        await _errors(s, name, 'click');
        final now = uxInventory(t);
        if (uxDiff(await uxShot(t), _basePic) == 0 && world.digest() == _baseDigest && now.open == _baseOpen && now.menus.isEmpty) {
          if (!chosen) {
            _defect(s, name, 'dead', 'the menu entry changes nothing');
          }
        } else if (now.menus.isNotEmpty) {
          _defect(s, name, 'menu-stays', 'the menu is still open after its entry was clicked');
        }
        if (now.open > _baseOpen) {
          final standIn = now.standIns.isNotEmpty && !_baseStandIn;
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await uxSettle(t);
          await _errors(s, name, 'Esc');
          if (!standIn && uxInventory(t).open > _baseOpen) {
            _defect(s, name, 'esc', 'what the entry opened stays open after Esc');
          }
        }
      }
      await _restore();
    }
  }

  /// Writes the inventory and the defects of the look into [out].
  void write() {
    final dir = out;
    if (dir == null) {
      return;
    }
    Directory(dir).createSync(recursive: true);
    String cell(String s) => uxAscii(s.replaceAll(RegExp(r'[\t\r\n]+'), ' '));
    File('$dir/ux-inventory-${lookFile(look)}${part.isEmpty ? '' : '.$part'}.tsv').writeAsStringSync(
      '${<String>['window\telement\tkind\tlabel\tstate', for (final r in rows) r.map(cell).join('\t')].join('\n')}\n',
    );
    File('$dir/ux-defects-${lookFile(look)}${part.isEmpty ? '' : '.$part'}.tsv').writeAsStringSync(
      '${<String>['look\twindow\telement\tcheck\tdetail', for (final d in defects) <String>[d.look, d.window, d.element, d.check, d.detail].map(cell).join('\t')].join('\n')}\n',
    );
  }
}

/// The whole crawl of [look] as one test body: every scene, then the verdict against ux_known.tsv.
Future<void> uxCrawlLook(WidgetTester t, String look, {List<UxScene> scenes = uxScenes, String part = ''}) async {
  final out = Platform.environment['UX_OUT'];
  final run = UxRun(t, look, out: out, part: part);
  uxSeams(t, run.fx, run.log);
  addTearDown(t.view.reset);
  final sw = Stopwatch()..start();
  // nothing real: a TCP socket the app opens or listens on is refused and fails the crawl. (Dart has no such hook for
  // UDP sockets and Process.start: there the fakes of uxSeams and uxOpen are the guard, checked below.)
  final real = <String>[];
  Never refuse(String what) {
    real.add(what);
    throw SocketException('the UX crawler reaches no real network: $what');
  }

  run.hook();
  await IOOverrides.runZoned(
    () async {
      for (final s in scenes) {
        final at = sw.elapsedMilliseconds;
        await run.scene(s);
        if (out != null) {
          // ignore: avoid_print
          print('UX $look ${s.window}: ${sw.elapsedMilliseconds - at} ms, ${run.steps} steps, ${run.opens} opens, ${run.defects.length} defects');
        }
      }
      await run.close();
    },
    socketConnect: (host, port, {sourceAddress, int sourcePort = 0, Duration? timeout}) => refuse('connect $host:$port'),
    socketStartConnect: (host, port, {sourceAddress, int sourcePort = 0}) => refuse('connect $host:$port'),
    serverSocketBind: (address, port, {int backlog = 0, bool v6Only = false, bool shared = false}) => refuse('listen $address:$port'),
  );
  run.unhook();
  expect(real, isEmpty, reason: 'the crawler reached the real network');
  // the seams are still the fakes: no click swapped a real launcher, desktop or shell back in
  expect(DesktopPlatform.current, isA<FakeDesk>(), reason: 'the desktop seam is the fake (file dialogs, folders, links)');
  expect(uxFakeSys(), isTrue, reason: 'game actions (shortcut, open folder, start) go to the fake');
  if (part == 'servers' && (Platform.environment['UX_SCENES'] ?? '').isEmpty) {
    // a double click on a server row joins: the start must have arrived at the fake launcher
    expect(run.launched, greaterThan(0), reason: 'joins of the crawl end in the fake launcher');
  }
  run.write();
  final known = uxKnown();
  final windows = <String>{for (final s in scenes) s.window};
  String any(UxDefect d) => '*\t${d.window}\t${d.element}\t${d.check}';
  final fresh = <UxDefect>[for (final d in run.defects) if (!known.containsKey(d.key) && !known.containsKey(any(d))) d];
  final found = <String>{for (final d in run.defects) ...<String>[d.key, any(d)]};
  final stale = <UxKnown>[for (final k in known.values) if ((k.look == look || k.look == '*') && windows.contains(k.window) && !found.contains(k.key)) k];
  // ignore: avoid_print
  print('UX $look: ${run.rows.length} elements, ${run.steps} steps, ${run.opens} opens, ${run.launched} fake starts, ${run.defects.length} defects (${fresh.length} new, ${stale.length} gone), ${sw.elapsed.inSeconds} s');
  if (stale.isNotEmpty) {
    // ignore: avoid_print
    print('UX GONE (fixed? take the lines out of test/ux/ux_known.tsv):\n  ${stale.map((k) => '${k.id}\t${k.key}').join('\n  ')}');
  }
  if (Platform.environment['UX_STRICT'] == '1') {
    expect(stale, isEmpty, reason: 'known defects that no longer show');
  }
  expect(fresh.map((d) => d.toString()).toList(), isEmpty, reason: 'new UX defects in $look: fix them, or enter them in test/ux/ux_known.tsv with a finding id');
}

/// The element to operate for a defect at [k]: the opener of a menu entry, the window for a scene check.
String _recheckTarget(UxKnown k) {
  const whole = <String>{'cut', 'cut-min', 'cut-big', 'overlap', 'overlap-min', 'overlap-big', 'no-key', 'no-tab', 'no-window'};
  if (whole.contains(k.check) || k.element == '(window)' || k.check.startsWith('error')) {
    return '(window)';
  }
  return k.element.split(' > ').first.replaceAll(RegExp(r' \((right click|double click|key)\)$'), '');
}

/// Operates the elements of [lines] again in their looks and windows; the lines whose defect still shows.
Future<List<String>> uxRecheck(WidgetTester t, List<UxKnown> lines) async {
  final still = <String>[];
  // look, then window: the elements to operate there
  final todo = <String, Map<String, Set<String>>>{};
  for (final k in lines) {
    for (final look in k.look == '*' ? uxLooks : <String>[k.look]) {
      ((todo[look] ??= <String, Set<String>>{})[k.window] ??= <String>{}).add(_recheckTarget(k));
    }
  }
  final fx = <String>[];
  final log = <String>[];
  uxSeams(t, fx, log);
  addTearDown(t.view.reset);
  for (final look in todo.keys) {
    final run = UxRun(t, look, fx: fx, log: log)..hook();
    for (final s in uxScenes) {
      final only = todo[look]![s.window];
      if (only != null) {
        await run.scene(s, only: only);
      }
    }
    await run.close();
    run.unhook();
    for (final k in lines) {
      if (k.look != '*' && k.look != look) {
        continue;
      }
      if (run.defects.any((d) => d.window == k.window && d.element == k.element && d.check == k.check)) {
        still.add('$look | ${k.window} | ${k.element} | ${k.check}');
      }
    }
  }
  return still;
}

/// The tag of the crawler's tests (declared in app/dart_test.yaml): `tools/check.ps1 -Quick` leaves them out
/// (`--exclude-tags ux-crawl`), the full check and `-Quick -Crawl` run them.
const String uxCrawlTag = 'ux-crawl';

/// The crawler tests of one look: the Servers window, the further windows, the dialogs. `UX_SCENES=a,b` runs only
/// those windows; `UX_OUT=DIR` writes the inventory, the defects and pictures of defects there.
void uxCrawlMain(String look) {
  final pick = (Platform.environment['UX_SCENES'] ?? '').split(',').where((s) => s.isNotEmpty).toSet();
  bool want(UxScene s) => pick.isEmpty || pick.contains(s.window);
  final servers = <UxScene>[for (final s in uxScenes) if (!s.overlay && want(s)) s];
  final overlays = <UxScene>[for (final s in uxScenes) if (s.overlay && want(s)) s];
  final windows = <UxScene>[for (final s in overlays) if (!s.show.startsWith('dialog-')) s];
  final dialogs = <UxScene>[for (final s in overlays) if (s.show.startsWith('dialog-')) s];
  const long = Timeout(Duration(minutes: 30));
  if (servers.isNotEmpty) {
    testWidgets('13 S56a UX crawler, $look: the Servers window, every tab and band', timeout: long, tags: uxCrawlTag, (t) => uxCrawlLook(t, look, scenes: servers, part: 'servers'));
  }
  if (windows.isNotEmpty) {
    testWidgets('13 S56a UX crawler, $look: Games, Game Options, Settings, Server info and the questions', timeout: long, tags: uxCrawlTag, (t) => uxCrawlLook(t, look, scenes: windows, part: 'windows'));
  }
  if (dialogs.isNotEmpty) {
    testWidgets('13 S56a UX crawler, $look: Add a game and the Games dialogs', timeout: long, tags: uxCrawlTag, (t) => uxCrawlLook(t, look, scenes: dialogs, part: 'dialogs'));
  }
}
