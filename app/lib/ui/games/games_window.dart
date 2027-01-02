import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart'
    show counted, DebugLog, GameAct, GameDef, LibraryEntry, ProcessLauncher, versionTailRx;

import '../../core/add_game.dart' show AddGameSys;
import '../../core/desktop.dart';
import '../../core/game_actions.dart' show addDesktopShortcut, gameActionSys;
import '../../core/game_icon_import.dart';
import '../../core/games.dart';
import '../../core/host_caps.dart' show commandPressed;
import '../../core/join.dart' show JoinSystem, WinJoinSystem;
import '../../core/lang.dart';
import '../../core/launch.dart';
import '../../core/library.dart';
import '../../core/perf_probe.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../classic/px2003.dart';
import '../servers/join_dialogs.dart' show AppJoinUi;
import '../widgets/controls.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import 'add_game_window.dart';
import 'game_icon_of.dart';
import 'game_options.dart';
import 'games_flows.dart';

export 'game_icon_of.dart';

/// Resolves the client-manifest game key for [r], mapping Steam Half-Life mods
/// (such as CS 1.6 under `halflife_steam` with `-game cstrike`) and base Half-Life
/// entries to their open-source client manifests when [r.gameKey] has no direct manifest.
String clientGameKeyFor(AppLibrary lib, GameRow r) {
  if (lib.clientsOf(r.gameKey).any((m) => m.steamApp == 0)) {
    return r.gameKey;
  }
  if (r.gameKey == 'halflife_steam' && r.mod.toLowerCase() == 'cstrike') {
    if (lib.clientsOf('counterstrike16').any((m) => m.steamApp == 0)) {
      return 'counterstrike16';
    }
  }
  if ((r.gameKey == 'halflife_steam' || r.gameKey == 'halflife_won') && r.mod.isEmpty) {
    if (lib.clientsOf('halflife_xash3d').any((m) => m.steamApp == 0)) {
      return 'halflife_xash3d';
    }
  }
  return r.gameKey;
}

/// The size the Games window opens at (13 S50): its kept visible size, else the old window's 287 x 636 in the Original
/// looks (13 S97d, S98d) and the design's 290 x 640 elsewhere.
Size gamesOpenSize(UiSettings ui) => ui.windowSize('games') ?? (ui.pxOld ? Size(287, 636 + NativeWindow.heightShift) : const Size(290, 640));

/// What the Games window asks of the program.
class GamesActions {
  const GamesActions({this.launch, this.findServers, this.remove, this.openLocation, this.pickExe, this.configure, this.masterServers, this.pickGameFile, this.pickFolder});

  /// Open File Location (08 G0): the program file selected in the file manager.
  final void Function(GameRow r)? openLocation;

  /// 08 G51: the file dialog of Add a game (programs and game files); null: [pickExe].
  final Future<String?> Function(String title)? pickGameFile;

  /// 08 G58: the folder dialog of Export game...
  final Future<String?> Function(String title)? pickFolder;

  /// Opens Settings, Master Servers, at a game ("Master servers...").
  final void Function(String gameKey)? masterServers;

  /// Starts the entry; the reason when it could not (a deleted program), else null.
  final Future<String?> Function(GameRow r)? launch;

  /// Starts a game's config program (08 G23b); the reason when it could not, else null.
  final Future<String?> Function(String program)? configure;
  final void Function(GameRow r)? findServers;
  final Future<void> Function(GameRow r)? remove;

  /// The file dialog of Add a game (null: Windows).
  final Future<String?> Function(String title)? pickExe;
}

/// The real actions: launch through [launcher] by the one planned start (07 J10b: [launchEntry]), find servers, remove
/// (asked first), the file dialog of Add a game.
GamesActions gamesActions(AppLibrary lib, ProcessLauncher launcher, {JoinSystem? system, required void Function(String gameName) findServers}) => GamesActions(
  launch: (r) async => r.entry == null ? null : launchEntry(lib, launcher, r.entry!),
  findServers: (r) {
    final d = lib.catalog.byKey(r.gameKey);
    if (d != null) {
      findServers(d.name);
    }
  },
  remove: (r) async => lib.removeEntry(r.id),
  masterServers: openMasterServers,
  // 07 J10e: the run step of every start (elevation through the shell)
  configure: (p) => configureProgram(launcher, p),
  openLocation: (r) {
    final exe = r.entry?.exePath ?? '';
    if (exe.isNotEmpty) {
      DesktopPlatform.current.revealFile(exe);
    }
  },
  pickExe: (title) => (system ?? WinJoinSystem()).pickExe(title),
  pickGameFile: DesktopPlatform.current.pickGameFile,
  pickFolder: DesktopPlatform.current.pickFolder,
);

/// The lines of a section title of the old Games list [pw] wide, a toggle [toggleW] wide after its first line (13 S65h).
List<String> classicTitleLines(String shown, double pw, double toggleW) =>
    _GamesWindowState._wrapClassicLines(shown, math.max(40.0, pw - 7 - 6 - toggleW - 6), (v) => Px.measure(v, size: 10, raw: true));

/// Games window (08 G0, design window-05-games): one narrow list, MY GAMES then AVAILABLE GAMES (collapsible, dimmed), the
/// version dim after the name, an "update" mark, one button "Add a game..."; double click launches, the rest in the row menu.
class GamesWindow extends StatefulWidget {
  const GamesWindow({
    super.key,
    required this.library,
    required this.ui,
    required this.iconOf,
    this.actions = const GamesActions(),
    this.onClose,
    this.show = '',
    this.updates = const {},
    this.flows,
  });

  /// The Games dialogs (install, rename, uninstall ...); null: the real ones on the window's settings.
  final GamesFlows? flows;

  final AppLibrary library;
  final UiSettings ui;

  /// Icon file of a game key and the mod an entry starts.
  final GameIconOf iconOf;
  final GamesActions actions;

  /// Set when the window sits inside the main window (nav bar Games): its close button.
  final VoidCallback? onClose;

  /// Check runs: `games-menu` opens the row menu of the last of my games.
  final String show;

  /// Entry id to the newer client version (G37).
  final Map<String, String> updates;

  @override
  State<GamesWindow> createState() => _GamesWindowState();
}

class _GamesWindowState extends State<GamesWindow> {
  String? _sel;

