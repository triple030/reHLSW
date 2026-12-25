// The UX inventory (13 S56a, design rules): every element of the widget tree a user can operate, with a stable name.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart';

/// Widgets that are one control whatever they are built from: type name to kind.
const Map<String, String> uxSemantic = <String, String>{
  'SkinButton': 'button',
  'SmallButton': 'button',
  'OldButton': 'button',
  'PxButton': 'button',
  'WinToolButton': 'tool',
  'CheckBox': 'check',
  'CheckLabel': 'check',
  'PxCheck': 'check',
  'ToggleSwitch': 'toggle',
  'SkinSwitch': 'toggle',
  'BandToggle': 'toggle',
  'RadioOption': 'radio',
  'Segment': 'segment',
  'ComboBox': 'combo',
  'ChoiceBox': 'combo',
  'GamePicker': 'combo',
  'SkinField': 'field',
  'SplitHandle': 'splitter',
  'BandSplitter': 'splitter',
  'ColumnGrip': 'splitter',
  'SkinSlider': 'slider',
  'LaneBar': 'scrollbar',
  'ScrollBar2003': 'scrollbar',
  'ScrollBar0507': 'scrollbar',
  '_CaptionButton': 'caption',
  'CaptionButton2003': 'caption',
  '_NavItem': 'nav',
  '_HeaderCell': 'column',
  '_ServerRow': 'row',
  'Tab2003': 'tab',
  '_Classic2003Tab': 'tab',
  '_ClassicKitTab': 'tab',
};

/// Kinds that take everything inside them as their own (a button's parts are no controls of their own).
const Set<String> uxLeaf = <String>{'button', 'tool', 'check', 'toggle', 'radio', 'segment', 'combo', 'field', 'splitter', 'slider', 'scrollbar', 'caption', 'tab', 'column', 'nav'};

/// Kinds a click need not change anything visible for (areas, drags, text fields).
const Set<String> uxPassive = <String>{'pointer', 'drag', 'area', 'scrollbar', 'splitter', 'slider', 'field', 'list', 'scrim'};

/// Kinds the Tab key must reach (13 S56a).
const Set<String> uxTabKinds = <String>{'button', 'tool', 'check', 'toggle', 'radio', 'segment', 'combo', 'field', 'tab', 'nav', 'interactive', 'keytap', 'menu-word', 'game'};

/// Key prefixes that say what an element is.
const Map<String, String> _keyKinds = <String, String>{
  'tab:': 'tab',
  'classic-tab:': 'tab',
  'settings-tab:': 'tab',
  'rcon-tab:': 'tab',
  'row:': 'row',
  'header:': 'column',
  'win-menu:': 'menu-word',
  'classic-menu:': 'menu-word',
  'win-tool:': 'tool',
  'game:': 'game',
  'modal-scrim': 'scrim',
};

/// One operable element.
class UxEl {
  UxEl(this.element, this.kind);
  final Element element;
  String kind;
  String name = '';
  String label = '';
  bool enabled = true;

  /// A right click is offered (a detector with a secondary callback).
  bool secondary = false;

  /// A double click is offered.
  bool doubleTap = false;

  /// The element it lies in.
  UxEl? owner;

  /// The part that takes the click; null: the element itself.
  Element? core;

  /// Separate elements inside this one.
  final List<UxEl> nested = <UxEl>[];

  /// The overlay entry it lies in: 1 the window, 2 and up what is open over it.
  int layer = 1;
  Rect rect = Rect.zero;

  UxInventory? _inv;
  bool _pointDone = false, _focusDone = false;
  Offset? _point;
  FocusNode? _focus;

  /// Where a click lands on it and on nothing inside or over it; null: not reachable now.
  Offset? get point {
    if (!_pointDone) {
      _pointDone = true;
      _point = _inv?._pointOf(this);
    }
    return _point;
  }

  /// Its keyboard stop.
  FocusNode? get focus {
    if (!_focusDone) {
      _focusDone = true;
      _focus = _focusIn(element, <Element>{for (final n in nested) n.element});
    }
    return _focus;
  }
  String? _ownKey;
  String? _nearKey;

