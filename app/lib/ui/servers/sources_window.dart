import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'package:flutter/widgets.dart';

import '../../core/lang.dart' show Lang;
import '../../core/servers_model.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart';
import '../classic/px_paint.dart';
import '../widgets/controls.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart' show HoverTip;
import '../widgets/scroll_lane.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';

/// Switch (design: track with a knob; on = the primary grey).
class SkinSwitch extends StatelessWidget {
  const SkinSwitch({super.key, required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    return Interactive(
      onTap: () => onChanged(!on),
      builder: (context, s) => Container(
        width: m.sizeSwitch,
        height: m.heightSwitch,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: on ? (s == Pointer.pressed ? c.switchPressedOn : c.switchOn) : (s == Pointer.rest ? c.switchOff : c.switchHoverOff),
          borderRadius: BorderRadius.circular(m.radiusSwitch),
        ),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: m.heightSwitch - 4,
          height: m.heightSwitch - 4,
          decoration: BoxDecoration(color: on ? c.knobOn : c.knobOff, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// 2003 Original: the classic Server sources window (13 S97f), 460 x 380. Rows: name, on, listed, fakes, provided by.
class Sources2003 extends StatelessWidget {
  const Sources2003({
    super.key,
    required this.game,
    required this.rows,
    required this.onToggle,
    required this.note,
    required this.onRefresh,
    required this.onClose,
    this.look = '2003',
  });

  /// '2003' Original look.
  final String look;

  final String game;
  final List<(String, bool, String, String, String)> rows;
  final void Function(String name, bool on) onToggle;
  final String note;
  final VoidCallback onRefresh;
  final VoidCallback onClose;

  static const Color _warn = Color(0xFFD98A7A);

  @override
  Widget build(BuildContext context) {
    final s = OldInk.of(context, look);
    return SizedBox(
      width: 460,
      height: 380,
      child: ColoredBox(
        color: s.window,
        child: Stack(
          children: <Widget>[
            Positioned(left: 0, right: 0, top: 0, child: TitleBar(title: 'Server sources', onClose: onClose)),
            Positioned(left: 20, top: 40, child: OldText(game.toUpperCase(), look: look, color: s.gold, width: 420)),
            Positioned(
              left: 20,
              right: 20,
              top: 64,
              bottom: 70,
              child: OldPanel(
                look: look,
                contentHeight: (_) => 20.0 + 2 + rows.length * 20 + 4,
                builder: (context, w) => Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) {
                    if (e.buttons != kPrimaryMouseButton) {
                      return;
                    }
                    final y = e.localPosition.dy;
                    final i = ((y - 22) / 20).floor();
                    if (y >= 22 && i >= 0 && i < rows.length) {
                      onToggle(rows[i].$1, !rows[i].$2);
                    }
                  },
                  child: Stack(
                    children: <Widget>[
                      PxCanvas(
                        sig: (s, look, w, Lang.changes.value, rows.map((r) => '${r.$1}\t${r.$2}\t${r.$3}\t${r.$4}\t${r.$5}').join('\n')),
                        paint: (canvas, _) {
                          // the columns from the right, each as wide as its widest text, so the source names keep the
                          // room that is left instead of cutting long master names at fixed columns
                          String byOf((String, bool, String, String, String) r) => !r.$2
                              ? 'off'
                              : switch (r.$5) {
                                  'No answer' => 'no answer',
                                  'Key refused' => 'key refused',
                                  'Off' => 'off',
                                  _ => r.$5,
                                };
                          var byW = PxPaint.width(look, 'Provided by', size: 11);
                          var fakeW = PxPaint.width(look, 'Fake', size: 11);
                          var listedW = PxPaint.width(look, 'Listed', size: 11);
                          for (final r in rows) {
                            final byText = byOf(r);
                            byW = math.max(byW, PxPaint.width(look, byText, size: 11, raw: byText == 'reHLSW Master'));
                            fakeW = math.max(fakeW, PxPaint.width(look, r.$4));
                            listedW = math.max(listedW, PxPaint.width(look, r.$3.isEmpty ? '-' : r.$3));
                          }
                          final from = w - 8 - byW, fake = from - 12;
                          final num = fake - fakeW - 12;
                          final nameRoom = math.max(40.0, num - listedW - 12 - 28);
                          PxPaint.text(canvas, look, 'Source', s.dim, 28, 14, size: 11);
                          PxPaint.text(canvas, look, 'Listed', s.dim, num - PxPaint.width(look, 'Listed', size: 11), 14, size: 11);
                          PxPaint.text(canvas, look, 'Fake', s.dim, fake - PxPaint.width(look, 'Fake', size: 11), 14, size: 11);
                          PxPaint.text(canvas, look, 'Provided by', s.dim, from, 14, size: 11);
                          Px.fill(canvas, s.dark, 6, 19, w - 12, 1);
                          var y = 22.0;
                          for (final (name, on, listed, fakes, by) in rows) {
                            oldCheckBox(canvas, 8, y + 3, s, on: on);
                            final col = on ? s.white : s.dim;
                            PxPaint.text(canvas, look, PxPaint.fit(look, name, nameRoom, raw: true), col, 28, y + 14, raw: true);
                            final n = on && listed.isNotEmpty ? listed : '-';
                            PxPaint.text(canvas, look, n, on && by == 'Querying...' ? s.dim : col, num - PxPaint.width(look, n), y + 14);
                            if (on && fakes.isNotEmpty && fakes != '0') {
                              PxPaint.text(canvas, look, fakes, _warn, fake - PxPaint.width(look, fakes), y + 14);
                            }
                            final f = byOf((name, on, listed, fakes, by));
                            PxPaint.text(canvas, look, f, f == 'no answer' || f == 'key refused' ? _warn : (f.startsWith('reHLSW') ? s.gold : s.dim), from, y + 14, size: 11, raw: f == 'reHLSW Master');
                            y += 20;
                          }
                        },
                      ),
                      for (var i = 0; i < rows.length; i++)
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 22.0 + i * 20.0,
                          height: 20,
                          child: KeyTap(
                            key: ValueKey<String>('source:${rows[i].$1}'),
                            onTap: () => onToggle(rows[i].$1, !rows[i].$2),
                            child: const SizedBox.expand(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(left: 20, bottom: 48, child: OldText(note, key: const ValueKey<String>('sources:note'), look: look, size: 11, color: s.dim, width: 420)),
            Positioned(
              right: 20,
              bottom: 16,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  OldButton('Refresh list', look: look, key: const ValueKey<String>('sources:refresh'), onTap: onRefresh),
                  const SizedBox(width: 8),
                  OldButton('Close', look: look, key: const ValueKey<String>('sources:close'), isDefault: true, onTap: onClose),
                ],
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: PxCanvas(sig: s, paint: (canvas, size) => paintBevelRect(canvas, Offset.zero & size, raised: true, light: s.light, dark: s.dark)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Detached Server sources window body (used in its own top-level view on Windows and Linux).
class SourcesWindow extends StatelessWidget {
  const SourcesWindow({super.key, required this.model, this.onClose});

  final ServersModel model;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    void close() {
      final cb = onClose;
      if (cb != null) {
        cb();
      } else {
        unawaited(NativeWindow.of(context).close());
      }
    }

    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[model, model.rowsTick, model.progressTick]),
      builder: (ctx, _) {
        final game = model.game;
        final c = RehlswTheme.of(ctx);
        final mt = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        final sources = game.isEmpty ? const <SourceRow>[] : model.sourceRows(game);
        final off = game.isEmpty ? const <String>{} : model.sourcesOff(game);
        final old = oldLook(ctx);
        return LayoutBuilder(
          builder: (ctx, outer) {
            if (old != null && outer.maxWidth >= 460 && outer.maxHeight >= 380) {
              return Sources2003(
                look: old,
                key: const ValueKey<String>('sources-window'),
                game: model.gameLabel(game),
                rows: <(String, bool, String, String, String)>[
                  for (final r in sources) (r.name, !off.contains(r.name.toLowerCase()), r.listed, r.fakes, r.by),
                ],
                onToggle: (name, on) {
                  if (game.isNotEmpty) {
                    model.setSourceOn(game, name, on);
                  }
                },
                note: game.isEmpty ? '' : model.sourcesNote(game),
                onRefresh: () {
                  close();
                  unawaited(model.refreshAll());
                },
                onClose: close,
              );
            }
            final compact = outer.maxWidth < 460;
            final pxFallback = old != null;
            final bevelLight = c.role('frame/light') ?? c.etchLight;
            final bevelDark = c.role('frame/dark') ?? c.etchDark;
            Widget cell(String s, double w, {bool right = false, Color? color, bool raw = false}) => SizedBox(
              width: w == 0 ? null : mt.px(w),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: mt.spaceCellPad),
                child: Align(
                  alignment: right ? Alignment.centerRight : Alignment.centerLeft,
                  child: Label(s, style: t.body, color: color ?? c.text, raw: raw, ellipsis: true),
                ),
              ),
            );
            final body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TitleBar(title: 'Server sources', closeOnly: true, onClose: close, draggable: true),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(mt.px(compact ? 10 : 16), mt.px(8), mt.px(compact ? 10 : 16), mt.px(compact ? 10 : 14)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Label(
                          model.gameLabel(game),
                          style: t.bodyBold,
                          color: pxFallback ? (c.role('accent/gold') ?? c.textSecondary) : c.textSecondary,
                          ellipsis: true,
                        ),
                        SizedBox(height: mt.px(8)),
                        Expanded(
                          child: ListWell(
                            decoration: pxFallback
                                ? BoxDecoration(
                                    color: c.list,
                                    border: Border(
                                      top: BorderSide(color: bevelDark),
                                      left: BorderSide(color: bevelDark),
                                      right: BorderSide(color: bevelLight),
                                      bottom: BorderSide(color: bevelLight),
                                    ),
                                  )
                                : BoxDecoration(color: c.list, borderRadius: BorderRadius.circular(mt.px(4))),
                            child: LayoutBuilder(
                              builder: (context, box) {
                                // the titles give up the scroll bar's lane as the rows do (05 L34)
                                final scrolls = sources.length * mt.rowList > box.maxHeight - mt.rowHeader - 1;
                                // a large text step in a small view: the number columns give the names room
                                final fit = (box.maxWidth / mt.px(428)).clamp(compact ? 0.65 : 0.8, 1.0);
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    SizedBox(
                                      height: mt.rowHeader,
                                      child: kitHeaderBand(
                                        ctx,
                                        Row(
                                          children: <Widget>[
                                            SizedBox(width: math.min(mt.px(24), 32.0)),
                                            Expanded(child: cell('Source', 0, color: c.textSecondary)),
                                            SizedBox(width: 1, height: mt.px(12), child: ColoredBox(color: c.separator)),
                                            cell('Listed', 63 * fit, right: true, color: c.textSecondary),
                                            SizedBox(width: 1, height: mt.px(12), child: ColoredBox(color: c.separator)),
                                            cell('Fake', 51 * fit, right: true, color: c.textSecondary),
                                            SizedBox(width: 1, height: mt.px(12), child: ColoredBox(color: c.separator)),
                                            cell('Provided by', 108 * fit, color: c.textSecondary),
                                            if (scrolls) SizedBox(width: scrollLaneOf(ctx)),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: 1, child: ColoredBox(color: c.separator)),
                                    Expanded(
                                      child: ScrollLane(
                                        builder: (context, ctl) => ListView(
                                          controller: ctl,
                                          padding: EdgeInsets.zero,
                                          children: <Widget>[
                                            for (final r in sources)
                                              SizedBox(
                                                key: ValueKey<String>('source:${r.name}'),
                                                height: mt.rowList,
                                                child: Row(
                                                  children: <Widget>[
                                                    SizedBox(
                                                      width: math.min(mt.px(24), 32.0),
                                                      child: Center(
                                                        child: CheckBox(
                                                          key: ValueKey<String>('source-on:${r.name}'),
                                                          checked: !off.contains(r.name.toLowerCase()),
                                                          onChanged: (v) {
                                                            if (game.isNotEmpty) {
                                                              model.setSourceOn(game, r.name, v);
                                                            }
                                                          },
                                                        ),
                                                      ),
                                                    ),
                                                    Expanded(
                                                      child: HoverTip(
                                                        message: () => r.name,
                                                        raw: true,
                                                        child: cell(r.name, 0, raw: true, color: r.by == 'Off' ? c.textMuted : c.text),
                                                      ),
                                                    ),
                                                    // 1 px as the lines between the titles
                                                    const SizedBox(width: 1),
                                                    cell(r.listed, 63 * fit, right: true, color: r.by == 'Off' || r.by == 'Querying...' ? c.textMuted : c.text),
                                                    const SizedBox(width: 1),
                                                    cell(r.fakes, 51 * fit, right: true, color: c.pingBad),
                                                    const SizedBox(width: 1),
                                                    cell(
                                                      r.by,
                                                      108 * fit,
                                                      raw: r.by == 'reHLSW Master',
                                                      color: switch (r.by) {
                                                        'No answer' || 'Key refused' => c.pingBad,
                                                        'Off' || 'Querying...' => c.textMuted,
                                                        _ => c.text,
                                                      },
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                        SizedBox(height: mt.px(12)),
                        Label(
                          game.isEmpty ? '' : model.sourcesNote(game),
                          key: const ValueKey<String>('sources:note'),
                          style: t.secondary,
                          color: c.textSecondary,
                          ellipsis: true,
                        ),
                        SizedBox(height: mt.px(compact ? 12 : 20)),
                        if (compact)
                          Align(
                            alignment: Alignment.centerRight,
                            child: Wrap(
                              spacing: mt.px(6),
                              runSpacing: mt.px(6),
                              alignment: WrapAlignment.end,
                              children: <Widget>[
                                SkinButton(
                                  key: const ValueKey<String>('sources:refresh'),
                                  label: 'Refresh list',
                                  onTap: () {
                                    close();
                                    unawaited(model.refreshAll());
                                  },
                                ),
                                SkinButton(key: const ValueKey<String>('sources:close'), label: 'Close', kind: ButtonKind.primary, minWidth: 70, onTap: close),
                              ],
                            ),
                          )
                        else
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: <Widget>[
                              SkinButton(
                                key: const ValueKey<String>('sources:refresh'),
                                label: 'Refresh list',
                                onTap: () {
                                  close();
                                  unawaited(model.refreshAll());
                                },
                              ),
                              SizedBox(width: mt.px(6)),
                              SkinButton(key: const ValueKey<String>('sources:close'), label: 'Close', kind: ButtonKind.primary, minWidth: 70, onTap: close),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
            return pxFallback
                ? DecoratedBox(
                    key: const ValueKey<String>('sources-window'),
                    decoration: BoxDecoration(
                      color: c.content,
                      border: Border(
                        top: BorderSide(color: bevelLight),
                        left: BorderSide(color: bevelLight),
                        right: BorderSide(color: bevelDark),
                        bottom: BorderSide(color: bevelDark),
                      ),
                    ),
                    child: Padding(padding: const EdgeInsets.all(1), child: body),
                  )
                : ColoredBox(
                    key: const ValueKey<String>('sources-window'),
                    color: c.content,
                    child: body,
                  );
          },
        );
      },
    );
  }
}

/// Server sources (design window-12-sources, 03 rule 65): the sources of the game, each switched on or off per game,
/// what the last scan found, "Use reHLSW master server lists", Refresh list, Close.
void showSources(BuildContext context, ServersModel m) {
  if (m.game.isEmpty) {
    return;
  }
  if (NativeWindow.canOpenFurther) {
    unawaited(_openSourcesWindow(context, m, _sourcesSize(RehlswTheme.metricsOf(context), px: oldLook(context) != null)));
    return;
  }
  _showSourcesOverlay(context, m);
}

/// The old window's own size (13 S97f); else wide enough for long master names.
Size _sourcesSize(RehlswMetrics mt, {required bool px}) => px ? Size(mt.px(460), mt.px(380)) : Size(mt.px(520), mt.px(390));

Future<void> _openSourcesWindow(BuildContext context, ServersModel m, Size size) async {
  final id = await NativeWindow.instance.openWindow('sources', size, centre: true, title: 'Server sources');
  if (id != null || !context.mounted) {
    return;
  }
  _showSourcesOverlay(context, m);
}

void _showSourcesOverlay(BuildContext context, ServersModel m) {
  late OverlayEntry e;
  var open = true;
  void close() {
    if (!open) {
      return;
    }
    open = false;
    if (e.mounted) {
      e.remove();
    }
    e.dispose();
  }

  e = OverlayEntry(
    // 13 S28a: the theme of the opener as it is now
    builder: (_) => OpenerTheme(
      from: context,
      listExtra: false,
      child: ThemedModal(
        defaults: true,
        onEscape: close,
        builder: (ctx, c, mt) => LayoutBuilder(
          builder: (ctx, box) {
            final maxW = box.maxWidth.isFinite ? math.max(120.0, box.maxWidth - 24) : double.infinity;
            final maxH = box.maxHeight.isFinite ? math.max(120.0, box.maxHeight - 24) : double.infinity;
            final px = oldLook(ctx) != null;
            final size = _sourcesSize(mt, px: px);
            final clampedW = math.min(size.width, maxW);
            final clampedH = math.min(size.height, maxH);
            final win = SourcesWindow(model: m, onClose: close);
            // the old window draws its own edge
            final panel = px
                ? win
                : Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(mt.px(8)),
                      border: Border.all(color: c.edge),
                      boxShadow: dialogShadows(c),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: win,
                  );
            return NativeWindow.canOpenFurther
                ? FloatingPanel(width: clampedW, height: clampedH, child: panel)
                : ScrimPanel(width: clampedW, height: clampedH, onScrim: close, child: panel);
          },
        ),
      ),
    ),
  );
  Overlay.of(context).insert(e);
}