  /// 08 G0b: MY GAMES chosen with Ctrl and Shift (ids), the last plain or Ctrl click is the anchor.
  Set<String> _multi = <String>{};
  String? _anchor;

  bool _chosen(GameRow r) => r.id == _sel || _multi.contains(r.id);
  /// The chosen row's entry id (tests).
  String? get selectedId => _sel;

  /// Keys of the list: a letter or digit goes to the next game that starts with it (design rules: menus and lists).
  final FocusNode _focus = FocusNode(debugLabel: 'games-list');
  final ScrollController _scrollCtl = ScrollController();
  final ValueNotifier<int?> _hoverRow = ValueNotifier<int?>(null);
  final Map<String, double> _titleWidths = <String, double>{};
  Object? _titleStyleKey;
  Map<String, (double top, double height)> _rowOffsets = const <String, (double, double)>{};

  /// 2003 Original: the row its panel brings into view (a key chose it, 08 G0e).
  ({double y, double h})? _reveal;

  @override
  void dispose() {
    _window?.acceptDrops(null);
    _focus.dispose();
    _scrollCtl.dispose();
    _hoverRow.dispose();
    super.dispose();
  }

  double _measureOnce(String text, TextStyle style) {
    final resolved = PixelFont.isPixel(style) ? PixelFont.resolve(style) : style;
    final tp = TextPainter(
      text: TextSpan(text: text, style: resolved),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = tp.width.ceilToDouble();
    tp.dispose();
    return w;
  }

  double _measureTitle(String title, TextStyle style) {
    final key = (style.fontFamily, style.fontSize, style.fontWeight);
    if (key != _titleStyleKey) {
      _titleStyleKey = key;
      _titleWidths.clear();
    }
    return _titleWidths.putIfAbsent(title, () {
      final tp = TextPainter(
        text: TextSpan(text: title, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final w = tp.width.ceilToDouble();
      tp.dispose();
      return w;
    });
  }

  void _scrollToId(String id, {bool center = false}) {
    final pos = _rowOffsets[id];
    if (pos == null) {
      return;
    }
    final (top, h) = pos;
    if (isPx2003(context)) {
      // the old list scrolls itself: its panel brings the named row into view
      setState(() => _reveal = (y: top, h: h));
      return;
    }
    if (!_scrollCtl.hasClients || _scrollCtl.positions.length != 1) {
      return;
    }
    final p = _scrollCtl.position;
    double? target;
    if (center) {
      target = top - (p.viewportDimension - h) / 2;
    } else if (top < p.pixels) {
      target = top;
    } else if (top + h > p.pixels + p.viewportDimension) {
      target = top + h - p.viewportDimension;
    }
    if (target != null) {
      _scrollCtl.jumpTo(target.clamp(p.minScrollExtent, p.maxScrollExtent));
    }
  }

  NativeWindow? _window;

  /// 08 G50: a program or a game file dropped on the Games window opens Add a game at that file.
  void _openAdd({String file = ''}) => openAddGame(
    context,
    widget.library,
    pickExe: widget.actions.pickGameFile ?? widget.actions.pickExe,
    iconOf: widget.iconOf,
    onAdded: _added,
    say: _say,
    file: file,
  );

  late final AddGameSys _own = addGameFlowOf(widget.library).sys;

  /// 08 G57: Edit game..., Export game..., Remove game of an own game.
  void _editGame(String key) => unawaited(showAddGameWindow(context, addGameFlowOf(widget.library), editKey: key, onAdded: _added, pickFile: widget.actions.pickGameFile ?? widget.actions.pickExe));

  Future<void> _exportGame(String key) async {
    final dir = await widget.actions.pickFolder?.call('Export game to');
    if (dir == null || !mounted) {
      return;
    }
    final flow = addGameFlowOf(widget.library);
    var r = flow.export(key, dir);
    if (r == 'exists' && mounted) {
      final (yml, _) = flow.exportFiles(key, dir);
      final a = await AppJoinUi(() => context, iconOf: (_) => '').ask('Export game', '${yml.replaceAll('\\', '/').split('/').last} exists already. Replace it?', const ['Replace', 'Cancel']);
      if (a != 'Replace') {
        return;
      }
      r = flow.export(key, dir, replace: true);
    }
    _say(r ?? 'Exported to $dir');
  }

  Future<void> _removeGame(String key, String name) async {
    final a = await AppJoinUi(() => context, iconOf: (_) => '').ask('Remove game', 'Remove $name? Its server list and settings are deleted. Your game files stay.', const ['Remove', 'Cancel']);
    if (a != 'Remove' || !mounted) {
      return;
    }
    final r = addGameFlowOf(widget.library).remove(key);
    setState(() {
      _sel = null;
      _note = r ?? '';
    });
  }

  Widget _keyed(Widget child) => Focus(
    focusNode: _focus,
    onKeyEvent: (n, e) {
      if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
      // one Tab stop for the list (13 S56a): arrows, Enter and the menu key first, then letters
      final r = _listKey(e);
      return r != KeyEventResult.ignored ? r : _letter(e.character);
    },
    // a press on the list takes the keyboard to it; a press on a button or elsewhere leaves the focus where it is, so
    // a window the button opens gives it back there when it closes (13 S56a)
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        final list = _listRect();
        if (list == null || list.contains(e.position)) {
          _focus.requestFocus();
        }
      },
      child: child,
    ),
  );

  /// Where the list of games is on the screen (null: not laid out).
  Rect? _listRect() {
    Rect? out;
    void visit(Element e) {
      if (out != null) {
        return;
      }
      if (e.widget.key == const ValueKey<String>('games-list')) {
        final b = e.findRenderObject();
        if (b is RenderBox && b.hasSize) {
          out = b.localToGlobal(Offset.zero) & b.size;
        }
        return;
      }
      e.visitChildElements(visit);
    }

    if (mounted) {
      context.visitChildElements(visit);
    }
    return out;
  }

  KeyEventResult _letter(String? ch) {
    if (ch == null || ch.trim().isEmpty || commandPressed || HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final rows = gameRows(widget.library, updates: _updates);
    final shown = <GameRow>[...rows.mine, if (!_closed) ...rows.available];
    final i = letterJump(shown.length, shown.indexWhere((r) => r.id == _sel), ch, (i) => shown[i].title);
    if (i != null) {
      final id = shown[i].id;
      setState(() {
        _sel = id;
        _multi = <String>{};
        _anchor = id;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _scrollToId(id);
        }
      });
    }
    return KeyEventResult.handled;
  }
  String _lastTap = '';
  Duration? _lastDown;

  bool get _closed => widget.ui.availableClosed;

  late final GamesFlows _flows = widget.flows ?? GamesFlows(widget.library, widget.ui.settings);

  Map<String, String> get _updates => widget.updates.isNotEmpty ? widget.updates : widget.library.updateVersions;

  /// Launch (double click, menu): missing executable dialog first, then missing runtimes (G42, GD13), then the start.
  Future<void> _launch(GameRow r) async {
    final e = r.entry;
    final f = widget.actions.launch;
    if (e == null || f == null) {
      return;
    }
    final missing = _flows.checkMissingExecutable(e);
    if (missing != null) {
      await _flows.showMissingExe(context, e, info: missing);
      return;
    }
    if (!mounted) {
      return;
    }
    if (await _flows.beforeLaunch(context, e)) {
      final err = await f(r);
      if (err != null) {
        if (GamesFlows.isMissingExeError(err) && mounted) {
          await _flows.showMissingExe(context, e);
        } else {
          _say(err);
        }
      }
    }
  }

  /// 08 G19, G19e: the row's picture: the entry's own, else the automatic one of that entry.
  String _iconOf(GameRow r) {
    final own = userIconName(r.entry?.iconFile ?? '');
    return own.isNotEmpty ? own : widget.iconOf(r.gameKey, r.mod, r.entry?.id ?? '');
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  /// The install windows of a game (menu, double click on an available game), in their own non-modal window.
  void _install(GameRow r, {LibraryEntry? existing}) => unawaited(() async {
    final lib = widget.library;
    final updates = _updates;
    final flows = _flows;
    final launchAction = widget.actions.launch;
    final resolvedKey = clientGameKeyFor(lib, r);
    final dialogTitle = 'Install - ${r.title.replaceFirst(versionTailRx, '')}';
    if (DebugLog.enabled) {
      DebugLog.log('install', 'open game=$resolvedKey title=${DebugLog.safeVal('title', r.title, maxLen: 48)}');
    }
    await runInDialogWindow(
      context,
      title: dialogTitle,
      size: const Size(440, 556),
      modal: false,
      windowKey: existing == null ? 'install:$resolvedKey' : 'install:$resolvedKey:${existing.id}',
      run: (host) async {
        await flows.install(
          host,
          resolvedKey,
          existing: existing,
          onLaunch: launchAction == null
              ? null
              : (g) async {
                  final row = gameRows(lib, updates: updates).mine.where((x) => x.id == g.id).firstOrNull ??
                      GameRow(id: g.id, gameKey: g.gameKey, title: entryName(lib.lib, g), version: '', entry: g);
                  final missing = flows.checkMissingExecutable(g);
                  if (missing != null) {
                    if (host.mounted) {
                      await flows.showMissingExe(host, g, info: missing);
                    } else if (mounted) {
                      await flows.showMissingExe(context, g, info: missing);
                    }
                    return;
                  }
                  if (!await flows.beforeLaunch(host, g)) {
                    return;
                  }
                  final err = await launchAction(row);
                  if (err != null && err.isNotEmpty) {
                    if (GamesFlows.isMissingExeError(err)) {
                      if (host.mounted) {
                        await flows.showMissingExe(host, g);
                      } else if (mounted) {
                        await flows.showMissingExe(context, g);
                      }
                    } else if (mounted) {
                      _say(err);
                    } else if (host.mounted) {
                      await flows.showLaunchError(host, g, err);
                    }
                  }
                },
        );
      },
    );
  }());

  /// A game just added: selected and scrolled into view.
  void _added(String? id) {
    if (!mounted) {
      return;
    }
    setState(() => _sel = id ?? _sel);
    if (id == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scrollToId(id, center: true);
      }
    });
  }