  String get type => element.widget.runtimeType.toString();

  @override
  String toString() => '$kind $name "$label"${enabled ? '' : ' (off)'}';
}

/// An open menu: its entries as given to showMenuAt.
class UxMenu {
  UxMenu(this.element, this.entries);
  final Element element;
  final List<MenuEntry> entries;
}

/// What is on screen now.
class UxInventory {
  UxInventory(this._t);
  final WidgetTester _t;
  final List<UxEl> all = <UxEl>[];
  final List<UxMenu> menus = <UxMenu>[];

  /// Overlay entries of the app.
  int layers = 0;

  /// The entry the Servers window lies in: what has a higher layer is open over it.
  int mainLayer = 0;

  /// Layers of the stand-ins of real top-level windows (Games, Settings, Server info inside the Servers window where
  /// there is no runner): what a real window does at Esc or a second click is the runner's, not theirs.
  final Set<int> standIns = <int>{};
  final Map<Element, int> _entries = <Element, int>{};

  /// The overlay entry [e] lies in.
  int layerOf(Element e) {
    var out = _entries[e] ?? 0;
    if (out == 0) {
      e.visitAncestorElements((a) {
        out = _entries[a] ?? 0;
        return out == 0;
      });
    }
    return out;
  }

  Offset? _pointOf(UxEl el) {
    final t = _t;
    final view = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
    final ro = el.element.renderObject;
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) {
      return null;
    }
    final click = el.core?.renderObject;
    final box = click is RenderBox && click.attached && click.hasSize ? click : ro;
    final r = (box.localToGlobal(Offset.zero) & box.size).intersect(view);
    if (r.width < 1 || r.height < 1) {
      return null;
    }
    final inside = <RenderObject>[
      for (final n in el.nested)
        if (n.element.renderObject case final RenderObject x) x,
    ];
    final tries = <Offset>[
      r.center,
      Offset(r.left + r.width * 0.25, r.center.dy),
      Offset(r.left + r.width * 0.75, r.center.dy),
      Offset(r.center.dx, r.top + r.height * 0.25),
      Offset(r.center.dx, r.top + r.height * 0.75),
      Offset(r.left + 3, r.top + 3),
      Offset(r.right - 3, r.top + 3),
      Offset(r.left + 3, r.bottom - 3),
      Offset(r.right - 3, r.bottom - 3),
      Offset(r.left + 10, r.top + 10),
      Offset(r.right - 10, r.bottom - 10),
    ];
    for (final p in tries) {
      if (!r.contains(p)) {
        continue;
      }
      final hit = t.hitTestOnBinding(p);
      var mine = false, theirs = false;
      for (final h in hit.path) {
        final target = h.target;
        if (target is! RenderObject) {
          continue;
        }
        if (_under(target, ro)) {
          mine = true;
          for (final x in inside) {
            if (_under(target, x)) {
              theirs = true;
            }
          }
        }
      }
      // what lies over it takes the click first: the deepest hit must be inside the element
      // (a text under the point adds its span before its paragraph)
      final first = hit.path.map((h) => h.target).whereType<RenderObject>().firstOrNull;
      if (mine && !theirs && first != null && _under(first, ro)) {
        return p;
      }
    }
    // a list row draws only its cells: between them the click lands in the list, which finds the row by its place
    if (el.kind == 'row' && r.contains(r.center)) {
      final first = t.hitTestOnBinding(r.center).path.map((h) => h.target).whereType<RenderObject>().firstOrNull;
      if (first != null && _under(ro, first)) {
        return r.center;
      }
    }
    return null;
  }

  /// Elements a click reaches now.
  List<UxEl> get reachable => <UxEl>[
    for (final e in all)
      if (e.point != null) e,
  ];

  /// The element of that name; of two (one in the window, one in what is open over it) the upper one.
  UxEl? byName(String name) {
    for (final e in all.reversed) {
      if (e.name == name) {
        return e;
      }
    }
    return null;
  }

  /// Layers that are only the marks of a text selection (handles, the system's own tool bar): no window.
  final Set<int> selection = <int>{};

  /// Layers that show something: the window and what is open over it.
  int get open => layers - selection.length;
}

