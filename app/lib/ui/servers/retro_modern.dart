import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/menus.dart' show HoverTip;
import '../widgets/paint.dart';
import '../window/window_frame.dart' show TitleBar;
import 'bands.dart' show EtchLine;
import 'retro_look.dart';

/// The themes Retro Bright and Retro Dark of reHLSW Retro (13 S100e, S100v): the one-window Servers window in the reHLSW look. Colours, sizes and text
/// come from the reHLSW theme (presets, Custom, size presets, text zoom).
class ModernShellLook extends RetroLook {
  const ModernShellLook({super.iconsOnly, this.queries = hostHasQueries});

  /// This host asks servers itself. Without that the Send and Receive panes are left out.
  final bool queries;

  static final Map<(String, TextStyle), double> _wCache = <(String, TextStyle), double>{};

  static double _w(String s, TextStyle style) {
    final text = tr(s);
    final k = (text, style);
    final hit = _wCache[k];
    if (hit != null) {
      return hit;
    }
    if (_wCache.length > 64) {
      _wCache.clear();
    }
    final p = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
    final w = p.width.ceilToDouble();
    p.dispose();
    _wCache[k] = w;
    return w;
  }

  @override
  RetroLook fitted(BuildContext context, double width) {
    if (iconsOnly) {
      return this;
    }
    final pad = RehlswTheme.metricsOf(context).px(8);
    // Refresh all and Stop refresh are not equally wide: the bar keeps its words or not over a whole scan
    for (final refreshing in const <bool>[false, true]) {
      final last = places(context, refreshing: refreshing).toolXs.last;
      if (last + labelToolWidth(context, RetroPlaces.toolNames.last) + pad > width) {
        return const ModernShellLook(iconsOnly: true);
      }
    }
    return this;
  }

  @override
  RetroPlaces places(BuildContext context, {bool refreshing = false}) {
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final pad = m.px(8);
    final gap = m.px(4);
    final menuH = m.px(22);
    final comboH = m.heightCombo;
    // 13 S100b: the label column holds Game and IP/Port; Server list stands between the boxes
    final labelW = math.max(_w('Game:', t.body), _w('IP/Port:', t.body));
    final comboX = pad + labelW + pad;
    final comboY = menuH + 2 + gap;
    final addrY = comboY + comboH + gap;
    final tool = m.px(24);
    final toolTop = addrY + comboH + gap + 2;
    final labels = toolLabelsFor(refreshing: refreshing);
    final xs = <double>[], seps = <double>[];
    var x = pad;
    for (var i = 0; i < RetroPlaces.toolCount; i++) {
      xs.add(x);
      if (RetroPlaces.hidden.contains(i)) {
        continue;
      }
      final label = labels[i];
      x += (label == null ? tool : labelToolWidth(context, label)) + m.px(4);
      if (RetroPlaces.sepAfter.contains(i)) {
        seps.add(x + m.px(2));
        x += m.px(8);
      }
    }
    final spinW = m.px(16);
    final statusH = m.px(22);
    return RetroPlaces(
      menuH: menuH,
      comboX: comboX,
      comboY: comboY,
      addrY: addrY,
      comboH: comboH,
      rightGap: spinW + 6 + pad,
      gameGap: _w('Server list:', t.body) + 2 * pad,
      spinW: spinW,
      spinH: comboH,
      toolTop: toolTop,
      toolW: tool,
      toolH: tool,
      toolXs: xs,
      sepXs: seps,
      tableTop: toolTop + tool + gap,
      statusH: statusH,
      statusTextLeft: pad,
      statusTextRight: _statusW(context) + pad,
      maxGameW: m.px(260),
    );
  }

  // the panes Players, Send, Receive at the right of the status bar
  static double _paneW(BuildContext context) => RehlswTheme.metricsOf(context).px(100);
  double _statusW(BuildContext context) =>
      queries ? 3 * _paneW(context) + 2 * RehlswTheme.metricsOf(context).px(6) : _paneW(context);

