import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/lang.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/two_lines.dart';
import 'bands.dart';
import 'server_list.dart';

double _measureHeaderText(String text, TextStyle style, TextScaler scaler, {bool raw = false}) {
  final tp = TextPainter(
    text: TextSpan(text: raw ? text : tr(text), style: style),
    maxLines: 1,
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final w = tp.width.ceilToDouble();
  tp.dispose();
  return w;
}

/// Minimum width needed for [RconBandHeader] to stay on a single row before wrapping onto two lines.
double rconHeaderNeedRowWidth(
  BuildContext context,
  RconController controller, {
  required bool hasStatus,
  required bool hasTrailing,
  bool showCollapseToggle = true,
  bool showPin = true,
  String trailingLabel = 'Undock',
}) {
  final m = RehlswTheme.metricsOf(context);
  final t = RehlswTheme.textOf(context);
  final scaler = MediaQuery.textScalerOf(context);
  final textScale = scaler.scale(1.0).clamp(1.0, 3.0);
  final legacyBase = m.px(
    440 +
        (controller.needsUser ? 180 : 0) +
        (controller.needsPort ? 110 : 0) +
        (hasStatus ? 140 : 0) +
        (hasTrailing ? 140 : 0),
  );
  final userW = controller.needsUser
      ? _measureHeaderText('User:', t.secondary, scaler) + m.px(6) + m.px(100) + m.px(12)
      : 0.0;
  final portW = controller.needsPort
      ? _measureHeaderText('Port:', t.secondary, scaler) + m.px(6) + m.px(50) + m.px(12)
      : 0.0;
  final pwW = _measureHeaderText('Password:', t.secondary, scaler) + m.px(6) + m.px(140) + m.px(14);
  final remW = m.px(16) + m.spaceCheckGap + _measureHeaderText('Remember', t.body, scaler);
  final statusW = hasStatus ? m.px(16) + m.px(8) + m.px(5) + m.px(32) * textScale : 0.0;
  final connectLabel = controller.state == RconState.off ? 'Connect' : 'Disconnect';
  final connectW = m.px(14) + math.max(m.px(56), _measureHeaderText(connectLabel, t.body, scaler) + m.px(26));
  final trailingW = hasTrailing
      ? m.px(8) + m.px(32) + _measureHeaderText(trailingLabel, t.secondary, scaler)
      : 0.0;
  final measuredLoginW = userW + portW + pwW + remW + statusW + connectW + trailingW + m.px(12);
  return math.max(legacyBase, measuredLoginW);
}

/// Header row of the modern [RconBand] and undocked RCON popouts: server name/address, optional Pin,
/// optional User/Port, Password, Remember, status, Connect, and optional trailing/Undock action.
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
    this.onUndock,
    this.trailing,
    this.keyPrefix = 'rcon',
    this.showCollapseToggle = true,
    this.showPin = true,
    this.showDisconnectedStatus = false,
  });

  final RconController controller;
  final TextEditingController pwController;
  final TextEditingController userController;
  final TextEditingController portController;
  final bool omitStatus;
  final VoidCallback onCollapse;
  final VoidCallback onConnect;
  final ValueChanged<bool> onRememberChanged;
  final VoidCallback? onUndock;
  final Widget? trailing;
  final String keyPrefix;
  final bool showCollapseToggle;
  final bool showPin;
  final bool showDisconnectedStatus;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final p = keyPrefix;
    final r = controller.row;
    final (Color? dot, String st) = omitStatus
        ? (null, '')
        : switch (controller.state) {
            RconState.connected => (controller.statusBad ? c.pingBad : c.pingGood, controller.status.isEmpty ? 'Connected' : controller.status),
            RconState.connecting => (c.pingMedium, 'Connecting ...'),
            RconState.off when controller.status.isNotEmpty => (controller.statusBad ? c.pingBad : c.textMuted, controller.status),
            RconState.off when showDisconnectedStatus => (c.offline, 'Disconnected'),
            _ => (null, ''),
          };
    final pinCheck = showPin && (controller.connected || controller.logging)
        ? CheckLabel('Pin', key: ValueKey<String>('$p:pin'), checked: controller.pinned, onChanged: controller.setPinned)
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
        key: ValueKey<String>('$p:remember'),
        checked: controller.remember,
        onChanged: onRememberChanged,
      ),
    );
    final off = controller.state == RconState.off;
    final connectButton = SkinButton(
      key: ValueKey<String>('$p:connect'),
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
    final undockTap = r == null ? null : onUndock;
    final trailingAction = trailing ??
        (onUndock == null
            ? null
            : (c.kit != null
                ? SkinButton(
                    key: ValueKey<String>('$p:undock'),
                    label: 'Undock',
                    heightPx: m.px(22),
                    onTap: undockTap,
                  )
                : _RconUndockButton(keyPrefix: p, onTap: undockTap)));
    final trailingLabel = trailing == null && onUndock != null ? 'Undock' : 'Close';
    final scaler = MediaQuery.textScalerOf(context);
    final textScale = scaler.scale(1.0).clamp(1.0, 3.0);
    final needRowW = rconHeaderNeedRowWidth(
      context,
      controller,
      hasStatus: dot != null,
      hasTrailing: trailingAction != null,
      showCollapseToggle: showCollapseToggle,
      showPin: showPin,
      trailingLabel: trailingLabel,
    );
    final rowLineH = math.max(m.px(22), ((t.body.fontSize ?? 13.0) * textScale + m.px(8)).ceilToDouble());
    final toggleMinW = showCollapseToggle ? m.px(37) + _measureHeaderText('Rcon', t.body, scaler) + 4.0 : 0.0;
    final pinMinW = pinCheck != null ? 4.0 + m.px(16) + m.spaceCheckGap + _measureHeaderText('Pin', t.body, scaler) : 0.0;
    final trailingNeedW = trailingAction == null ? 0.0 : m.px(6) + m.px(36) + _measureHeaderText(trailingLabel, t.secondary, scaler);
    return LayoutBuilder(
      builder: (context, box) {
        final tight = omitStatus || box.maxWidth < needRowW;
        final pinInTopRow = pinCheck != null && (!tight || box.maxWidth >= toggleMinW + pinMinW + m.px(60));
        final trailingInTopRow =
            trailingAction != null && box.maxWidth >= toggleMinW + (pinInTopRow ? pinMinW : 0.0) + m.px(90) + trailingNeedW;
        final serverGap = tight ? 4.0 : m.px(8);
        final serverPart = Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (showCollapseToggle) ...<Widget>[
              BandToggle('Rcon', key: ValueKey<String>('$p:toggle'), onTap: onCollapse),
              SizedBox(width: serverGap),
            ],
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
                          child: ServerName(r.row.name, key: ValueKey<String>('$p:name'), style: t.body, color: c.text, red: c.q3red, tidy: true, ellipsis: true),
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
              if (pinInTopRow) ...<Widget>[
                SizedBox(width: tight ? 4.0 : m.px(10)),
                pinCheck,
              ],
            ],
          ],
        );
        final pxScale = math.max(0.5, m.px(1));
        final pwW = tight ? math.max(60.0, math.min(110.0, (box.maxWidth - 96.0) / pxScale)) : 140.0;
        final gapSm = tight ? 4.0 : m.px(6);
        final gapMd = tight ? 8.0 : m.px(14);
        if (tight) {
          final loginParts = <Widget>[
            if (pinCheck != null && !pinInTopRow) pinCheck,
            if (controller.needsUser)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(child: Label('User:', style: t.secondary, color: c.textMuted, ellipsis: true)),
                  SizedBox(width: gapSm),
                  SkinField(key: ValueKey<String>('$p:user'), controller: userController, width: 80, maxLength: 32, onSubmitted: onEnter),
                ],
              ),
            if (controller.needsPort)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(child: Label('Port:', style: t.secondary, color: c.textMuted, ellipsis: true)),
                  SizedBox(width: gapSm),
                  SkinField(key: ValueKey<String>('$p:port'), controller: portController, width: 50, maxLength: 5, onSubmitted: onEnter),
                ],
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(child: Label('Password:', style: t.secondary, color: c.textMuted, ellipsis: true)),
                SizedBox(width: gapSm),
                HoverTip(
                  message: () => 'RCON passwords are sent unencrypted by the game protocol. Use on trusted networks or a VPN.',
                  child: SkinField(key: ValueKey<String>('$p:password'), controller: pwController, width: pwW, obscure: true, maxLength: 128, onSubmitted: onEnter),
                ),
              ],
            ),
            rememberPart,
            if (dot != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  StatusDot(dot),
                  SizedBox(width: m.px(5)),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: m.px(120)),
                      child: Label(st, key: ValueKey<String>('$p:status'), style: t.body, color: c.textSecondary, ellipsis: true),
                    ),
                  ),
                ],
              ),
            connectButton,
            if (trailingAction != null && !trailingInTopRow)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth),
                child: trailingAction,
              ),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: rowLineH),
                child: Row(
                  children: <Widget>[
                    Expanded(child: serverPart),
                    if (trailingInTopRow) ...<Widget>[
                      SizedBox(width: m.px(6)),
                      trailingAction,
                    ],
                  ],
                ),
              ),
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
              SkinField(key: ValueKey<String>('$p:user'), controller: userController, width: 100, maxLength: 32, onSubmitted: onEnter),
              SizedBox(width: m.px(12)),
            ],
            if (controller.needsPort) ...<Widget>[
              Label('Port:', style: t.secondary, color: c.textMuted),
              SizedBox(width: gapSm),
              SkinField(key: ValueKey<String>('$p:port'), controller: portController, width: 50, maxLength: 5, onSubmitted: onEnter),
              SizedBox(width: m.px(12)),
            ],
            Label('Password:', style: t.secondary, color: c.textMuted),
            SizedBox(width: gapSm),
            HoverTip(
              message: () => 'RCON passwords are sent unencrypted by the game protocol. Use on trusted networks or a VPN.',
              child: SkinField(key: ValueKey<String>('$p:password'), controller: pwController, width: pwW, obscure: true, maxLength: 128, onSubmitted: onEnter),
            ),
            SizedBox(width: gapMd),
            rememberPart,
            if (dot != null) ...<Widget>[
              SizedBox(width: m.px(16)),
              StatusDot(dot),
              SizedBox(width: m.px(5)),
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: m.px(260)),
                  child: Label(st, key: ValueKey<String>('$p:status'), style: t.body, color: c.textSecondary, ellipsis: true),
                ),
              ),
            ],
            SizedBox(width: gapMd),
            connectButton,
          ],
        );
        final headerRow = TwoLines(
          gap: m.px(24),
          lineHeight: rowLineH,
          firstMin: math.max(m.px(pinCheck != null ? 150 : 120), toggleMinW + pinMinW),
          first: serverPart,
          second: loginRow,
        );
        if (trailingAction == null) {
          return headerRow;
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: headerRow),
            SizedBox(width: m.px(8)),
            SizedBox(height: rowLineH, child: Center(child: trailingAction)),
          ],
        );
      },
    );
  }
}

