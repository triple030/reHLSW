import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/settings_controller.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/list_keys.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../widgets/two_lines.dart';

/// Supported Games tab of the Settings window (design window-extra-settings-supported-games).
class SettingsGamesTab extends StatefulWidget {
  const SettingsGamesTab({super.key, required this.ctl, required this.iconOf, this.onAddGame});

  final SettingsController ctl;
  final String Function(String gameKey) iconOf;
  final void Function(GameDef? preset)? onAddGame;

  @override
  State<SettingsGamesTab> createState() => _SettingsGamesTabState();
}

class _SettingsGamesTabState extends State<SettingsGamesTab> {
  // the filter outlives the tab (the controller keeps it): a tab opened again shows the text its list is cut by
  late final TextEditingController _filter = TextEditingController(text: widget.ctl.supportedFilter);

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctl = widget.ctl;
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final rows = ctl.supportedGames;

    Widget colHeader(String label, int col, {double? width}) {
      final sorted = ctl.supportedSortCol == col;
      final child = Interactive(
        key: ValueKey<String>('settings:games-sort:$col'),
        onTap: () => ctl.sortSupported(col),
        builder: (context, s) =>
            kitHeaderCell(
              context,
              label: label,
              base: t.body,
              sorted: sorted,
              ascending: ctl.supportedSortAsc,
              hover: s == Pointer.hover,
              pressed: s == Pointer.pressed,
              padLeft: m.px(8),
              padRight: m.px(8),
            ) ??
            Container(
          height: m.px(18),
          padding: EdgeInsets.symmetric(horizontal: m.px(8)),
          alignment: Alignment.centerLeft,
          color: s == Pointer.hover ? c.hover : null,
          child: Label(
            sorted ? '$label ${ctl.supportedSortAsc ? '^' : 'v'}' : label,
            style: sorted ? t.bodyBold : t.body,
            color: sorted ? c.text : c.textSecondary,
            ellipsis: true,
          ),
        ),
      );
      return width != null ? SizedBox(width: width, child: child) : Expanded(child: child);
    }

    GameDef? selectedGame() {
      final key = ctl.selectedSupportedKey;
      if (key == null) {
        return null;
      }
      return ctl.catalog.byKey(key);
    }

    final listWell = LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < m.px(420);
        final typeW = math.min(m.px(126), box.maxWidth * (narrow ? 0.29 : 0.32));
        final instW = math.min(m.px(86), box.maxWidth * (narrow ? 0.10 : 0.18));
        return ListWell(
          decoration: BoxDecoration(
            color: c.list,
            borderRadius: BorderRadius.circular(m.radiusControl),
            border: Border.all(color: c.separator),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (c.kit != null)
                // a kit skin: ListHeader cells (13 S87)
                SizedBox(
                  height: c.kit!.sizeOf('ListHeader')?.height ?? m.px(18),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      colHeader('Game', 0),
                      colHeader('Master server type', 1, width: typeW),
                      colHeader('Installed', 2, width: instW),
                    ],
                  ),
                )
              else ...<Widget>[
                Row(
                  children: <Widget>[
                    colHeader('Game', 0),
                    Container(width: 1, height: m.px(14), color: c.separator),
                    colHeader('Master server type', 1, width: typeW),
                    Container(width: 1, height: m.px(14), color: c.separator),
                    colHeader('Installed', 2, width: instW),
                  ],
                ),
                Container(height: 1, margin: EdgeInsets.symmetric(horizontal: m.px(8)), color: c.separator),
              ],
              Expanded(
                child: ScrollLane(
                  // 13 S19b (old NameList): arrows, Page, Home, End and type-ahead
                  builder: (context, sc) => ListKeys(
                    names: [for (final r in rows) r.game.name],
                    selected: rows.indexWhere((r) => r.game.key == ctl.selectedSupportedKey),
                    controller: sc,
                    rowHeight: m.px(18),
                    onSelect: (i) => ctl.selectSupported(rows[i].game.key),
                    child: ListView.builder(
                      controller: sc,
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final r = rows[i];
                        final sel = ctl.selectedSupportedKey == r.game.key;
                        return ListRowTap(
                          key: ValueKey<String>('settings:supported:${r.game.key}'),
                          onTap: () => ctl.selectSupported(r.game.key),
                          builder: (context, s) {
                            // a kit skin: the ListRow part across the list, white text on the strong selection (13 S92)
                            final kit = c.kit != null;
                            Widget content(RehlswColors c) => Row(
                              children: <Widget>[
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(left: m.px(kit ? 8 : 6), right: m.px(6)),
                                    child: Row(
                                      children: <Widget>[
                                        GameIcon(widget.iconOf(r.game.key), placeholder: true),
                                        SizedBox(width: m.px(6)),
                                        Expanded(
                                          child: Label(
                                            r.game.name,
                                            style: t.body,
                                            color: sel ? c.text : (r.installed ? c.textMuted : c.text),
                                            ellipsis: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: typeW,
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                                    child: Label(r.masterType, style: t.secondary, color: c.textMuted, ellipsis: true),
                                  ),
                                ),
                                SizedBox(
                                  width: instW,
                                  child: r.installed ? Center(child: SkinIcon(RehlswIcon.check, color: c.textSecondary)) : const SizedBox(),
                                ),
                              ],
                            );
                            return kitRow(context, selected: sel, hover: s == Pointer.hover, height: m.px(18), child: content) ??
                                Container(
                                  height: m.px(18),
                                  margin: EdgeInsets.symmetric(horizontal: m.px(2)),
                                  decoration: BoxDecoration(
                                    color: sel ? c.selection : (s == Pointer.hover ? c.hover : null),
                                    borderRadius: BorderRadius.circular(m.radiusRow),
                                  ),
                                  child: content(sel && strongSelection(c) ? onStrongSelection(c) : c),
                                );
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    final buttons = WrapBar(
      alignment: MainAxisAlignment.spaceBetween,
      spacing: 0,
      runSpacing: m.px(6),
      children: <Widget>[
        SkinButton(
          key: const ValueKey<String>('settings:find-installed'),
          label: 'Find installed games',
          onTap: ctl.findInstalledGames,
        ),
        SkinButton(
          key: const ValueKey<String>('settings:add-to-games'),
          label: 'Add to my games...',
          kind: ButtonKind.primary,
          onTap: widget.onAddGame == null ? null : () => widget.onAddGame!(selectedGame()),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(m.px(20), m.px(12), m.px(20), m.px(10)),
      child: LayoutBuilder(
        builder: (context, outer) {
          final scroll = outer.maxHeight < m.px(220);
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SkinField(
                key: const ValueKey<String>('settings:games-filter'),
                controller: _filter,
                placeholder: 'Filter games',
                onChanged: ctl.setSupportedFilter,
              ),
              SizedBox(height: m.px(8)),
              if (scroll) SizedBox(height: m.px(120), child: listWell) else Expanded(child: listWell),
              SizedBox(height: m.px(10)),
              // one row; where it does not fit (13 S34) the buttons go under each other at the right
              buttons,
            ],
          );
          return scroll ? SingleChildScrollView(child: body) : body;
        },
      ),
    );
  }
}
