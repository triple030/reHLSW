import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/desktop.dart';
import '../../core/host_caps.dart' show commandPressed;
import '../../core/lang.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'lists_parts.dart';
import 'rcon_quick_actions.dart';
import 'rcon_table.dart';
import 'server_list.dart';

/// Quick ban duration presets (label, minutes; 0 = permanent).
const List<(String, int)> rconBanPresets = <(String, int)>[
  ('Permanent', 0),
  ('5 min', 5),
  ('30 min', 30),
  ('1 hour', 60),
  ('24 hours', 1440),
  ('7 days', 10080),
];

/// Supported auto-status polling intervals in seconds (5..600 s, default 30 s).
const List<int> rconAutoStatusIntervals = <int>[5, 15, 30, 60, 120, 300, 600];

/// Returns true iff [controller] is still connected to [expectedRowKey].
bool rconTargetStillValid(RconController controller, String? expectedRowKey) =>
    !controller.isDisposed && controller.connected && controller.row?.key == expectedRowKey;

/// Builds the full right-click context menu for one or multiple selected players.
List<MenuEntry> buildRconPlayerContextMenu({
  required BuildContext context,
  required RconController controller,
  required List<RconPlayer> selected,
  required Future<bool> Function(String title, String text, String yes) ask,
  Future<bool> Function(String title, String text, String yes, {String? commandPreview})? confirm,
  required VoidCallback? onConnectServer,
  bool Function()? validateTarget,
}) {
  if (selected.isEmpty) {
    return const <MenuEntry>[];
  }
  final multi = selected.length > 1;
  final single = selected.first;
  final on = controller.connected && !controller.busy;
  final expectedRowKey = controller.row?.key;
  final server = Q3Text.plain(controller.row?.row.name ?? '').trim();

  Future<bool> askWithPreview(String title, String text, String yes, String? preview) =>
      confirm != null ? confirm(title, text, yes, commandPreview: preview) : ask(title, text, yes);

  void copyText(String value) {
    unawaited(Clipboard.setData(ClipboardData(text: value)));
    controller.showStatusNote('Copied to clipboard.');
  }

  bool stillValid() => (validateTarget?.call() ?? true) && rconTargetStillValid(controller, expectedRowKey);

  List<RconPlayer> remainingTargets() {
    if (!stillValid()) {
      return const <RconPlayer>[];
    }
    return <RconPlayer>[
      for (final p in selected)
        if (controller.players.any((cur) => rconSamePlayer(cur, p))) p,
    ];
  }

  final hasSet = controller.activeSet != null;
  final canKickSelected = on &&
      (!hasSet || (controller.canKick && selected.every((p) => controller.planKick(p) != null)));
  final canBanIdSelected = on &&
      (!hasSet || (controller.canBanId && selected.every((p) => controller.planBan(p, 0, forceIp: false) != null)));
  final canBanIpSelected = on &&
      (!hasSet || (controller.canBanIp && selected.every((p) => controller.planBan(p, 0, forceIp: true) != null)));
  final allowTimedBans = !hasSet || controller.canBanTime;

  void runBan(int minutes, {required bool byIp, required bool kick}) {
    final effMins = allowTimedBans ? minutes : 0;
    final who = multi ? tr('${selected.length} players') : Q3Text.plain(single.name);
    final how = effMins == 0 ? 'permanently' : 'for $effMins minutes';
    final kind = byIp ? 'IP' : 'ID';
    final plans = <RconCommandPlan>[
      for (final p in selected)
        if (controller.planBan(p, effMins, kick: kick, forceIp: byIp) != null)
          controller.planBan(p, effMins, kick: kick, forceIp: byIp)!,
    ];
    unawaited(() async {
      if (await askWithPreview('Ban player', 'Ban $who by $kind $how${kick ? ' and kick' : ''}?', 'Ban', formatRconCommandPreview(plans))) {
        final targets = remainingTargets();
        if (targets.isNotEmpty) {
          await controller.banPlayers(targets, effMins, byIp: byIp, kick: kick);
        }
      }
    }());
  }

  void runCustomBan({required bool byIp, required bool kick}) {
    final ctl = TextEditingController(text: '30');
    final invalid = ValueNotifier<String?>(null);

    String? validate() => banMinutes(ctl.text) == null ? banMinutesHint : null;

    void submit(VoidCallback close) {
      final err = validate();
      invalid.value = err;
      if (err != null) {
        return;
      }
      final mins = banMinutes(ctl.text)!;
      close();
      if (remainingTargets().isEmpty) {
        return;
      }
      runBan(mins, byIp: byIp, kick: kick);
    }

    showSkinDialog(
      context,
      title: 'Ban duration',
      width: 380,
      submit: submit,
      busy: invalid,
      onClosed: () {
        ctl.dispose();
        invalid.dispose();
      },
      body: (ctx, close) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          final err = validate();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Label('Minutes (0 = permanent):', style: t.secondary, color: c.textSecondary),
              SizedBox(height: m.px(4)),
              SkinField(
                key: const ValueKey<String>('custom-ban:minutes'),
                controller: ctl,
                autofocus: true,
                maxLength: 7,
                onChanged: (_) {
                  invalid.value = validate();
                  setLocal(() {});
                },
                onSubmitted: (_) => submit(close),
              ),
              if (err != null) ...<Widget>[
                SizedBox(height: m.px(6)),
                Label(err, key: const ValueKey<String>('custom-ban:error'), style: t.secondary, color: c.pingBad),
              ],
            ],
          );
        },
      ),
      buttons: const <(String, bool, VoidCallback?)>[('Ban', true, null), ('Cancel', false, null)],
    );
  }

  List<MenuEntry> durationSubmenu({required bool byIp, required bool kick, required bool enabled}) {
    if (!allowTimedBans) {
      return <MenuEntry>[
        MenuEntry('Permanent', enabled: enabled, onTap: () => runBan(0, byIp: byIp, kick: kick)),
      ];
    }
    return <MenuEntry>[
      for (final (label, mins) in rconBanPresets)
        MenuEntry(label, enabled: enabled, onTap: () => runBan(mins, byIp: byIp, kick: kick)),
      const MenuEntry.separator(),
      MenuEntry('Custom...', enabled: enabled, onTap: () => runCustomBan(byIp: byIp, kick: kick)),
    ];
  }

  final steam = !multi ? SteamId.tryParse(single.id) : null;
  final kickPlans = <RconCommandPlan>[
    for (final p in selected)
      if (controller.planKick(p) != null) controller.planKick(p)!,
  ];
  final entries = <MenuEntry>[
    MenuEntry(
      multi ? 'Multi Kick (${selected.length})' : 'Kick',
      key: const ValueKey<String>('rcon-menu:kick'),
      enabled: canKickSelected,
      onTap: () => unawaited(() async {
        final who = multi ? '${selected.length} players' : Q3Text.plain(single.name);
        if (await askWithPreview('Kick player', 'Kick $who from $server?', 'Kick', formatRconCommandPreview(kickPlans))) {
          final targets = remainingTargets();
          if (targets.isNotEmpty) {
            await controller.kickPlayers(targets);
          }
        }
      }()),
    ),
    MenuEntry(
      'Kick with reason...',
      key: const ValueKey<String>('rcon-menu:kick-reason'),
      enabled: canKickSelected,
      onTap: () => showRconKickReasonDialog(
        context,
        controller: controller,
        selected: selected,
        label: multi ? 'Reason for kicking ${selected.length} players:' : 'Reason for kicking ${Q3Text.plain(single.name)}:',
        onSubmit: (reason) {
          final targets = remainingTargets();
          if (targets.isEmpty) {
            return;
          }
          unawaited(controller.kickPlayers(targets, reason: reason));
        },
      ),
    ),
    MenuEntry(
      'Kick & Connect',
      key: const ValueKey<String>('rcon-menu:kick-connect'),
      enabled: canKickSelected && !multi && onConnectServer != null,
      onTap: onConnectServer == null
          ? null
          : () => unawaited(() async {
              if (await askWithPreview(
                'Kick & Connect',
                'Kick ${Q3Text.plain(single.name)} and connect to $server?',
                'Kick & Connect',
                controller.planKick(single)?.displayPreview,
              )) {
                final targets = remainingTargets();
                if (targets.isNotEmpty) {
                  await controller.kickAndConnect(targets.first, onConnectServer);
                }
              }
            }()),
    ),
    const MenuEntry.separator(),
    MenuEntry(
      multi ? 'Multi Ban ID' : 'Ban ID',
      key: const ValueKey<String>('rcon-menu:ban-id'),
      enabled: canBanIdSelected,
      submenu: durationSubmenu(byIp: false, kick: false, enabled: canBanIdSelected),
    ),
    MenuEntry(
      multi ? 'Multi Ban ID & Kick' : 'Ban ID & Kick',
      key: const ValueKey<String>('rcon-menu:ban-id-kick'),
      enabled: canBanIdSelected && canKickSelected,
      submenu: durationSubmenu(byIp: false, kick: true, enabled: canBanIdSelected && canKickSelected),
    ),
    MenuEntry(
      multi ? 'Multi Ban IP' : 'Ban IP',
      key: const ValueKey<String>('rcon-menu:ban-ip'),
      enabled: canBanIpSelected,
      submenu: durationSubmenu(byIp: true, kick: false, enabled: canBanIpSelected),
    ),
    MenuEntry(
      multi ? 'Multi Ban IP & Kick' : 'Ban IP & Kick',
      key: const ValueKey<String>('rcon-menu:ban-ip-kick'),
      enabled: canBanIpSelected && canKickSelected,
      submenu: durationSubmenu(byIp: true, kick: true, enabled: canBanIpSelected && canKickSelected),
    ),
  ];

  if (!multi) {
    final plainName = Q3Text.plain(single.name);
    entries.add(const MenuEntry.separator());
    if (steam != null) {
      entries.add(
        MenuEntry(
          'SteamID',
          key: const ValueKey<String>('rcon-menu:steamid'),
          submenu: <MenuEntry>[
            MenuEntry(
              '${tr('Copy')} ${steam.steam2}',
              raw: true,
              onTap: () => copyText(steam.steam2),
            ),
            MenuEntry(
              '${tr('Copy')} ${steam.steam3}',
              raw: true,
              onTap: () => copyText(steam.steam3),
            ),
            MenuEntry(
              '${tr('Copy')} ${steam.steam64String}',
              raw: true,
              onTap: () => copyText(steam.steam64String),
            ),
            const MenuEntry.separator(),
            MenuEntry(
              'Open Steam Profile',
              onTap: () => DesktopPlatform.current.openHttpsUrl(steam.profileUrl),
            ),
          ],
        ),
      );
    }
    entries
      ..add(
        MenuEntry(
          'Copy name',
          key: const ValueKey<String>('rcon-menu:copy-name'),
          enabled: plainName.isNotEmpty,
          onTap: () => copyText(plainName),
        ),
      )
      ..add(
        MenuEntry(
          'Copy ID',
          enabled: single.id.isNotEmpty,
          onTap: () => copyText(single.id),
        ),
      )
      ..add(
        MenuEntry(
          'Copy slot',
          key: const ValueKey<String>('rcon-menu:copy-slot'),
          enabled: single.slot.isNotEmpty,
          onTap: () => copyText(single.slot),
        ),
      )
      ..add(
        MenuEntry(
          'Copy IP',
          enabled: single.address.isNotEmpty,
          onTap: () => copyText(single.address),
        ),
      );
  }
  return entries;
}