  @override
  Widget caption(BuildContext context, {required String title, required String version}) => TitleBar(title: 'reHLSW', version: version);

  @override
  Rect labelRect(BuildContext context, String label, RetroPlaces p, RetroRow row) {
    final m = RehlswTheme.metricsOf(context);
    final w = _w(label, RehlswTheme.textOf(context).body);
    return switch (label) {
      'Server list:' => Rect.fromLTWH(row.listLabelX, p.comboY, w, p.comboH),
      'IP/Port:' => Rect.fromLTWH(m.px(8), p.addrY, w, p.comboH),
      _ => Rect.fromLTWH(m.px(8), p.comboY, w, p.comboH),
    };
  }

  @override
  Widget ground(BuildContext context, Size size, RetroPlaces p, RetroRow row) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final lineH = t.body.fontSize! * t.body.height!;
    Widget label(String s) {
      final r = labelRect(context, s, p, row);
      return Positioned(left: r.left, top: r.top + ((p.comboH - lineH) / 2).floorToDouble(), child: Label(s, style: t.body, color: c.textSecondary));
    }

    return IgnorePointer(
      child: Stack(
        children: <Widget>[
          Positioned(left: 0, right: 0, top: 0, height: p.tableTop, child: ColoredBox(color: c.sidebar)),
          Positioned(left: 0, right: 0, top: p.menuH, child: const EtchLine()),
          label('Game:'),
          label('Server list:'),
          label('IP/Port:'),
          Positioned(left: 0, right: 0, top: p.toolTop - 2, child: const EtchLine()),
          for (final x in p.sepXs) Positioned(left: x, top: p.toolTop + m.px(4), height: p.toolH - m.px(8), child: const EtchLine(axis: Axis.vertical)),
        ],
      ),
    );
  }

  @override
  Rect menuItemRect(BuildContext context, String label, double x) {
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final left = x == 0 ? m.px(4) : x;
    return Rect.fromLTWH(left, m.px(2), _w(label, t.body) + m.px(16), m.px(18));
  }

  @override
  Widget menuItem(BuildContext context, String label, {required bool open, required Pointer state}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Container(
      decoration: BoxDecoration(
        color: open ? c.selection : (state == Pointer.rest ? null : c.hover),
        borderRadius: BorderRadius.circular(m.radiusControl),
      ),
      alignment: Alignment.center,
      child: Label(label, style: t.body, color: open ? c.onSelection : c.text),
    );
  }

  @override
  Widget sourceBox(BuildContext context, {required String source, required String second, required String count, required Pointer state}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Container(
      decoration: BoxDecoration(
        color: c.input,
        borderRadius: BorderRadius.circular(m.radiusCombo),
        border: Border.all(color: state == Pointer.rest ? c.inputBorder : c.inputBorderHover),
      ),
      padding: EdgeInsets.symmetric(horizontal: m.px(6)),
      // every word gives way with "..." where the box is too narrow (the largest text step, 13 S34): never an overflow
      child: LayoutBuilder(
        builder: (context, box) {
          final fixed = m.px(12 + 8 + 6) + 12;
          final room = math.max(0.0, box.maxWidth - fixed);
          return Row(
        children: <Widget>[
          ConstrainedBox(constraints: BoxConstraints(maxWidth: room * 0.45), child: Label(source, style: t.body, color: c.text, ellipsis: true)),
          if (second.isNotEmpty) ...<Widget>[
            SizedBox(width: m.px(12)),
            Expanded(child: Label(second, style: t.body, color: c.text, ellipsis: true, raw: true)),
          ] else
            const Spacer(),
          SizedBox(width: m.px(8)),
          ConstrainedBox(constraints: BoxConstraints(maxWidth: room * 0.35), child: Label(count, style: t.secondary, color: c.textSecondary, ellipsis: true)),
          SizedBox(width: m.px(6)),
          SizedBox(width: 12, height: 12, child: FittedBox(child: SkinIcon(RehlswIcon.chevronDown, color: c.textSecondary))),
        ],
          );
        },
      ),
    );
  }

  @override
  Widget spin(BuildContext context, int pressed) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    Widget half(RehlswIcon icon, bool down) => Expanded(
      child: Container(
        color: down ? c.secondaryPressed : null,
        alignment: Alignment.center,
        child: SizedBox(width: 10, height: 10, child: FittedBox(child: SkinIcon(icon, color: c.textSecondary))),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(m.radiusControl),
      child: Container(
        decoration: BoxDecoration(
          color: c.secondaryButton,
          borderRadius: BorderRadius.circular(m.radiusControl),
          border: Border.all(color: c.controlBorder),
        ),
        child: Column(children: <Widget>[half(RehlswIcon.chevronUp, pressed == 1), half(RehlswIcon.chevronDown, pressed == 2)]),
      ),
    );
  }

  /// 13 S100p: the width of a tool with its word (a subtle reHLSW button, [m.px] 24 high): the button's padding at
  /// each side, the 16 px icon, the gap and the word in the language in use.
  static double labelToolWidth(BuildContext context, String label) {
    final m = RehlswTheme.metricsOf(context);
    final h = m.px(24);
    final pad = h >= m.heightButton ? m.spaceButtonPad : m.spaceButtonPadSmall;
    return 2 * pad + 16 + m.spaceIconGap + _w(label, RehlswTheme.textOf(context).body).ceilToDouble();
  }

  @override
  Widget toolButton(BuildContext context, RetroTool tool, Offset at) {
    final m = RehlswTheme.metricsOf(context);
    if (tool.label != null) {
      // 13 S100p: the icon with its word, as wide as they are (a Row: the button would fill the bar)
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // its tip too, as every tool (13 S100j)
          HoverTip(
            message: () => tr(tool.muted ? 'Only in the desktop app.' : tool.tip),
            child: SkinButton(
              label: tool.label,
              icon: tool.icon,
              kind: ButtonKind.subtle,
              toggle: tool.toggle,
              on: tool.checked,
              muted: tool.muted,
              heightPx: m.px(24),
              onTap: tool.onTap,
            ),
          ),
        ],
      );
    }
    return SkinButton(
      label: tool.tip,
      icon: tool.icon,
      iconOnly: true,
      kind: ButtonKind.subtle,
      toggle: tool.toggle,
      on: tool.checked,
      muted: tool.muted,
      tip: tool.muted ? 'Only in the desktop app.' : null,
      size: 24,
      heightPx: m.px(24),
      onTap: tool.onTap,
    );
  }

  @override
  Widget listWell(BuildContext context, Widget child) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const EtchLine(),
        Expanded(child: child),
      ],
    );
  }

  @override
  Widget statusGround(BuildContext context, {required int users, required String send, required String receive}) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final w = _paneW(context);
    Widget pane(String label, String value) => Container(
      width: w,
      height: m.px(16),
      padding: EdgeInsets.symmetric(horizontal: m.px(6)),
      decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(m.radiusField), border: Border.all(color: c.inputBorder)),
      child: Row(
        children: <Widget>[
          Label(label, style: t.secondary, color: c.textMuted),
          SizedBox(width: m.px(4)),
          Expanded(child: Label(value, style: t.secondary, color: c.textSecondary, ellipsis: true, raw: true)),
        ],
      ),
    );
    return Container(
      color: c.sidebar,
      padding: EdgeInsets.only(right: m.px(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const EtchLine(),
          Expanded(
            child: Row(
              children: <Widget>[
                const Spacer(),
                pane('Players:', '$users'),
                if (queries) ...<Widget>[
                  SizedBox(width: m.px(6)),
                  pane('Send:', send),
                  SizedBox(width: m.px(6)),
                  pane('Receive:', receive),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  TextStyle statusStyle(BuildContext context) => RehlswTheme.textOf(context).secondary;

  @override
  Color statusInk(BuildContext context) => RehlswTheme.of(context).textSecondary;
}
