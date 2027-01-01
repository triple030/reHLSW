import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';

/// Maps tab content: live `*`/`?` wildcard filter bar + merged server/VPK stock maps grid with horizontal scrolling.
class RconMapsView extends StatelessWidget {
  const RconMapsView({
    super.key,
    required this.controller,
    required this.filterController,
    required this.filteredNames,
    required this.selectedName,
    required this.onFilterChanged,
    required this.onSelect,
    required this.onOpen,
  });

  final RconController controller;
  final TextEditingController filterController;
  final List<String> filteredNames;
  final String selectedName;
  final VoidCallback onFilterChanged;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final on = controller.connected;
    final total = controller.allMaps.length;
    if (!on || total == 0) {
      final hint = !on
          ? 'Connect to list the maps.'
          : (!controller.canListMaps
              ? 'This game does not support this tab over RCON. Use the Console tab.'
              : controller.mapsHint);
      return Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText(hint, style: t.body.copyWith(color: c.textMuted)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          height: m.px(24),
          padding: EdgeInsets.symmetric(horizontal: m.px(6)),
          decoration: BoxDecoration(
            color: c.sidebar,
            border: Border(bottom: BorderSide(color: c.separator)),
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: m.px(180),
                child: SkinField(
                  key: const ValueKey<String>('rcon:maps-filter'),
                  controller: filterController,
                  placeholder: 'Filter maps (*, ?)',
                  heightPx: m.px(18),
                  maxLength: 80,
                  onChanged: (_) => onFilterChanged(),
                ),
              ),
              SizedBox(width: m.px(8)),
              Label(
                filterController.text.trim().isEmpty
                    ? (filteredNames.length == 1 ? '1 map' : '${filteredNames.length} maps')
                    : '${filteredNames.length} / $total maps',
                key: const ValueKey<String>('rcon:maps-count'),
                style: t.secondary,
                color: c.textMuted,
              ),
            ],
          ),
        ),
        Expanded(
          child: filteredNames.isEmpty
              ? Padding(
                  padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
                  child: PText('No maps match the filter.', style: t.body.copyWith(color: c.textMuted)),
                )
              : _MapColumnsGrid(
                  names: filteredNames,
                  selectedName: selectedName,
                  onSelect: onSelect,
                  onOpen: onOpen,
                ),
        ),
      ],
    );
  }
}

class _MapColumnsGrid extends StatefulWidget {
  const _MapColumnsGrid({
    required this.names,
    required this.selectedName,
    required this.onSelect,
    required this.onOpen,
  });

  final List<String> names;
  final String selectedName;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onOpen;

  @override
  State<_MapColumnsGrid> createState() => _MapColumnsGridState();
}

class _MapColumnsGridState extends State<_MapColumnsGrid> {
  final ScrollController _scroll = ScrollController();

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
    final laneH = scrollLaneOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final colW = m.px(150);
        final rowsNoBar = math.max(1, ((box.maxHeight - m.px(8)) / m.rowDetails).floor());
        final colsNoBar = (widget.names.length + rowsNoBar - 1) ~/ rowsNoBar;
        final over = colsNoBar * colW + m.px(8) > box.maxWidth;
        final hBar = over ? laneH : 0.0;
        final rows = math.max(1, ((box.maxHeight - m.px(8) - hBar) / m.rowDetails).floor());
        final cols = (widget.names.length + rows - 1) ~/ rows;
        final extent = cols * colW + m.px(8);

