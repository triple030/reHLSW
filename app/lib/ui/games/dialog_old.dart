import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/install_row.dart';
import '../../core/lang.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart';
import '../classic/px_paint.dart';
import '../widgets/controls.dart' show Interactive, KeyTap, Pointer;
import '../widgets/menus.dart' show HoverTip;

export '../classic/old_parts.dart';

// The Games dialogs in the Original looks (08 GD14): the parts of the old app's install windows, measured in its
// pictures (`themes-after/LOOK/03-games`). reHLSW keeps the parts of `dialog_frame.dart`.

/// The old progress bar: [blocks] the install window's gold blocks (8 px, 2 px apart, 3 px in), else the solid olive
/// bar 2 px in.
class OldProgress extends StatelessWidget {
  const OldProgress({super.key, required this.look, required this.fraction, required this.blocks});

  final String look;
  final double fraction;
  final bool blocks;

  /// Gold blocks shown in a bar [width] wide.
  static int blockCount(double width, double fraction) => ((width - 6) / 10 * fraction.clamp(0, 1)).floor();

  @override
  Widget build(BuildContext context) {
    final k = OldInk.of(context, look);
    final v = fraction.isNaN ? 0.0 : fraction.clamp(0.0, 1.0);
    return PxCanvas(
      sig: (look, v, blocks, k),
      paint: (c, size) {
        final r = Offset.zero & size;
        paintOldWell(c, r, k);
        if (blocks) {
          for (var i = 0; i < blockCount(r.width, v); i++) {
            oldFill(c, k.gold, 3.0 + i * 10, 3, 8, r.height - 6);
          }
        } else if (v > 0) {
          oldFill(c, OldInk.olive, 2, 2, math.max(1, ((r.width - 4) * v).floorToDouble()), r.height - 4);
        }
      },
    );
  }
}

/// "Content hosting provided by:" box of the old install window: black, the gold framed mark, OFFICIAL RELEASE and the
/// host. Clickable when [onTap] is set, with a hover underline and URL tooltip.
class OldHost extends StatelessWidget {
  const OldHost({
    super.key,
    required this.look,
    required this.source,
    this.label = 'OFFICIAL RELEASE',
    this.url,
    this.onTap,
  });

  final String look;
  final String source;

  /// The word before the host (08 G61: DOWNLOAD FROM for an own client file).
  final String label;

  /// Destination URL shown in the hover tooltip when clickable.
  final String? url;

  /// Opens the release or provider page in the system browser.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final body = Interactive(
      key: const ValueKey<String>('dialog:host:link'),
      cursor: onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onTap: onTap,
      builder: (ctx, s) {
        final active = onTap != null && s != Pointer.rest;
        return PxCanvas(
          sig: (look, source, label, active),
          paint: (c, size) {
            oldFill(c, const Color(0xFF000000), 0, 0, size.width, size.height);
            const g = OldInk.hostGold;
            oldFill(c, g, 14, 13, 100, 2);
            oldFill(c, g, 14, 43, 100, 2);
            oldFill(c, g, 14, 15, 2, 28);
            oldFill(c, g, 112, 15, 2, 28);
            // the old mark word is drawn twice, 1 px apart (a bold look)
            PxPaint.text(c, look, 'REHLSW', g, 25, 35);
            PxPaint.text(c, look, 'REHLSW', g, 26, 35);
            PxPaint.text(c, look, label, g, 128, 33);
            final x = 128 + PxPaint.width(look, label) + 8;
            final fit = PxPaint.fit(look, source, size.width - x - 6, raw: true);
            PxPaint.text(c, look, fit, OldInk.hostName, x, 33, raw: true);
            if (active && fit.isNotEmpty) {
              oldFill(c, OldInk.hostName, x, 36, PxPaint.width(look, fit, raw: true), 1);
            }
          },
        );
      },
    );
    final tip = url;
    if (tip != null && tip.isNotEmpty && Overlay.maybeOf(context) != null) {
      return HoverTip(message: () => tip, child: body);
    }
    return body;
  }
}

/// One line of the old log: its text and whether it is an error (red).
typedef OldLine = ({String text, bool error});

/// The old log box (`LogBox`): sunken list area, lines of size 11 17 px apart from the baseline 16, 4 px in, white,
/// errors red, long lines wrapped (08 GD8); a scroll bar of the look while the rows overflow.
class OldLog extends StatefulWidget {
  const OldLog({super.key, required this.look, required this.lines, this.bold = const <int>{}});

