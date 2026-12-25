import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/px2003.dart' show PxCanvas;
import '../classic/px_paint.dart' show PxPaint;
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart' show HoverTip;
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import 'dialog_old.dart';

/// Check runs: the open Games dialog drawn into its own picture (with the shadow margins of a window, 40 28 40 56).
final GlobalKey dialogShotKey = GlobalKey();
bool dialogShot = false;

/// The Games dialogs (08 GD1 to GD13, design rehlsw `window-extra-dialog-*`): a window of the old arrangement, the title bar of
/// 32, every part placed on the old coordinates (x, line centre y; 2 px lower for the title bar). [height] is the design's.
Future<T?> showWindowDialog<T>(
  BuildContext context, {
  required String name,
  required double width,
  required double height,
  required String title,
  required Widget Function(BuildContext context, void Function([T? value]) close) body,
  VoidCallback? onEscape,
  bool belowTitleBar = false,
  bool fixed = false,
  double? minHeight,
  Size? minSize,
  bool inDialogWindow = false,
}) {
  // 2003 Original (08 GD14): the old window, 2 px shorter than the design
  double oldHeight(String? look) => look == null ? height : height - 2;
  final h = oldHeight(oldLook(context));
  // every Games dialog is its own window in the middle of the screen; a row of dialogs started in one (an install)
  // stays in that window
  if (dialogWindows && NativeWindow.multiWindow && !DialogHost.of(context) && !inDialogWindow) {
    T? out;
    return runInDialogWindow(
      context,
      title: title,
      size: Size(width, h),
      minSize: minSize,
      run: (host) async {
        out = await showWindowDialog<T>(
          host,
          name: name,
          width: width,
          height: height,
          title: title,
          body: body,
          onEscape: onEscape,
          belowTitleBar: belowTitleBar,
          fixed: fixed,
          minHeight: minHeight,
          minSize: minSize,
          inDialogWindow: true,
        );
      },
    ).then((_) => out);
  }
  final overlay = Overlay.of(context);
  final metrics = RehlswTheme.metricsOf(context);
  final result = Completer<T?>();
  // in a dialog window the dialog fills the window, which takes its size
  final hosted = DialogHost.of(context);
  final host = DialogHost.maybeOf(context);
  var size = Size(metrics.px(width), metrics.px(h));
  DialogHost.opened(context, size);
  if (minSize != null) {
    sizableHost(context, Size(metrics.px(minSize.width), metrics.px(minSize.height)), lockWidth: false);
  } else if (minHeight != null) {
    sizableHost(context, Size(metrics.px(width), metrics.px(oldHeight(oldLook(context)) - (height - minHeight))));
  }
  late OverlayEntry e;
  // a double click calls close twice before the next frame (e.mounted is still true then)
  var open = true;
  void close([T? v]) {
    if (open) {
      open = false;
      if ((minSize != null || minHeight != null) && context.mounted) {
        fixedHost(context);
      }
      if (e.mounted) {
        e.remove();
        e.dispose();
      }
      if (context.mounted) {
        DialogHost.closed(context, size);
      }
    }
    if (!result.isCompleted) {
      result.complete(v);
    }
  }

  e = OverlayEntry(
    // 13 S28a: the theme of the opener as it is now, and with it the look's own frame and height
    builder: (_) => OpenerTheme(
      from: context,
      child: Builder(
        builder: (ctx) {
          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final old = oldLook(ctx);
          final h = oldHeight(old);
          // 13 S28b: in its own window: the window takes the size of the look and text step as they are now
          final now = Size(m.px(width), m.px(h));
          if (hosted && now != size) {
            final was = size;
            size = now;
            WidgetsBinding.instance.addPostFrameCallback((_) => DialogHost.resized(host, ctx, was, now));
          }
          // a kit skin's shorter title bar (13 S90): the dialog is that much lower, its parts move up with the bar
          // the Original looks place their parts themselves (Place.dy)
          final shift = c.kit == null || old != null ? 0.0 : NativeWindow.heightShift;
          Widget buildDialogBox({required double? boxW, required double? boxH, VoidCallback? onMaximize}) => RepaintBoundary(
            key: dialogShot ? dialogShotKey : null,
            child: Padding(
              // a dialog window is shot as it is (no shadow margins: the window has none)
              padding: dialogShot && !hosted ? const EdgeInsets.fromLTRB(40, 28, 40, 56) : EdgeInsets.zero,
              child: Container(
                key: ValueKey<String>('dialog:$name'),
                width: boxW,
                height: boxH,
                decoration: hosted || old != null
                    ? BoxDecoration(color: c.content)
                    : (c.isBevel3d
                        ? BoxDecoration(
                            color: c.content,
                            border: c.bevelBorder(raised: true),
                            boxShadow: dialogShadows(c),
                          )
                        : (c.isWireframe1px
                            ? BoxDecoration(
                                color: c.content,
                                border: Border.all(color: c.edge),
                                boxShadow: dialogShadows(c),
                              )
                            : BoxDecoration(
                                color: c.content,
                                borderRadius: BorderRadius.circular(m.px(8)),
                                border: Border.all(color: c.edge),
                                boxShadow: dialogShadows(c),
                              ))),
                clipBehavior: old == null && !c.hasSharpCorners ? Clip.antiAlias : Clip.hardEdge,
                child: oldFrame(
                  old,
                  hosted: hosted,
                  child: Stack(
                    children: <Widget>[
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: m.heightTitleBar,
                        child: ColoredBox(
                          color: c.frame,
                          child: TitleBar(title: title, onClose: onEscape ?? close, onMaximize: onMaximize, draggable: hosted),
                        ),
                      ),
                      if (belowTitleBar)
                        Positioned(left: 0, right: 0, top: m.heightTitleBar, bottom: 0, child: body(ctx, close))
                      else
                        // the parts keep the window's coordinates (the title bar is above them)
                        Positioned(left: 0, right: 0, top: -shift, bottom: 0, child: body(ctx, close)),
                    ],
                  ),
                ),
              ),
            ),
          );
          return DefaultTextStyle(
            style: RehlswTheme.textOf(ctx).body.copyWith(color: c.text),
            child: ModalKeys(
              onKey: (k) {
                if (k is KeyDownEvent && k.logicalKey == LogicalKeyboardKey.escape) {
                  (onEscape ?? close)();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final targetW = m.px(width);
                  final targetH = m.px(h) - shift;
                  final boxW = hosted || !box.maxWidth.isFinite
                      ? targetW
                      : math.min(targetW, math.max(120.0, box.maxWidth - 24));
                  final boxH = hosted || !box.maxHeight.isFinite
                      ? targetH
                      : math.min(targetH, math.max(120.0, box.maxHeight - 24));
                  if (kIsWeb && !hosted && minSize == null) {
                    // no window of its own there: it moves over the page by its title
                    return ScrimPanel(
                      width: boxW,
                      height: boxH,
                      onScrim: () {},
                      child: buildDialogBox(boxW: boxW, boxH: boxH),
                    );
                  }
                  return Stack(
                    children: <Widget>[
                      if (!hosted) Positioned.fill(child: ModalScrim(onTap: () {})),
                      if (!hosted && minSize != null)
                        Positioned.fill(
                          child: _ResizableOverlayDialog(
                            initialSize: Size(boxW, boxH),
                            minSize: Size(
                              math.min(m.px(minSize.width), boxW),
                              math.min(m.px(minSize.height), boxH),
                            ),
                            builder: (_, sz, toggleMaximize) => buildDialogBox(boxW: sz.width, boxH: sz.height, onMaximize: toggleMaximize),
                          ),
                        )
                      else
                        Center(
                          child: buildDialogBox(
                            boxW: hosted ? null : boxW,
                            boxH: hosted ? null : boxH,
                            onMaximize: hosted && minSize != null ? () => unawaited(NativeWindow.of(ctx).toggleMaximize()) : null,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    ),
  );
  overlay.insert(e);
  return result.future;
}

/// The look of a text line: text 11, sec (text-secondary 11), dim (muted 10), head (bold text-secondary), bold, red (danger),
/// gold (the old windows' gold headings: a skin with `accent/gold`; else as head).
enum DText { text, sec, dim, head, bold, red, gold }

/// Parts placed on the design's old coordinates (gen/dialogs.py): x, the line centre y (2 px lower for the title bar).
class Place {
  /// [fixed]: a window of a fixed size (install, uninstall, news).
  Place(this.context, {this.fixed = false}) : look = oldLook(context);
  final BuildContext context;
  final bool fixed;

  /// The Original look ('2003') or null: the parts of the old install windows (08 GD14).
  final String? look;

  RehlswMetrics get m => RehlswTheme.metricsOf(context);
  RehlswColors get c => RehlswTheme.of(context);
  RehlswTextStyles get t => RehlswTheme.textOf(context);

  /// How much lower than the old coordinates the parts stand: 2 under the reHLSW title bar.
  double get dy => look == null ? 2 : 0;

  double _top(double cy, [double h = 21]) => (cy + dy - h / 2).roundToDouble();

  Widget at(double x, double y, Widget w, {double? width, double? height}) =>
      Positioned(left: m.px(x), top: m.px(y), width: width == null ? null : m.px(width), height: height == null ? null : m.px(height), child: w);

  /// A line of text; [link] marks a part as a link ([onLink] runs on a click). [oldKind]: the look in the Original
  /// looks where the old window drew it otherwise.
  /// [raw]: foreign data (server names, maps, addresses), never translated (13 S65).
  Widget text(double x, double cy, String s, {DText kind = DText.text, double? w, String? link, VoidCallback? onLink, Key? key, DText? oldKind, bool raw = false}) {
    final old = look;
    if (old != null && link == null) {
      kind = oldKind ?? kind;
      final k = OldInk.of(context, old);
      final small = kind == DText.dim;
      final size = small || kind == DText.head ? 11.0 : 13.0;
      final col = switch (kind) {
        DText.text || DText.bold => k.base,
        DText.sec || DText.dim => k.dim,
        DText.head || DText.gold => k.gold,
        DText.red => OldInk.error,
      };
      final bold = kind == DText.bold || kind == DText.head || kind == DText.gold;
      final shown = w == null ? s : PxPaint.fit(old, s, w, size: size, bold: bold, raw: raw);
      final base = small || kind == DText.head ? 10.0 : 12.0;
      return at(
        x,
        // measured in the old pictures: 13 px text 1 px, 11 px text 2 px lower than the line centre minus 8
        cy + dy - (small ? 6 : 7),
        PxCanvas(
          key: key,
          sig: (shown, col, size, bold, old),
          size: Size(w ?? PxPaint.width(old, shown, size: size, bold: bold, raw: raw) + 1, 16),
          paint: (canvas, _) => PxPaint.text(canvas, old, shown, col, 0, base, size: size, bold: bold, raw: raw),
        ),
        width: w,
        height: 16,
      );
    }
    final dim = kind == DText.dim;
    final lh = dim ? 15.0 : 17.0;
    final gold = kind == DText.gold ? (c.role('accent/gold') ?? (c.kit?.classic != null ? c.role('text/accent') : null)) : null;
    final bold = kind == DText.head || kind == DText.bold || (kind == DText.gold && gold == null);
    final style = (dim ? t.secondary : (bold ? t.bodyBold : t.body)).copyWith(
      color: switch (kind) {
        DText.text || DText.bold => c.text,
        DText.gold => gold ?? c.textSecondary,
        DText.sec || DText.head => c.textSecondary,
        DText.dim => c.textMuted,
        DText.red => c.danger,
      },
    );
    Widget body;
    if (link != null && s.contains(link)) {
      final i = s.indexOf(link);
      body = InlineLinkText(
        key: key,
        before: s.substring(0, i),
        link: link,
        after: s.substring(i + link.length),
        style: style,
        linkColor: c.link,
        onTap: onLink,
      );
    } else {
      body = PText(s, key: key, style: style, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, raw: raw);
    }
    return at(x, cy + dy - lh / 2, body, width: w);
  }

  /// A text of up to [maxLines] lines from the line centred on [cy], 17 px apart, wrapped by words in [w]: the whole
  /// text is translated before it wraps (13 S65), never line by line.
  Widget lines(double x, double cy, String s, {required double w, int maxLines = 2, DText kind = DText.sec, Key? key, bool raw = false}) {
    final old = look;
    if (old != null) {
      final k = OldInk.of(context, old);
      final col = switch (kind) {
        DText.text || DText.bold => k.base,
        DText.sec || DText.dim => k.dim,
        DText.head || DText.gold => k.gold,
        DText.red => OldInk.error,
      };
      final sz = kind == DText.dim ? 11.0 : 13.0;
      final lh = sz >= 13 ? 17.0 : 14.0;
      // OldLines draws its baseline 12 under its top, as text() does from the line centre minus 7
      return at(x, cy + dy - (sz >= 13 ? 7 : 6), OldLines(s, key: key, look: old, color: col, size: sz, maxLines: maxLines, raw: raw), width: w, height: lh * maxLines);
    }
    final dim = kind == DText.dim;
    final baseStyle = dim ? t.secondary : t.body;
    final lh = dim ? 15.0 : 17.0;
    final style = baseStyle.copyWith(
      color: switch (kind) {
        DText.text || DText.bold => c.text,
        DText.gold || DText.sec || DText.head => c.textSecondary,
        DText.dim => c.textMuted,
        DText.red => c.danger,
      },
      height: lh / (baseStyle.fontSize ?? (dim ? 11 : 13)),
    );
    return at(x, cy + dy - lh / 2, PText(s, key: key, style: style, maxLines: maxLines, overflow: TextOverflow.ellipsis, raw: raw), width: w);
  }

  Widget field(double x0, double x1, double cy, TextEditingController ctl, {double h = 21, double? y0, bool focus = false, Key? key, int maxLength = 200, ValueChanged<String>? onChanged, ValueChanged<String>? onSubmitted}) {
    // the old field is 22 high (13 S97b)
    if (look != null && h == 21) {
      h = 22;
    }
    return at(
        x0,
        y0 != null ? y0 + dy : (look != null ? cy + dy - 11 : _top(cy, h)),
        SkinField(key: key, controller: ctl, autofocus: focus, maxLength: maxLength, heightPx: m.px(h), onChanged: onChanged, onSubmitted: onSubmitted),
        width: x1 - x0,
        height: h,
      );
  }

  Widget combo(double x0, double x1, double cy, String value, {Key? key, VoidCallback? onTap}) {
    // the old combo box is 22 high, as the field
    final h = look != null ? 22.0 : 21.0;
    return at(x0, look != null ? cy + dy - 11 : _top(cy), ComboBox(value, key: key, width: x1 - x0, heightPx: m.px(h), onTap: onTap), width: x1 - x0, height: h);
  }

  Widget button(double x0, double x1, double cy, String label, {bool primary = false, VoidCallback? onTap, Key? key}) {
    // the old push button is 24 high (13 S97b)
    final h = look != null ? 24.0 : 21.0;
    return at(
      x0,
      look != null ? cy + dy - 11 : _top(cy),
      SkinButton(key: key ?? ValueKey<String>('dialog-button:$label'), label: label, kind: primary ? ButtonKind.primary : ButtonKind.normal, minWidth: x1 - x0, heightPx: m.px(h), onTap: onTap),
      width: x1 - x0,
      height: h,
    );
  }

  Widget check(double x, double cy, String label, bool on, {ValueChanged<bool>? onChanged, Key? key, double w = 360}) =>
      at(x, cy + dy - (look != null ? 6 : 8), CheckLabel(label, key: key, checked: on, onChanged: onChanged), width: w);

  /// Unpositioned progress bar filling its parent width (height 22 in 2003, 20 in modern).
  Widget progressBar(double frac, {Key? key, bool blocks = false}) => look != null
      ? SizedBox(height: 22, child: OldProgress(key: key, look: look!, fraction: frac, blocks: blocks))
      : Container(
          key: key,
          height: m.px(20),
          decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(m.px(4))),
          padding: EdgeInsets.all(m.px(2)),
          alignment: Alignment.centerLeft,
          child: frac <= 0
              ? const SizedBox()
              : FractionallySizedBox(
                  widthFactor: frac.clamp(0, 1),
                  child: Container(decoration: BoxDecoration(color: c.bar, borderRadius: BorderRadius.circular(m.px(3)))),
                ),
        );

  /// A progress bar; [blocks]: the gold blocks of the old install window in 2003 Original, else its solid bar.
  Widget progress(double x0, double x1, double cy, double frac, {Key? key, bool blocks = false}) => look != null
      ? at(x0, cy + dy - 11, OldProgress(key: key, look: look!, fraction: frac, blocks: blocks), width: x1 - x0, height: 22)
      : at(x0, _top(cy, 20), progressBar(frac, key: key, blocks: blocks), width: x1 - x0, height: 20);

  /// Unpositioned read-only log/text box filling its parent constraints; long lines wrap.
  Widget logBox(List<(String, DText)> lines, {Key? key}) => look != null
      ? OldLog(
          key: key,
          look: look!,
          lines: <OldLine>[for (final (s, k) in lines) (text: s, error: k == DText.red)],
          bold: <int>{for (final (i, (_, k)) in lines.indexed) if (k == DText.bold) i},
        )
      : Container(
          key: key,
          decoration: BoxDecoration(color: c.list, borderRadius: BorderRadius.circular(m.radiusCard)),
          clipBehavior: Clip.antiAlias,
          child: _lines(lines, m.px(8)),
        );

  /// A read only box (log, licence, news): long lines wrap (08 GD8), a lane when longer.
  Widget box(double x0, double y0, double x1, double y1, List<(String, DText)> lines, {Key? key}) =>
      at(x0, y0 + dy, logBox(lines, key: key), width: x1 - x0, height: y1 - y0);

  Widget _lines(List<(String, DText)> lines, double pad) => ScrollLane(
        builder: (context, ctl) => ListView.builder(
          controller: ctl,
          padding: EdgeInsets.all(pad),
          itemCount: lines.length,
          itemBuilder: (context, i) {
            final (s, k) = lines[i];
            final style = (k == DText.bold ? t.bodyBold : t.body).copyWith(
              color: switch (k) {
                DText.red => c.danger,
                DText.bold || DText.text => c.text,
                DText.dim => c.textMuted,
                _ => c.textSecondary,
              },
            );
            // a long line wraps, as the old log did (08 GD8)
            return ConstrainedBox(
              constraints: BoxConstraints(minHeight: m.px(17)),
              child: PText(s, key: ValueKey<String>('box-line:$i'), style: style.copyWith(height: 17 / (style.fontSize ?? 13)), softWrap: true),
            );
          },
        ),
      );

  /// A clickable single line of text across all skins: hover underline, click cursor, and URL tooltip.
  Widget linkLine(
    double x,
    double cy,
    String s, {
    required double w,
    required String url,
    required VoidCallback onTap,
    Key? key,
    DText kind = DText.text,
    DText? oldKind,
    bool raw = false,
  }) {
    final old = look;
    if (old != null) {
      final resolved = oldKind ?? kind;
      final k = OldInk.of(context, old);
      final small = resolved == DText.dim;
      final size = small || resolved == DText.head ? 11.0 : 13.0;
      final bold = resolved == DText.bold || resolved == DText.head || resolved == DText.gold;
      final shown = PxPaint.fit(old, s, w, size: size, bold: bold, raw: raw);
      final base = small || resolved == DText.head ? 10.0 : 12.0;
      final body = Interactive(
        key: key,
        cursor: SystemMouseCursors.click,
        onTap: onTap,
        builder: (ctx, state) {
          final active = state != Pointer.rest;
          return PxCanvas(
            sig: (shown, k.gold, size, bold, old, active),
            size: Size(w, 16),
            paint: (canvas, _) {
              PxPaint.text(canvas, old, shown, k.gold, 0, base, size: size, bold: bold, raw: raw);
              if (active && shown.isNotEmpty) {
                oldFill(canvas, k.gold, 0, base + 3, PxPaint.width(old, shown, size: size, bold: bold, raw: raw), 1);
              }
            },
          );
        },
      );
      return at(
        x,
        cy + dy - (small ? 6 : 7),
        Overlay.maybeOf(context) != null ? HoverTip(message: () => url, child: body) : body,
        width: w,
        height: 16,
      );
    }
    final dim = kind == DText.dim;
    final lh = dim ? 15.0 : 17.0;
    final style = dim ? t.secondary : t.body;
    final body = Interactive(
      key: key,
      cursor: SystemMouseCursors.click,
      onTap: onTap,
      builder: (ctx, state) {
        final active = state != Pointer.rest;
        return Label(
          s,
          style: style.copyWith(
            decoration: active ? TextDecoration.underline : TextDecoration.none,
            decorationColor: c.link,
          ),
          color: active ? c.link : (dim ? c.textMuted : c.text),
          ellipsis: true,
          raw: raw,
        );
      },
    );
    return at(
      x,
      cy + dy - lh / 2,
      Overlay.maybeOf(context) != null ? HoverTip(message: () => url, child: body) : body,
      width: w,
    );
  }

  /// Unpositioned content hosting box (GD8) filling its parent constraints.
  Widget hostBox(
    String source, {
    String label = 'OFFICIAL RELEASE',
    String? url,
    VoidCallback? onOpen,
  }) {
    if (look != null) {
      return OldHost(
        key: const ValueKey<String>('dialog:host'),
        look: look!,
        source: source,
        label: label,
        url: url,
        onTap: onOpen,
      );
    }
    final body = Interactive(
      key: const ValueKey<String>('dialog:host:link'),
      cursor: onOpen != null ? SystemMouseCursors.click : MouseCursor.defer,
      onTap: onOpen,
      builder: (ctx, s) {
        final active = onOpen != null && s != Pointer.rest;
        return Container(
          key: const ValueKey<String>('dialog:host'),
          decoration: BoxDecoration(color: c.raised, borderRadius: BorderRadius.circular(m.radiusCard)),
          padding: EdgeInsets.fromLTRB(m.px(16), 0, m.px(12), 0),
          child: Row(
            children: <Widget>[
              Transform.scale(scale: 24 / 20, alignment: Alignment.centerLeft, child: LogoMark(head: c.logoHead, nine: c.logoNine)),
              SizedBox(width: m.px(14)),
              Label(label, style: t.bodyBold, color: c.textSecondary),
              SizedBox(width: m.px(10)),
              Flexible(
                child: Label(
                  source,
                  style: t.body.copyWith(
                    decoration: active ? TextDecoration.underline : TextDecoration.none,
                    decorationColor: c.link,
                  ),
                  color: active ? c.link : c.text,
                  ellipsis: true,
                  raw: true,
                ),
              ),
            ],
          ),
        );
      },
    );
    final tip = url;
    return tip != null && tip.isNotEmpty && Overlay.maybeOf(context) != null ? HoverTip(message: () => tip, child: body) : body;
  }

  /// Content hosting box (GD8): neutral, the app mark, OFFICIAL RELEASE and the host.
  /// Clickable when [onOpen] is set, with pointer cursor, hover underline, and URL tooltip.
  Widget host(
    double x0,
    double y0,
    double x1,
    double y1,
    String source, {
    String label = 'OFFICIAL RELEASE',
    String? url,
    VoidCallback? onOpen,
  }) => at(
    x0,
    y0 + dy,
    hostBox(source, label: label, url: url, onOpen: onOpen),
    width: x1 - x0,
    height: look != null ? y1 - y0 + 1 : y1 - y0,
  );
}

/// A one choice mark (the kit radio): a ring, filled when on.
class RadioMark extends StatelessWidget {
  const RadioMark({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    return Container(
      width: m.px(13),
      height: m.px(13),
      decoration: BoxDecoration(shape: BoxShape.circle, color: on ? c.text : null, border: Border.all(color: on ? c.text : c.textMuted, width: 1.2)),
      alignment: Alignment.center,
      child: on
          ? Container(
              width: m.px(5),
              height: m.px(5),
              decoration: BoxDecoration(shape: BoxShape.circle, color: c.input),
            )
          : null,
    );
  }
}

/// 08 GD5a: the dialog window of [context] can be sized down to [min] (visible size, logical px).
/// When [lockWidth] is true, only the height can be dragged.
void sizableHost(BuildContext context, Size min, {bool lockWidth = true}) {
  if (DialogHost.of(context)) {
    unawaited(NativeWindow.of(context).setFrame(shadowMargins, resizeGrip, min: min, lockWidth: lockWidth));
  }
}

/// The window of [context] has the fixed size of its dialogs again (13 S52n).
void fixedHost(BuildContext context) {
  if (DialogHost.of(context)) {
    unawaited(NativeWindow.of(context).setFrame(shadowMargins, 0, min: const Size(200, 100)));
  }
}

class InlineLinkText extends StatefulWidget {
  const InlineLinkText({
    super.key,
    required this.before,
    required this.link,
    required this.after,
    required this.style,
    required this.linkColor,
    this.onTap,
    this.wrap = false,
  });

  final String before, link, after;
  final TextStyle style;
  final Color linkColor;
  final VoidCallback? onTap;
  final bool wrap;

  @override
  State<InlineLinkText> createState() => _InlineLinkTextState();
}

class _InlineLinkTextState extends State<InlineLinkText> {
  TapGestureRecognizer? _recognizer;

  void _sync() {
    if (widget.onTap == null) {
      _recognizer?.dispose();
      _recognizer = null;
    } else {
      (_recognizer ??= TapGestureRecognizer()).onTap = widget.onTap;
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(InlineLinkText old) {
    super.didUpdateWidget(old);
    if (old.onTap != widget.onTap) {
      _sync();
    }
  }

  @override
  void dispose() {
    _recognizer?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PText.rich(
    TextSpan(
      style: widget.style,
      children: <InlineSpan>[
        TextSpan(text: widget.before),
        TextSpan(
          text: widget.link,
          style: widget.style.copyWith(color: widget.linkColor, decoration: TextDecoration.underline, decorationColor: widget.linkColor),
          recognizer: _recognizer,
          mouseCursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        ),
        TextSpan(text: widget.after),
      ],
    ),
    maxLines: widget.wrap ? null : 1,
    softWrap: widget.wrap,
    overflow: widget.wrap ? TextOverflow.clip : TextOverflow.ellipsis,
  );
}

/// Three-slot vertical layout (top, expanding middle with [minMiddle], bottom) that never overflows RenderFlex.
class FlexMiddleColumn extends StatelessWidget {
  const FlexMiddleColumn({
    super.key,
    required this.minMiddle,
    required this.top,
    required this.middle,
    required this.bottom,
  });

  final double minMiddle;
  final Widget top;
  final Widget middle;
  final Widget bottom;

  @override
  Widget build(BuildContext context) => CustomMultiChildLayout(
    delegate: _FlexMiddleDelegate(minMiddle: minMiddle),
    children: <Widget>[
      LayoutId(id: 0, child: top),
      LayoutId(id: 1, child: middle),
      LayoutId(id: 2, child: bottom),
    ],
  );
}

class _FlexMiddleDelegate extends MultiChildLayoutDelegate {
  _FlexMiddleDelegate({required this.minMiddle});

  final double minMiddle;

  @override
  void performLayout(Size size) {
    final w = size.width;
    final loose = BoxConstraints(minWidth: w, maxWidth: w, minHeight: 0, maxHeight: double.infinity);
    final topSize = hasChild(0) ? layoutChild(0, loose) : Size.zero;
    final bottomSize = hasChild(2) ? layoutChild(2, loose) : Size.zero;
    final middleH = math.max(minMiddle, size.height - topSize.height - bottomSize.height);
    if (hasChild(0)) {
      positionChild(0, Offset.zero);
    }
    if (hasChild(1)) {
      layoutChild(1, BoxConstraints.tightFor(width: w, height: middleH));
      positionChild(1, Offset(0, topSize.height));
    }
    if (hasChild(2)) {
      positionChild(2, Offset(0, topSize.height + middleH));
    }
  }

  @override
  bool shouldRelayout(_FlexMiddleDelegate old) => old.minMiddle != minMiddle;
}

/// Interactive resizable + draggable wrapper for modal dialogs hosted inside an overlay (single-window mode or tests).
class _ResizableOverlayDialog extends StatefulWidget {
  const _ResizableOverlayDialog({
    required this.initialSize,
    required this.minSize,
    required this.builder,
  });

  final Size initialSize;
  final Size minSize;
  final Widget Function(BuildContext context, Size size, VoidCallback toggleMaximize) builder;

  @override
  State<_ResizableOverlayDialog> createState() => _ResizableOverlayDialogState();
}

class _ResizableOverlayDialogState extends State<_ResizableOverlayDialog> {
  Rect? _rect;
  Rect? _restoreRect;
  bool _maximized = false;

  Size _viewport = const Size(1000, 800);
  Offset? _moveStartGlobal;
  Rect _moveStartRect = Rect.zero;
  Offset? _resizeStartGlobal;
  Rect _resizeStartRect = Rect.zero;

  late final FloatingDragController _drag = FloatingDragController(
    onStart: _onMoveStart,
    onUpdate: _onMoveUpdate,
    onEnd: _onMoveEnd,
  );

  double get _effMinW => math.min(widget.minSize.width, _viewport.width);
  double get _effMinH => math.min(widget.minSize.height, _viewport.height);

  Rect _defaultRect(Size vp) {
    final minW = math.min(widget.minSize.width, vp.width);
    final minH = math.min(widget.minSize.height, vp.height);
    final w = widget.initialSize.width.clamp(minW, vp.width).toDouble();
    final h = widget.initialSize.height.clamp(minH, vp.height).toDouble();
    final left = ((vp.width - w) / 2).floorToDouble().clamp(0.0, math.max(0.0, vp.width - w)).toDouble();
    final top = ((vp.height - h) / 2).floorToDouble().clamp(0.0, math.max(0.0, vp.height - h)).toDouble();
    return Rect.fromLTWH(left, top, w, h);
  }

  Rect _clampRect(Rect r, Size vp) {
    final minW = math.min(widget.minSize.width, vp.width);
    final minH = math.min(widget.minSize.height, vp.height);
    final w = r.width.clamp(minW, vp.width).toDouble();
    final h = r.height.clamp(minH, vp.height).toDouble();
    final left = r.left.clamp(0.0, math.max(0.0, vp.width - w)).toDouble();
    final top = r.top.clamp(0.0, math.max(0.0, vp.height - h)).toDouble();
    return Rect.fromLTWH(left.roundToDouble(), top.roundToDouble(), w.roundToDouble(), h.roundToDouble());
  }

  Rect _currentRect(Size vp) {
    if (_maximized) {
      return Rect.fromLTWH(0, 0, vp.width, vp.height);
    }
    return _clampRect(_rect ?? _defaultRect(vp), vp);
  }

  void _onMoveStart(Offset global) {
    if (_maximized) {
      return;
    }
    _moveStartGlobal = global;
    _moveStartRect = _currentRect(_viewport);
  }

  void _onMoveUpdate(Offset global) {
    final start = _moveStartGlobal;
    if (start == null || _maximized) {
      return;
    }
    final delta = global - start;
    setState(() {
      _rect = _clampRect(_moveStartRect.shift(delta), _viewport);
    });
  }

  void _onMoveEnd() {
    _moveStartGlobal = null;
  }

  void _toggleMaximize() {
    setState(() {
      if (_maximized) {
        _maximized = false;
        _rect = _clampRect(_restoreRect ?? _defaultRect(_viewport), _viewport);
      } else {
        _restoreRect = _currentRect(_viewport);
        _maximized = true;
      }
    });
  }

  void _onResizeStart(Offset global) {
    _resizeStartGlobal = global;
    _resizeStartRect = _currentRect(_viewport);
  }

  void _onResizeUpdate(Offset global, {bool left = false, bool right = false, bool top = false, bool bottom = false}) {
    final start = _resizeStartGlobal;
    if (start == null) {
      return;
    }
    final delta = global - start;
    final minW = _effMinW;
    final minH = _effMinH;
    var l = _resizeStartRect.left;
    var r = _resizeStartRect.right;
    var t = _resizeStartRect.top;
    var b = _resizeStartRect.bottom;
    if (left) {
      final maxL = math.max(0.0, r - minW);
      l = (l + delta.dx).clamp(0.0, maxL);
    }
    if (right) {
      final minR = math.min(l + minW, _viewport.width);
      r = (r + delta.dx).clamp(minR, math.max(minR, _viewport.width));
    }
    if (top) {
      final maxT = math.max(0.0, b - minH);
      t = (t + delta.dy).clamp(0.0, maxT);
    }
    if (bottom) {
      final minB = math.min(t + minH, _viewport.height);
      b = (b + delta.dy).clamp(minB, math.max(minB, _viewport.height));
    }
    setState(() {
      _maximized = false;
      _rect = Rect.fromLTRB(l.roundToDouble(), t.roundToDouble(), r.roundToDouble(), b.roundToDouble());
    });
  }

  void _onResizeEnd() {
    _resizeStartGlobal = null;
  }

  Widget _handle({
    required String id,
    required MouseCursor cursor,
    bool left = false,
    bool right = false,
    bool top = false,
    bool bottom = false,
    Widget? child,
  }) => MouseRegion(
    cursor: cursor,
    child: GestureDetector(
      key: ValueKey<String>('dialog-resize:$id'),
      behavior: HitTestBehavior.opaque,
      onPanStart: (d) => _onResizeStart(d.globalPosition),
      onPanUpdate: (d) => _onResizeUpdate(d.globalPosition, left: left, right: right, top: top, bottom: bottom),
      onPanEnd: (_) => _onResizeEnd(),
      onPanCancel: _onResizeEnd,
      child: child ?? const SizedBox.expand(),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final classic = c.kit?.classic;
    return LayoutBuilder(
      builder: (context, box) {
        _viewport = Size(box.maxWidth, box.maxHeight);
        final r = _currentRect(_viewport);
        const edge = 6.0;
        const corner = 12.0;
        final seSize = classic != null ? 15.0 : corner;
        return Stack(
          children: <Widget>[
            Positioned(
              left: r.left,
              top: r.top,
              width: r.width,
              height: r.height,
              child: FloatingDrag(
                controller: _drag,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    Positioned.fill(child: widget.builder(context, r.size, _toggleMaximize)),
                    if (!_maximized) ...<Widget>[
                      // Edges
                      Positioned(
                        left: corner,
                        right: corner,
                        top: 0,
                        height: 4,
                        child: _handle(id: 'n', cursor: SystemMouseCursors.resizeUpDown, top: true),
                      ),
                      Positioned(
                        left: corner,
                        right: seSize,
                        bottom: 0,
                        height: edge,
                        child: _handle(id: 's', cursor: SystemMouseCursors.resizeUpDown, bottom: true),
                      ),
                      Positioned(
                        left: 0,
                        top: corner,
                        bottom: corner,
                        width: edge,
                        child: _handle(id: 'w', cursor: SystemMouseCursors.resizeLeftRight, left: true),
                      ),
                      Positioned(
                        right: 0,
                        top: corner,
                        bottom: seSize,
                        width: edge,
                        child: _handle(id: 'e', cursor: SystemMouseCursors.resizeLeftRight, right: true),
                      ),
                      // Corners
                      Positioned(
                        left: 0,
                        top: 0,
                        width: corner,
                        height: 8,
                        child: _handle(id: 'nw', cursor: SystemMouseCursors.resizeUpLeftDownRight, left: true, top: true),
                      ),
                      Positioned(
                        right: 0,
                        top: 0,
                        width: 6,
                        height: 6,
                        child: _handle(id: 'ne', cursor: SystemMouseCursors.resizeUpRightDownLeft, right: true, top: true),
                      ),
                      Positioned(
                        left: 0,
                        bottom: 0,
                        width: corner,
                        height: corner,
                        child: _handle(id: 'sw', cursor: SystemMouseCursors.resizeUpRightDownLeft, left: true, bottom: true),
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        width: seSize,
                        height: seSize,
                        child: _handle(
                          id: 'se',
                          cursor: SystemMouseCursors.resizeUpLeftDownRight,
                          right: true,
                          bottom: true,
                          child: Align(
                            alignment: Alignment.bottomRight,
                            child: Padding(
                              padding: classic != null ? const EdgeInsets.only(right: 4, bottom: 4) : const EdgeInsets.only(right: 3, bottom: 3),
                              child: IgnorePointer(
                                child: CustomPaint(
                                  key: const ValueKey<String>('dialog-resize-grip'),
                                  size: classic != null ? const Size(11, 11) : const Size(8, 8),
                                  painter: classic != null
                                      ? ClassicResizeGripPainter(classic: classic, colors: c)
                                      : _OverlayResizeGripPainter(c.textMuted.withValues(alpha: 0.45)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _OverlayResizeGripPainter extends CustomPainter {
  const _OverlayResizeGripPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.0
      ..isAntiAlias = false;
    for (final d in const <double>[2, 5, 8]) {
      canvas.drawLine(Offset(size.width - d, size.height), Offset(size.width, size.height - d), p);
    }
  }

  @override
  bool shouldRepaint(_OverlayResizeGripPainter old) => old.color != color;
}
