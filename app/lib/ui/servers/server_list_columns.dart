part of 'server_list.dart';

/// Column of the list: id, title, design width, sort key of the core (null: not sortable).
class ColumnSpec {
  const ColumnSpec(this.id, this.title, this.width, [this.sort]);
  final String id;
  final String title;
  final double width;
  final String? sort;
}

const List<ColumnSpec> serverColumns = <ColumnSpec>[
  ColumnSpec('#', '#', 26, '#'),
  ColumnSpec('lock', '', 22),
  ColumnSpec('Servers', 'Servers', 236, 'servers'),
  ColumnSpec('Game', 'Game', 100, 'game'),
  ColumnSpec('Mode', 'Mode', 56, 'mode'),
  ColumnSpec('Players', 'Players', 154, 'players'),
  ColumnSpec('Map', 'Map', 104, 'map'),
  ColumnSpec('Latency', 'Latency', 70, 'latency'),
  ColumnSpec('Country', 'Country', 118, 'country'),
  ColumnSpec('Version', 'Version', 54, 'version'),
  ColumnSpec('IP address', 'IP address', 136, 'ip'),
  ColumnSpec('Anti-Cheat', 'Anti-Cheat', 88, 'anticheat'),
  ColumnSpec('AddOns', 'AddOns', 120, 'addons'),
  ColumnSpec('Limits', 'Limits', 110, 'limits'),
];

/// Optional metadata columns toggleable in the column context menu (never Ranking or Comment).
const Set<String> optionalColumnIds = UiSettings.optionalColumns;

/// Movable columns including optional GeoIP and server metadata columns.
const List<String> allMovableColumns = <String>[
  'Servers',
  'Game',
  'Mode',
  'Players',
  'Map',
  'Latency',
  'Country',
  'Version',
  'IP address',
  'Anti-Cheat',
  'AddOns',
  'Limits',
];

const String _extraColsKey = UiSettings.extraColsKey;
const String _allOrderKey = 'srv.order.all';

/// Enabled optional columns from settings (`Country` defaults on, others opt-in via column menu).
Set<String> enabledOptionalColumns(UiSettings ui) => ui.enabledOptionalColumns;

/// Persists visibility of an optional column (`Country`, `Anti-Cheat`, `AddOns`, `Limits`).
void setOptionalColumnShown(UiSettings ui, String id, bool shown, {VoidCallback? onSave}) {
  if (!optionalColumnIds.contains(id)) {
    return;
  }
  ui.setOptionalColumnShown(id, shown);
  onSave?.call();
}

/// Effective movable column order combining core `srv.order` and optional column ordering.
List<String> effectiveColumnOrder(UiSettings ui) {
  final rawAll = ui.settings.get(_allOrderKey);
  if (rawAll.isEmpty) {
    final legacy = List<String>.of(ui.columnOrder);
    if (legacy.isNotEmpty && !legacy.contains('Country')) {
      final lat = legacy.indexOf('Latency');
      if (lat >= 0) {
        legacy.insert(lat + 1, 'Country');
      } else {
        final ver = legacy.indexOf('Version');
        if (ver >= 0) {
          legacy.insert(ver, 'Country');
        }
      }
    }
    return legacy;
  }
  final out = <String>[];
  for (final id in rawAll.split(',').take(40)) {
    if (allMovableColumns.contains(id) && !out.contains(id)) {
      out.add(id);
    }
  }
  return out;
}

/// Moves any movable column (core or optional) to [target]'s position.
void moveAnyColumn(UiSettings ui, String id, String target, {VoidCallback? onSave}) {
  if (id == target || !allMovableColumns.contains(id) || !allMovableColumns.contains(target)) {
    return;
  }
  final cur = effectiveColumnOrder(ui);
  final order = <String>[...cur, for (final c in allMovableColumns) if (!cur.contains(c)) c];
  final to = order.indexOf(target);
  order
    ..remove(id)
    ..insert(to, id);
  ui.settings.set(_allOrderKey, order.join(','));
  ui.setColumnOrder(<String>[for (final c in order) if (UiSettings.movableColumns.contains(c)) c]);
  onSave?.call();
}

