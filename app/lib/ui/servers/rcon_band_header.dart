import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/two_lines.dart';
import 'bands.dart';
import 'server_list.dart';

/// Header row of the modern [RconBand]: server name/address, Pin, optional User/Port, Password, Remember, status, Connect.
class RconBandHeader extends StatelessWidget {
  const RconBandHeader({
    super.key,
    required this.controller,
    required this.pwController,
    required this.userController,
    required this.portController,
    required this.omitStatus,
    required this.onCollapse,
    required this.onConnect,
    required this.onRememberChanged,
  });

  final RconController controller;
  final TextEditingController pwController;
  final TextEditingController userController;
  final TextEditingController portController;
  final bool omitStatus;
  final VoidCallback onCollapse;
  final VoidCallback onConnect;
  final ValueChanged<bool> onRememberChanged;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final r = controller.row;
    final (Color? dot, String st) = omitStatus
        ? (null, '')
        : switch (controller.state) {
            RconState.connected => (controller.statusBad ? c.pingBad : c.pingGood, controller.status.isEmpty ? 'Connected' : controller.status),
            RconState.connecting => (c.pingMedium, 'Connecting ...'),
            RconState.off when controller.status.isNotEmpty => (controller.statusBad ? c.pingBad : c.textMuted, controller.status),
            _ => (null, ''),
          };
    final pinCheck = (controller.connected || controller.logging)
        ? CheckLabel('Pin', key: const ValueKey<String>('rcon:pin'), checked: controller.pinned, onChanged: controller.setPinned)
        : null;
    final rememberPart = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: !controller.hasSavedPassword
          ? null
          : (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
              MenuEntry('Forget saved password', onTap: () {
                controller.forgetSavedPassword();
                pwController.clear();
              }),
            ]),
      child: CheckLabel(
        'Remember',
        key: const ValueKey<String>('rcon:remember'),
        checked: controller.remember,
        onChanged: onRememberChanged,
      ),
    );
    final off = controller.state == RconState.off;
    final connectButton = SkinButton(
      key: const ValueKey<String>('rcon:connect'),
      label: off ? 'Connect' : 'Disconnect',
      heightPx: m.px(22),
      // without a server there is nothing to connect to
      onTap: r == null && off ? null : onConnect,
    );
    // Enter in a login field connects. It never ends a session that is up or coming up (the button does that).
    void onEnter(String _) {
      if (controller.state == RconState.off) {
        onConnect();
      }
    }
    final needRowW = m.px(440 + (controller.needsUser ? 160 : 0) + (controller.needsPort ? 100 : 0) + (dot != null ? 140 : 0));
    return LayoutBuilder(
      builder: (context, box) {
        final tight = box.maxWidth < needRowW;
        final serverGap = tight ? 4.0 : m.px(8);
        final serverPart = Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            BandToggle('Rcon', key: const ValueKey<String>('rcon:toggle'), onTap: onCollapse),
            SizedBox(width: serverGap),
            if (r == null)
              Flexible(child: Label(rconChoose, style: t.body, color: c.textMuted, ellipsis: true))
            else ...<Widget>[
              Flexible(
                child: LayoutBuilder(
                  builder: (context, nameBox) {
                    final gap = math.min(serverGap, nameBox.maxWidth);
                    final addrMax = math.max(0.0, nameBox.maxWidth - gap);
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Flexible(
                          child: ServerName(r.row.name, key: const ValueKey<String>('rcon:name'), style: t.body, color: c.text, red: c.q3red, tidy: true, ellipsis: true),
                        ),
                        SizedBox(width: gap),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: addrMax),
                          child: Padding(
                            padding: EdgeInsets.only(top: m.px(1)),
                            child: Label(r.address, style: t.secondary, color: c.textMuted, ellipsis: true),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              if (pinCheck != null) ...<Widget>[
                SizedBox(width: tight ? 4.0 : m.px(10)),
                pinCheck,
              ],
            ],
          ],
        );
        final pwW = tight ? math.max(90.0, math.min(110.0, box.maxWidth - 96.0)) : 140.0;
        final gapSm = tight ? 4.0 : m.px(6);
        final gapMd = tight ? 8.0 : m.px(14);
        if (tight) {
          final loginParts = <Widget>[
            if (controller.needsUser)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(child: Label('User:', style: t.secondary, color: c.textMuted, ellipsis: true)),
                  SizedBox(width: gapSm),
                  SkinField(key: const ValueKey<String>('rcon:user'), controller: userController, width: 80, maxLength: 32, onSubmitted: onEnter),
                ],
              ),
            if (controller.needsPort)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(child: Label('Port:', style: t.secondary, color: c.textMuted, ellipsis: true)),
                  SizedBox(width: gapSm),
                  SkinField(key: const ValueKey<String>('rcon:port'), controller: portController, width: 50, maxLength: 5, onSubmitted: onEnter),
                ],
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(child: Label('Password:', style: t.secondary, color: c.textMuted, ellipsis: true)),
                SizedBox(width: gapSm),
                SkinField(key: const ValueKey<String>('rcon:password'), controller: pwController, width: pwW, obscure: true, maxLength: 128, onSubmitted: onEnter),
              ],
            ),
            rememberPart,
            if (dot != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  StatusDot(dot),
                  SizedBox(width: m.px(5)),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: m.px(120)),
                    child: Label(st, key: const ValueKey<String>('rcon:status'), style: t.body, color: c.textSecondary, ellipsis: true),
                  ),
                ],
              ),
            connectButton,
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(height: m.px(22), child: serverPart),
              SizedBox(height: m.px(4)),
              Wrap(spacing: gapMd, runSpacing: m.px(4), crossAxisAlignment: WrapCrossAlignment.center, children: loginParts),
            ],
          );
        }
        final loginRow = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            if (controller.needsUser) ...<Widget>[
              Label('User:', style: t.secondary, color: c.textMuted),
              SizedBox(width: gapSm),
              SkinField(key: const ValueKey<String>('rcon:user'), controller: userController, width: 100, maxLength: 32, onSubmitted: onEnter),
              SizedBox(width: m.px(12)),
            ],
            if (controller.needsPort) ...<Widget>[
              Label('Port:', style: t.secondary, color: c.textMuted),
              SizedBox(width: gapSm),
              SkinField(key: const ValueKey<String>('rcon:port'), controller: portController, width: 50, maxLength: 5, onSubmitted: onEnter),
              SizedBox(width: m.px(12)),
            ],
            Label('Password:', style: t.secondary, color: c.textMuted),
            SizedBox(width: gapSm),
            SkinField(key: const ValueKey<String>('rcon:password'), controller: pwController, width: pwW, obscure: true, maxLength: 128, onSubmitted: onEnter),
            SizedBox(width: gapMd),
            rememberPart,
            if (dot != null) ...<Widget>[
              SizedBox(width: m.px(16)),
              StatusDot(dot),
              SizedBox(width: m.px(5)),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: m.px(260)),
                child: Label(st, key: const ValueKey<String>('rcon:status'), style: t.body, color: c.textSecondary, ellipsis: true),
              ),
            ],
            SizedBox(width: gapMd),
            connectButton,
          ],
        );
        return TwoLines(gap: m.px(24), lineHeight: m.px(22), firstMin: m.px(120), first: serverPart, second: loginRow);
      },
    );
  }
}