bool _tapLike(GestureDetector g) =>
    g.onTap != null ||
    g.onTapDown != null ||
    g.onTapUp != null ||
    g.onDoubleTap != null ||
    g.onDoubleTapDown != null ||
    g.onLongPress != null ||
    _secondary(g);

bool _secondary(GestureDetector g) => g.onSecondaryTap != null || g.onSecondaryTapDown != null || g.onSecondaryTapUp != null;

bool _dragLike(GestureDetector g) =>
    g.onPanStart != null ||
    g.onPanUpdate != null ||
    g.onPanDown != null ||
    g.onHorizontalDragStart != null ||
    g.onHorizontalDragUpdate != null ||
    g.onVerticalDragStart != null ||
    g.onVerticalDragUpdate != null;

/// Which fields a widget type has (asked once per type: a missing one throws).
final Map<Type, Map<String, bool>> _has = <Type, Map<String, bool>>{};

String? _field(Object w, String f) {
  final has = _has.putIfAbsent(w.runtimeType, () => <String, bool>{});
  if (has[f] == false) {
    return null;
  }
  try {
    final d = w as dynamic;
    // ignore: avoid_dynamic_calls
    final Object? v = switch (f) {
      // ignore: avoid_dynamic_calls
      'label' => d.label,
      // ignore: avoid_dynamic_calls
      'tip' => d.tip,
      // ignore: avoid_dynamic_calls
      'text' => d.text,
      // ignore: avoid_dynamic_calls
      'title' => d.title,
      // ignore: avoid_dynamic_calls
      'value' => d.value,
      // ignore: avoid_dynamic_calls
      'hint' => d.hint,
      _ => null,
    };
    has[f] = true;
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  } on NoSuchMethodError {
    has[f] = false;
    return null;
  }
}

String? _tipOf(Widget w) {
  if (w is HoverTip) {
    try {
      final m = w.message();
      return m == null || m.trim().isEmpty ? null : m.trim();
    } on Object {
      return null;
    }
  }
  return null;
}

/// [s] in ASCII for the crawler's files and its baseline: any other character as its code (`<bb>`).
String uxAscii(String s) {
  if (!s.codeUnits.any((u) => u > 126 || u < 32)) {
    return s;
  }
  final b = StringBuffer();
  for (final u in s.codeUnits) {
    if (u > 126 || u < 32) {
      b.write('<${u.toRadixString(16)}>');
    } else {
      b.writeCharCode(u);
    }
  }
  return b.toString();
}

String _clean(String s) {
  final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length > 60 ? '${one.substring(0, 57)}...' : one;
}

/// The visible words of [e]'s subtree (texts, painted labels, tool tips), at most a few.
List<String> uxTexts(Element e, {int max = 6}) {
  final out = <String>[];
  var nodes = 0;
  void walk(Element x, int depth) {
    if (out.length >= max || depth > 40 || ++nodes > 400) {
      return;
    }
    final w = x.widget;
    String? s;
    if (w is RichText) {
      s = w.text.toPlainText();
    } else if (w is Label) {
      s = w.text;
    } else if (w is HoverTip) {
      s = _tipOf(w);
    } else if (w is! Text && w is! EditableText) {
      s = _field(w, 'label') ?? _field(w, 'tip');
      if (s == null) {
        final tn = w.runtimeType.toString();
        if (tn.startsWith('Px') || tn.startsWith('Old') || tn == 'Text0507') {
          s = _field(w, 'text');
        }
      }
    }
    if (s != null && s.trim().isNotEmpty && !out.contains(s.trim())) {
      out.add(s.trim());
      if (w is Label || w is! RichText) {
        // the painted or built text below repeats it
        if (w is! HoverTip) {
          return;
        }
      }
    }
    x.debugVisitOnstageChildren((c) => walk(c, depth + 1));
  }

  walk(e, 0);
  return out;
}

