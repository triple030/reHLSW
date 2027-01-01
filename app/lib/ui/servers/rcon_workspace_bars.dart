import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/lang.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/menus.dart';
import 'rcon_band.dart' show rconTabs;
import 'rcon_console_tab.dart';
import 'rcon_quick_actions.dart';

/// Tab strip for [RconWorkspace] with horizontal scroll on tight widths and Find/Clear actions on the Console tab.
class RconWorkspaceTabBar extends StatelessWidget {
  const RconWorkspaceTabBar({
    super.key,
    required this.controller,
    required this.keyPrefix,
    required this.activeTab,
    required this.tightTabs,
    required this.consoleSearchOpen,
    required this.onSelectTab,
    required this.onToggleSearch,
  });

  final RconController controller;
  final String keyPrefix;
  final int activeTab;
  final bool tightTabs;
  final bool consoleSearchOpen;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onToggleSearch;

  String _tabTitle(int i) {
    if (i == 1 && controller.unreadAdminAlerts > 0 && activeTab != 1) {
      return 'Chat (${controller.unreadAdminAlerts})';
    }
    return rconTabs[i];
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final hasLines = controller.console.lines.isNotEmpty;
    final showActions = hasRconQuickActions(controller);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: m.px(8)),
      child: SizedBox(
        height: m.heightSegmented,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var i = 0; i < rconTabs.length; i++) ...<Widget>[
                      if (i > 0) SizedBox(width: tightTabs ? 2 : m.px(2)),
                      if (tightTabs)
                        Interactive(
                          key: ValueKey<String>('$keyPrefix-tab:${rconTabs[i]}'),
                          onTap: () => onSelectTab(i),
                          builder: (context, s) => Container(
                            height: m.heightSegmented,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: activeTab == i ? c.accent : (s == Pointer.hover ? c.hover : c.secondaryButton),
                              borderRadius: BorderRadius.circular(m.radiusButton),
                            ),
                            alignment: Alignment.center,
                            child: Label(
                              _tabTitle(i),
                              style: activeTab == i && c.toggleOnIsBold ? t.bodyBold : t.body,
                              color: activeTab == i ? c.onAccent : c.textSecondary,
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          height: m.heightSegmented,
                          child: IntrinsicWidth(
                            child: Segment(
                              _tabTitle(i),
                              key: ValueKey<String>('$keyPrefix-tab:${rconTabs[i]}'),
                              selected: activeTab == i,
                              onTap: () => onSelectTab(i),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (showActions) ...<Widget>[
              SizedBox(width: m.px(6)),
              Builder(
                builder: (bCtx) => RconTabActionButton(
                  key: ValueKey<String>('$keyPrefix:actions-btn'),
                  label: 'Actions',
                  onTap: () {
                    final rb = bCtx.findRenderObject() as RenderBox?;
                    final pos = rb == null ? Offset.zero : rb.localToGlobal(Offset(0, rb.size.height));
                    showMenuAt(
                      bCtx,
                      pos,
                      minWidth: 200,
                      anchorRect: rb == null ? null : (rb.localToGlobal(Offset.zero) & rb.size),
                      openerToken: bCtx,
                      buildRconQuickActionsMenu(bCtx, controller),
                    );
                  },
                ),
              ),
            ],
            if (activeTab == 0) ...<Widget>[
              SizedBox(width: m.px(6)),
              RconTabActionButton(
                key: ValueKey<String>('$keyPrefix:console-find-btn'),
                label: 'Find',
                active: consoleSearchOpen,
                onTap: onToggleSearch,
              ),
              SizedBox(width: m.px(4)),
              RconTabActionButton(
                key: ValueKey<String>('$keyPrefix:console-clear-btn'),
                label: 'Clear',
                onTap: hasLines ? controller.clearConsole : null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Bottom command bar for the Console tab: command prompt input, Complete, History, and Send.
class RconConsoleBottomBar extends StatelessWidget {
  const RconConsoleBottomBar({
    super.key,
    required this.controller,
    required this.keyPrefix,
    required this.input,
    required this.focusNode,
    required this.onSend,
  });

  final RconController controller;
  final String keyPrefix;
  final TextEditingController input;
  final FocusNode focusNode;
  final VoidCallback onSend;

  static double _measureBtn(String label, TextStyle style, TextScaler scaler, RehlswMetrics m, double minDesignW) {
    final tp = TextPainter(
      text: TextSpan(text: tr(label), style: style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final w = math.max(m.px(minDesignW), tp.width.ceilToDouble() + m.px(26));
    tp.dispose();
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final textScale = scaler.scale(1.0).clamp(1.0, 3.0);
    final completeW = _measureBtn('Complete', t.body, scaler, m, 56);
    final historyW = _measureBtn('History', t.body, scaler, m, 48);
    final sendW = _measureBtn('Send', t.body, scaler, m, 60);
    final extrasThreshold = math.max(
      m.px(320) * textScale,
      completeW + historyW + sendW + m.px(12) + m.px(80),
    );
    VoidCallback? when(bool ok, VoidCallback f) => ok ? f : null;
    return LayoutBuilder(
      builder: (ctx, bBox) {
        final showExtras = bBox.maxWidth >= extrasThreshold;
        final bar = Row(
          children: <Widget>[
            Expanded(
              child: RconCommandInput(
                key: ValueKey<String>('$keyPrefix:input'),
                promptKey: ValueKey<String>('$keyPrefix:input-prompt'),
                controller: input,
                focusNode: focusNode,
                enabled: controller.connected,
                heightPx: m.heightButton,
                onSubmitted: (_) {
                  onSend();
                  focusNode.requestFocus();
                },
              ),
            ),
            if (showExtras) ...<Widget>[
              SizedBox(width: m.px(4)),
              SkinButton(
                key: ValueKey<String>('$keyPrefix:complete'),
                label: 'Complete',
                minWidth: 56,
                onTap: when(controller.connected, () => applyRconCompletion(controller, input)),
              ),
              SizedBox(width: m.px(4)),
              Builder(
                builder: (bCtx) => SkinButton(
                  key: ValueKey<String>('$keyPrefix:history'),
                  label: 'History',
                  minWidth: 48,
                  onTap: when(controller.connected, () => showRconHistoryMenu(bCtx, controller, input, focusNode)),
                ),
              ),
            ],
            SizedBox(width: m.px(4)),
            SkinButton(
              key: ValueKey<String>('$keyPrefix:send'),
              label: 'Send',
              kind: ButtonKind.primary,
              minWidth: 60,
              onTap: when(controller.connected, onSend),
            ),
          ],
        );
        final minBarW = sendW + m.px(48);
        if (bBox.maxWidth < minBarW) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: minBarW, child: bar),
          );
        }
        return bar;
      },
    );
  }
}

/// Bottom action bar for the Stats tab: Start/Stop log, Export CSV, and player count.
class RconStatsBottomBar extends StatelessWidget {
  const RconStatsBottomBar({
    super.key,
    required this.controller,
    required this.keyPrefix,
    required this.onToggleLog,
  });

  final RconController controller;
  final String keyPrefix;
  final VoidCallback onToggleLog;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    VoidCallback? when(bool ok, VoidCallback f) => ok ? f : null;
    return ClipRow(
      children: <Widget>[
        SkinButton(
          key: ValueKey<String>('$keyPrefix:log'),
          label: controller.logging || controller.startingLog ? 'Stop log' : 'Start log',
          onTap: when(controller.connected && controller.canLog, onToggleLog),
        ),
        SizedBox(width: m.spaceButtonGap),
        SkinButton(
          key: ValueKey<String>('$keyPrefix:csv'),
          label: 'Export CSV',
          onTap: when(controller.match != null, controller.exportCsv),
        ),
        Padding(
          padding: EdgeInsets.only(left: m.px(8)),
          child: Label(
            controller.match == null ? '' : counted(controller.match!.players.length, 'player'),
            style: t.secondary,
            color: c.textMuted,
          ),
        ),
      ],
    );
  }
}