/// Multi-select Players table with Ctrl-click, Shift-range, Ctrl+A, sort arrows, and mouse drag-marquee selection.
class RconPlayersTable extends StatefulWidget {
  const RconPlayersTable({
    super.key,
    required this.controller,
    required this.selectedIndices,
    required this.onSelectionChanged,
    required this.onContextMenu,
    this.hint,
  });

  final RconController controller;
  final Set<int> selectedIndices;
  final ValueChanged<Set<int>> onSelectionChanged;
  final void Function(Set<int> indices, Offset globalPosition) onContextMenu;
  final String? hint;

  @override
  State<RconPlayersTable> createState() => _RconPlayersTableState();
}

class _RconPlayersTableState extends State<RconPlayersTable> {
  final ScrollController _scroll = ScrollController();
  late final FocusNode _focus = FocusNode(debugLabel: 'rcon players', onKeyEvent: _onKey);
  int _col = -1;
  bool _desc = false;
  /// The Shift anchor as the player's index in the list, not its row on screen: a new sort leaves it on its player.
  int? _anchor;
  int? _lead;
  String _serverKey = '';
  Offset? _marqueeStart;
  Offset? _marqueeCurrent;

  @override
  void initState() {
    super.initState();
    _serverKey = widget.controller.row?.key ?? '';
    widget.controller.addListener(_syncServerKey);
  }