FocusNode? _focusIn(Element e, Set<Element> stop) {
  FocusNode? out;
  void walk(Element x, int depth) {
    if (out != null || depth > 30 || (depth > 0 && stop.contains(x))) {
      return;
    }
    final w = x.widget;
    if (w is EditableText) {
      out = w.focusNode;
      return;
    }
    if (w is Focus && w is! FocusScope && x is StatefulElement) {
      try {
        // ignore: avoid_dynamic_calls
        final Object? n = (x.state as dynamic).focusNode;
        if (n is FocusNode && n.canRequestFocus && !n.skipTraversal) {
          out = n;
          return;
        }
      } on NoSuchMethodError {
        // not a focus state
      }
    }
    x.debugVisitOnstageChildren((c) => walk(c, depth + 1));
  }

  walk(e, 0);
  return out;
}

bool _under(RenderObject? r, RenderObject top) {
  for (var x = r, i = 0; x != null && i < 400; x = x.parent, i++) {
    if (identical(x, top)) {
      return true;
    }
  }
  return false;
}

/// Lists what the tree holds now. [t] gives the hit tests: an element is reachable when a click at one of its points
/// lands in it and in no separate element inside it.
UxInventory uxInventory(WidgetTester t) {
  final inv = UxInventory(t);
  final claimed = <String>{};

  void visit(Element e, UxEl? owner, String? nearKey, int nearDepth, int layer, int tip) {
    final w = e.widget;
    final tn = w.runtimeType.toString();
    if (tn == '_OverlayEntryWidget') {
      inv.layers++;
      layer = inv.layers;
      inv._entries[e] = layer;
    } else if (tn == 'ServersWindow') {
      inv.mainLayer = layer;
    } else if (tn == 'GamesWindow' || tn == 'SettingsHost' || tn == 'ServerInfoWindow') {
      if (layer != inv.mainLayer) {
        inv.standIns.add(layer);
      }
    } else if (tn == '_SelectionToolbarWrapper' || tn == '_SelectionHandleOverlay' || tn == '_CaptureAll') {
      inv.selection.add(layer);
    }
    if (w is HoverTip) {
      tip = 0;
    } else if (w is Listener && tip < 8) {
      // the tool tip's own listener (it hides the tip at a click): no control
      e.debugVisitOnstageChildren((c) => visit(c, owner, nearKey, nearDepth + 1, layer, 99));
      return;
    }
    if (tn == '_MenuLayer') {
      try {
        // ignore: avoid_dynamic_calls
        inv.menus.add(UxMenu(e, List<MenuEntry>.of((w as dynamic).entries as List<MenuEntry>)));
      } on Object {
        // another shape of the layer: no entries known
      }
      return;
    }
    final k = w.key;
    final own = k is ValueKey<String> ? k.value : null;
    if (own != null) {
      nearKey = own;
      nearDepth = 0;
    }
    var next = owner;
    String? kind = uxSemantic[tn];
    var raw = false;
    if (kind == null) {
      if (w is Interactive) {
        kind = 'interactive';
        raw = true;
      } else if (w is KeyTap && w.onTap != null) {
        kind = 'keytap';
        raw = true;
      } else if (w is GestureDetector && (_tapLike(w) || _dragLike(w))) {
        kind = _tapLike(w) ? 'gesture' : 'drag';
        raw = true;
      } else if (w is Listener && (w.onPointerDown != null || w.onPointerUp != null)) {
        kind = 'pointer';
        raw = true;
      } else if (w is EditableText) {
        kind = 'field';
        raw = true;
      }
    }
    if (kind != null) {
      final leafOwner = owner != null && uxLeaf.contains(owner.kind);
      // a raw part directly under a control is its click part: the detector of an Interactive, the box of a KeyTap
      final part = owner != null && raw && owner.core == null && w is! Interactive && w is! KeyTap;
      final keyTapChild = owner != null && owner.element.widget is KeyTap && owner.core == null && w is Interactive && w.onTap == null;
      if (leafOwner || part || keyTapChild) {
        owner.core ??= raw ? e : null;
        if (w is GestureDetector && _secondary(w)) {
          owner.secondary = true;
        }
        if ((w is GestureDetector && w.onDoubleTap != null) || (w is Interactive && w.onDoubleTap != null)) {
          owner.doubleTap = true;
        }
        owner._ownKey ??= own;
      } else {
        final el = UxEl(e, kind)
          ..layer = layer
          .._ownKey = own
          .._nearKey = nearDepth <= 3 ? nearKey : null;
        el.owner = owner;
        if (w is Interactive) {
          el.enabled = w.onTap != null || w.onDoubleTap != null;
          el.doubleTap = w.onDoubleTap != null;
        } else if (w is GestureDetector) {
          el.secondary = _secondary(w);
          el.doubleTap = w.onDoubleTap != null;
          el.core = e;
        } else if (w is Listener || w is EditableText) {
          el.core = e;
          if (w is EditableText) {
            // a field that takes no typing is off, as a control holding one (a disabled field: no Tab stop wanted)
            el.enabled = !w.readOnly;
          }
        }
        owner?.nested.add(el);
        inv.all.add(el);
        next = el;
      }
    }
    e.debugVisitOnstageChildren((c) => visit(c, next, nearKey, nearDepth + 1, layer, tip + 1));
  }

  t.binding.rootElement!.debugVisitOnstageChildren((c) => visit(c, null, null, 99, 0, 99));

  // enabled: a control whose click part takes no click is off
  for (final el in inv.all) {
    final w = el.element.widget;
    if (uxSemantic.containsKey(el.type) && w is! Interactive) {
      var on = false, any = false;
      final stop = <Element>{for (final n in el.nested) n.element};
      void walk(Element x, int depth) {
        if (on || depth > 30 || stop.contains(x)) {
          return;
        }
        final xw = x.widget;
        if (xw is Interactive) {
          // its own parts below (hover, pressed) take pointers whether it is on or off
          any = true;
          on = xw.onTap != null || xw.onDoubleTap != null;
          return;
        } else if (xw is KeyTap) {
          any = true;
          on = xw.onTap != null;
        } else if (xw is GestureDetector && (_tapLike(xw) || _dragLike(xw))) {
          any = true;
          on = true;
        } else if (xw is Listener && (xw.onPointerDown != null || xw.onPointerUp != null)) {
          any = true;
          on = true;
        } else if (xw is EditableText) {
          any = true;
          on = !xw.readOnly;
        }
        x.debugVisitOnstageChildren((c) => walk(c, depth + 1));
      }

      // a field is off when its text takes no typing, whatever part above it takes pointers (a disabled field: no Tab
      // stop wanted)
      EditableText? edit;
      void findEdit(Element x, int depth) {
        if (edit != null || depth > 30) {
          return;
        }
        final xw = x.widget;
        if (xw is EditableText) {
          edit = xw;
          return;
        }
        x.debugVisitOnstageChildren((c) => findEdit(c, depth + 1));
      }

      if (el.kind == 'field') {
        findEdit(el.element, 0);
      }
      if (edit != null) {
        el.enabled = !edit!.readOnly;
        continue;
      }
      walk(el.element, 0);
      // a painted part without a click part of its own (its parent takes the click) counts as on; a button, check
      // box or tab without one is off
      el.enabled = on || (!any && const <String>{'caption', 'scrollbar', 'splitter', 'slider', 'column', 'row', 'nav'}.contains(el.kind));
    }
  }

  // names, labels, kinds by key
  final count = <String, int>{};
  for (final el in inv.all) {
    final w = el.element.widget;
    final texts = uxTexts(el.element);
    var label = _field(w, 'label') ?? _field(w, 'tip') ?? (el.kind == 'combo' ? _field(w, 'value') : null) ?? '';
    if (label.isEmpty) {
      el.element.visitAncestorElements((a) {
        final tip = _tipOf(a.widget);
        if (tip != null) {
          label = tip;
        }
        return tip == null && uxSemantic[a.widget.runtimeType.toString()] == null && a.widget is! Interactive;
      });
    }
    if (label.isEmpty) {
      label = texts.join(' ');
    }
    el.label = _clean(label);
    var key = el._ownKey;
    if (key == null && el._nearKey != null && !claimed.contains(el._nearKey)) {
      key = el._nearKey;
    }
    if (key != null) {
      claimed.add(key);
      for (final p in _keyKinds.entries) {
        if (key.startsWith(p.key)) {
          el.kind = p.value;
        }
      }
    }
    final up = el.owner;
    var name = key ?? (up != null && (up._ownKey != null || up._nearKey != null) && !up.name.contains('/')
        ? '${up.name}/${el.kind}'
        : (el.label.isNotEmpty ? '${el.kind}:${el.label}' : '${el.kind}@${el.type}'));
    // what is open over the window counts its own names: they do not move with the window under it
    final counter = el.layer > inv.mainLayer ? 'over|$name' : name;
    final n = count[counter] = (count[counter] ?? 0) + 1;
    if (n > 1) {
      name = '$name#$n';
    }
    el.name = name;
  }

  // rects; click points and keyboard stops are found when asked for
  for (final el in inv.all) {
    el._inv = inv;
    final ro = el.element.renderObject;
    if (ro is RenderBox && ro.attached && ro.hasSize) {
      el.rect = ro.localToGlobal(Offset.zero) & ro.size;
    }
    if (el.nested.isNotEmpty && !uxSemantic.containsKey(el.type) && (el.kind == 'pointer' || el.kind == 'gesture' || el.kind == 'drag')) {
      el.kind = 'area';
    }
  }
  return inv;
}