        return Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && _scroll.hasClients && e.scrollDelta.dy != 0 && e.scrollDelta.dx == 0) {
              final next = (_scroll.offset + e.scrollDelta.dy).clamp(0.0, _scroll.position.maxScrollExtent);
              _scroll.jumpTo(next);
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: ListView.builder(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.all(m.px(4)),
                  itemExtent: colW,
                  itemCount: cols,
                  itemBuilder: (context, col) => SizedBox(
                    width: colW,
                    child: SingleChildScrollView(
                      physics: const NeverScrollableScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (var i = col * rows; i < math.min(widget.names.length, (col + 1) * rows); i++)
                            Interactive(
                              onTap: () => widget.onSelect(widget.names[i]),
                              onDoubleTap: () => widget.onOpen(widget.names[i]),
                              builder: (context, s) {
                                final isSel = widget.names[i] == widget.selectedName;
                                final isHover = !isSel && s != Pointer.rest;
                                return kitRow(
                                      context,
                                      selected: isSel,
                                      hover: isHover,
                                      height: m.rowDetails,
                                      padding: EdgeInsets.symmetric(horizontal: m.spaceCellPad),
                                      alignment: Alignment.centerLeft,
                                      child: (cc) => Label(widget.names[i], style: t.body, color: cc.text, raw: true),
                                    ) ??
                                    Container(
                                      height: m.rowDetails,
                                      padding: EdgeInsets.symmetric(horizontal: m.spaceCellPad),
                                      alignment: Alignment.centerLeft,
                                      decoration: BoxDecoration(
                                        color: isSel ? c.selection : (isHover ? c.hover : null),
                                        borderRadius: BorderRadius.circular(m.px(3)),
                                      ),
                                      child: Label(widget.names[i], style: t.body, color: isSel ? c.onSelection : c.text, raw: true),
                                    );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (over)
                SizedBox(
                  height: hBar,
                  child: AnimatedBuilder(
                    animation: _scroll,
                    builder: (context, _) => LaneBar(
                      key: const ValueKey<String>('hscroll:rcon-maps'),
                      axis: Axis.horizontal,
                      extent: extent,
                      view: box.maxWidth,
                      offset: _scroll.hasClients ? _scroll.offset : 0.0,
                      onTo: (v) {
                        if (_scroll.hasClients) {
                          _scroll.jumpTo(v.clamp(0.0, _scroll.position.maxScrollExtent));
                        }
                      },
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

/// Bottom bar for the Maps tab: Update, Change Level, command dropdown (`changelevel`/`amx_map`/`sm_map`), Kick all.
class RconMapsBottomBar extends StatelessWidget {
  const RconMapsBottomBar({
    super.key,
    required this.controller,
    required this.hasSelection,
    required this.kickAll,
    required this.selectedCommand,
    required this.onKickAllChanged,
    required this.onCommandChanged,
    required this.onChangeLevel,
  });

  final RconController controller;
  final bool hasSelection;
  final bool kickAll;
  final String selectedCommand;
  final ValueChanged<bool> onKickAllChanged;
  final ValueChanged<String> onCommandChanged;
  final VoidCallback onChangeLevel;

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final on = controller.connected && !controller.busy;
    final showCmdSelector =
        (controller.protocol == 'HL' || controller.protocol == 'HL2') && (controller.activeSet?.knowsStatus ?? true);
    final effectiveCmd = selectedCommand.isEmpty ? controller.detectedMapChangeCommand : selectedCommand;
    final isAdminModCmd = effectiveCmd == 'amx_map' || effectiveCmd == 'sm_map';

    return ClipRow(
      children: <Widget>[
        SkinButton(label: 'Update', onTap: on && controller.canListMaps ? () => unawaited(controller.loadMaps()) : null),
        SizedBox(width: m.spaceButtonGap),
        SkinButton(
          key: const ValueKey<String>('rcon:change'),
          label: 'Change Level',
          onTap: on && hasSelection && controller.canChangeMap ? onChangeLevel : null,
        ),
        if (showCmdSelector) ...<Widget>[
          SizedBox(width: m.spaceButtonGap),
          Builder(
            builder: (bCtx) => ComboBox(
              effectiveCmd,
              key: const ValueKey<String>('rcon:map-cmd'),
              width: 108,
              heightPx: m.heightButton,
              onTap: on
                  ? () {
                      final box = bCtx.findRenderObject() as RenderBox?;
                      final at = box == null ? Offset.zero : box.localToGlobal(Offset.zero);
                      showMenuAt(
                        bCtx,
                        at,
                        above: true,
                        minWidth: 130,
                        anchorRect: box == null ? null : (at & box.size),
                        openerToken: bCtx,
                        <MenuEntry>[
                          for (final cmd in const <String>['changelevel', 'amx_map', 'sm_map'])
                            MenuEntry(
                              cmd,
                              raw: true,
                              checked: effectiveCmd == cmd,
                              onTap: () => onCommandChanged(cmd),
                            ),
                        ],
                      );
                    }
                  : null,
            ),
          ),
        ],
        if (controller.hasKickChange) ...<Widget>[
          SizedBox(width: m.px(12)),
          CheckLabel(
            'Kick all on map change',
            checked: !isAdminModCmd && kickAll,
            onChanged: isAdminModCmd ? null : onKickAllChanged,
          ),
        ],
      ],
    );
  }
}

/// Filters [allMaps] by wildcard [pattern] (`*` and `?`) and returns matching map names.
List<String> filteredRconMapNames(List<(String, String)> allMaps, String pattern) {
  final names = <String>[for (final x in allMaps) x.$2];
  return filterMapsByWildcard(names, pattern);
}