  final String look;
  final List<OldLine> lines;

  /// Lines drawn bold (the game name of the news box).
  final Set<int> bold;

  static const double step = 17;

  /// A line broken at spaces to [width] in size 11 as the old log did: the pieces after the first indented, a word
  /// longer than the width (a path) cut.
  static List<String> wrap(String look, String s, double width) {
    double m(String t) => PxPaint.width(look, t, size: 11, raw: true);
    if (width < 60 || m(s) <= width) {
      return <String>[s];
    }
    final out = <String>[];
    var cur = '';
    for (final word0 in s.split(' ')) {
      var word = word0;
      final trial = cur.isEmpty ? word : '$cur $word';
      if (m(trial) <= width) {
        cur = trial;
        continue;
      }
      if (cur.isNotEmpty) {
        out.add(cur);
        cur = '  ';
      }
      while (m(cur + word) > width && word.length > 1) {
        // the longest head that fits, found by halving (one character at a time takes 60 ms on a 400 character line)
        var lo = 1, hi = word.length - 1;
        while (lo < hi) {
          final mid = (lo + hi + 1) ~/ 2;
          if (m(cur + word.substring(0, mid)) <= width) {
            lo = mid;
          } else {
            hi = mid - 1;
          }
        }
        final n = lo;
        out.add(cur + word.substring(0, n));
        cur = '  ';
        word = word.substring(n);
      }
      cur += word;
    }
    if (cur.trim().isNotEmpty) {
      out.add(cur);
    }
    return out;
  }

  @override
  State<OldLog> createState() => _OldLogState();
}

class _OldLogState extends State<OldLog> {
  /// The rows drawn for a box [width] wide: each line wrapped as the old log did (08 GD8).
  List<(String, bool, bool)> _rows(double width) => <(String, bool, bool)>[
    for (final (i, l) in widget.lines.indexed)
      // the whole line translated, then wrapped (13 S65)
      for (final piece in OldLog.wrap(widget.look, tr(l.text), math.max(60, width - 16)).take(200)) (piece, l.error, widget.bold.contains(i)),
  ];

