import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/paint.dart';

/// Servers toolbar (05 L0): sidebar toggle, segments, Connect (play icon, retry mark while Auto-retry is on), Quick refresh,
/// Refresh all, Info right. Icons only: every button a 24 px square with its label as tooltip.
/// Right click on Connect: [onConnectMenu]; on an empty part of the toolbar: [onToolbarMenu] (global positions).
class ServersToolbar extends StatelessWidget {
  const ServersToolbar({
    super.key,
    required this.onSidebar,
    required this.tab,
    required this.onTab,
    required this.autoRetry,
    required this.onQuickRefresh,
    required this.onRefreshAll,
    this.onStopRefresh,
    required this.onInfo,
    this.refreshing = false,
    this.onConnect,
    this.iconsOnly = false,
    this.onConnectMenu,
    this.onToolbarMenu,
    this.width,
  });

  /// The toolbar's width (null: unknown, the names show as the mode says).
  final double? width;

  static const List<String> tabs = <String>['Internet', 'Lists', 'History', if (hostHasLan) 'LAN'];

  /// Pill widths of the design (window-01), design px.
  static const List<double> tabWidths = <double>[64, 46, 60, 40];

  final VoidCallback onSidebar;
  final int tab;
  final ValueChanged<int> onTab;

  /// Auto-retry on: the retry mark on Connect.
  final bool autoRetry;
  final VoidCallback? onQuickRefresh;
  final VoidCallback? onRefreshAll;
  final VoidCallback? onStopRefresh;
  final VoidCallback onInfo;
  final bool refreshing;
  final VoidCallback? onConnect;
  final bool iconsOnly;
  final ValueChanged<Offset>? onConnectMenu;
  final ValueChanged<Offset>? onToolbarMenu;

  static const Key connectKey = ValueKey<String>('button:connect');

  static Object? _textWidthKey;
  static double _textWidthVal = 0;