class _RconUndockButton extends StatelessWidget {
  const _RconUndockButton({required this.keyPrefix, required this.onTap});

  final String keyPrefix;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final enabled = onTap != null;
    final isStockDark = c.isDark && c.list == const Color(0xFF232428) && c.separator == const Color(0xFF3F4147);
    return Interactive(
      key: ValueKey<String>('$keyPrefix:undock'),
      onTap: onTap,
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      builder: (context, s) {
        final Color bg;
        final Color border;
        final Color fg;
        if (!enabled) {
          bg = c.fixedTransparent;
          border = isStockDark ? const Color(0xFF2F323A) : (c.controlBorder.a > 0 ? c.controlBorder : c.separator);
          fg = c.textDisabled;
        } else if (isStockDark) {
          bg = switch (s) {
            Pointer.rest => c.fixedTransparent,
            Pointer.hover => const Color(0xFF32353C),
            Pointer.pressed => const Color(0xFF292B31),
          };
          border = s == Pointer.rest ? const Color(0xFF3A3D46) : const Color(0xFF4D525E);
          fg = s == Pointer.rest ? c.textSecondary : c.text;
        } else {
          bg = switch (s) {
            Pointer.rest => c.fixedTransparent,
            Pointer.hover => c.hover,
            Pointer.pressed => c.selection,
          };
          final restBorder = c.controlBorder.a > 0 ? c.controlBorder : c.separator;
          border = s == Pointer.rest ? restBorder : c.textMuted;
          fg = s == Pointer.rest ? c.textSecondary : c.text;
        }
        final deco = c.themedBox(
          color: bg,
          radius: m.radiusButton,
          borderColor: border,
          raised: enabled && s != Pointer.pressed,
        );
        return Container(
          constraints: BoxConstraints(minHeight: m.px(22)),
          padding: EdgeInsets.symmetric(horizontal: m.px(8), vertical: m.px(2)),
          decoration: deco,
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              PixelSnap(
                loose: false,
                child: CustomPaint(
                  size: Size.square(m.px(11)),
                  painter: _UndockIconPainter(fg),
                ),
              ),
              SizedBox(width: m.px(5)),
              Flexible(child: Label('Undock', style: t.secondary, color: fg, ellipsis: true)),
            ],
          ),
        );
      },
    );
  }
}

class _UndockIconPainter extends CustomPainter {
  _UndockIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 12.0;
    final sy = size.height / 12.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final box = Path()
      ..moveTo(5.5 * sx, 2.5 * sy)
      ..lineTo(2.5 * sx, 2.5 * sy)
      ..lineTo(2.5 * sx, 9.5 * sy)
      ..lineTo(9.5 * sx, 9.5 * sy)
      ..lineTo(9.5 * sx, 6.5 * sy);
    final arrow = Path()
      ..moveTo(7.0 * sx, 2.5 * sy)
      ..lineTo(9.5 * sx, 2.5 * sy)
      ..lineTo(9.5 * sx, 5.0 * sy);
    canvas.drawPath(box, paint);
    canvas.drawPath(arrow, paint);
    canvas.drawLine(Offset(9.5 * sx, 2.5 * sy), Offset(5.5 * sx, 6.5 * sy), paint);
  }

  @override
  bool shouldRepaint(_UndockIconPainter old) => old.color != color;
}