  void _paintLines(Canvas c, List<(String, bool, bool)> rows, double width, double top, OldInk k) {
    for (var i = 0; i < rows.length; i++) {
      final y = top + i * OldLog.step;
      if (y > 100000) {
        break;
      }
      final (text, error, b) = rows[i];
      final t = PxPaint.fit(widget.look, text, width - 8, size: 11, bold: b, raw: true);
      PxPaint.text(c, widget.look, t, error ? OldInk.error : k.white, 4, y + 13, size: 11, bold: b, raw: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = OldInk.of(context, widget.look);
    return PxPanel(
      step: OldLog.step,
      contentHeight: (w) => 6 + _rows(w).length * OldLog.step,
      builder: (context, w) => PxCanvas(
        sig: (widget.lines, w, k),
        paint: (c, size) => _paintLines(c, _rows(w), w, 3, k),
      ),
    );
  }
}

/// The frame of an old dialog: 2003 inside another window gets its raised bevel.
Widget oldFrame(String? look, {required bool hosted, required Widget child}) {
  if (look == '2003' && !hosted) {
    return Stack(
      children: <Widget>[
        Positioned.fill(child: child),
        Positioned.fill(
          child: IgnorePointer(
            child: Builder(
              builder: (context) {
                final s = S3.of(context);
                return PxCanvas(sig: s, paint: (canvas, size) => Px.bevel(canvas, Offset.zero & size, s, raised: true));
              },
            ),
          ),
        ),
      ],
    );
  }
  return child;
}

/// One sub-line under an option row in the classic options list: plain note text ([page] null) or clickable source URL.
typedef OldSubLine = ({String text, String? page});

/// A row of the old options list (`CheckList`): heading, client (one choice), extra (check box) or web (a page, no box),
/// with the thin note and clickable source URL lines underneath.
class OldOption {
  OldOption(this.row);
  final InstallRow row;
  final List<OldSubLine> sub = <OldSubLine>[];

  bool get heading => row.kind == 'heading';

  /// Height in the list: headings and rows 20, each thin line 14 more.
  double get height => heading ? 20 : 20.0 + 14 * sub.length;
}

/// The old options list of the official install window: sunken, from 6 px in; group titles size 11 gold with a dim
/// line under them; rows 20 high with the 13 px box at 12, the name at 34 (gold for web-page links), the size right in
/// size 11; notes in size 10 dim and clickable source URLs in size 10 gold underneath each client and extra (08 GD14).
class OldOptionList extends StatefulWidget {
  const OldOptionList({super.key, required this.look, required this.options, required this.onRow, this.onLink, this.bare = false, this.onFocusRow});

  /// Inside a panel that draws the well and scrolls (08 GD5a).
  final bool bare;

  /// A row got the keyboard focus: its top and height in the list.
  final void Function(double y, double h)? onFocusRow;

  final String look;
  final List<OldOption> options;
  final ValueChanged<InstallRow> onRow;
  final ValueChanged<InstallRow>? onLink;

  /// The options of [rows]: notes and clickable source URL links go underneath their owning client or extra row.
  static List<OldOption> of(List<InstallRow> rows) {
    final out = <OldOption>[];
    for (final r in rows) {
      if (r.kind == 'note') {
        if (out.isNotEmpty && !out.last.heading) {
          out.last.sub.add((text: r.text, page: null));
        }
        continue;
      }
      if (r.kind == 'link') {
        if (out.isNotEmpty && !out.last.heading) {
          out.last.sub.add((text: r.text, page: r.page));
        }
        continue;
      }
      out.add(OldOption(r));
    }
    return out;
  }

  /// The list's height: 6 above, 4 below.
  static double heightOf(List<OldOption> options) => options.fold(6.0, (h, o) => h + o.height) + 4;

  @override
  State<OldOptionList> createState() => _OldOptionListState();
}

class _OldOptionListState extends State<OldOptionList> {
  (int, int)? _hoverLink;
  String? _hoverUrl;

  double _nameMax(double w, InstallRow r) => math.max(40, w - 12 - PxPaint.width(widget.look, r.size, size: 11) - 34 - 14);

  (int, int, String)? _linkAt(Offset pos, double w) {
    var y = 6.0;
    for (var i = 0; i < widget.options.length; i++) {
      final o = widget.options[i];
      if (pos.dy >= y && pos.dy < y + o.height) {
        if (o.heading) {
          return null;
        }
        final r = o.row;
        if (r.kind == 'web') {
          final page = r.page;
          if (page == null || page.isEmpty) {
            return null;
          }
          final name = PxPaint.fit(widget.look, r.text, _nameMax(w, r));
          final onName = pos.dy < y + 20 && pos.dx >= 34 && pos.dx < 34 + PxPaint.width(widget.look, name, raw: true);
          return onName ? (i, -1, page) : null;
        }
        if (pos.dy >= y + 20) {
          final subIdx = ((pos.dy - (y + 20)) / 14).floor();
          if (subIdx >= 0 && subIdx < o.sub.length) {
            final sub = o.sub[subIdx];
            final page = sub.page;
            if (page != null && page.isNotEmpty) {
              final fit = PxPaint.fit(widget.look, sub.text, math.max(40, w - 46), size: 10, raw: true);
              if (pos.dx >= 34 && pos.dx < 34 + PxPaint.width(widget.look, fit, size: 10, raw: true)) {
                return (i, subIdx, page);
              }
            }
          }
        }
        return null;
      }
      y += o.height;
    }
    return null;
  }

  void _setHover((int, int)? index, String? url) {
    if (_hoverLink != index || _hoverUrl != url) {
      setState(() {
        _hoverLink = index;
        _hoverUrl = url;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = OldInk.of(context, widget.look);
    final disabled = widget.look == '2003' ? S3.of(context).disabled : const Color(0xFF6B6F68);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final body = MouseRegion(
          cursor: _hoverLink != null && widget.onLink != null ? SystemMouseCursors.click : MouseCursor.defer,
          onHover: (e) {
            final hit = _linkAt(e.localPosition, w);
            _setHover(hit == null ? null : (hit.$1, hit.$2), hit?.$3);
          },
          onExit: (_) => _setHover(null, null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final hit = _linkAt(d.localPosition, w);
              if (hit != null && widget.onLink != null) {
                widget.onLink!(InstallRow('link', '', page: hit.$3));
                return;
              }
              var y = 6.0;
              for (final o in widget.options) {
                if (d.localPosition.dy >= y && d.localPosition.dy < y + o.height && !o.heading) {
                  final r = o.row;
                  if (r.kind == 'web') {
                    if (r.page != null && widget.onLink != null) {
                      widget.onLink!(r);
                    }
                  } else if (d.localPosition.dy < y + 20) {
                    widget.onRow(r);
                  }
                  return;
                }
                y += o.height;
              }
            },
            child: Stack(
              children: <Widget>[
                Positioned.fill(child: _canvas(k, disabled)),
                // keyboard alone (13 S56a): Tab reaches every row, Enter or Space picks or ticks it
                for (final (o, y) in _rows())
                  Positioned(
                    left: 0,
                    right: 0,
                    top: y,
                    height: o.height,
                    child: KeyTap(
                      key: ValueKey<String>('official:row:${o.row.text}'),
                      onTap: () {
                        if (o.row.kind == 'web') {
                          if (o.row.page != null) {
                            widget.onLink?.call(o.row);
                          }
                        } else {
                          widget.onRow(o.row);
                        }
                      },
                      onFocus: (f) {
                        if (f) {
                          widget.onFocusRow?.call(y, o.height);
                        }
                      },
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          ),
        );
        if (Overlay.maybeOf(context) != null) {
          return HoverTip(message: () => _hoverUrl, child: body);
        }
        return body;
      },
    );
  }

  /// Every row but the titles with its top.
  List<(OldOption, double)> _rows() {
    final out = <(OldOption, double)>[];
    var y = 6.0;
    for (final o in widget.options) {
      if (!o.heading) {
        out.add((o, y));
      }
      y += o.height;
    }
    return out;
  }

  Widget _canvas(OldInk k, Color disabled) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      final hover = widget.onLink != null ? _hoverLink : null;
      return PxCanvas(
        sig: (
          widget.look,
          widget.bare,
          k,
          disabled,
          w,
          box.maxHeight,
          hover,
          [for (final o in widget.options) (o.row.text, o.row.checked, o.row.enabled, o.row.size, o.sub.map((s) => '${s.text}|${s.page ?? ''}').join('|'))].join(';'),
        ),
        paint: (c, size) {
          if (!widget.bare) {
            paintOldWell(c, Offset.zero & size, k);
          }
          var y = 6.0;
          for (var idx = 0; idx < widget.options.length; idx++) {
            final o = widget.options[idx];
            final r = o.row;
            if (o.heading) {
              PxPaint.text(c, widget.look, r.text, k.gold, 10, y + 14, size: 11);
              oldFill(c, k.dim, 10, y + 18, size.width - 20, 1);
              y += 20;
              continue;
            }
            if (r.kind != 'web') {
              final b = Rect.fromLTWH(12, y + 3, 13, 13);
              paintOldWell(c, b, k);
              if (r.checked && r.kind == 'client') {
                oldFill(c, k.white, b.left + 4, b.top + 4, 5, 5);
              } else if (r.checked) {
                for (var i = 0; i < 3; i++) {
                  oldFill(c, k.white, b.left + 3 + i, b.top + 5 + i, 1, 3);
                }
                for (var i = 0; i < 5; i++) {
                  oldFill(c, k.white, b.left + 6 + i, b.top + 7 - i, 1, 3);
                }
              }
            }
            final col = r.kind == 'web' && r.page != null ? k.gold : (r.enabled || r.checked ? k.base : disabled);
            final fitName = PxPaint.fit(widget.look, r.text, _nameMax(size.width, r));
            PxPaint.text(c, widget.look, fitName, col, 34, y + 14, raw: true);
            if (hover == (idx, -1) && r.kind == 'web' && r.page != null) {
              oldFill(c, k.gold, 34, y + 17, PxPaint.width(widget.look, fitName, raw: true), 1);
            }
            final sw = PxPaint.width(widget.look, r.size, size: 11);
            PxPaint.text(c, widget.look, r.size, k.dim, size.width - 12 - sw, y + 13, size: 11);
            for (var i = 0; i < o.sub.length; i++) {
              final sub = o.sub[i];
              final isLink = sub.page != null && sub.page!.isNotEmpty;
              // the old style "tiny": size 10 in every look
              final fitSub = PxPaint.fit(widget.look, sub.text, math.max(40, size.width - 46), size: 10, raw: isLink);
              PxPaint.text(c, widget.look, fitSub, isLink ? k.gold : k.dim, 34, y + 30 + 14 * i, size: 10, raw: true);
              if (isLink && hover == (idx, i) && fitSub.isNotEmpty) {
                oldFill(c, k.gold, 34, y + 32 + 14 * i, PxPaint.width(widget.look, fitSub, size: 10, raw: true), 1);
              }
            }
            y += o.height;
          }
        },
      );
    },
  );
}

/// [OldOptionList] in the room it has (08 GD5a): as it is where it fits, else in the classic scrolling panel
/// with the marked row brought into view.
class OldOptions extends StatefulWidget {
  const OldOptions({super.key, required this.look, required this.options, required this.onRow, this.onLink});

  final String look;
  final List<OldOption> options;
  final ValueChanged<InstallRow> onRow;
  final ValueChanged<InstallRow>? onLink;

  @override
  State<OldOptions> createState() => _OldOptionsState();
}

class _OldOptionsState extends State<OldOptions> {
  ({double y, double h})? _reveal;

  @override
  Widget build(BuildContext context) {
    final need = OldOptionList.heightOf(widget.options);
    return LayoutBuilder(
      builder: (context, box) {
        if (need <= box.maxHeight) {
          return OldOptionList(look: widget.look, options: widget.options, onRow: widget.onRow, onLink: widget.onLink);
        }
        return OldPanel(
          look: widget.look,
          contentHeight: (_) => need,
          step: 20,
          reveal: _reveal,
          builder: (context, w) => OldOptionList(
            look: widget.look,
            options: widget.options,
            onRow: widget.onRow,
            onLink: widget.onLink,
            bare: true,
            onFocusRow: (y, h) => setState(() => _reveal = (y: y, h: h)),
          ),
        );
      },
    );
  }
}

/// Places of the old official install window under its list ([listBottom] the first row below it): the size lines,
/// the notes 18 apart, Open install folder, the buttons 40 above the window's end (measured in the old pictures).
({List<double> notes, double? open, double buttons, double height}) oldOfficialPlaces(double listBottom, int notes, bool openFolder) {
  final l = listBottom;
  var e = notes == 0 ? l + 40 : l + 58 + 18.0 * (notes - 1);
  double? open;
  if (openFolder) {
    open = e + 4;
    e += 28;
  }
  return (notes: <double>[for (var i = 0; i < notes; i++) l + 54 + 18.0 * i], open: open, buttons: e + 20, height: e + 60);
}

/// A note of the old window in size 11: dim text, its links gold and underlined 3 px under the baseline 10.
/// Wraps by words inside the available width so long notes never clip past the dialog edge.
class OldNote extends StatefulWidget {
  const OldNote({super.key, required this.look, required this.parts, this.onLink, this.raw = false});

  final String look;
  final List<(String, String?)> parts;
  final ValueChanged<String>? onLink;
  final bool raw;

  /// Wraps [parts] into positioned line segments fitting inside [maxWidth] (size 11).
  static List<List<({String text, double x, double w, String? target})>> layoutLines(
    String look,
    List<(String, String?)> parts,
    double maxWidth, {
    bool raw = false,
  }) {
    final avail = maxWidth.isFinite ? math.max(40.0, maxWidth) : double.infinity;
    final tokens = <({String text, bool isSpace, String? target})>[];
    for (final (partText, target) in parts) {
      final s = raw ? partText : tr(partText);
      var i = 0;
      while (i < s.length) {
        if (s[i] == ' ') {
          var j = i + 1;
          while (j < s.length && s[j] == ' ') {
            j++;
          }
          tokens.add((text: s.substring(i, j), isSpace: true, target: target));
          i = j;
        } else {
          var j = i + 1;
          while (j < s.length && s[j] != ' ') {
            j++;
          }
          tokens.add((text: s.substring(i, j), isSpace: false, target: target));
          i = j;
        }
      }
    }
    final lines = <List<({String text, double x, double w, String? target})>>[<({String text, double x, double w, String? target})>[]];
    var x = 0.0;
    ({String text, String? target})? pendingSpace;
    for (final tok in tokens) {
      if (tok.isSpace) {
        if (lines.last.isNotEmpty) {
          pendingSpace = (text: tok.text, target: tok.target);
        }
        continue;
      }
      final spW = pendingSpace == null ? 0.0 : PxPaint.width(look, pendingSpace.text, size: 11, raw: true);
      var word = tok.text;
      var wordW = PxPaint.width(look, word, size: 11, raw: true);
      if (lines.last.isNotEmpty && x + spW + wordW > avail) {
        lines.add(<({String text, double x, double w, String? target})>[]);
        x = 0.0;
        pendingSpace = null;
      } else if (pendingSpace != null) {
        lines.last.add((text: pendingSpace.text, x: x, w: spW, target: pendingSpace.target));
        x += spW;
        pendingSpace = null;
      }
      while (avail.isFinite && x + wordW > avail && word.length > 1) {
        var lo = 1, hi = word.length - 1;
        while (lo < hi) {
          final mid = (lo + hi + 1) ~/ 2;
          if (x + PxPaint.width(look, word.substring(0, mid), size: 11, raw: true) <= avail) {
            lo = mid;
          } else {
            hi = mid - 1;
          }
        }
        final head = word.substring(0, lo);
        final headW = PxPaint.width(look, head, size: 11, raw: true);
        lines.last.add((text: head, x: x, w: headW, target: tok.target));
        lines.add(<({String text, double x, double w, String? target})>[]);
        x = 0.0;
        word = word.substring(lo);
        wordW = PxPaint.width(look, word, size: 11, raw: true);
      }
      lines.last.add((text: word, x: x, w: wordW, target: tok.target));
      x += wordW;
    }
    return lines;
  }

  @override
  State<OldNote> createState() => _OldNoteState();
}

class _OldNoteState extends State<OldNote> {
  String? _hoverUrl;

  @override
  Widget build(BuildContext context) {
    final k = OldInk.of(context, widget.look);
    const lh = 14.0;
    return LayoutBuilder(
      builder: (context, box) {
        final lines = OldNote.layoutLines(widget.look, widget.parts, box.maxWidth, raw: widget.raw);
        var maxLineW = 0.0;
        for (final line in lines) {
          if (line.isNotEmpty) {
            final end = line.last.x + line.last.w;
            if (end > maxLineW) {
              maxLineW = end;
            }
          }
        }
        final width = box.maxWidth.isFinite ? box.maxWidth : maxLineW + 1;
        final height = lines.length * lh + 2;
        final hasLinks = widget.onLink != null && widget.parts.any((p) => p.$2 != null);

        final canvas = PxCanvas(
          sig: (widget.look, k, widget.raw, width, widget.parts.map((p) => '${p.$1}|${p.$2}').join(';')),
          size: Size(width, height),
          paint: (c, _) {
            for (var li = 0; li < lines.length; li++) {
              final base = 10.0 + li * lh;
              for (final seg in lines[li]) {
                PxPaint.text(c, widget.look, seg.text, seg.target != null ? k.gold : k.dim, seg.x, base, size: 11, raw: true);
                if (seg.target != null && seg.text.trim().isNotEmpty) {
                  oldFill(c, k.gold, seg.x, base + 3, seg.w, 1);
                }
              }
            }
          },
        );
        if (!hasLinks) {
          return canvas;
        }

        String? hitTarget(Offset pos) {
          final li = (pos.dy / lh).floor();
          if (li < 0 || li >= lines.length) {
            return null;
          }
          for (final seg in lines[li]) {
            if (seg.target != null && pos.dx >= seg.x && pos.dx < seg.x + seg.w) {
              return seg.target;
            }
          }
          return null;
        }

        final body = MouseRegion(
          cursor: _hoverUrl != null ? SystemMouseCursors.click : MouseCursor.defer,
          onHover: (e) {
            final hit = hitTarget(e.localPosition);
            if (hit != _hoverUrl) {
              setState(() => _hoverUrl = hit);
            }
          },
          onExit: (_) {
            if (_hoverUrl != null) {
              setState(() => _hoverUrl = null);
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapUp: (d) {
              final target = hitTarget(d.localPosition);
              if (target != null) {
                widget.onLink?.call(target);
              }
            },
            child: canvas,
          ),
        );
        if (Overlay.maybeOf(context) != null) {
          return HoverTip(message: () => _hoverUrl, child: body);
        }
        return body;
      },
    );
  }
}