  @override
  void didUpdateWidget(RconPlayersTable old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_syncServerKey);
      widget.controller.addListener(_syncServerKey);
    }
    _syncServerKey();
  }

  void _syncServerKey() {
    final key = widget.controller.row?.key ?? '';
    if (key != _serverKey) {
      _serverKey = key;
      _anchor = null;
      _lead = null;
      _marqueeStart = null;
      _marqueeCurrent = null;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncServerKey);
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  static String _displaySlot(RconPlayer p) {
    final s = p.slot.trim();
    if (s.isEmpty) return '';
    if (s == p.id.trim() || s == p.name.trim()) return '';
    return s;
  }

  List<List<String>> _rows() => <List<String>>[
    for (final p in widget.controller.players) <String>[_displaySlot(p), p.name, p.id, p.ping, p.address],
  ];

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    _syncServerKey();
    if (widget.controller.players.isEmpty) {
      return KeyEventResult.ignored;
    }
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.keyA && commandPressed) {
      widget.onSelectionChanged(<int>{for (var i = 0; i < widget.controller.players.length; i++) i});
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final delta = e.logicalKey == LogicalKeyboardKey.arrowDown
        ? 1
        : (e.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 0);
    if (delta == 0) {
      return KeyEventResult.ignored;
    }
    final order = rconOrder(_rows(), _col, _desc);
    if (order.isEmpty) {
      return KeyEventResult.ignored;
    }
    final curIndex = _lead != null && order.contains(_lead!)
        ? _lead!
        : (_anchor != null && order.contains(_anchor!)
            ? _anchor!
            : (widget.selectedIndices.isNotEmpty ? widget.selectedIndices.first : -1));
    final curPos = curIndex < 0 ? -1 : order.indexOf(curIndex);
    final nextPos = curPos < 0 ? (delta > 0 ? 0 : order.length - 1) : (curPos + delta).clamp(0, order.length - 1);
    final nextReal = order[nextPos];
    if (HardwareKeyboard.instance.isShiftPressed && curPos >= 0) {
      final anchorIdx = _anchor != null && order.contains(_anchor!) ? _anchor! : curIndex;
      _anchor = anchorIdx;
      _lead = nextReal;
      final anchorPos = order.indexOf(anchorIdx);
      widget.onSelectionChanged(<int>{
        for (var k = math.min(anchorPos, nextPos); k <= math.max(anchorPos, nextPos); k++) order[k],
      });
    } else {
      _anchor = nextReal;
      _lead = nextReal;
      widget.onSelectionChanged(<int>{nextReal});
    }
    if (_scroll.hasClients) {
      final rowH = RehlswTheme.metricsOf(context).rowDetails;
      final top = nextPos * rowH;
      final bot = top + rowH;
      final cur = _scroll.offset;
      final view = _scroll.position.viewportDimension;
      if (top < cur) {
        _scroll.jumpTo(top.clamp(0.0, _scroll.position.maxScrollExtent));
      } else if (bot > cur + view) {
        _scroll.jumpTo((bot - view).clamp(0.0, _scroll.position.maxScrollExtent));
      }
    }
    return KeyEventResult.handled;
  }

  void _sortBy(int i) => setState(() {
    _desc = _col == i && !_desc;
    _col = i;
  });

  void _handleRowTap(int orderPos, int realIndex, List<int> order, PointerDownEvent e) {
    _syncServerKey();
    _focus.requestFocus();
    final right = e.buttons == kSecondaryMouseButton;
    final hw = HardwareKeyboard.instance;
    final next = Set<int>.of(widget.selectedIndices);
    if (right) {
      if (!next.contains(realIndex)) {
        next
          ..clear()
          ..add(realIndex);
        _anchor = realIndex;
        _lead = realIndex;
      }
      widget.onSelectionChanged(next);
      widget.onContextMenu(next, e.position);
      return;
    }
    if (e.buttons != kPrimaryMouseButton) {
      return;
    }
    // the anchor's row in the order shown now (-1: none, or its player left the list)
    final anchorPos = _anchor == null ? -1 : order.indexOf(_anchor!);
    if (hw.isShiftPressed && anchorPos >= 0) {
      next
        ..clear()
        ..addAll(order.sublist(math.min(anchorPos, orderPos), math.max(anchorPos, orderPos) + 1));
      _lead = realIndex;
    } else if (commandPressed) {
      if (next.contains(realIndex)) {
        next.remove(realIndex);
      } else {
        next.add(realIndex);
      }
      _anchor = realIndex;
      _lead = realIndex;
    } else {
      next
        ..clear()
        ..add(realIndex);
      _anchor = realIndex;
      _lead = realIndex;
    }
    widget.onSelectionChanged(next);
  }

  void _updateMarqueeSelection(List<int> order, double rowHeight) {
    final start = _marqueeStart;
    final cur = _marqueeCurrent;
    if (start == null || cur == null || order.isEmpty) {
      return;
    }
    final scrollOff = _scroll.hasClients ? _scroll.offset : 0.0;
    final yTop = math.min(start.dy, cur.dy) + scrollOff;
    final yBot = math.max(start.dy, cur.dy) + scrollOff;
    // only rows the frame touches: a frame drawn below the last row chooses none
    final firstPos = math.max(0, (yTop / rowHeight).floor());
    final lastPos = math.min(order.length - 1, (yBot / rowHeight).floor());
    final next = <int>{
      for (var k = firstPos; k <= lastPos; k++) order[k],
    };
    widget.onSelectionChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    _syncServerKey();
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final rows = _rows();
    final order = rconOrder(rows, _col, _desc);

    return LayoutBuilder(
      builder: (context, box) {
        final laneW = scrollLaneOf(context);
        final availW = math.max(0.0, box.maxWidth - laneW);
        // Bounded Name width avoids a 900 px void on wide monitors, and generous Ping->Address spacing keeps columns clear.
        // Under the least width of the five columns (550 px at Compact) they all shrink by one factor and never overflow.
        final fit = math.min(1.0, availW / m.px(44 + 110 + 170 + 56 + 170));
        double part(double w) => fit < 1 ? (w * fit).floorToDouble() : w;
        final slotW = part(m.px(44));
        final idW = part(m.px(170));
        final pingW = part(m.px(56));
        final addrMinW = part(m.px(170));
        final nameW = (availW - slotW - idW - pingW - addrMinW).clamp(part(m.px(110)), m.px(300));
        final addrW = math.max(addrMinW, availW - slotW - nameW - idW - pingW);
        final columns = <(String, double, bool)>[
          ('Slot', slotW, true),
          ('Name', nameW, false),
          ('ID', idW, false),
          ('Ping', pingW, true),
          ('Address', addrW, false),
        ];

        Widget cell(int colIdx, String s, bool right, bool head, RehlswColors cc) {
          final isPing = colIdx == 3;
          final isAddress = colIdx == 4;
          final leftPad = isAddress ? m.px(14) : m.spaceCellPad;
          final rightPad = isPing ? m.px(10) : m.spaceCellPad;
          Widget content;
          if (head) {
            final sorted = colIdx == _col;
            final label = Label(s, style: t.secondary, color: sorted ? cc.text : cc.textSecondary);
            // the arrow needs its width: a column squeezed under it shows the title alone
            if (!sorted || columns[colIdx].$2 - leftPad - rightPad < 10 + m.px(3)) {
              content = label;
            } else {
              final arrow = SizedBox(
                width: 10,
                height: 10,
                child: FittedBox(child: SkinIcon(_desc ? RehlswIcon.chevronDown : RehlswIcon.chevronUp, color: cc.text)),
              );
              content = Row(
                mainAxisSize: MainAxisSize.min,
                children: right
                    ? <Widget>[arrow, SizedBox(width: m.px(3)), Flexible(child: label)]
                    : <Widget>[Flexible(child: label), SizedBox(width: m.px(3)), arrow],
              );
            }
          } else {
            content = ServerName(s, style: t.body, color: cc.text, red: cc.q3red, ellipsis: true);
          }
          return Padding(
            padding: EdgeInsets.only(left: leftPad, right: rightPad),
            child: Align(
              alignment: right ? Alignment.centerRight : Alignment.centerLeft,
              child: content,
            ),
          );
        }

        Widget title(int i, Widget child) => Interactive(
          key: ValueKey<String>('rcon:sort:${columns[i].$1}'),
          cursor: SystemMouseCursors.click,
          onTap: () => _sortBy(i),
          builder: (context, s) => ColoredBox(
            color: s != Pointer.rest ? c.hover : c.fixedTransparent,
            child: child,
          ),
        );

        Widget line(List<String> cells, {bool head = false, RehlswColors? colors}) => SizedBox(
          height: head ? m.rowHeader : m.rowDetails,
          child: Row(
            children: <Widget>[
              for (var i = 0; i < columns.length; i++)
                SizedBox(
                  width: columns[i].$2,
                  child: head
                      ? title(i, cell(i, cells[i], columns[i].$3, head, colors ?? c))
                      : cell(i, cells[i], columns[i].$3, head, colors ?? c),
                ),
            ],
          ),
        );

        Rect? marqueeRect;
        if (_marqueeStart != null && _marqueeCurrent != null) {
          marqueeRect = Rect.fromPoints(_marqueeStart!, _marqueeCurrent!);
        }

        return Focus(
          focusNode: _focus,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              kitHeaderBand(context, line([for (final col in columns) col.$1], head: true)),
              if (c.kit == null) SizedBox(height: 1, child: ColoredBox(color: c.separator)),
              Expanded(
                child: widget.hint != null
                    ? Padding(
                        padding: EdgeInsets.only(top: m.px(6), left: m.px(8)),
                        child: PText(widget.hint!, style: t.body.copyWith(color: c.textMuted)),
                      )
                    : GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (d) {
                          // Do not start marquee selection over the right scrollbar track.
                          if (d.localPosition.dx >= box.maxWidth - laneW) {
                            return;
                          }
                          _focus.requestFocus();
                          setState(() {
                            _marqueeStart = d.localPosition;
                            _marqueeCurrent = d.localPosition;
                          });
                        },
                        onPanUpdate: (d) {
                          if (_marqueeStart == null) {
                            return;
                          }
                          setState(() => _marqueeCurrent = d.localPosition);
                          _updateMarqueeSelection(order, m.rowDetails);
                        },
                        onPanEnd: (_) => setState(() {
                          _marqueeStart = null;
                          _marqueeCurrent = null;
                        }),
                        onPanCancel: () => setState(() {
                          _marqueeStart = null;
                          _marqueeCurrent = null;
                        }),
                        child: Stack(
                          children: <Widget>[
                            ScrollLane(
                              controller: _scroll,
                              builder: (context, ctl) => ListView.builder(
                                controller: ctl,
                                padding: EdgeInsets.zero,
                                itemExtent: m.rowDetails,
                                itemCount: rows.length,
                                itemBuilder: (context, k) {
                                  final i = order[k];
                                  final sel = widget.selectedIndices.contains(i);
                                  return Listener(
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: (e) => _handleRowTap(k, i, order, e),
                                    child: kitRow(context, selected: sel, child: (cc) => line(rows[i], colors: cc)) ??
                                        ColoredBox(
                                          color: sel ? c.selection : c.fixedTransparent,
                                          child: line(rows[i], colors: sel && strongSelection(c) ? onStrongSelection(c) : c),
                                        ),
                                  );
                                },
                              ),
                            ),
                            if (marqueeRect != null && marqueeRect.width.abs() + marqueeRect.height.abs() > 4)
                              Positioned.fromRect(
                                rect: marqueeRect,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    key: const ValueKey<String>('rcon:players-marquee'),
                                    decoration: BoxDecoration(
                                      color: c.selection.withValues(alpha: 0.25),
                                      border: Border.all(color: c.accent),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Bottom action bar for the Players tab: Refresh, Kick, Ban, minutes field, Auto-status toggle + interval dropdown.
class RconPlayersBottomBar extends StatelessWidget {
  const RconPlayersBottomBar({
    super.key,
    required this.controller,
    required this.selectedCount,
    required this.minutesController,
    required this.onKick,
    required this.onBan,
  });

  final RconController controller;
  final int selectedCount;
  final TextEditingController minutesController;
  final VoidCallback onKick;
  final VoidCallback onBan;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final on = controller.connected && !controller.busy;
    final sel = on && selectedCount > 0;
    final canBanAny = controller.canBanId || controller.canBanIp;
    final canTime = controller.canBanTime;

    return ClipRow(
      children: <Widget>[
        SkinButton(label: 'Refresh', onTap: on && controller.canListPlayers ? () => unawaited(controller.loadPlayers()) : null),
        SizedBox(width: m.spaceButtonGap),
        SkinButton(
          key: const ValueKey<String>('rcon:kick'),
          label: selectedCount > 1 ? 'Kick ($selectedCount)' : 'Kick',
          onTap: sel && controller.canKick ? onKick : null,
        ),
        SizedBox(width: m.spaceButtonGap),
        SkinButton(
          key: const ValueKey<String>('rcon:ban'),
          label: selectedCount > 1 ? 'Ban ($selectedCount)' : 'Ban',
          onTap: sel && canBanAny ? onBan : null,
        ),
        if (canBanAny) ...<Widget>[
          SizedBox(width: m.px(8)),
          if (canTime) ...<Widget>[
            SkinField(key: const ValueKey<String>('rcon:minutes'), controller: minutesController, width: 48, maxLength: 7),
            SizedBox(width: m.px(5)),
            Label('minutes, 0 = permanent', style: t.secondary, color: c.textMuted),
          ] else
            Label('Permanent', style: t.secondary, color: c.textMuted),
        ],
        SizedBox(width: m.px(12)),
        CheckLabel(
          'Auto status',
          key: const ValueKey<String>('rcon:auto-status'),
          checked: controller.autoStatus,
          onChanged: controller.canListPlayers ? controller.setAutoStatus : null,
        ),
        SizedBox(width: m.px(4)),
        Builder(
          builder: (bCtx) => ComboBox(
            '${controller.autoStatusSeconds}s',
            key: const ValueKey<String>('rcon:auto-status-interval'),
            width: 62,
            heightPx: m.heightButton,
            onTap: () {
              final box = bCtx.findRenderObject() as RenderBox?;
              final at = box == null ? Offset.zero : box.localToGlobal(Offset.zero);
              showMenuAt(
                bCtx,
                at,
                above: true,
                minWidth: 90,
                anchorRect: box == null ? null : (at & box.size),
                openerToken: bCtx,
                <MenuEntry>[
                  for (final sec in rconAutoStatusIntervals)
                    MenuEntry(
                      '${sec}s',
                      raw: true,
                      checked: controller.autoStatusSeconds == sec,
                      onTap: () => controller.setAutoStatus(controller.autoStatus, seconds: sec),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
