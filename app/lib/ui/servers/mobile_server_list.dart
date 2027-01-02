import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show rowDim;

import '../../core/geo_service.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart';
import '../widgets/kit_box.dart' show onStrongSelection, strongSelection;
import '../widgets/paint.dart';
import 'country_flag.dart';
import 'mobile_game_picker.dart' show compactMutedInk, contrastRatio, selectionInk;
import 'server_list.dart' show BusyText, ServerName, listModeFor;

/// Touch-scrollable 2-line server list for the mobile Web Lite shell.
class MobileServerList extends StatefulWidget {
  const MobileServerList({
    super.key,
    required this.model,
    required this.onTapRow,
    this.onChooseGame,
    this.empty = '',
    this.emptyOf,
  });

  final ServersModel model;
  final ValueChanged<ListRow> onTapRow;
  final VoidCallback? onChooseGame;
  final String empty;
  final String Function()? emptyOf;

  @override
  State<MobileServerList> createState() => _MobileServerListState();
}

class _MobileServerListState extends State<MobileServerList> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final model = widget.model;
    return ColoredBox(
      color: c.list,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[
          model,
          model.rowsTick,
          model.progressTick,
          GeoService.instance,
        ]),
        builder: (context, _) {
          final rows = model.view;
          if (rows.isEmpty) {
            return _buildEmpty(context, c, t);
          }
          final sel = model.selected;
          return RawScrollbar(
            controller: _scroll,
            thumbColor: c.thumb,
            thickness: 4,
            radius: c.hasSharpCorners ? Radius.zero : const Radius.circular(2),
            child: ListView.builder(
              key: const ValueKey<String>('mobile:server-list'),
              controller: _scroll,
              padding: EdgeInsets.zero,
              itemExtent: 60.0,
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                final selected = identical(row, sel) || model.isSelected(row);
                return _MobileServerRow(
                  key: ValueKey<String>('mobile-row:${row.key}'),
                  model: model,
                  row: row,
                  selected: selected,
                  onTap: () => widget.onTapRow(row),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmpty(BuildContext context, RehlswColors c, RehlswTextStyles t) {
    final model = widget.model;
    if (model.listNeedsDesktop) {
      return DesktopAppNotice(
        game: model.gameLabel(model.game),
        icon: model.iconOf(model.game),
        inView: false,
      );
    }
    if (model.tab == ServersTab.internet && model.game.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SkinIcon(RehlswIcon.globe, size: 24, color: compactMutedInk(c)),
              const SizedBox(height: 12),
              SkinButton(
                key: const ValueKey<String>('mobile:empty-choose-game'),
                label: 'Choose game',
                icon: RehlswIcon.search,
                kind: ButtonKind.primary,
                heightPx: 40,
                onTap: widget.onChooseGame,
              ),
            ],
          ),
        ),
      );
    }
    final hint = widget.emptyOf?.call() ?? widget.empty;
    final busy = model.scanning &&
        (model.tab == ServersTab.lan || (model.tab == ServersTab.internet && model.game.isNotEmpty));
    final text = hint.isNotEmpty ? hint : 'No servers match the filters.';
    final emptyInk = compactMutedInk(c);
    final canReset = !busy &&
        (model.tab == ServersTab.lists || model.tab == ServersTab.history) &&
        model.entryCount > 0 &&
        (!model.filtersAtReset || model.game.isNotEmpty);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            busy
                ? BusyText(text, style: t.body.copyWith(color: emptyInk))
                : PText(
                    text,
                    textAlign: TextAlign.center,
                    style: t.body.copyWith(color: emptyInk),
                  ),
            if (canReset) ...<Widget>[
              const SizedBox(height: 12),
              SkinButton(
                key: const ValueKey<String>('empty:reset-filters'),
                label: 'Reset filters',
                kind: ButtonKind.subtle,
                heightPx: 34,
                onTap: () {
                  if (model.game.isNotEmpty) model.chooseGame('');
                  if (!model.filtersAtReset) model.resetFilters();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MobileServerRow extends StatelessWidget {
  const _MobileServerRow({
    super.key,
    required this.model,
    required this.row,
    required this.selected,
    required this.onTap,
  });

  final ServersModel model;
  final ListRow row;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c0 = RehlswTheme.of(context);
    final c = strongSelection(c0) && selected ? onStrongSelection(c0) : c0;
    final t = RehlswTheme.textOf(context);
    final f = row.rec;
    final (dimRow, dimPlayers) = rowDim(
      online: row.online,
      asked: row.asked,
      players: row.total,
      slots: f.max,
    );
    final selInk = selectionInk(c0);
    final restMuted = compactMutedInk(c0);
    final restBots = contrastRatio(c0.list, c0.bots) >= 3.0 ? c0.bots : c0.textSecondary;

    final countryCode = model.countryCodeOf(row);
    final showFlag = countryCode.isNotEmpty && (GeoService.instance.enabled || model.isWardogsRow(row));
    final ac = model.antiCheatCellOf(row);
    final showAc = ac.isNotEmpty && ac != 'None';
    final starred = model.isFavorite(row) || (model.tab == ServersTab.internet && model.inAnyList(row));

    final showGame = model.tab == ServersTab.lists || model.tab == ServersTab.history;
    final gameName = showGame ? model.gameCellOf(row) : '';
    final mapName = row.row.displayMap.trim();
    final modeName = model.tab == ServersTab.internet ? listModeFor(f).trim() : '';
    final subParts = <String>[
      if (mapName.isNotEmpty) mapName,
      if (gameName.isNotEmpty) gameName,
      if (modeName.isNotEmpty) modeName,
    ];
    final subtitle = subParts.isNotEmpty ? subParts.join(' - ') : row.address;

    final ping = row.shownPing;
    final pingColor = ping < 60 ? c0.pingGood : (ping <= 120 ? c0.pingMedium : c0.pingBad);

    final nameStyle = t.body.copyWith(fontSize: 13, height: 1.25);
    final subStyle = t.secondary.copyWith(fontSize: 11.5, height: 1.25);

    return Interactive(
      onTap: onTap,
      builder: (context, s) {
        final onSel = selected || s == Pointer.pressed;
        final bg = onSel ? c0.selection : (s == Pointer.hover ? c0.hover : c0.list);
        final primaryInk = onSel ? selInk : (dimRow ? restMuted : c.text);
        final secondaryInk = onSel ? selInk.withValues(alpha: 0.82) : (dimRow ? restMuted : c.textSecondary);
        final mutedInk = onSel ? selInk.withValues(alpha: 0.74) : restMuted;
        final botsInk = onSel ? mutedInk : restBots;
        return Container(
          height: 60.0,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            border: Border(bottom: BorderSide(color: c0.separator)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (showFlag) ...<Widget>[
                    CountryFlag(code: countryCode, width: 18, height: 12, listen: false),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: ServerName(
                      row.row.name,
                      style: nameStyle,
                      color: primaryInk,
                      red: onSel ? selInk : c.q3red,
                      tidy: true,
                      ellipsis: true,
                    ),
                  ),
                  if (f.password) ...<Widget>[
                    const SizedBox(width: 6),
                    SkinIcon(RehlswIcon.lock, size: 13, color: mutedInk),
                  ],
                  if (showAc) ...<Widget>[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        border: Border.all(color: onSel ? mutedInk : c0.separator),
                        borderRadius: c0.hasSharpCorners ? null : BorderRadius.circular(2),
                      ),
                      child: Label(ac, style: t.secondary.copyWith(fontSize: 9.5, height: 1.15), color: mutedInk, raw: true),
                    ),
                  ],
                  if (starred) ...<Widget>[
                    const SizedBox(width: 6),
                    SkinIcon(RehlswIcon.star, size: 13, color: onSel ? primaryInk : c0.star),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Label(
                      subtitle,
                      style: subStyle,
                      color: secondaryInk,
                      ellipsis: true,
                      raw: true,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _PlayersText(
                    row: row,
                    style: subStyle,
                    normalColor: dimPlayers ? mutedInk : secondaryInk,
                    botsColor: botsInk,
                  ),
                  if (ping > 0) ...<Widget>[
                    const SizedBox(width: 8),
                    Label(
                      '$ping ms',
                      style: subStyle,
                      color: onSel ? primaryInk : pingColor,
                      raw: true,
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PlayersText extends StatelessWidget {
  const _PlayersText({
    required this.row,
    required this.style,
    required this.normalColor,
    required this.botsColor,
  });

  final ListRow row;
  final TextStyle style;
  final Color normalColor;
  final Color botsColor;

  @override
  Widget build(BuildContext context) {
    final text = row.row.playersWithQueue;
    if (row.bots <= 0 || !row.asked) {
      return Label(text, style: style, color: normalColor, raw: true);
    }
    if (row.humans <= 0) {
      return Label(text, style: style, color: botsColor, raw: true);
    }
    // Highlight the parenthesized total containing bots in c.bots while keeping human count clear.
    final idx = text.indexOf(' (');
    final end = idx < 0 ? -1 : text.indexOf(')', idx);
    if (idx < 0 || end < 0) {
      return Label(text, style: style, color: botsColor, raw: true);
    }
    return Text.rich(
      TextSpan(
        style: style.copyWith(color: normalColor),
        children: <InlineSpan>[
          TextSpan(text: text.substring(0, idx)),
          TextSpan(text: text.substring(idx, end + 1), style: TextStyle(color: botsColor)),
          TextSpan(text: text.substring(end + 1)),
        ],
      ),
      maxLines: 1,
      softWrap: false,
    );
  }
}