/// History's Version column (05 L22d, old app): the last join.
const ColumnSpec lastConnectedColumn = ColumnSpec('Version', 'Last connected', 54, 'version');

/// WARDOGS' IP address column: shows server Join Codes instead of IP:port.
const ColumnSpec joinCodeColumn = ColumnSpec('IP address', 'Join Code', 136, 'ip');

/// Columns a tab has: the Lists tab has no lock column (design window-extra-lists; Version shows there, 05 L25b);
/// History names its Version column Last connected (05 L22d); WARDOGS names its IP address column Join Code.
/// Without [queries] of its own (a page) the host measures no latency or live rules, so Latency, AddOns, and Limits are left out.
List<ColumnSpec> tabColumns(ServersTab tab, {bool includeOptional = false, bool joinCode = false, bool queries = hostHasQueries}) => <ColumnSpec>[
  for (final c in serverColumns)
    if ((includeOptional || !optionalColumnIds.contains(c.id)) &&
        !(tab == ServersTab.lists && c.id == 'lock') &&
        (queries || (c.id != 'Latency' && c.id != 'AddOns' && c.id != 'Limits')))
      tab == ServersTab.history && c.id == 'Version'
          ? lastConnectedColumn
          : (joinCode && c.id == 'IP address' ? joinCodeColumn : c),
];

/// Columns shown: the tab's columns without the hidden ones (column menu), in the user's [order] (L25: # and the lock
/// first, the rest as dragged, columns the order does not name in their own order after it); Servers always shows.
List<ColumnSpec> columnsFor(
  ServersTab tab, {
  Set<String> hidden = const <String>{},
  Set<String> extraShown = const <String>{},
  List<String> order = const <String>[],
  bool joinCode = false,
  bool queries = hostHasQueries,
}) {
  final shown = <ColumnSpec>[
    for (final c in tabColumns(tab, includeOptional: true, joinCode: joinCode, queries: queries))
      if (c.id == 'Servers' ||
          (!hidden.contains(c.id) && (!optionalColumnIds.contains(c.id) || extraShown.contains(c.id))))
        c,
  ];
  int rank(ColumnSpec c) {
    if (c.id == '#' || c.id == 'lock') {
      return -1;
    }
    final i = order.indexOf(c.id);
    // by id: a tab's own column (History's Last connected) is not the object of the table
    return i < 0 ? order.length + serverColumns.indexWhere((s) => s.id == c.id) : i;
  }

  // List.sort is not stable: ties (# and the lock) keep their place by their index
  final ranks = {for (var i = 0; i < shown.length; i++) shown[i].id: rank(shown[i]) * 100 + i};
  return shown..sort((a, b) => ranks[a.id]!.compareTo(ranks[b.id]!));
}

/// Names of the columns in the column menu (06 S0): the lock column is "Password".
String columnMenuName(ColumnSpec c) => c.id == 'lock' ? 'Password' : c.title;

/// The column menu of the server list (design window-extra-column-menu): every column of the tab with a check mark,
/// Servers stays (disabled), plus Fit column(s) to content and Reset column width.
List<MenuEntry> serverColumnMenu(
  ServersTab tab,
  UiSettings ui, {
  bool joinCode = false,
  bool queries = hostHasQueries,
  String? clickedColumn,
  VoidCallback? onFitColumn,
  VoidCallback? onFitAll,
  VoidCallback? onSave,
}) {
  final hidden = ui.hiddenColumns;
  final extra = enabledOptionalColumns(ui);
  return <MenuEntry>[
    for (final c in tabColumns(tab, includeOptional: true, joinCode: joinCode, queries: queries))
      MenuEntry(
        columnMenuName(c),
        key: ValueKey<String>('column:${c.id}'),
        checked: c.id == 'Servers' || (optionalColumnIds.contains(c.id) ? extra.contains(c.id) : !hidden.contains(c.id)),
        enabled: c.id != 'Servers',
        onTap: () {
          if (optionalColumnIds.contains(c.id)) {
            setOptionalColumnShown(ui, c.id, !extra.contains(c.id), onSave: onSave);
          } else {
            ui.setColumnShown(c.id, hidden.contains(c.id));
          }
        },
      ),
    const MenuEntry.separator(),
    MenuEntry(
      'Fit column to content',
      key: const ValueKey<String>('column:fit-one'),
      enabled: clickedColumn != null && onFitColumn != null,
      onTap: onFitColumn,
    ),
    MenuEntry(
      'Fit all columns to content',
      key: const ValueKey<String>('column:fit-all'),
      enabled: onFitAll != null,
      onTap: onFitAll,
    ),
    MenuEntry('Reset column width', key: const ValueKey<String>('column:reset'), onTap: ui.resetColumnWidths),
  ];
}

