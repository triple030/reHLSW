import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/lang.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';

/// Live in-game chat stream parsed from HLDS/SRCDS/CS2 logs (`say`, `say_team`, `Server say`, `@` admin calls).
class RconChatView extends StatefulWidget {
  const RconChatView({
    super.key,
    required this.controller,
    this.onToggleLog,
  });

  final RconController controller;
  final VoidCallback? onToggleLog;

  @override
  State<RconChatView> createState() => _RconChatViewState();
}

class _RconChatViewState extends State<RconChatView> {
  final ScrollController _scroll = ScrollController();
  final FocusNode _selFocus = FocusNode(debugLabel: 'rcon chat select');
  bool _follow = true;
  int _lastRev = -1;

  @override
  void initState() {
    super.initState();
    _lastRev = widget.controller.chatRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      widget.controller.clearAdminAlerts();
      if (_follow && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void didUpdateWidget(RconChatView old) {
    super.didUpdateWidget(old);
    final rev = widget.controller.chatRevision;
    if (widget.controller.unreadAdminAlerts > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.controller.clearAdminAlerts();
        }
      });
    }
    if (rev != _lastRev) {
      _lastRev = rev;
      if (_follow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _selFocus.dispose();
    super.dispose();
  }

  static Color _teamColor(String teamLabel, RehlswColors c) {
    final isDark = c.list.computeLuminance() < 0.5;
    switch (teamLabel.toUpperCase()) {
      case 'CT' || 'BLUE' || 'ALLIES':
        return isDark ? const Color(0xFF7B9FC4) : const Color(0xFF3E638C);
      case 'T' || 'TERRORIST' || 'RED' || 'AXIS':
        return isDark ? const Color(0xFFC97B73) : const Color(0xFF9C4A43);
      default:
        return c.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ctl = widget.controller;
    final msgs = ctl.chatMessages;
    if (msgs.isEmpty) {
      if (!ctl.connected) {
        return Padding(
          padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
          child: PText('Connect to see in-game chat.', style: t.body.copyWith(color: c.textMuted)),
        );
      }
      if (!ctl.canLog) {
        final msg = ctl.canSay
            ? 'Live chat feed is not available for this game. You can still send announcements below.'
            : 'Live log not available.';
        return Padding(
          padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
          child: PText(msg, style: t.body.copyWith(color: c.textMuted)),
        );
      }
      if (ctl.startingLog) {
        return Padding(
          padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
          child: PText('Starting live log ...', style: t.body.copyWith(color: c.textMuted)),
        );
      }
      if (ctl.logging) {
        final waitingText = ctl.logDroppedPackets > 0
            ? ctl.logCompactStatus
            : 'Waiting for chat messages ...';
        return Padding(
          padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
          child: PText(waitingText, style: t.body.copyWith(color: c.textMuted)),
        );
      }
      final offHint = ctl.logAutoSkipHint.isNotEmpty ? ctl.logAutoSkipHint : 'Log off';
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: m.px(8),
          runSpacing: m.px(4),
          children: <Widget>[
            PText(offHint, style: t.body.copyWith(color: c.textMuted)),
            if (widget.onToggleLog != null)
              SkinButton(
                key: const ValueKey<String>('rcon:chat-empty-start-log'),
                label: 'Start log',
                heightPx: m.px(20),
                onTap: widget.onToggleLog,
              ),
          ],
        ),
      );
    }

    final monoMuted = t.mono.copyWith(color: c.textMuted);
    final monoText = t.mono.copyWith(color: c.text);
    final monoBold = t.mono.copyWith(color: c.text, fontWeight: FontWeight.w700);
    final alertBorderColor = c.pingBad.withValues(alpha: 0.7);

    return NotificationListener<ScrollNotification>(
      onNotification: (e) {
        // every move counts: the wheel and the scroll bar send updates without drag details
        if (e is UserScrollNotification || e is ScrollUpdateNotification) {
          _follow = e.metrics.pixels >= e.metrics.maxScrollExtent - 2;
        }
        return false;
      },
      child: Actions(
        actions: <Type, Action<Intent>>{DismissIntent: DoNothingAction(consumesKey: false)},
        child: DefaultSelectionStyle(
          selectionColor: c.selection,
          child: SelectableRegion(
            focusNode: _selFocus,
            selectionControls: emptyTextSelectionControls,
            contextMenuBuilder: null,
            child: ScrollLane(
              controller: _scroll,
              barKey: const ValueKey<String>('scroll:rcon-chat'),
              builder: (context, sc) => ListView.builder(
                key: const ValueKey<String>('rcon:chat-list'),
                controller: sc,
                padding: EdgeInsets.symmetric(horizontal: m.px(6), vertical: m.px(4)),
                itemCount: msgs.length,
                itemBuilder: (context, i) {
                  final msg = msgs[i];
                  final teamLabel = msg.isServer ? '' : RconChatMessage.shortTeam(msg.team);
                  final isPlayerAlert = msg.isAdminAlert && !msg.isServer;
                  final bodySpans = <InlineSpan>[
                    if (msg.isServer) ...<InlineSpan>[
                      TextSpan(text: '${msg.sender}: ', style: monoBold),
                      TextSpan(text: msg.text, style: monoText),
                    ] else ...<InlineSpan>[
                      TextSpan(text: msg.sender, style: monoBold),
                      if (msg.isTeamChat) TextSpan(text: ' (team)', style: monoMuted),
                      if (msg.isDead) TextSpan(text: ' (dead)', style: monoMuted),
                      TextSpan(text: ': ', style: monoText),
                      if (isPlayerAlert && msg.text.startsWith('@')) ...<InlineSpan>[
                        TextSpan(text: '@', style: monoBold),
                        TextSpan(text: msg.text.substring(1), style: monoText),
                      ] else
                        TextSpan(text: msg.text, style: monoText),
                    ],
                  ];

                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
                      MenuEntry(
                        'Copy message',
                        onTap: () => unawaited(Clipboard.setData(ClipboardData(text: msg.format()))),
                      ),
                      if (msg.steamId.isNotEmpty)
                        MenuEntry(
                          'Copy SteamID',
                          onTap: () => unawaited(Clipboard.setData(ClipboardData(text: msg.steamId))),
                        ),
                      const MenuEntry.separator(),
                      MenuEntry(
                        'Clear chat',
                        enabled: msgs.isNotEmpty,
                        onTap: ctl.clearChat,
                      ),
                    ]),
                    child: Container(
                      padding: EdgeInsets.fromLTRB(isPlayerAlert ? m.px(5) : m.px(7), m.px(2), m.px(4), m.px(2)),
                      decoration: isPlayerAlert
                          ? BoxDecoration(
                              border: Border(left: BorderSide(color: alertBorderColor, width: 2)),
                            )
                          : null,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          SizedBox(
                            width: m.px(58),
                            child: Text(
                              msg.timestamp,
                              style: monoMuted,
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                          SizedBox(
                            width: m.px(42),
                            child: Text(
                              teamLabel,
                              style: t.mono.copyWith(color: _teamColor(teamLabel, c)),
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              softWrap: false,
                            ),
                          ),
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: bodySpans),
                              style: monoText,
                              softWrap: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom action bar for the Chat tab: `say` input field, Send, Stop/Start log, and compact live-log status.
class RconChatBottomBar extends StatelessWidget {
  const RconChatBottomBar({
    super.key,
    required this.controller,
    required this.input,
    required this.focusNode,
    required this.onSend,
    required this.onToggleLog,
    this.keyPrefix = 'rcon',
  });

  final RconController controller;
  final TextEditingController input;
  final FocusNode focusNode;
  final VoidCallback onSend;
  final VoidCallback onToggleLog;
  final String keyPrefix;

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
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final textScale = scaler.scale(1.0).clamp(1.0, 3.0);
    final logLabel = controller.logging || controller.startingLog ? 'Stop log' : 'Start log';
    final sendW = _measureBtn('Send', t.body, scaler, m, 56);
    final logW = _measureBtn(logLabel, t.body, scaler, m, 68);
    final btnsW = sendW + m.px(6) + logW + m.px(6);
    final statusThreshold = math.max(m.px(340) * textScale, btnsW + m.px(120) + m.px(68));
    return LayoutBuilder(
      builder: (context, box) {
        final showStatus = box.maxWidth >= statusThreshold;
        final canToggle = controller.connected && controller.canLog;
        final canSay = controller.connected && controller.canSay;
        final bar = Row(
          children: <Widget>[
            Expanded(
              child: SkinField(
                key: const ValueKey<String>('rcon:chat-input'),
                controller: input,
                focusNode: focusNode,
                placeholder: canSay ? 'Say message' : '',
                enabled: canSay,
                maxLength: 240,
                heightPx: m.heightButton,
                onSubmitted: (_) {
                  if (canSay) {
                    onSend();
                    focusNode.requestFocus();
                  }
                },
              ),
            ),
            SizedBox(width: m.px(6)),
            SkinButton(
              key: const ValueKey<String>('rcon:chat-send'),
              label: 'Send',
              kind: ButtonKind.primary,
              minWidth: 56,
              onTap: canSay && !controller.busy ? onSend : null,
            ),
            SizedBox(width: m.px(6)),
            SkinButton(
              key: ValueKey<String>('$keyPrefix:log'),
              label: logLabel,
              minWidth: 68,
              onTap: canToggle ? onToggleLog : null,
            ),
            if (showStatus && controller.connected && controller.canLog) ...<Widget>[
              SizedBox(width: m.px(8)),
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: m.px(180)),
                  child: Label(
                    controller.logCompactStatus,
                    key: ValueKey<String>('$keyPrefix:chat-log-status'),
                    style: t.secondary,
                    color: controller.logDroppedPackets > 0 ? c.pingBad : c.textMuted,
                    ellipsis: true,
                  ),
                ),
              ),
            ],
          ],
        );
        final minBarW = btnsW + m.px(48);
        if (box.maxWidth < minBarW) {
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
