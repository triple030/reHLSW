import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/kit_box.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'server_list.dart';

/// R25: the sort value of a cell: a number or a time (`m:ss`, `h:mm:ss`) by value, else the text ignoring case.
(num, String) rconSortKey(String s) {
  final t = s.trim();
  final n = num.tryParse(t);
  if (n != null) {
    return (n, '');
  }
  final m = RegExp(r'^(?:(\d{1,4}):)?(\d{1,4}):(\d{2})$').firstMatch(t);
  if (m != null) {
    return (int.parse(m.group(1) ?? '0') * 3600 + int.parse(m.group(2)!) * 60 + int.parse(m.group(3)!), '');
  }
  return (double.infinity, t.toLowerCase());
}

/// R25: the shown order of [rows] sorted by column [col] (-1: as given); equal keys keep their order.
List<int> rconOrder(List<List<String>> rows, int col, bool desc) {
  final idx = List<int>.generate(rows.length, (i) => i);
  if (col < 0) {
    return idx;
  }
  final keys = [for (final r in rows) rconSortKey(col < r.length ? r[col] : '')];
  int cmp(int a, int b) {
    final (na, ta) = keys[a];
    final (nb, tb) = keys[b];
    final c = na != nb ? na.compareTo(nb) : ta.compareTo(tb);
    return desc ? -c : c;
  }

  final keyed = [for (var i = 0; i < idx.length; i++) (idx[i], i)];
  keyed.sort((a, b) {
    final c = cmp(a.$1, b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  return [for (final k in keyed) k.$1];
}

/// Shared sortable table for RCON Bans and Stats tabs (R25).
class RconTable extends StatefulWidget {
  const RconTable({
    super.key,
    required this.columns,
    required this.rows,
    required this.selected,
    required this.onSelect,
    this.onMenu,
    this.hint,
  });

  /// Title, width (0 = flex), right aligned.
  final List<(String, double, bool)> columns;
  final List<List<String>> rows;
  final int selected;
  final ValueChanged<int> onSelect;
  final void Function(int index, Offset at)? onMenu;
  final String? hint;

  @override
  State<RconTable> createState() => _RconTableState();
}

class _RconTableState extends State<RconTable> {
  int _col = -1;
  bool _desc = false;

  void _sortBy(int i) => setState(() {
    _desc = _col == i && !_desc;
    _col = i;
  });

  @override
  Widget build(BuildContext context) {
    final columns = widget.columns, rows = widget.rows, selected = widget.selected, hint = widget.hint;
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final order = rconOrder(rows, _col, _desc);

    return LayoutBuilder(
      builder: (context, box) {
        final laneW = scrollLaneOf(context);
        final availW = math.max(0.0, box.maxWidth - laneW);
        var fixedSum = 0.0;
        var flexCount = 0;
        for (final col in columns) {
          if (col.$2 > 0) {
            fixedSum += col.$2;
          } else {
            flexCount++;
          }
        }
        final minTotal = fixedSum + flexCount * m.px(80);
        final fit = minTotal <= 0 ? 1.0 : math.min(1.0, availW / minTotal);
        final widths = <double>[
          for (final col in columns) col.$2 == 0 ? 0.0 : (fit < 1.0 ? (col.$2 * fit).floorToDouble() : col.$2),
        ];

        Widget cell(int colIdx, String s, bool right, bool head, RehlswColors cc) {
          final colW = widths[colIdx];
          final hPad = colW > 0 ? math.min(m.spaceCellPad, colW / 4) : m.spaceCellPad;
          Widget child;
          if (head) {
            final sorted = colIdx == _col;
            final label = Label(s, style: t.secondary, color: sorted ? cc.text : cc.textSecondary);
            if (!sorted || (colW > 0 && colW - 2 * hPad < 10 + m.px(3))) {
              child = label;
            } else {
              final arrow = SizedBox(
                width: 10,
                height: 10,
                child: FittedBox(child: SkinIcon(_desc ? RehlswIcon.chevronDown : RehlswIcon.chevronUp, color: cc.text)),
              );
              child = Row(
                mainAxisSize: MainAxisSize.min,
                children: right
                    ? <Widget>[arrow, SizedBox(width: m.px(3)), Flexible(child: label)]
                    : <Widget>[Flexible(child: label), SizedBox(width: m.px(3)), arrow],
              );
            }
          } else {
            child = ServerName(s, style: t.body, color: cc.text, red: cc.q3red, ellipsis: true);
          }
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: Align(
              alignment: right ? Alignment.centerRight : Alignment.centerLeft,
              child: child,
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
                if (widths[i] == 0)
                  Expanded(
                    child: head
                        ? title(i, cell(i, cells[i], columns[i].$3, head, colors ?? c))
                        : cell(i, cells[i], columns[i].$3, head, colors ?? c),
                  )
                else
                  SizedBox(
                    width: widths[i],
                    child: head
                        ? title(i, cell(i, cells[i], columns[i].$3, head, colors ?? c))
                        : cell(i, cells[i], columns[i].$3, head, colors ?? c),
                  ),
            ],
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            kitHeaderBand(context, line([for (final col in columns) col.$1], head: true)),
            if (c.kit == null) SizedBox(height: 1, child: ColoredBox(color: c.separator)),
            Expanded(
              child: hint != null
                  ? Padding(
                      padding: EdgeInsets.only(top: m.px(6), left: m.px(8)),
                      child: PText(hint, style: t.body.copyWith(color: c.textMuted)),
                    )
                  : ScrollLane(
                      builder: (context, ctl) => ListView.builder(
                        controller: ctl,
                        padding: EdgeInsets.zero,
                        itemExtent: m.rowDetails,
                        itemCount: rows.length,
                        itemBuilder: (context, k) {
                          final i = order[k];
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => widget.onSelect(i),
                            onSecondaryTapUp: widget.onMenu == null ? null : (d) => widget.onMenu!(i, d.globalPosition),
                            child: kitRow(context, selected: i == selected, child: (cc) => line(rows[i], colors: cc)) ??
                                ColoredBox(
                                  color: i == selected ? c.selection : c.fixedTransparent,
                                  child: line(rows[i], colors: i == selected && strongSelection(c) ? onStrongSelection(c) : c),
                                ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}