/// Formats [rows] as tab-separated values (TSV) across the visible data columns (for multi-row clipboard copy).
String formatServerRowsTsv(List<ListRow> rows, ServersModel model, List<ColumnSpec> cols) {
  final dataCols = <ColumnSpec>[
    for (final c in cols)
      if (c.id != '#' && c.id != 'lock') c,
  ];
  String cellOf(ListRow r, ColumnSpec col) => switch (col.id) {
    'Servers' => Q3Text.plain(r.row.name).trim(),
    'Game' => model.gameCellOf(r),
    'Mode' => listModeFor(r.rec),
    'Players' => r.row.playersWithQueue,
    'Map' => r.row.displayMap,
    'Latency' => r.shownPing > 0 ? '${r.shownPing} ms' : (r.online ? '-' : 'no answer'),
    'Version' => model.tab == ServersTab.history ? model.lastConnectedOf(r) : listVersionFor(r.rec),
    'IP address' => r.address,
    'Country' => model.countryCellOf(r),
    'Anti-Cheat' => model.antiCheatCellOf(r),
    'AddOns' => model.addonsCellOf(r),
    'Limits' => model.limitsCellOf(r),
    _ => '',
  };
  final sb = StringBuffer();
  for (final r in rows) {
    sb.writeln([for (final col in dataCols) cellOf(r, col).replaceAll('\t', ' ').replaceAll('\r', '').replaceAll('\n', ' ')].join('\t'));
  }
  return sb.toString().trimRight();
}

const double minColumnWidth = 20;

/// Marks the hover and selection band of a row (one shape across all cells).
const Key rowBandKey = ValueKey<String>('row-band');

/// Tooltip of the Players header (design window-extra-players-tooltip).
const String playersTip = 'Bright: players, dim: bots. Fake players are not counted.';

/// What the list asks the window to do.
class ServerListActions {
  const ServerListActions({this.onSelect, this.onOpen, this.onMenu, this.onCopy, this.onPaste, this.onDelete, this.onUndo, this.onEmptyMenu});

  /// Primary click on a row (used on Desktop to refresh when Preview is closed).
  final void Function(ListRow row)? onSelect;

  /// Right click below the rows (L19b): the list menu at the global position.
  final void Function(Offset at)? onEmptyMenu;

  /// Double click or Enter: connect.
  final void Function(ListRow row)? onOpen;

  /// Right click: the row menu at the global position.
  final void Function(ListRow row, Offset at)? onMenu;
  final void Function(ListRow row)? onCopy;
  final VoidCallback? onPaste;
  final void Function(ListRow row)? onDelete;
  final VoidCallback? onUndo;
}

/// Compact column subset for tablet viewports (680..1023px) so rows fit cleanly inside 768px.
List<ColumnSpec> tabletColumnsFor(ServersTab tab, {bool joinCode = false}) {
  final showGame = tab == ServersTab.lists || tab == ServersTab.history;
  final allowed = <String>{
    'lock',
    'Servers',
    if (showGame) 'Game',
    'Map',
    'Players',
    'Country',
    'Version',
  };
  final byId = <String, ColumnSpec>{
    for (final c in tabColumns(tab, includeOptional: true, joinCode: joinCode))
      if (allowed.contains(c.id)) c.id: c,
  };
  const order = <String>['lock', 'Servers', 'Game', 'Map', 'Players', 'Country', 'Version'];
  return <ColumnSpec>[
    for (final id in order)
      if (byId[id] case final ColumnSpec col) col,
  ];
}
