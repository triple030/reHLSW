import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog, Endpoint, NamedLists, ServerRecord, counted, isIpv4Address, listEntryId, noAddressTyped, noPortHosts, orderGames, parseAddresses, serverId, withPort;

import '../../core/desktop.dart';
import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/rows.dart' show ListRow;
import '../../core/servers_model.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../games/dialog_frame.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';
import '../widgets/two_lines.dart';
import '../window/window_frame.dart';
import 'bottom_parts.dart' show ChoiceBox;
import 'details_tables.dart' show InfoText;
import 'export_dialog.dart' show showExportDialog;
import 'join_dialogs.dart' show AppJoinUi, Dialog2003;
import 'list_files_io.dart' if (dart.library.js_interop) 'list_files_web.dart';

export '../../core/servers_model.dart' show lookingLine;
export 'list_files_io.dart' if (dart.library.js_interop) 'list_files_web.dart';

/// 05 L18, L18b: [text] with a port for every host written without one (1 to 5 of them), each looked for by the model
/// (L18); [at] hears the host looked for now and null at the end. Null when [gone] says that nobody waits any more.
Future<String?> withPorts(
  ServersModel m,
  String text, {
  required void Function(String? host) at,
  required bool Function() gone,
  bool? queries,
}) async {
  final hosts = noPortHosts(text);
  if (hosts.isEmpty || hosts.length > 5) {
    return text;
  }
  final canQuery = queries ?? hostHasQueries;
  var t = text;
  for (final h in hosts) {
    if (canQuery) {
      at(h);
    }
    final p = await m.findPort(h, queries: canQuery);
    if (gone()) {
      return null;
    }
    if (p != null) {
      t = withPort(t, h, p);
    }
  }
  at(null);
  return t;
}

/// The paste field of the Lists tab (L17, D4): "Add servers: paste IP:port, one or many", Add.
class PasteBar extends StatefulWidget {
  const PasteBar({super.key, required this.model});

  final ServersModel model;

  @override
  State<PasteBar> createState() => _PasteBarState();
}

