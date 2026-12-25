import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';

/// Live in-game chat stream parsed from HLDS/SRCDS/CS2 logs (`say`, `say_team`, `Server say`, `@` admin alerts).
class RconChatView extends StatefulWidget {
  const RconChatView({super.key, required this.controller});

  final RconController controller;

  @override
  State<RconChatView> createState() => _RconChatViewState();
}

class _RconChatViewState extends State<RconChatView> {
  final ScrollController _scroll = ScrollController();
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ctl = widget.controller;
    final msgs = ctl.chatMessages;
    if (msgs.isEmpty) {
      final hint = !ctl.connected
          ? 'Connect and start the live log to see in-game chat.'
          : (ctl.logging
              ? 'Waiting for chat messages ...'
              : 'Start the live log on the Log tab to receive in-game chat. You can send server say messages below.');
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText(hint, style: t.body.copyWith(color: c.textMuted)),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (e) {
        // every move counts: the wheel and the scroll bar send updates without drag details
        if (e is UserScrollNotification || e is ScrollUpdateNotification) {
          _follow = e.metrics.pixels >= e.metrics.maxScrollExtent - 2;
        }
        return false;
      },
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
            final lineColor = msg.isAdminAlert
                ? c.pingBad
                : (msg.isServer ? c.text : c.textSecondary);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
                MenuEntry(
                  'Copy message',
                  onTap: () => unawaited(Clipboard.setData(ClipboardData(text: msg.format()))),
                ),
                MenuEntry(
                  'Copy SteamID',
                  enabled: msg.steamId.isNotEmpty,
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
                padding: EdgeInsets.symmetric(horizontal: m.px(6), vertical: m.px(2)),
                decoration: msg.isAdminAlert
                    ? BoxDecoration(
                        border: Border(left: BorderSide(color: c.pingBad, width: 2)),
                      )
                    : null,
                child: PText.rich(
                  TextSpan(
                    children: <InlineSpan>[
                      if (msg.timestamp.isNotEmpty)
                        TextSpan(text: '[${msg.timestamp}] ', style: t.mono.copyWith(color: c.textMuted)),
                      if (msg.isAdminAlert)
                        TextSpan(
                          text: '${tr('[ADMIN]')} ',
                          style: t.mono.copyWith(color: c.pingBad, fontWeight: FontWeight.w700),
                        ),
                      if (msg.isServer)
                        TextSpan(
                          text: '${tr('[SERVER]')} ',
                          style: t.mono.copyWith(color: c.text, fontWeight: FontWeight.w700),
                        )
                      else ...<InlineSpan>[
                        if (msg.isDead) TextSpan(text: '${tr('[DEAD]')} ', style: t.mono.copyWith(color: c.textMuted)),
                        if (msg.isTeamChat)
                          TextSpan(
                            text: msg.team.isEmpty
                                ? '${tr('[TEAM]')} '
                                : '[${msg.team == 'TERRORIST' ? 'T' : msg.team}] ',
                            style: t.mono.copyWith(color: c.textMuted),
                          ),
                        TextSpan(
                          text: '${msg.sender}: ',
                          style: t.mono.copyWith(color: c.text, fontWeight: FontWeight.w700),
                        ),
                      ],
                      TextSpan(text: msg.text, style: t.mono.copyWith(color: lineColor)),
                    ],
                  ),
                  style: t.mono,
                  softWrap: true,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Bottom action bar for the Chat tab: `say` input field, Send button, and Archive toggle.
class RconChatBottomBar extends StatelessWidget {
  const RconChatBottomBar({
    super.key,
    required this.controller,
    required this.input,
    required this.focusNode,
    required this.onSend,
  });

  final RconController controller;
  final TextEditingController input;
  final FocusNode focusNode;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final showArchive = box.maxWidth >= m.px(230);
        return Row(
          children: <Widget>[
            Expanded(
              child: SkinField(
                key: const ValueKey<String>('rcon:chat-input'),
                controller: input,
                focusNode: focusNode,
                placeholder: controller.connected ? 'Say message' : '',
                enabled: controller.connected,
                maxLength: 240,
                heightPx: m.heightButton,
                onSubmitted: (_) {
                  onSend();
                  focusNode.requestFocus();
                },
              ),
            ),
            SizedBox(width: m.px(6)),
            SkinButton(
              key: const ValueKey<String>('rcon:chat-send'),
              label: 'Send',
              kind: ButtonKind.primary,
              minWidth: 56,
              onTap: controller.connected && !controller.busy ? onSend : null,
            ),
            if (showArchive) ...<Widget>[
              SizedBox(width: m.px(8)),
              CheckLabel(
                'Archive',
                key: const ValueKey<String>('rcon:chat-archive'),
                checked: controller.archiveLogs,
                onChanged: controller.setArchiveLogs,
              ),
            ],
          ],
        );
      },
    );
  }
}
