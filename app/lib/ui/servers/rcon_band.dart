import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/lang.dart' show Lang;
import '../../core/mono.dart';
import '../../core/rcon.dart';
import '../../core/rows.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart' show PxButton, PxCanvas, S3, paintBevelRect;
import '../classic/px_paint.dart' show PxPaint;
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';
import 'bands.dart';
import 'rcon_band_header.dart';
import 'rcon_bans_tab.dart';
import 'rcon_console_tab.dart';
import 'rcon_maps_tab.dart';
import 'rcon_players_tab.dart';
import 'rcon_quick_actions.dart';
import 'rcon_table.dart';
import 'rcon_undocked_window.dart';
import 'rcon_workspace.dart';
import 'server_list.dart';

export 'rcon_console_tab.dart' show RconText;
export 'rcon_table.dart' show RconTable, rconOrder, rconSortKey;

part 'rcon_band_old.dart';

/// The tabs of the band (R17 + Chat tab).
const List<String> rconTabs = <String>['Console', 'Chat', 'Players', 'Maps', 'Bans', 'Log', 'Stats'];

/// Shared hook filled by [DetailsBand] so `Kick & Connect` can join the selected server without altering `ServersWindow`.
void Function(dynamic row)? rconJoinRowHook;

/// Rcon band (design window-03-rcon, 12-rcon R17 to R34): header with server, password, Remember, status, Connect;
/// tabs; the tab's box grows with the band (header and tabs stay on top), its input or button row stays at the bottom.
class RconBand extends StatefulWidget {
  const RconBand({
    super.key,
    required this.controller,
    required this.height,
    required this.onResize,
    this.onResizeEnd,
    this.onCollapse,
    this.onConnectServer,
  });

  /// The header toggle: closes the band.
  final VoidCallback? onCollapse;

  /// Optional join callback for `Kick & Connect` (falls back to [rconJoinRowHook] when present).
  final void Function(ListRow row)? onConnectServer;

  final RconController controller;
  final double height;
  final ValueChanged<double> onResize;
  final VoidCallback? onResizeEnd;

  @override
  State<RconBand> createState() => _RconBandState();
}

class _RconBandState extends State<RconBand> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _port = TextEditingController();

  String _shownKey = '';
  int _prefilled = 0;
  int _pwSyncSeq = 0;

  RconController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _pwSyncSeq = _c.passwordSyncSeq;
    _c.addListener(_sync);
    _apply();
  }

  @override
  void didUpdateWidget(RconBand old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_sync);
      _pwSyncSeq = widget.controller.passwordSyncSeq;
      widget.controller.addListener(_sync);
      _apply();
    }
  }

  void _sync() => _apply();

  void _apply() {
    final k = _c.row?.key ?? '';
    if (k != _shownKey) {
      _shownKey = k;
      _pw.text = _c.password;
      _user.text = _c.user;
      _port.text = _c.rconPort;
    }
    if (_c.passwordSyncSeq != _pwSyncSeq) {
      _pwSyncSeq = _c.passwordSyncSeq;
      _pw.text = _c.password;
    }
    if (_c.prefilled != _prefilled) {
      _prefilled = _c.prefilled;
      _pw.text = _c.password;
    }
  }

  @override
  void dispose() {
    _c.removeListener(_sync);
    _pw.dispose();
    _user.dispose();
    _port.dispose();
    super.dispose();
  }

  void _connect() {
    if (_c.state != RconState.off) {
      _c.disconnect();
      return;
    }
    if (_c.row == null) {
      return;
    }
    _c.password = _pw.text;
    _c.user = _user.text;
    _c.rconPort = _port.text;
    unawaited(_c.connect());
  }

  void _openUndocked() {
    unawaited(
      openUndockedConsoleWindow(
        context,
        controller: _c,
        onConnectServer: widget.onConnectServer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final old = oldLook(context);
    if (old != null) {
      return _OldRconBand(
        look: old,
        controller: _c,
        height: widget.height,
        onConnectServer: widget.onConnectServer,
      );
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Container(
      key: const ValueKey<String>('rcon-band'),
      height: widget.height,
      color: c.list,
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) => Stack(
          children: <Widget>[
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) {
                  final (Color? stDot, String stText) = switch (_c.state) {
                    RconState.connected => (_c.statusBad ? c.pingBad : c.pingGood, _c.status.isEmpty ? 'Connected' : _c.status),
                    RconState.connecting => (c.pingMedium, 'Connecting ...'),
                    RconState.off when _c.status.isNotEmpty => (_c.statusBad ? c.pingBad : c.textMuted, _c.status),
                    _ => (null, ''),
                  };
                  final needRowW = rconHeaderNeedRowWidth(
                    context,
                    _c,
                    hasStatus: stDot != null,
                    hasTrailing: true,
                  );
                  final isTight = box.maxWidth < needRowW;
                  final statusBelow = isTight && stDot != null;
                  final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 3.0);
                  final extraTopHeight = isTight
                      ? (m.px(26) * textScale + (textScale > 1.25 ? m.px(32) : 0.0) + (statusBelow ? m.px(20) * textScale : 0.0))
                      : 0.0;
                  final header = Padding(
                    padding: EdgeInsets.only(left: m.px(4), right: m.px(8)),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: m.px(22)),
                      child: RconBandHeader(
                        controller: _c,
                        pwController: _pw,
                        userController: _user,
                        portController: _port,
                        omitStatus: statusBelow,
                        onCollapse: widget.onCollapse ?? () {},
                        onConnect: _connect,
                        onRememberChanged: _c.setRemember,
                        onUndock: _openUndocked,
                      ),
                    ),
                  );
                  final statusBanner = !statusBelow
                      ? null
                      : Padding(
                          padding: EdgeInsets.fromLTRB(m.px(6), m.px(2), m.px(6), m.px(2)),
                          child: Row(
                            children: <Widget>[
                              StatusDot(stDot),
                              SizedBox(width: m.px(5)),
                              Expanded(
                                child: Label(
                                  stText,
                                  key: const ValueKey<String>('rcon:status'),
                                  style: t.body,
                                  color: c.textSecondary,
                                  ellipsis: true,
                                ),
                              ),
                            ],
                          ),
                        );
                  return RconWorkspace(
                    controller: _c,
                    onConnectServer: widget.onConnectServer,
                    keyPrefix: 'rcon',
                    topHeader: header,
                    statusBanner: statusBanner,
                    extraTopHeight: extraTopHeight,
                    bandChrome: true,
                  );
                },
              ),
            ),
            Positioned(left: 0, right: 0, top: 0, child: BandSplitter(onDrag: widget.onResize, onEnd: widget.onResizeEnd)),
          ],
        ),
      ),
    );
  }
}