  String _note = '';

  void _say(String s) {
    if (mounted) {
      setState(() => _note = s);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Games remembers its place and size (13 S50): the visible top left and size after each move or resize.
    if (widget.onClose == null) {
      NativeWindow.of(context)
        ..onMoved = ((x, y) => widget.ui.setWindowPlace('games', Offset(x, y)))
        ..onResized = ((w, h) => widget.ui.setWindowSize('games', Size(w, h)));
    }
    final w = NativeWindow.of(context);
    if (!identical(w, _window)) {
      _window?.acceptDrops(null);
      _window = w..acceptDrops((files) => _openAdd(file: files.first));
    }
  }

  @override
  void initState() {
    super.initState();
    if (PerfProbe.current != null) {
      PerfProbe.openOptionsInGames = (String title) {
        final e = widget.library.lib.entries.where((x) => x.title == title).firstOrNull;
        if (e != null && mounted) {
          openGameOptions(
            context,
            widget.library,
            e,
            iconOf: widget.iconOf,
            settings: widget.ui.settings.ini,
            onSettingsChanged: () => widget.ui.setAvailableClosed(_closed),
            onSaved: _changed,
          );
        }
      };
    }
    if (widget.show == 'games-menu') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showAtStart());
    }
    // check starts of the dialog windows (no input needed): Add a game, the options of the first game, the install of
    // the first available game
    if (const <String>{'open-add-game', 'open-options', 'open-install', 'open-rename', 'open-remove'}.contains(widget.show)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final rows = gameRows(widget.library, updates: _updates);
        if (widget.show == 'open-add-game') {
          _openAdd();
        } else if (widget.show == 'open-rename' || widget.show == 'open-remove') {
          final r = rows.mine.where((x) => x.entry != null).firstOrNull;
          if (r != null) {
            unawaited(widget.show == 'open-rename' ? _flows.rename(context, r.entry!) : _remove(r));
          }
        } else if (widget.show == 'open-options') {
          final r = rows.mine.where((x) => x.entry != null).firstOrNull;
          if (r != null) {
            openGameOptions(
              context,
              widget.library,
              r.entry!,
              iconOf: widget.iconOf,
              settings: widget.ui.settings.ini,
              onSettingsChanged: () => widget.ui.setAvailableClosed(_closed),
              onSaved: _changed,
            );
          }
        } else {
          final r = rows.available.where((x) => widget.library.clientsOf(x.gameKey).any((m) => m.steamApp == 0)).firstOrNull;
          if (r != null) {
            _install(r);
          }
        }
      });
    }
  }

  void _showAtStart() {
    final l = gameRows(widget.library, updates: _updates).mine;
    if (l.isEmpty || !mounted) {
      return;
    }
    final r = l.firstWhere((x) => x.update != null, orElse: () => l.last);
    setState(() => _sel = r.id);
    final pos = _rowOffsets[r.id];
    final win = context.findRenderObject() as RenderBox?;
    final origin = win?.localToGlobal(Offset.zero) ?? Offset.zero;
    if (pos != null) {
      final m = RehlswTheme.metricsOf(context);
      final scrollOff = _scrollCtl.hasClients && _scrollCtl.positions.length == 1 ? _scrollCtl.offset : 0.0;
      _menu(r, origin + Offset(m.px(78), m.heightTitleBar + pos.$1 - scrollOff + m.px(14)));
    } else {
      // the Original looks draw their rows without offsets: the menu opens where the keyboard opens it
      _menu(r, origin + const Offset(40, 60));
    }
  }

  void _toggleAvailable() => setState(() => widget.ui.setAvailableClosed(!_closed));

  Future<void> _remove(GameRow r) async {
    final ask = AppJoinUi(() => context, iconOf: (_) => '').ask;
    if (await _flows.remove(context, r, ask) && mounted) {
      setState(() => _sel = null);
    }
  }

  /// 08 G0b: a click on a row with Ctrl or Shift (MY GAMES only); available games are chosen alone.
  void _pick(GameRow r) {
    final keys = HardwareKeyboard.instance;
    final mine = gameRows(widget.library, updates: _updates).mine;
    if (r.available || (!commandPressed && !keys.isShiftPressed)) {
      _multi = r.available ? <String>{} : <String>{r.id};
      _anchor = r.id;
    } else if (keys.isShiftPressed) {
      final a = mine.indexWhere((x) => x.id == (_anchor ?? _sel));
      final b = mine.indexWhere((x) => x.id == r.id);
      if (a >= 0 && b >= 0) {
        _multi = {for (final x in mine.sublist(a < b ? a : b, (a < b ? b : a) + 1)) x.id};
      }
    } else {
      if (_sel != null && _multi.isEmpty && mine.any((x) => x.id == _sel)) {
        _multi.add(_sel!);
      }
      final added = _multi.add(r.id);
      if (!added) {
        _multi.remove(r.id);
      }
      _anchor = r.id;
      // a row taken out of the choice is not the marked one any more
      _sel = added ? r.id : (_multi.isEmpty ? null : _multi.last);
      return;
    }
    _sel = r.id;
  }

  void _menuMany(Offset at) {
    final mine = gameRows(widget.library, updates: _updates).mine.where((x) => _multi.contains(x.id)).toList();
    final label = 'Remove... (${mine.length} games)';
    showMenuAt(context, at, <MenuEntry>[
      MenuEntry(
        label,
        key: ValueKey<String>('games-menu:$label'),
        onTap: () => unawaited(() async {
          final ask = AppJoinUi(() => context, iconOf: (_) => '').ask;
          if (await _flows.removeMany(context, mine, ask) && mounted) {
            setState(() {
              _multi = <String>{};
              _sel = null;
            });
          }
        }()),
      ),
    ], minWidth: 190);
  }

  void _menu(GameRow r, Offset at) {
    if (!r.available && _multi.length > 1 && _multi.contains(r.id)) {
      _menuMany(at);
      return;
    }
    final a = widget.actions;
    final e = r.entry;
    final resolvedKey = clientGameKeyFor(widget.library, r);
    final installable = widget.library.clientsOf(resolvedKey).any((m) => m.steamApp == 0);
    final config = e == null ? '' : configProgramOf(widget.library, e);
    final own = _own.isOwn(r.gameKey);
    final gameName = widget.library.catalog.byKey(r.gameKey)?.name ?? r.title;
    VoidCallback? act(String label) => switch (label) {
      'Edit game...' when own => () => _editGame(r.gameKey),
      'Export game...' when own && widget.actions.pickFolder != null => () => unawaited(_exportGame(r.gameKey)),
      'Remove game' when own => () => unawaited(_removeGame(r.gameKey, gameName)),
      // 08 G0f: the names of the one table; Launch and the shortcut go by the one planned start (07 J10b, J10h) and are
      // lit for every entry: one that cannot start says why at the click (07 J10a)
      GameAct.launch when e != null => a.launch == null ? null : () => unawaited(_launch(r)),
      GameAct.configure when config.isNotEmpty && a.configure != null => () => unawaited(() async {
        if (config.toLowerCase().endsWith('.exe') && !await _flows.ensureLinuxRunner(context)) {
          return;
        }
        _say(await a.configure!(config) ?? '');
      }()),
      GameAct.masters when a.masterServers != null && widget.library.catalog.byKey(r.gameKey) != null => () => a.masterServers!(r.gameKey),
      GameAct.install || 'Download...' when installable => () => _install(r),
      _ when label.startsWith('Update to ') && e != null => () => _install(r, existing: e),
      GameAct.rename when e != null => () => unawaited(_flows.rename(context, e)),
      GameAct.duplicate when e != null => () => _flows.duplicate(e),
      GameAct.shortcut when e != null => () => _say(addDesktopShortcut(launchPlanOf(widget.library, e), r.title, gameActionSys)),
      GameAct.findServers => a.findServers == null ? null : () => a.findServers!(r),
      GameAct.location when (e?.exePath ?? '').isNotEmpty => a.openLocation == null ? null : () => a.openLocation!(r),
      GameAct.remove || 'Remove (delete the files loaded so far)' when e != null => () => unawaited(_remove(r)),
      'Resume install' when e != null && installable => () => _install(r, existing: e),
      GameAct.options when r.entry != null => () => openGameOptions(
        context,
        widget.library,
        r.entry!,
        iconOf: widget.iconOf,
        pickFile: a.pickExe,
        pickImage: pickImageFile,
        settings: widget.ui.settings.ini,
        onSettingsChanged: () => widget.ui.setAvailableClosed(_closed),
        onSaved: _changed,
      ),
      _ => null,
    };
    showMenuAt(context, at, <MenuEntry>[
      for (final label in gameMenu(r, config: config.isNotEmpty, own: own))
        if (label.isEmpty)
          const MenuEntry.separator()
        else
          MenuEntry(label, key: ValueKey<String>('games-menu:$label'), enabled: act(label) != null, onTap: act(label)),
    ], minWidth: 190);
  }

  /// Keyboard alone (13 S56a): the list is one Tab stop; Up and Down choose, Enter starts (or installs a free client),
  /// the menu key or Shift+F10 opens the game menu.
  KeyEventResult _listKey(KeyEvent e) {
    final rows = gameRows(widget.library, updates: _updates);
    final all = <GameRow>[...rows.mine, if (!_closed) ...rows.available];
    if (all.isEmpty) return KeyEventResult.ignored;
    final at = all.indexWhere((r) => r.id == _sel);
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      final next = at < 0 ? 0 : (at + (k == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(0, all.length - 1);
      final id = all[next].id;
      setState(() {
        _sel = id;
        _multi = <String>{};
        _anchor = id;
      });
      // 08 G0e: the marked row in view
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _scrollToId(id);
        }
      });
      return KeyEventResult.handled;
    }
    if (at < 0 || e is KeyRepeatEvent) return KeyEventResult.ignored;
    final r = all[at];
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _open(r);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.contextMenu || (k == LogicalKeyboardKey.f10 && HardwareKeyboard.instance.isShiftPressed)) {
      final box = context.findRenderObject() as RenderBox?;
      _menu(r, (box?.localToGlobal(Offset.zero) ?? Offset.zero) + const Offset(40, 60));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _rowDown(GameRow r, PointerDownEvent e) {
    if (e.buttons == kSecondaryMouseButton) {
      // 08 G0b: a right click inside the choice keeps it
      if (!_multi.contains(r.id)) {
        setState(() {
          _multi = r.available ? <String>{} : <String>{r.id};
          _sel = r.id;
          _anchor = r.id;
        });
      }
      _menu(r, e.position);
      return;
    }
    setState(() => _pick(r));
    if (commandPressed || HardwareKeyboard.instance.isShiftPressed) {
      _lastTap = '';
      return;
    }
    if (e.buttons != kPrimaryMouseButton) {
      return;
    }
    final again = _lastTap == r.id && _lastDown != null && e.timeStamp - _lastDown! < const Duration(milliseconds: 500);
    _lastTap = r.id;
    _lastDown = again ? null : e.timeStamp;
    if (again) {
      _open(r);
    }
  }

  /// A double click or Enter on a row: my game starts, an install that did not finish resumes (08 G8a, never
  /// started), an available game with a free client installs.
  void _open(GameRow r) {
    final free = widget.library.clientsOf(clientGameKeyFor(widget.library, r)).any((m) => m.steamApp == 0);
    if (r.entry?.incomplete ?? false) {
      if (free) {
        _install(r, existing: r.entry);
      }
    } else if (!r.available) {
      unawaited(_launch(r));
    } else if (free) {
      _install(r);
    }
  }

  static const String _emptyGamesHint = 'No games yet. Add a game or find the installed ones.';

  static List<String> _wrapClassicLines(String text, double maxW, double Function(String) measure) {
    if (text.isEmpty || measure(text) <= maxW) {
      return <String>[text];
    }
    final words = text.split(' ');
    final lines = <String>[];
    var cur = '';
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      final next = cur.isEmpty ? word : '$cur $word';
      if (cur.isNotEmpty && measure(next) > maxW) {
        lines.add(cur);
        if (lines.length == 1) {
          cur = words.sublist(i).join(' ');
          break;
        }
        cur = word;
      } else {
        cur = next;
      }
    }
    if (cur.isNotEmpty) {
      lines.add(cur);
    }
    return lines;
  }

  /// 2003 Original: the old Games window (13 S97d). The list is drawn as the old one: section titles on their
  /// baselines, rows 20 apart, the chosen row a sunken box.
  Widget _build2003(BuildContext context, List<GameRow> mine, List<GameRow> available) {
    final s = S3.of(context);
    final c = RehlswTheme.of(context);
    const mineBase = 20.0;
    const availTitle = 'AVAILABLE OPEN-SOURCE CLIENTS';
    final toggleText = _closed ? '[+]' : '[-]';
    final toggleW = Px.measure(toggleText, size: 10);
    final updateW = Px.measure(tr('Update'), size: 11, raw: true);
    const updateGap = 6.0;
    // rows as (top of the icon, row) and the section baselines, in the list's own coordinates; a title that does not
    // fit beside its toggle takes a second line and the rows under it move down (13 S65h)
    ({List<(double, GameRow)> places, double? availBase, List<String> titleLines, double toggleX, double contentH}) layout(double pw) {
      final places = <(double, GameRow)>[];
      var top = mineBase + 8;
      if (mine.isEmpty) {
        top += 32;
      } else {
        for (final r in mine) {
          places.add((top, r));
          top += 20;
        }
      }
      double? availBase;
      var titleLines = const <String>[];
      var toggleX = 7.0;
      if (available.isNotEmpty) {
        availBase = top + 20;
        titleLines = classicTitleLines(tr(availTitle), pw, toggleW);
        toggleX = math.min(7 + Px.measure(titleLines.first, size: 10, raw: true) + 6, math.max(7.0, pw - toggleW - 6));
        top = availBase + (titleLines.length - 1) * 12 + 8;
        if (!_closed) {
          for (final r in available) {
            places.add((top, r));
            top += 20;
          }
        }
      }
      return (places: places, availBase: availBase, titleLines: titleLines, toggleX: toggleX, contentH: top + 8);
    }

    final addW = PxButton.widthOf('Add a game...', minWidth: 0);
    return ColoredBox(
      color: s.window,
      child: LayoutBuilder(
        builder: (context, win) {
          final room = math.max(0.0, win.maxWidth - 12);
          return Stack(
        children: <Widget>[
          Positioned(left: 0, right: 0, top: 0, child: TitleBar(title: 'Games', onClose: widget.onClose)),
          Positioned(
            left: 6,
            right: 6,
            top: 30,
            bottom: _note.isNotEmpty ? 52 : 34,
            child: PxPanel(
              key: const ValueKey<String>('games-list'),
              contentHeight: (pw) => layout(pw).contentH,
              reveal: _reveal,
              builder: (context, pw) {
                final at = layout(pw);
                final places = at.places;
                _rowOffsets = <String, (double, double)>{for (final (t, r) in places) r.id: (t - 2, 20.0)};
                final availBase = at.availBase;
                final toggleX = at.toggleX;
                return Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) {
                    final p = e.localPosition;
                    final ab = availBase;
                    if (ab != null &&
                        e.buttons == kPrimaryMouseButton &&
                        Rect.fromLTWH(toggleX - 3, ab - 11, toggleW + 6, 15).contains(p)) {
                      _toggleAvailable();
                      return;
                    }
                    for (final (t, r) in places) {
                      if (Rect.fromLTWH(3, t - 2, pw - 6, 20).contains(p)) {
                        _rowDown(r, e);
                        return;
                      }
                    }
                  },
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: PxCanvas(
                          sig: (
                            s,
                            pw,
                            _sel,
                            _closed,
                            mine.isEmpty,
                            available.isEmpty,
                            Lang.changes.value,
                            Object.hashAll(_multi),
                            Object.hashAll(<Object?>[for (final x in places) (x.$1, x.$2.id, x.$2.title, x.$2.version, x.$2.update, x.$2.incompatible)]),
                          ),
                          paint: (canvas, size) {
                            void title(String t, double base, {double? maxW, bool raw = false}) {
                              if (maxW != null) {
                                Px.draw(canvas, Px.fit(t, maxW, size: 10, raw: raw), s.gold, 7, base, size: 10, raw: true);
                              } else {
                                Px.draw(canvas, t, s.gold, 7, base, size: 10);
                              }
                              Px.fill(canvas, s.dark, 8, base + 4, math.max(0.0, pw - 16), 1);
                            }

                            title('MY GAMES', mineBase);
                            if (mine.isEmpty) {
                              final hintMaxW = math.max(40.0, pw - 14);
                              final lines = _wrapClassicLines(
                                tr(_emptyGamesHint),
                                hintMaxW,
                                (v) => Px.measure(v, size: 11, raw: true),
                              );
                              for (var i = 0; i < lines.length; i++) {
                                Px.draw(canvas, Px.fit(lines[i], hintMaxW, size: 11, raw: true), s.dim, 7, mineBase + 20 + i * 14, size: 11, raw: true);
                              }
                            }
                            if (availBase != null) {
                              final lines = at.titleLines;
                              final lineW = math.max(0.0, pw - 14);
                              for (var i = 0; i < lines.length - 1; i++) {
                                final w = i == 0 ? math.max(0.0, toggleX - 11) : lineW;
                                Px.draw(canvas, Px.fit(lines[i], w, size: 10, raw: true), s.gold, 7, availBase + i * 12, size: 10, raw: true);
                              }
                              final last = lines.length - 1;
                              title(lines[last], availBase + last * 12, maxW: last == 0 ? math.max(0.0, toggleX - 11) : lineW, raw: true);
                              Px.draw(canvas, toggleText, s.gold, toggleX, availBase, size: 10);
                            }
                          for (final (t, r) in places) {
                            final sel = _chosen(r);
                            final incomplete = r.entry?.incomplete ?? false;
                            final owned = !r.available && !incomplete && !r.incompatible;
                            if (sel) {
                              final row = Rect.fromLTWH(3, t - 2, pw - 6, 20);
                              Px.fill(canvas, s.selection, row.left, row.top, row.width, row.height);
                              Px.bevel(canvas, row, s, raised: false);
                            }
                            // Classic skin truncation (13 S98n): a name that does not fit ends with "...", the dim note after it
                            // is cut with "..." or, under 24 px of room, left out, never cut at the edge
                            final hasUpdate = owned && r.update != null;
                            final end = pw - 6 - (hasUpdate ? updateW + updateGap : 0);
                            final cut = Px.measure(r.title) > end - 27;
                            final name = Px.fit(r.title, math.max(0.0, end - 27));
                            Px.draw(canvas, name, sel ? s.onSelection : (owned ? s.white : s.dimList), 27, t + 13, raw: true);
                            final nx = 27 + Px.measure(name, raw: true) + 5;
                            if (!cut && r.version.isNotEmpty && end - nx >= 24) {
                              final note = Px.fit(r.version, end - nx, size: 11);
                              if (Px.measure(note, size: 11, raw: true) <= end - nx) {
                                Px.draw(canvas, note, sel ? s.onSelection : (owned ? s.dim : S3.darker(s.dimList, 0.25)), nx, t + 13, size: 11, raw: true);
                              }
                            }
                          }
                        },
                      ),
                    ),
                    if (mine.isEmpty)
                      Positioned(
                        key: const ValueKey<String>('games:empty-note'),
                        left: 7,
                        top: mineBase + 8,
                        width: math.max(0.0, pw - 14),
                        height: 28,
                        child: const IgnorePointer(child: SizedBox.expand()),
                      ),
                    for (final (t, r) in places)
                      Positioned(
                        // by id: two rows may share a shown title (Half-Life of Steam and of WON)
                        key: ValueKey<String>('game-icon:${r.id}'),
                        left: 7,
                        top: t,
                        child: IgnorePointer(
                          child: GameIcon(
                            _iconOf(r),
                            placeholder: true,
                          ),
                        ),
                      ),
                    for (final (t, r) in places)
                      if (!r.available && !(r.entry?.incomplete ?? false) && !r.incompatible && r.update != null)
                        Positioned(
                          right: 6,
                          top: t - 2,
                          height: 20,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: HoverTip(
                              message: () => 'Update to ${r.update}',
                              child: Interactive(
                                key: ValueKey<String>('game-update:${r.title}'),
                                cursor: r.entry != null ? SystemMouseCursors.click : MouseCursor.defer,
                                onTap: r.entry == null
                                    ? null
                                    : () {
                                        _lastTap = '';
                                        _lastDown = null;
                                        _install(r, existing: r.entry);
                                      },
                                builder: (_, st) {
                                  final sel = _chosen(r);
                                  final hot = r.entry != null && st != Pointer.rest;
                                  final col = sel ? s.onSelection : (r.entry != null ? c.link : s.dim);
                                  return PText(
                                    'Update',
                                    style: TextStyle(
                                      fontFamily: PixelFont.marker('2003'),
                                      fontSize: 11,
                                      height: 13 / 11,
                                      color: col,
                                      decoration: hot ? TextDecoration.underline : TextDecoration.none,
                                      decorationColor: col,
                                    ),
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
            ),
          ),
          if (_note.isNotEmpty)
            Positioned(
              left: 6,
              right: 6,
              bottom: 32,
              height: 18,
              child: LayoutBuilder(
                builder: (_, box) => Align(
                  alignment: Alignment.centerLeft,
                  child: PxLabel(_note, key: const ValueKey<String>('games:note'), size: 11, color: s.dim, width: box.maxWidth),
                ),
              ),
            ),
          Positioned(
            left: 6,
            bottom: 6,
            child: PxButton(
              'Add a game...',
              key: const ValueKey<String>('games:add'),
              minWidth: 0,
              width: addW > room ? room : null,
              onTap: _openAdd,
            ),
          ),
        ],
          );
        },
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return _keyed(ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.ui, widget.library.changed]),
      builder: (context, _) {
        final rows = gameRows(widget.library, updates: _updates);
        if (isPx2003(context)) {
          return _build2003(context, rows.mine, rows.available);
        }
        // every list follows the size preset: row 19 at Compact = list row + 2
        final rowH = m.rowList + m.px(2);
        Widget heading(String label, {bool toggle = false}) => SizedBox(
          height: m.px(24),
          child: Stack(
            children: <Widget>[
              Positioned(
                left: m.px(9),
                right: toggle ? m.px(28) : m.px(9),
                top: m.px(3),
                child: Label(
                  label,
                  style: t.secondary.copyWith(fontWeight: FontWeight.w700),
                  color: c.textMuted,
                  ellipsis: true,
                ),
              ),
              if (toggle)
                Positioned(
                  right: m.px(10),
                  top: m.px(2),
                  child: Interactive(
                    key: const ValueKey<String>('games:available-toggle'),
                    onTap: _toggleAvailable,
                    builder: (context, s) => SkinIcon(_closed ? RehlswIcon.chevronDown : RehlswIcon.chevronUp, color: s == Pointer.rest ? c.textMuted : c.text),
                  ),
                ),
              Positioned(
                left: m.px(8),
                right: m.px(8),
                top: m.px(19),
                height: 1,
                child: ColoredBox(color: c.separator),
              ),
            ],
          ),
        );
        final c0 = c;
        final headH = m.px(24);
        final spacerH = m.px(8);
        final updateStyle = t.listSecondary.copyWith(fontWeight: FontWeight.w600);
        final updateW = _measureOnce(tr('Update'), updateStyle);
        final updateGap = m.px(6);

        // Flat virtualized item list + exact vertical offsets for instant scrolling of 200+ games
        final items = <Object>[];
        final offsets = <String, (double, double)>{};
        var y = m.px(4);
        items.add('MY GAMES');
        y += headH;
        if (rows.mine.isEmpty) {
          items.add(const _GamesEmptyNote());
          y += rowH;
        } else {
          for (final r in rows.mine) {
            offsets[r.id] = (y, rowH);
            items.add(r);
            y += rowH;
          }
        }
        if (rows.available.isNotEmpty) {
          items.add(spacerH);
          y += spacerH;
          items.add('AVAILABLE OPEN-SOURCE CLIENTS');
          y += headH;
          if (!_closed) {
            for (final r in rows.available) {
              offsets[r.id] = (y, rowH);
              items.add(r);
              y += rowH;
            }
          }
        }
        _rowOffsets = offsets;

        Widget row(GameRow r, int i, double availTextW) {
          final sel = _chosen(r);
          final dim = r.available || (r.entry?.incomplete ?? false) || r.incompatible;
          // a kit skin: the strong selection with white text (13 S92); the game list has no stripes (design window-05)
          // a Windows theme too (13 S100): its selection is as strong (dark text on it could not be read)
          final kit = c0.kit;
          final strong = strongSelection(c0) && sel;
          final c = strong ? onStrongSelection(c0) : c0;
          final nameW = _measureTitle(r.title, t.list);
          // 13 S100m: the name first: the dim note after it is cut and then left out before a letter of the name goes;
          // only the update action keeps its room on the right, scaling with text step and zoom (13 S100n)
          final updateReserve = r.update == null ? 0.0 : updateW + updateGap;
          final clampedNameW = nameW.clamp(0.0, (availTextW - updateReserve).clamp(0.0, double.infinity));
          final noteRoom = availTextW - clampedNameW - m.px(6) - updateReserve;
          final showVersion = r.version.isNotEmpty && noteRoom >= m.px(24);

          Widget buildBackground(bool hovered) {
            final band = kit?.pick('ListRow', <String, String>{'State': listRowState(selected: sel, hover: hovered)});
            if (band != null) {
              return Positioned.fill(child: KitBox(set: 'ListRow', pick: band));
            }
            if (sel || hovered) {
              return Positioned(
                left: m.spaceRowInset,
                right: m.spaceRowInset,
                top: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: sel ? c.selection : c.hover, borderRadius: BorderRadius.circular(m.radiusRow)),
                ),
              );
            }
            return const SizedBox.shrink();
          }

          final body = SizedBox(
            key: ValueKey<String>('game-row:${r.title}'),
            height: rowH,
            child: Stack(
              children: <Widget>[
                ValueListenableBuilder<int?>(
                  valueListenable: _hoverRow,
                  builder: (_, hoveredIdx, _) => buildBackground(hoveredIdx == i),
                ),
                Positioned(
                  left: m.px(9),
                  top: m.px(1.5),
                  // the user's picture (Change icon..., 08 G19) or the game's; opacity applied directly without saveLayer
                  child: GameIcon(
                    _iconOf(r),
                    opacity: dim ? 0.5 : 1.0,
                    placeholder: true,
                  ),
                ),
                Positioned(
                  left: m.px(30),
                  right: m.px(10),
                  top: m.px(1),
                  // The name keeps its width (cut only when nothing else fits); the version is cut with "...".
                  // 08 G0a: the note stands on the name's baseline (a smaller face set by its top sat higher)
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      SizedBox(
                        width: clampedNameW,
                        child: Label(r.title, style: t.list, color: dim ? c.textMuted : c.text, ellipsis: clampedNameW < nameW),
                      ),
                      if (showVersion) ...<Widget>[
                        SizedBox(width: m.px(6)),
                        Expanded(
                          child: PText(
                            r.version,
                            key: ValueKey<String>('game-version:${r.title}'),
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: t.listSecondary.copyWith(color: dim && !strong ? c.textDisabled : c.textMuted),
                          ),
                        ),
                      ] else if (r.update != null)
                        const Spacer(),
                      if (r.update != null) ...<Widget>[
                        SizedBox(width: updateGap),
                        HoverTip(
                          message: () => 'Update to ${r.update}',
                          child: Interactive(
                            key: ValueKey<String>('game-update:${r.title}'),
                            cursor: r.entry != null ? SystemMouseCursors.click : MouseCursor.defer,
                            onTap: r.entry == null
                                ? null
                                : () {
                                    _lastTap = '';
                                    _lastDown = null;
                                    _install(r, existing: r.entry);
                                  },
                            builder: (_, s) {
                              final hot = r.entry != null && s != Pointer.rest;
                              final col = r.entry != null ? c.link : c.textMuted;
                              return PText(
                                'Update',
                                style: updateStyle.copyWith(
                                  color: col,
                                  decoration: hot ? TextDecoration.underline : TextDecoration.none,
                                  decorationColor: col,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );

          final interactive = Listener(
            key: r.incompatible ? null : ValueKey<String>('game-item:${r.id}'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _rowDown(r, e),
            child: MouseRegion(
              onEnter: (_) => _hoverRow.value = i,
              onExit: (_) {
                if (_hoverRow.value == i) {
                  _hoverRow.value = null;
                }
              },
              child: body,
            ),
          );
          if (r.incompatible) {
            return HoverTip(key: ValueKey<String>('game-item:${r.id}'), message: () => r.incompatReason, child: interactive);
          }
          return interactive;
        }

        return ColoredBox(
          color: c.frame,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TitleBar(title: 'Games', onClose: widget.onClose),
              Expanded(
                child: ColoredBox(
                  key: const ValueKey<String>('games-list'),
                  color: c.list,
                  child: ScrollLane(
                    controller: _scrollCtl,
                    builder: (context, ctl) => LayoutBuilder(
                      builder: (context, box) {
                        // the row's own insets (30 left, 10 right), each rounded as the row rounds them: at some
                        // text steps px(40) is a pixel less than px(30) + px(10) and the row would be a pixel too wide (13 S100n)
                        final availTextW = (box.maxWidth - m.px(30) - m.px(10)).clamp(0.0, double.infinity);
                        return RepaintBoundary(
                          child: ListView.builder(
                            controller: ctl,
                            physics: const ClampingScrollPhysics(),
                            padding: EdgeInsets.only(top: m.px(4), bottom: m.px(8)),
                            scrollCacheExtent: ScrollCacheExtent.pixels(rowH * 6),
                            itemCount: items.length,
                            itemBuilder: (context, idx) {
                              final item = items[idx];
                              if (item is String) {
                                return heading(item, toggle: item == 'AVAILABLE OPEN-SOURCE CLIENTS');
                              }
                              if (item is double) {
                                return SizedBox(height: item);
                              }
                              if (item is _GamesEmptyNote) {
                                return Padding(
                                  padding: EdgeInsets.fromLTRB(m.px(9), m.px(2), m.px(9), m.px(2)),
                                  child: PText(
                                    _emptyGamesHint,
                                    key: const ValueKey<String>('games:empty-note'),
                                    style: t.body.copyWith(color: c.textMuted),
                                  ),
                                );
                              }
                              return row(item as GameRow, idx, availTextW);
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              if (_note.isNotEmpty)
                Container(
                  color: c.frame,
                  padding: EdgeInsets.fromLTRB(m.px(10), m.px(5), m.px(10), 0),
                  alignment: Alignment.centerLeft,
                  child: Label(
                    _note,
                    key: const ValueKey<String>('games:note'),
                    style: t.secondary,
                    color: c.textMuted,
                    ellipsis: true,
                  ),
                ),
              Container(
                height: m.px(34),
                color: c.frame,
                padding: EdgeInsets.only(left: m.px(8), right: m.px(8), top: m.px(7)),
                alignment: Alignment.topLeft,
                child: SkinButton(
                  key: const ValueKey<String>('games:add'),
                  label: 'Add a game...',
                  icon: RehlswIcon.add,
                  onTap: _openAdd,
                ),
              ),
            ],
          ),
        );
      },
    ));
  }
}

/// Add a game (08 G50): the one way in, in its own window in the middle of the screen (in the calling window in tests).
/// [file]: a dropped program or game file; [preset]: a known game chosen before (Settings, Add to my games...).
void openAddGame(
  BuildContext context,
  AppLibrary lib, {
  Future<String?> Function(String title)? pickExe,
  required String Function(String key) iconOf,
  void Function(String? id)? onAdded,
  void Function(String note)? say,
  String file = '',
  GameDef? preset,
}) {
  final flow = addGameFlowOf(lib)..preset = preset;
  // 13 S56a: when Add a game closes (Esc too), the keyboard focus is back where it was before it opened
  final back = FocusManager.instance.primaryFocus;
  void focusBack() {
    if (back != null && back.context != null && back.canRequestFocus) {
      back.requestFocus();
    }
  }

  unawaited(
    showAddGameWindow(
      context,
      flow,
      file: file,
      onAdded: onAdded,
      pickFile: pickExe,
      onFind: () async {
        if (lib.finding) {
          return;
        }
        // 08 G12a: the window closes at once; its note says it looks
        say?.call('Looking for installed games ...');
        final n = await lib.findInstalledAsync();
        onAdded?.call(null);
        // 08 G0g: never closed without a word
        say?.call(n > 0 ? '${counted(n, 'installed game')} found.' : 'No new installed games found.');
      },
    ).whenComplete(focusBack),
  );
}

class _GamesEmptyNote {
  const _GamesEmptyNote();
}