class _PasteBarState extends State<PasteBar> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  // 05 L18b: the host whose port is looked for now
  String? _looking;

  /// 05 L17d: the text is read as Add a server reads it (hosts without a port by L18), into the list open now.
  Future<void> _add() async {
    final text = _text.text;
    if (text.trim().isEmpty || _looking != null) {
      return;
    }
    final m = widget.model;
    final list = m.lists.current;
    final t = await withPorts(
      m,
      text,
      at: (h) {
        if (mounted) {
          setState(() => _looking = h);
        }
      },
      gone: () => !mounted,
    );
    if (t == null) {
      return;
    }
    final note = await m.addServers(list, t, resolvePorts: false);
    // a text with no address in it stays to be corrected
    if (mounted && _text.text == text && note != noAddressTyped) {
      _text.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return ColoredBox(
      color: c.list,
      child: Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(5), m.px(8), m.px(5)),
        child: Row(
          children: <Widget>[
            Expanded(
              child: SkinField(
                key: const ValueKey<String>('paste-field'),
                controller: _text,
                placeholder: 'Add servers: paste IP:port, one or many',
                maxLength: 20000,
                lines: true,
                onSubmitted: (_) => unawaited(_add()),
              ),
            ),
            if (_looking != null) ...<Widget>[
              SizedBox(width: m.px(8)),
              Flexible(
                child: Label(lookingLine(_looking!), key: const ValueKey<String>('paste-looking'), style: t.secondary, color: c.textSecondary, ellipsis: true),
              ),
            ],
            SizedBox(width: m.px(8)),
            // off with an empty box: nothing to add (05 L17)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _text,
              builder: (context, v, _) => SkinButton(
                key: const ValueKey<String>('paste-add'),
                label: 'Add',
                onTap: _looking != null || v.text.trim().isEmpty ? null : () => unawaited(_add()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A dialog in the middle of the window: title, body, buttons right on the footer band; Escape closes.
/// [submit]: what the default button does in place of closing: it works first and closes by itself (05 L18b); while
/// [busy] holds a value the default button is off. [onClosed]: the dialog went, by whatever way.
void showSkinDialog(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext context, VoidCallback close) body,
  required List<(String, bool, VoidCallback?)> buttons,
  double width = 360,
  void Function(VoidCallback close)? submit,
  Map<String, void Function(VoidCallback close)>? actions,
  ValueListenable<Object?>? busy,
  VoidCallback? onClosed,
  bool dismissOnScrim = true,
}) {
  final overlay = Overlay.of(context);
  late OverlayEntry e;
  void again() => e.markNeedsBuild();
  // a double click closes twice before the next frame: the second tap runs nothing
  var open = true;
  void close() {
    if (open) {
      open = false;
      busy?.removeListener(again);
      e.remove();
      e.dispose();
      onClosed?.call();
    }
  }

  // what a button does: null while the default button waits for its own work
  VoidCallback? tapOf(String label, bool primary, VoidCallback? on) {
    if (primary && busy?.value != null) {
      return null;
    }
    return () {
      if (!open) {
        return;
      }
      if (primary && submit != null) {
        submit(close);
        return;
      }
      final custom = actions?[label];
      if (custom != null) {
        custom(close);
        return;
      }
      close();
      on?.call();
    };
  }

  e = OverlayEntry(
    // 13 S28a: the theme of the opener as it is now
    builder: (_) => OpenerTheme(
      from: context,
      listExtra: false,
      child: Builder(
        builder: (ctx) {
          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          return DefaultTextStyle(
            style: t.body.copyWith(color: c.text),
            child: ModalKeys(
              onKey: (k) {
                if (k is KeyDownEvent && k.logicalKey == LogicalKeyboardKey.escape) {
                  close();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final maxW = box.maxWidth.isFinite ? math.max(120.0, box.maxWidth - 24) : double.infinity;
                  final maxH = box.maxHeight.isFinite ? math.max(120.0, box.maxHeight - 24) : double.infinity;
                  final old = oldLook(ctx);
                  if (old != null) {
                    final dialogW = math.min(width, maxW);
                    return Stack(
                      children: <Widget>[
                        Positioned.fill(child: ModalScrim(onTap: dismissOnScrim ? close : () {})),
                        // the Original looks: the old dialog with its title bar, the default button first (13 S97e, S98g)
                        Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: maxH),
                            child: SizedBox(
                              key: ValueKey<String>('dialog:$title'),
                              width: dialogW,
                              child: ColoredBox(
                                color: c.content,
                                child: Dialog2003(
                                  look: old,
                                  title: title,
                                  hosted: false,
                                  onClose: close,
                                  body: body(ctx, close),
                                  right: <Widget>[
                                    for (final (label, primary, on) in buttons)
                                      OldButton(
                                        label,
                                        key: ValueKey<String>('dialog-button:$label'),
                                        look: old,
                                        isDefault: primary,
                                        onTap: tapOf(label, primary, on),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }
                  final dialogW = math.min(m.px(width), maxW);
                  final narrowFooter = box.maxWidth < 1000 && (box.maxWidth < 420 || dialogW < 380);
                  return Stack(
                    children: <Widget>[
                      Positioned.fill(child: ModalScrim(onTap: dismissOnScrim ? close : () {})),
                      Center(
                        child: Container(
                          key: ValueKey<String>('dialog:$title'),
                          width: dialogW,
                          constraints: maxH.isFinite ? BoxConstraints(maxHeight: maxH) : null,
                          decoration: BoxDecoration(
                            color: c.content,
                            borderRadius: BorderRadius.circular(m.px(8)),
                            boxShadow: dialogShadows(c),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Flexible(
                                child: SingleChildScrollView(
                                  padding: EdgeInsets.fromLTRB(m.px(16), m.px(14), m.px(16), m.px(12)),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: <Widget>[
                                      Label(title, style: t.title, color: c.text),
                                      SizedBox(height: m.px(10)),
                                      body(ctx, close),
                                    ],
                                  ),
                                ),
                              ),
                              if (narrowFooter)
                                Container(
                                  constraints: BoxConstraints(minHeight: m.heightDialogFooter),
                                  color: c.sidebar,
                                  padding: EdgeInsets.symmetric(horizontal: m.px(12), vertical: m.px(8)),
                                  alignment: Alignment.centerRight,
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.end,
                                    children: <Widget>[
                                      for (final (label, primary, on) in buttons)
                                        SkinButton(
                                          key: ValueKey<String>('dialog-button:$label'),
                                          label: label,
                                          kind: primary ? ButtonKind.primary : ButtonKind.subtle,
                                          minWidth: 72,
                                          onTap: tapOf(label, primary, on),
                                        ),
                                    ],
                                  ),
                                )
                              else
                                Container(
                                  height: m.heightDialogFooter,
                                  color: c.sidebar,
                                  padding: EdgeInsets.symmetric(horizontal: m.px(12)),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: <Widget>[
                                      for (final (label, primary, on) in buttons) ...<Widget>[
                                        SizedBox(width: m.spaceButtonGap),
                                        SkinButton(
                                          key: ValueKey<String>('dialog-button:$label'),
                                          label: label,
                                          kind: primary ? ButtonKind.primary : ButtonKind.subtle,
                                          minWidth: 72,
                                          onTap: tapOf(label, primary, on),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    ),
  );
  busy?.addListener(again);
  overlay.insert(e);
}

/// A text line of a dialog in the Original looks: the old dialog's line (main in the text colour, a detail dim, 13 px;
/// 13 S98g); null in reHLSW (the caller's own label).
Widget? oldDialogLine(BuildContext context, String text, {bool detail = false, double size = 13, int lines = 4, Key? key}) {
  final look = oldLook(context);
  if (look == null) {
    return null;
  }
  final k = OldInk.of(context, look);
  return KeyedSubtree(key: key, child: OldLines(text, look: look, color: detail ? k.dim : k.base, size: size, maxLines: lines));
}

const String _listImportFilter =
    'Server lists (*.txt;*.csv;*.json;*.sslf;*.sl*;*.dat;*.vdf)\u0000*.txt;*.csv;*.json;*.sslf;*.sl*;*.dat;*.vdf\u0000All files\u0000*.*\u0000\u0000';

/// The same for a browser, which takes whole endings only: `.sl09` to `.sl33` one by one.
final String _pageImportFilter = <String>[
  'Server lists',
  <String>['*.txt', '*.csv', '*.json', '*.sslf', for (var i = 9; i <= 33; i++) '*.sl${'$i'.padLeft(2, '0')}', '*.dat', '*.vdf'].join(';'),
].join('\u0000');

/// A dialog with one text field (and optional native file browser button); [onOk] gets the text.
void showTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  String text = '',
  required String ok,
  required void Function(String) onOk,
  Future<String?> Function()? browse,
}) {
  final ctl = TextEditingController(text: text);
  var gone = false;
  showSkinDialog(
    context,
    title: title,
    width: 440,
    dismissOnScrim: false,
    submit: (close) {
      final v = ctl.text;
      close();
      onOk(v);
    },
    onClosed: () {
      if (!gone) {
        gone = true;
        ctl.dispose();
      }
    },
    body: (ctx, close) {
      final c = RehlswTheme.of(ctx);
      final t = RehlswTheme.textOf(ctx);
      final field = SkinField(
        key: const ValueKey<String>('dialog-field'),
        controller: ctl,
        maxLength: 1000,
        autofocus: true,
        onSubmitted: (v) {
          close();
          onOk(v);
        },
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          oldDialogLine(ctx, label) ?? Label(label, style: t.secondary, color: c.textSecondary),
          const SizedBox(height: 4),
          if (browse == null)
            field
          else
            Row(
              children: <Widget>[
                Expanded(child: field),
                const SizedBox(width: 6),
                SkinButton(
                  key: const ValueKey<String>('dialog-browse'),
                  label: 'Browse...',
                  onTap: () => unawaited(() async {
                    final picked = await browse();
                    if (!gone && picked != null && picked.isNotEmpty) {
                      ctl.text = picked;
                    }
                  }()),
                ),
              ],
            ),
        ],
      );
    },
    buttons: <(String, bool, VoidCallback?)>[('Cancel', false, null), (ok, true, null)],
  );
}

/// A short message with OK; text is always selectable/copyable in every skin.
void showNote(BuildContext context, String title, String text, {bool copy = false, String? copyText}) => showSkinDialog(
  context,
  title: title,
  width: 520,
  body: (ctx, close) {
    final old = oldLook(ctx);
    final color = old != null ? OldInk.of(ctx, old).base : RehlswTheme.of(ctx).text;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: ScrollLane(
        builder: (ctx, ctl) => SingleChildScrollView(
          controller: ctl,
          child: InfoText(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: PText(text, style: RehlswTheme.textOf(ctx).body.copyWith(color: color)),
            ),
          ),
        ),
      ),
    );
  },
  buttons: <(String, bool, VoidCallback?)>[
    if (copy) ('Copy', false, () => unawaited(Clipboard.setData(ClipboardData(text: copyText ?? text)))),
    ('OK', true, null),
  ],
);

/// Builds [ListRow] entries for a named server list, reusing live queried rows when active.
List<ListRow> _rowsForList(ServersModel m, String list) {
  final liveById = <String, ListRow>{
    if (m.lists.current == list)
      for (final r in m.view) serverId(r.rec.host, r.rec.port, invite: r.rec.invite): r,
  };
  return <ListRow>[
    for (final e in m.lists.entries(list))
      liveById[listEntryId(e)] ??
          ListRow(
            ServerRecord(
              name: e.title,
              game: e.game,
              players: 0,
              max: 0,
              map: '',
              pingMs: 0,
              host: e.host,
              port: e.port,
              queryPort: e.qport,
              invite: e.invite,
              joinCode: e.joinCode,
            ),
            query: Endpoint(e.host, e.qport > 0 ? e.qport : e.port),
            asked: false,
            online: false,
            title: e.title,
          ),
  ];
}

/// Asks for confirmation before deleting a named server list and all its entries.
void confirmDeleteList(BuildContext context, ServersModel m, String list, {void Function(bool deleted)? onDone}) {
  showSkinDialog(
    context,
    title: 'Delete list',
    body: (ctx, _) => Label(
      'Delete the list "$list" and all its servers?',
      style: RehlswTheme.textOf(ctx).body,
      color: RehlswTheme.of(ctx).text,
    ),
    buttons: <(String, bool, VoidCallback?)>[
      ('Cancel', false, null),
      (
        'OK',
        true,
        () {
          final deleted = m.deleteList(list);
          onDone?.call(deleted);
        },
      ),
    ],
  );
}

/// List menu (L19, D4): Rename..., Duplicate, Delete, Import..., Export....
void showListMenu(BuildContext context, ServersModel m, String list, Offset at, ListFiles? files) {
  showMenuAt(context, at, <MenuEntry>[
    MenuEntry(
      'Rename...',
      onTap: () => showTextDialog(
        context,
        title: 'Rename list',
        label: 'Name',
        text: list,
        ok: 'Rename',
        onOk: (v) {
          if (!m.renameList(list, v)) {
            showNote(context, 'Rename list', 'That name is taken or empty.');
          }
        },
      ),
    ),
    MenuEntry('Duplicate', onTap: () => m.duplicateList(list)),
    MenuEntry('Delete', enabled: m.lists.names.length > 1, onTap: () => confirmDeleteList(context, m, list)),
    const MenuEntry.separator(),
    // 05 L21a: favorites and history of Half-Life and Steam found on this computer, each file a list of its own
    for (final (label, kind, found) in <(String, String, List<String>)>[
      ('Import Half-Life favorites', 'Half-Life favorites.dat', files?.halfLifeFavorites() ?? const <String>[]),
      ('Import Steam favorites', 'Steam favorites.vdf', files?.steamFavorites() ?? const <String>[]),
    ])
      MenuEntry(
        label,
        enabled: found.isNotEmpty,
        onTap: () => showNote(context, label, [for (final f in found) m.importBytes(kind, files!.read(f))].join('\n')),
      ),
    for (final found in <List<String>>[files?.steamHistory() ?? const <String>[]])
      MenuEntry(
        'Import Steam history',
        enabled: found.isNotEmpty,
        onTap: () => showNote(
          context,
          'Import Steam history',
          [for (final f in found) m.importSteamHistoryBytes(files!.read(f))].join('\n'),
        ),
      ),
    MenuEntry('Import...', onTap: () => importListDialog(context, m, files)),
    MenuEntry(
      'Export...',
      onTap: () => showExportDialog(
        context,
        model: m,
        listName: list,
        rows: _rowsForList(m, list),
        files: files,
      ),
    ),
  ], minWidth: 140);
}

/// Export history... (L22, old `ServersWindow` EmptyMenu): the joined servers into a file of the list formats (L20).
void showExportHistory(BuildContext context, ServersModel m, ListFiles? files) => showTextDialog(
  context,
  title: 'Export history',
  label: 'File (.txt, .csv, .json, .sslf)',
  text: files == null ? '' : files.pathIn('history.txt'),
  ok: 'Export',
  // a download has no folder to choose
  browse: kIsWeb ? null : () => DesktopPlatform.current.pickSaveFile('Export history', folder: files?.folder ?? '', defaultName: 'history.txt'),
  onOk: (path) {
    final p = path.trim();
    final dot = p.lastIndexOf('.');
    void save() {
      final (text, skipped) = m.exportHistoryText(dot < 0 ? '.txt' : p.substring(dot));
      final err = files == null ? 'No folder for files.' : files.write(p, text);
      showNote(context, 'Export', err ?? 'Saved${skipped > 0 ? ', $skipped entries without a known game left out' : ''}.');
    }

    askReplace(context, files, p, save);
  },
);

/// 05 L20a, L20b: an existing file is replaced only when the user says so (as the old app's save dialog asked).
void askReplace(BuildContext context, ListFiles? files, String p, VoidCallback save) {
  if (!context.mounted) {
    return;
  }
  if (files == null || !files.exists(p)) {
    save();
    return;
  }
  final c = RehlswTheme.of(context);
  showSkinDialog(
    context,
    title: 'Export',
    body: (ctx, _) => Label('${p.split(RegExp(r'[\\/]')).last} exists. Replace it?', style: RehlswTheme.textOf(ctx).body, color: c.text),
    buttons: <(String, bool, VoidCallback?)>[
      ('Cancel', false, null),
      ('Replace', true, () {
        if (!context.mounted) {
          return;
        }
        save();
      }),
    ],
  );
}

/// Add a server: one or many addresses into the open list (Lists) or Favorites.
/// The lines the Add a server dialog shows for a text (L16, L17): each address new or already there, bad pieces, hosts
/// without a port; at most [max].
List<String> addPreview(ServersModel m, String list, String text, {int max = 6, bool queries = hostHasQueries}) {
  final (valid, bad) = parseAddresses(text);
  final have = {for (final e in m.lists.entries(list)) listEntryId(e)};
  final noPort = noPortHosts(text);
  final out = <String>[
    for (final (h, p, q) in valid)
      if (!(p == 27015 && q == 0 && noPort.any((x) => x.toLowerCase() == h.toLowerCase())))
        '$h:$p${q > 0 ? ':$q' : ''}   ${have.contains(serverId(h, p)) ? 'already in $list' : 'new'}',
    for (final h in noPort) !queries && !isIpv4Address(h) ? '$h   not an address' : '$h   needs a port',
    for (final b in bad) '$b   not an address',
  ];
  return out.length <= max ? out : [...out.take(max - 1), '${out.length - max + 1} more'];
}

/// Owner-scoped single-instance dialog guard keyed per [OverlayState] so separate native windows remain independent.
abstract final class OverlayDialogGuard {
  static final Expando<Map<String, Future<void>>> _open = Expando<Map<String, Future<void>>>();

  static Map<String, Future<void>>? _mapOf(BuildContext context) {
    final overlay = Overlay.maybeOf(context);
    return overlay == null ? null : (_open[overlay] ??= <String, Future<void>>{});
  }

  /// Reserves [id] on [context]'s overlay. Returns null if [id] is already open, else a release callback.
  static VoidCallback? tryClaim(BuildContext context, String id) {
    final map = _mapOf(context);
    if (map == null || map.containsKey(id)) {
      return null;
    }
    final c = Completer<void>();
    map[id] = c.future;
    var done = false;
    return () {
      if (done) {
        return;
      }
      done = true;
      if (identical(map[id], c.future)) {
        map.remove(id);
      }
      if (!c.isCompleted) {
        c.complete();
      }
    };
  }

  /// Runs [open] once per [id] on [context]'s overlay, returning the active Future if already open.
  static Future<void> runOnce(BuildContext context, String id, Future<void> Function() open) {
    final map = _mapOf(context);
    if (map == null) {
      return open();
    }
    final existing = map[id];
    if (existing != null) {
      return existing;
    }
    final f = open();
    map[id] = f;
    return f.whenComplete(() {
      if (identical(map[id], f)) {
        map.remove(id);
      }
    });
  }
}

/// Add a server: one or many addresses (typed or pasted) into the open list (Lists) or Favorites, with a preview.
void showAddServer(BuildContext context, ServersModel m, {bool queries = hostHasQueries}) {
  final release = OverlayDialogGuard.tryClaim(context, 'add-server');
  if (release == null) {
    return;
  }
  final list = m.addList;
  final ctl = TextEditingController();
  // 05 L17b: the game to join the new entries with ('' = not set)
  var game = '';
  // 05 L17e: the one order of every game list (L14)
  final games = orderGames(hostHasGames ? (m.installedGames?.call() ?? const <String>{}).toList() : m.askableGames);
  // 05 L18b: the host whose port is looked for now; the window stays open meanwhile
  final looking = ValueNotifier<String?>(null);
  var gone = false;
  Future<void> submit(VoidCallback close) async {
    if (gone || looking.value != null) {
      return;
    }
    final t = await withPorts(
      m,
      ctl.text,
      queries: queries,
      at: (h) {
        if (!gone) {
          looking.value = h;
        }
      },
      gone: () => gone,
    );
    if (t == null || gone) {
      return;
    }
    close();
    _add(m, list, t, game, resolvePorts: false, queries: queries);
  }

  if (DebugLog.enabled) {
    DebugLog.log('win', 'open kind=add_server');
  }
  showSkinDialog(
    context,
    title: 'Add a server',
    width: 420,
    dismissOnScrim: false,
    submit: (close) => unawaited(submit(close)),
    busy: looking,
    onClosed: () {
      release();
      if (!gone) {
        gone = true;
        if (DebugLog.enabled) {
          DebugLog.log('win', 'close kind=add_server');
        }
        ctl.dispose();
        looking.dispose();
      }
    },
    body: (ctx, close) {
      final c = RehlswTheme.of(ctx);
      final t = RehlswTheme.textOf(ctx);
      return StatefulBuilder(
        builder: (ctx, set) {
          final lines = addPreview(m, list, ctl.text, queries: queries);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              oldDialogLine(ctx, 'IP:port, one or many, into "$list"') ?? Label('IP:port, one or many, into "$list"', style: t.secondary, color: c.textSecondary),
              const SizedBox(height: 4),
              SkinField(
                key: const ValueKey<String>('dialog-field'),
                controller: ctl,
                maxLength: 20000,
                lines: true,
                autofocus: true,
                onChanged: (_) => set(() {}),
                onSubmitted: (_) => unawaited(submit(close)),
              ),
              const SizedBox(height: 6),
              ValueListenableBuilder<String?>(
                valueListenable: looking,
                builder: (ctx, host, _) => host == null
                    ? const SizedBox()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child:
                            oldDialogLine(ctx, lookingLine(host), key: const ValueKey<String>('add:looking')) ??
                            Label(lookingLine(host), key: const ValueKey<String>('add:looking'), style: t.secondary, color: c.text, ellipsis: true),
                      ),
              ),
              for (final l in lines)
                oldDialogLine(ctx, l, detail: true, size: 11, key: ValueKey<String>('add-preview:$l')) ??
                    Label(l, key: ValueKey<String>('add-preview:$l'), style: t.secondary, color: c.textSecondary),
              const SizedBox(height: 10),
              oldDialogLine(ctx, 'Game (used to join):') ?? Label('Game (used to join):', style: t.secondary, color: c.textSecondary),
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (ctx, box) {
                  final scale = RehlswTheme.metricsOf(ctx).layout;
                  final maxW = box.maxWidth.isFinite ? box.maxWidth / scale : 388.0;
                  return ChoiceBox(
                    key: const ValueKey<String>('add:game'),
                    value: game,
                    choices: <String>['', ...games],
                    width: math.min(388.0, maxW),
                    gameIcon: game.isEmpty ? null : m.iconOf(game),
                    iconOf: m.iconOf,
                    labelOf: (g) => g.isEmpty ? '(not set - join manually)' : g,
                    shownOf: (g) => g.isEmpty ? '(not set - join manually)' : g,
                    onChanged: (v) => set(() => game = v),
                  );
                },
              ),
              if (!queries) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.only(top: 8),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.separator))),
                  child: DesktopQueryHint(
                    key: const ValueKey<String>('add:web-lite-note'),
                    text: addServerWebLiteNote,
                    align: TextAlign.left,
                    ground: c.content,
                    style: t.secondary.copyWith(color: c.kit != null ? c.text : c.textMuted),
                  ),
                ),
              ],
            ],
          );
        },
      );
    },
    buttons: <(String, bool, VoidCallback?)>[('Cancel', false, null), ('Add', true, () => _add(m, list, ctl.text, game))],
  );
}

void _add(ServersModel m, String list, String text, String game, {bool resolvePorts = true, bool? queries}) {
  if (m.lists.current != list) {
    m.useList(list);
  }
  unawaited(() async {
    final note = await m.addServers(list, text, game: game, resolvePorts: resolvePorts, queries: queries);
    // 05 L17c, 08 G62: one address that fits no known game is offered as a new game
    if (note != noAddressTyped && game.isEmpty && m.onUnknownGame != null) {
      final f = await m.unknownGameAt(text);
      if (f != null) {
        m.onUnknownGame!(f, text.trim(), ServersModel.proposedName(f.record));
      }
    }
  }());
}

/// Hidden servers (F20): counts per reason, the busiest addresses, every hidden server.
void showFakeReport(BuildContext context, ServersModel m) {
  final (title, text) = m.fakeReport();
  final lines = text.split('\n');
  final summary = <String>[];
  final rows = <(String, String, String, String)>[];
  for (final raw in lines) {
    final line = raw.trimRight();
    if (line.isEmpty) {
      continue;
    }
    if (line.contains('\t')) {
      final parts = line.split('\t');
      rows.add((
        parts.isNotEmpty ? parts[0] : '',
        parts.length > 1 ? parts[1] : '',
        parts.length > 2 ? parts[2] : '',
        parts.length > 3 ? parts.sublist(3).join(' ') : '',
      ));
    } else if (rows.isEmpty) {
      summary.add(line);
    }
  }
  if (rows.isEmpty) {
    showNote(context, title, text, copy: true, copyText: text);
    return;
  }
  showSkinDialog(
    context,
    title: title,
    width: 680,
    body: (ctx, close) => _FakeReportBody(summary: summary, rows: rows),
    buttons: <(String, bool, VoidCallback?)>[
      ('Copy', false, () => unawaited(Clipboard.setData(ClipboardData(text: text)))),
      ('OK', true, null),
    ],
  );
}

class _FakeReportBody extends StatefulWidget {
  const _FakeReportBody({required this.summary, required this.rows});

  final List<String> summary;
  final List<(String, String, String, String)> rows;

  @override
  State<_FakeReportBody> createState() => _FakeReportBodyState();
}

class _FakeReportBodyState extends State<_FakeReportBody> {
  int _first = 0;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final old = oldLook(context);
    final textColor = old != null ? OldInk.of(context, old).base : c.text;
    final mutedColor = old != null ? OldInk.of(context, old).dim : c.textMuted;
    final rowH = math.max(m.rowList, 20.0);
    final fit = math.min(widget.rows.length, 14);
    final maxFirst = math.max(0, widget.rows.length - fit);
    if (_first > maxFirst) {
      _first = maxFirst;
    }
    final lane = maxFirst > 0 ? scrollLaneOf(context) : 0.0;
    final listH = fit * rowH;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InfoText(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (var i = 0; i < widget.summary.length; i++)
                Padding(
                  padding: EdgeInsets.only(bottom: i == 0 ? m.px(4) : m.px(1)),
                  child: PText(
                    widget.summary[i],
                    raw: true,
                    style: (i == 0 ? t.bodyBold : t.secondary).copyWith(color: i == 0 ? textColor : mutedColor),
                  ),
                ),
            ],
          ),
        ),
        Container(
          key: const ValueKey<String>('fake-report:separator'),
          margin: EdgeInsets.symmetric(vertical: m.px(8)),
          height: 1,
          color: c.separator,
        ),
        SizedBox(
          key: const ValueKey<String>('fake-report:list'),
          height: listH,
          child: Listener(
            onPointerPanZoomStart: (_) => trackpadReset(this),
            onPointerPanZoomEnd: (_) => trackpadReset(this),
            onPointerPanZoomUpdate: (e) {
              if (maxFirst > 0 && e.panDelta.dy != 0) {
                final step = trackpadRows(this, -e.panDelta.dy, rowH);
                if (step != 0) {
                  setState(() => _first = (_first + step).clamp(0, maxFirst));
                }
              }
            },
            onPointerSignal: (e) {
              if (e is PointerScrollEvent && maxFirst > 0) {
                setState(() => _first = (_first + 3 * e.scrollDelta.dy.sign.toInt()).clamp(0, maxFirst));
              }
            },
            child: Stack(
              children: <Widget>[
                Positioned(
                  left: 0,
                  right: lane,
                  top: 0,
                  bottom: 0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      for (var i = 0; i < fit; i++)
                        SizedBox(
                          height: rowH,
                          child: _fakeRow(
                            widget.rows[_first + i],
                            style: t.list,
                            textColor: textColor,
                            mutedColor: mutedColor,
                            gap: m.px(8),
                          ),
                        ),
                    ],
                  ),
                ),
                if (lane > 0)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: lane,
                    child: LaneBar(
                      key: const ValueKey<String>('scroll:fake-report'),
                      extent: widget.rows.length.toDouble(),
                      view: fit.toDouble(),
                      offset: _first.toDouble(),
                      minThumb: 16,
                      alwaysVisible: true,
                      onTo: (v) => setState(() => _first = v.round().clamp(0, maxFirst)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _fakeRow(
    (String, String, String, String) row, {
    required TextStyle style,
    required Color textColor,
    required Color mutedColor,
    required double gap,
  }) => Row(
    children: <Widget>[
      SizedBox(
        width: 144,
        child: Label(row.$1, style: style, color: textColor, raw: true, ellipsis: true),
      ),
      SizedBox(width: gap),
      SizedBox(
        width: 48,
        child: Label(row.$2, style: style, color: mutedColor, align: TextAlign.right, raw: true, ellipsis: true),
      ),
      SizedBox(width: gap),
      Expanded(
        flex: 2,
        child: Label(row.$3, style: style, color: textColor, raw: true, ellipsis: true),
      ),
      SizedBox(width: gap),
      Expanded(
        flex: 3,
        child: HoverTip(
          raw: true,
          message: () => row.$4.isEmpty ? null : row.$4,
          child: Label(row.$4, style: style, color: mutedColor, raw: true, ellipsis: true),
        ),
      ),
    ],
  );
}

/// Ignored servers (05 L36): every ignored address; Stop ignoring shows the chosen ones again.
Future<void> showIgnoredServers(BuildContext context, ServersModel m) => OverlayDialogGuard.runOnce(
  context,
  'ignored-servers',
  () => showWindowDialog<void>(
    context,
    name: 'ignored-servers',
    width: 360,
    height: 360,
    title: 'Ignored servers',
    belowTitleBar: true,
    body: (ctx, close) => _IgnoredBody(model: m, onClose: () => close()),
  ),
);

class _IgnoredBody extends StatefulWidget {
  const _IgnoredBody({required this.model, required this.onClose});

  final ServersModel model;
  final VoidCallback onClose;

  @override
  State<_IgnoredBody> createState() => _IgnoredBodyState();
}

class _IgnoredBodyState extends State<_IgnoredBody> {
  final Set<String> _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final all = widget.model.ignored.all;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: ColoredBox(
            color: c.list,
            child: all.isEmpty
                ? Center(child: Label('No ignored servers.', style: t.body, color: c.textMuted))
                : ScrollLane(
                    builder: (context, sc) => ListView.builder(
                      controller: sc,
                      itemCount: all.length,
                      itemBuilder: (context, i) {
                        final k = all[i];
                        final on = _picked.contains(k);
                        return Interactive(
                          key: ValueKey<String>('ignored:$k'),
                          onTap: () => setState(() => on ? _picked.remove(k) : _picked.add(k)),
                          builder: (context, s) =>
                              // a kit skin: the ListRow part, white text on the strong selection (13 S92)
                              kitRow(
                                context,
                                selected: on,
                                hover: s != Pointer.rest,
                                height: m.px(22),
                                padding: EdgeInsets.symmetric(horizontal: m.px(10)),
                                alignment: Alignment.centerLeft,
                                child: (c) => Label(k, style: t.list, color: c.text, raw: true),
                              ) ??
                              Container(
                                height: m.px(22),
                                padding: EdgeInsets.symmetric(horizontal: m.px(10)),
                                alignment: Alignment.centerLeft,
                                color: on ? c.selection : (s != Pointer.rest ? c.hover : const Color(0x00000000)),
                                child: Label(k, style: t.list, color: on ? c.onSelection : c.text, raw: true),
                              ),
                        );
                      },
                    ),
                  ),
          ),
        ),
        Container(
          constraints: BoxConstraints(minHeight: m.px(42)),
          padding: EdgeInsets.symmetric(horizontal: m.px(16), vertical: m.px(8)),
          alignment: Alignment.centerRight,
          decoration: BoxDecoration(
            color: c.frame,
            border: Border(top: BorderSide(color: c.separator)),
          ),
          child: WrapBar(
            alignment: MainAxisAlignment.end,
            spacing: m.px(8),
            runSpacing: m.px(6),
            children: <Widget>[
              SkinButton(
                key: const ValueKey<String>('ignored:stop'),
                label: 'Stop ignoring',
                kind: ButtonKind.primary,
                height: 21,
                onTap: _picked.isEmpty
                    ? null
                    : () => setState(() {
                        widget.model.unignore(_picked);
                        _picked.clear();
                      }),
              ),
              SkinButton(key: const ValueKey<String>('ignored:close'), label: 'Close', height: 21, onTap: widget.onClose),
            ],
          ),
        ),
      ],
    );
  }
}

/// Import (L21): a file of the data folder into a new list named after it; [said] gets the result (else a note).
void importListDialog(BuildContext context, ServersModel m, ListFiles? files, {void Function(String)? said}) {
  void say(String note) => said == null ? showNote(context, 'Import a list', note) : said(note);
  void take(String path) => say(m.importBytes(path.split(RegExp(r'[\\/]')).last, files?.read(path)));
  if (kIsWeb) {
    // the dialog of the browser gives the file: there is no path to type
    unawaited(() async {
      try {
        final path = await DesktopPlatform.current.pickOpenFile('Import a list', filter: _pageImportFilter);
        if (path != null) {
          if (context.mounted) {
            take(path);
          }
          DesktopPlatform.current.forgetPicked(path);
        }
      } on PickRefused catch (e) {
        if (context.mounted) {
          say(e.message);
        }
      }
    }());
    return;
  }
  showTextDialog(
    context,
    title: 'Import a list',
    label: 'File (.txt, .csv, .json, .sslf, .sl33, favsvrs.dat, .vdf)',
    text: files == null ? '' : files.pathIn(''),
    ok: 'Import',
    browse: () => DesktopPlatform.current.pickOpenFile('Import a list', folder: files?.folder ?? '', filter: _listImportFilter),
    onOk: (path) => take(path.trim()),
  );
}

/// 05 L20c: the file name suggested for [list]: no character a file name cannot hold, none of `. ` at its end.
String exportFileName(String list) {
  final name = list.replaceAll(RegExp(r'[<>:"|?*]'), '_').replaceAll(RegExp(r'[. ]+$'), '');
  return '${name.isEmpty ? 'list' : name}.txt';
}

/// Export (L20) of [list] by the file's extension; [said] gets the result (else a note).
void exportListDialog(BuildContext context, ServersModel m, String list, ListFiles? files, {void Function(String)? said}) => showTextDialog(
  context,
  title: 'Export "$list"',
  label: 'File (.txt, .csv, .json, .sslf)',
  text: files == null ? '' : files.pathIn(exportFileName(list)),
  ok: 'Export',
  // a download has no folder to choose
  browse: kIsWeb ? null : () => DesktopPlatform.current.pickSaveFile('Export "$list"', folder: files?.folder ?? '', defaultName: exportFileName(list)),
  onOk: (path) {
    final p = path.trim();
    final dot = p.lastIndexOf('.');
    void save() {
      final (text, skipped) = m.exportText(list, dot < 0 ? '.txt' : p.substring(dot));
      final err = files == null ? 'No folder for files.' : files.write(p, text);
      final note = err ?? 'Saved${skipped > 0 ? ', $skipped entries without a known game left out' : ''}.';
      said == null ? showNote(context, 'Export', note) : said(note);
    }

    askReplace(context, files, p, save);
  },
);

/// Server lists (05 L19a): the named lists dialog of the classic 2003 skin, which has no sidebar.
Future<void> showServerLists(BuildContext context, ServersModel m, ListFiles? files) => OverlayDialogGuard.runOnce(
  context,
  'server-lists',
  () => showWindowDialog<void>(
    context,
    name: 'server-lists',
    width: 400,
    height: 312,
    title: 'Server lists',
    body: (ctx, close) => ServerListsBody(model: m, files: files),
  ),
);

class ServerListsBody extends StatefulWidget {
  const ServerListsBody({super.key, required this.model, this.files});

  final ServersModel model;
  final ListFiles? files;

  @override
  State<ServerListsBody> createState() => _ServerListsBodyState();
}

class _ServerListsBodyState extends State<ServerListsBody> {
  late String _picked = widget.model.lists.current;

  /// The result line under the buttons (old `Message`, gold).
  String _said = '';

  ServersModel get _m => widget.model;

  void _say(String s) {
    if (mounted) {
      setState(() => _said = s);
    }
  }

  void _use(String name) {
    if (name.toLowerCase() == _m.lists.current.toLowerCase()) {
      _say('Favorites shows "$name" already.');
      return;
    }
    _m.useList(name);
    _say('Favorites shows "$name".');
  }

  /// Double click (05 L19a, old `Replace`): the favorites get the list's servers; unsaved favorites are offered a save
  /// first.
  Future<void> _replace(String name) async {
    if (name.toLowerCase() == _m.lists.current.toLowerCase()) {
      _say('These are the favorites already.');
      return;
    }
    void go() {
      final n = _m.replaceFavoritesWith(name);
      _say(n < 0 ? 'Could not replace the favorites.' : 'The favorites now hold "$name" ($n servers).');
    }

    if (_m.favoritesSaved) {
      go();
      return;
    }
    final b = await AppJoinUi(() => context, iconOf: (_) => '')
        .ask('Replace favorites', 'Do you want to save your current favorites before replacing them with "$name"?', const ['Yes', 'No', 'Cancel']);
    if (!mounted) {
      return;
    }
    if (b == 'No') {
      go();
    } else if (b == 'Yes') {
      var def = 'Saved favorites';
      for (var i = 2; _m.lists.names.any((n) => n.toLowerCase() == def.toLowerCase()) && i < 100; i++) {
        def = 'Saved favorites $i';
      }
      showTextDialog(
        context,
        title: 'Save favorites',
        label: 'Name for the saved list:',
        text: def,
        ok: 'Save',
        onOk: (v) {
          if (_m.saveFavoritesAs(v.trim())) {
            go();
          } else {
            _say('Could not save (name taken or limit reached), nothing replaced.');
          }
        },
      );
    }
  }

  void _new() => showTextDialog(
    context,
    title: 'New list',
    label: 'Name of the new list:',
    ok: 'Create',
    onOk: (v) {
      final n = v.trim();
      if (n.isEmpty || !_m.createList(n)) {
        _say('Could not create the list (name taken or limit reached).');
        return;
      }
      // the name as kept (control characters and slashes dropped, cut to 40)
      final kept = NamedLists.cleanName(n);
      setState(() => _picked = kept);
      _say('"$kept" created.');
    },
  );

  void _rename() {
    final s = _picked;
    showTextDialog(
      context,
      title: 'Rename list',
      label: 'New name:',
      text: s,
      ok: 'Rename',
      onOk: (v) {
        if (_m.renameList(s, v)) {
          setState(() => _picked = NamedLists.cleanName(v));
          _say('Renamed.');
        } else {
          _say('Could not rename the list.');
        }
      },
    );
  }

  void _duplicate() {
    final n = _m.duplicateList(_picked);
    if (n == null) {
      _say('Could not duplicate the list (name or limit).');
      return;
    }
    setState(() => _picked = n);
    _say('"$n" created with ${counted(_m.lists.entries(n).length, 'server')}.');
  }

  /// Old app: asked first, the list goes with all its servers (05 L19a).
  void _delete() {
    confirmDeleteList(
      context,
      _m,
      _picked,
      onDone: (deleted) => _say(deleted ? 'Deleted.' : 'The last list cannot be deleted.'),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _m,
    builder: (context, _) {
      final c = RehlswTheme.of(context);
      final mt = RehlswTheme.metricsOf(context);
      final t = RehlswTheme.textOf(context);
      final p = Place(context);
      final names = [..._m.lists.names]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (!names.contains(_picked)) {
        _picked = _m.lists.current;
      }
      // a list name is the user's: never translated (13 S65b)
      Widget row(String n, Color fg) =>
          Label('$n${n.toLowerCase() == _m.lists.current.toLowerCase() ? '  ${tr('(favorites)')}' : ''}', style: t.list, color: fg, raw: true);
      Widget listWell() => ListWell(
        decoration: BoxDecoration(color: c.list, border: Border.all(color: c.separator)),
        child: ScrollLane(
          builder: (context, sc) => ListView(
            controller: sc,
            children: <Widget>[
              for (final n in names)
                Interactive(
                  key: ValueKey<String>('lists:item:$n'),
                  onTap: () => setState(() => _picked = n),
                  onDoubleTap: () => unawaited(_replace(n)),
                  builder: (context, s) =>
                      kitRow(
                        context,
                        selected: n == _picked,
                        hover: s != Pointer.rest,
                        height: mt.px(20),
                        padding: EdgeInsets.symmetric(horizontal: mt.px(6)),
                        alignment: Alignment.centerLeft,
                        child: (rc) => row(n, rc.text),
                      ) ??
                      Container(
                        height: mt.px(20),
                        padding: EdgeInsets.symmetric(horizontal: mt.px(6)),
                        alignment: Alignment.centerLeft,
                        color: n == _picked ? c.selection : null,
                        child: row(n, n == _picked ? c.onSelection : c.text),
                      ),
                ),
            ],
          ),
        ),
      );
      return LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < mt.px(390)) {
            return Padding(
              padding: EdgeInsets.fromLTRB(mt.px(12), mt.heightTitleBar + mt.px(8), mt.px(12), mt.px(10)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Label(
                    'Lists (the marked one is shown under Favorites):',
                    key: const ValueKey<String>('lists:head'),
                    style: t.secondary,
                    color: c.textSecondary,
                    ellipsis: true,
                  ),
                  SizedBox(height: mt.px(6)),
                  Expanded(child: listWell()),
                  SizedBox(height: mt.px(8)),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      SkinButton(key: const ValueKey<String>('dialog-button:New...'), label: 'New...', onTap: _new),
                      SkinButton(key: const ValueKey<String>('dialog-button:Rename...'), label: 'Rename...', onTap: _rename),
                      SkinButton(key: const ValueKey<String>('dialog-button:Duplicate'), label: 'Duplicate', onTap: _duplicate),
                      SkinButton(key: const ValueKey<String>('dialog-button:Delete'), label: 'Delete', onTap: names.length < 2 ? null : _delete),
                      SkinButton(key: const ValueKey<String>('dialog-button:Use'), label: 'Use', onTap: () => _use(_picked)),
                      SkinButton(key: const ValueKey<String>('dialog-button:Import...'), label: 'Import...', onTap: () => importListDialog(context, _m, widget.files, said: _say)),
                      SkinButton(key: const ValueKey<String>('dialog-button:Export...'), label: 'Export...', onTap: () => exportListDialog(context, _m, _picked, widget.files, said: _say)),
                    ],
                  ),
                  if (_said.isNotEmpty) ...<Widget>[
                    SizedBox(height: mt.px(6)),
                    Label(_said, key: const ValueKey<String>('lists:said'), style: t.secondary, color: c.accent, ellipsis: true),
                  ],
                ],
              ),
            );
          }
          return Stack(
            children: <Widget>[
              p.text(20, 47, 'Lists (the marked one is shown under Favorites):', kind: DText.sec, w: 360, key: const ValueKey<String>('lists:head')),
              // the boxes follow the text under a taller title band (Place.dy)
              p.at(20, 60 + p.dy, listWell(), width: 268, height: 222),
              p.button(298, 380, 71, 'New...', onTap: _new),
              p.button(298, 380, 101, 'Rename...', onTap: _rename),
              p.button(298, 380, 131, 'Duplicate', onTap: _duplicate),
              p.button(298, 380, 161, 'Delete', onTap: names.length < 2 ? null : _delete),
              p.button(298, 380, 191, 'Use', onTap: () => _use(_picked)),
              p.button(298, 380, 231, 'Import...', onTap: () => importListDialog(context, _m, widget.files, said: _say)),
              p.button(298, 380, 261, 'Export...', onTap: () => exportListDialog(context, _m, _picked, widget.files, said: _say)),
              p.at(20, 287 + p.dy, Label(_said, key: const ValueKey<String>('lists:said'), style: t.secondary, color: c.accent, ellipsis: true), width: 360, height: 17),
            ],
          );
        },
      );
    },
  );
}