  /// 05 L0, 13 S34a: the width the toolbar needs with every name, at the text step in use: the buttons (padding, the
  /// 16 px icon, its gap, the name), the segments (their design width or the name with 10 px each side), the gaps and
  /// 8 px between the left group and Info.
  double textWidth(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final key = (m.layout, m.textSize, t.body.fontSize, t.body.fontFamily, t.bodyBold.fontWeight, c.toggleOnIsBold, tab, refreshing, Lang.changes.value, scaler);
    if (key == _textWidthKey) {
      return _textWidthVal;
    }
    final h = centreIn(m.heightToolbar, m.px(22)).height;
    final pad = h >= m.heightButton ? m.spaceButtonPad : m.spaceButtonPadSmall;
    double text(String s, TextStyle style) {
      final p = TextPainter(
        text: TextSpan(text: tr(s), style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = p.width.ceilToDouble();
      p.dispose();
      return w;
    }

    double button(String s) => 2 * pad + 16 + m.spaceIconGap + text(s, t.body);
    var w = 2 * m.spaceToolbarPad + button('Sidebar') + m.px(8);
    for (var i = 0; i < tabs.length; i++) {
      final style = i == tab && c.toggleOnIsBold ? t.bodyBold : t.body;
      w += math.max(m.px(tabWidths[i]), 2 * m.px(10) + text(tabs[i], style)) + (i < tabs.length - 1 ? m.spaceSegmentGap : 0);
    }
    _textWidthKey = key;
    final refreshW = button(refreshing ? 'Stop refresh' : 'Refresh all');
    return _textWidthVal = w + m.px(8) + button('Connect') + m.px(12) + button('Quick refresh') + m.spaceButtonGap + refreshW + m.px(8) + button('Preview');
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    // A right click on a control is its own; the toolbar menu takes only the empty parts.
    var taken = false;
    Widget own(Widget w, [ValueChanged<Offset>? menu]) => Listener(
      onPointerDown: (e) {
        if (e.buttons == kSecondaryMouseButton) {
          taken = true;
          menu?.call(e.position);
        }
      },
      child: w,
    );
    // Icons + text where every name fits, else the icons with their tips (05 L0, 13 S34a)
    final icons = iconsOnly || (width != null && width! < textWidth(context));
    // buttons in the middle of the bar, equal whole pixel gaps (design "Button centring": 22 at 7 in the 36 px toolbar)
    final bt = centreIn(m.heightToolbar, m.px(icons ? 24 : 22));
    Widget button(
      String label,
      RehlswIcon icon,
      VoidCallback? onTap, {
      Key? key,
      bool badge = false,
    }) => SkinButton(
      key: key,
      label: label,
      icon: icon,
      onTap: onTap,
      iconOnly: icons,
      badge: badge,
      heightPx: bt.height,
    );
    // where Connect is, for its menu: the button's own context (a GlobalKey made here was a new one at every build,
    // so the button was built as new and lost the keyboard focus, 13 S56d)
    BuildContext? connectBox;
    Widget tabSegment(int i) => Segment(
      tabs[i],
      key: ValueKey<String>('tab:${tabs[i]}'),
      minWidth: tabWidths[i],
      selected: tab == i,
      onTap: () => onTab(i),
    );
    return Listener(
      onPointerDown: (e) {
        if (e.buttons == kSecondaryMouseButton && !taken) {
          onToolbarMenu?.call(e.position);
        }
        taken = false;
      },
      child: Container(
        key: const ValueKey<String>('toolbar'),
        height: m.heightToolbar,
        color: c.toolbar,
        // Controls at whole pixels from the top: 7 (21 high), 6 in icon mode (24 high), as the design.
        padding: EdgeInsets.fromLTRB(m.spaceToolbarPad, bt.top, m.spaceToolbarPad, 0),
        alignment: Alignment.topLeft,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: ClipRow(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    own(
                      icons
                          ? SkinButton(
                              key: const ValueKey<String>('button:sidebar'),
                              label: 'Sidebar',
                              icon: RehlswIcon.sidebar,
                              iconOnly: true,
                              onTap: onSidebar,
                            )
                          // 05 L0: Icons + text: the Sidebar button with its name too
                          : SkinButton(
                              key: const ValueKey<String>('button:sidebar'),
                              label: 'Sidebar',
                              icon: RehlswIcon.sidebar,
                              heightPx: bt.height,
                              onTap: onSidebar,
                            ),
                    ),
                    SizedBox(width: m.px(8)),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        for (var i = 0; i < tabs.length; i++) ...<Widget>[
                          Padding(
                            padding: EdgeInsets.only(top: math.max(0, ((bt.height - m.heightSegmented) / 2).floorToDouble())),
                            child: own(tabSegment(i)),
                          ),
                          if (i < tabs.length - 1) SizedBox(width: m.spaceSegmentGap),
                        ],
                      ],
                    ),
                    SizedBox(width: m.px(8)),
                    own(
                      Builder(
                        builder: (at) {
                          connectBox = at;
                          return button('Connect', RehlswIcon.connect, onConnect, key: connectKey, badge: autoRetry);
                        },
                      ),
                      onConnectMenu == null
                          ? null
                          : (_) {
                              final at = connectBox;
                              final box = at != null && at.mounted ? at.findRenderObject() as RenderBox? : null;
                              onConnectMenu!(box == null ? Offset.zero : box.localToGlobal(Offset(m.px(12), m.px(18))));
                            },
                    ),
                    SizedBox(width: m.px(12)),
                    own(
                      button(
                        'Quick refresh',
                        RehlswIcon.refresh,
                        refreshing ? null : onQuickRefresh,
                        key: const ValueKey<String>('button:quick'),
                      ),
                    ),
                    SizedBox(width: m.spaceButtonGap),
                    own(
                      refreshing
                          ? button('Stop refresh', RehlswIcon.stop, onStopRefresh, key: const ValueKey<String>('button:all'))
                          : button('Refresh all', RehlswIcon.refreshAll, onRefreshAll, key: const ValueKey<String>('button:all')),
                    ),
                  ],
                ),
              ),
            ),
            // 05 L0e: no on state; the band shows it
            own(button('Preview', RehlswIcon.info, onInfo, key: const ValueKey<String>('button:info'))),
          ],
        ),
      ),
    );
  }
}