/// The rows of the open menu [of] (its panels: the menu and its open submenus) that take a click, in their order.
List<Element> uxMenuRows(Element of) => find
    .descendant(of: find.byElementPredicate((e) => identical(e, of)), matching: find.byType(Interactive))
    .evaluate()
    .where((e) => (e.widget as Interactive).onTap != null)
    .toList();

/// Labels that do not fit their room (the rule of min_width_text_test: data of the server list may end early), only
/// those [where] takes.
List<String> uxCutLabels(WidgetTester t, bool Function(Element e) where) {
  final out = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final rp = e.renderObject;
    if (rp is! RenderParagraph || !rp.hasSize || !rp.attached || !where(e)) {
      continue;
    }
    final text = rp.text.toPlainText();
    if (text.trim().isEmpty) {
      continue;
    }
    // a text that wraps is cut only when it has more lines than it may show
    if (rp.softWrap && (rp.maxLines == null || rp.maxLines! > 1)) {
      if (rp.didExceedMaxLines) {
        final at = rp.localToGlobal(Offset.zero);
        out.add('"$text" has more lines than its ${rp.maxLines} at ${at.dx.round()},${at.dy.round()}');
      }
      continue;
    }
    var data = false;
    e.visitAncestorElements((a) {
      final k = a.widget.key;
      if (k is ValueKey && '${k.value}'.startsWith(RegExp('(header:|row:|server-list|list:)'))) {
        data = true;
        return false;
      }
      return true;
    });
    if (data) {
      continue;
    }
    final need = rp.getMaxIntrinsicWidth(double.infinity);
    var room = rp.size.width;
    final self = rp.localToGlobal(Offset.zero);
    RenderObject? p = rp.parent;
    while (p is RenderBox) {
      if (p is RenderClipRect || (p.size.width < room - 0.5 && p.size.width > 0 && p is! RenderFlex)) {
        final r = (p.localToGlobal(Offset.zero) & p.size).intersect(self & rp.size);
        if (r.width < room) {
          room = r.width < 0 ? 0 : r.width;
        }
      }
      p = p.parent;
    }
    if (need > room + 1) {
      out.add('"$text" needs ${need.toStringAsFixed(0)} has ${room.toStringAsFixed(0)} at ${self.dx.round()},${self.dy.round()}');
    }
  }
  return out;
}
