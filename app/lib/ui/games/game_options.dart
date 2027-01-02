import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/cod2x_installer.dart';
import '../../core/cod4x_installer.dart';
import '../../core/desktop.dart';
import '../../core/game_icon_import.dart';
import '../../core/games.dart';
import '../../core/library.dart';
import '../../core/perf_probe.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart' show Px, PxCanvas, S3;
import '../servers/bottom_parts.dart' show ChoiceBox;
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import '../window/dialog_window.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import '../window/window_timing.dart';
import 'cod2x_dialogs.dart' show runCod2xInstallUi, runCod2xUninstallUi;
import 'cod4x_dialogs.dart' show runCod4xInstallUi, runCod4xUninstallUi;

/// Check runs: the window drawn into its own picture (with the shadow margins of a window, 40 28 40 56).
final GlobalKey optionsShotKey = GlobalKey();
bool optionsShot = false;

/// Game Options (08 G23, G23a; design window-extra-game-options, -mod, -base): the old Options window in the reHLSW look,
/// 540 wide, centred, its content scrolling in a lane when taller than the window. Every text and every change goes
/// through the core's [GameOptions] and [OptionsDraft]; OK writes the draft, Cancel leaves the entry as it was.
void showGameOptions(
  BuildContext context,
  AppLibrary lib,
  LibraryEntry entry, {
  required GameIconOf iconOf,
  Future<String?> Function(String title)? pickFile,
  Future<String?> Function(String title)? pickImage,
  String? iconDir,
  Map<String, String>? settings,
  VoidCallback? onSettingsChanged,
  VoidCallback? onSaved,
  VoidCallback? onClosed,
}) {
  final overlay = Overlay.of(context);
  final hosted = DialogHost.of(context);
  final done = onClosed;
  late OverlayEntry e;
  var open = true;
  void close() {
    if (open) {
      open = false;
      e.remove();
      e.dispose();
      done?.call();
    }
  }

  e = OverlayEntry(
    // 13 S28a, S28b: the theme of the opener as it is now; the keyboard is the window's, Escape is Cancel
    builder: (_) => OpenerTheme(
      from: context,
      child: ThemedModal(
        onEscape: close,
        // 13 S56e: Enter is OK while no control has the focus
        defaults: true,
        builder: (ctx, theme, metrics) => Stack(
          children: <Widget>[
            if (!hosted) Positioned.fill(child: ModalScrim(onTap: () {})),
            if (hosted) _OptionsWindowSize(lib: lib, entry: entry),
            LayoutBuilder(
              builder: (context, box) => Center(
                child: RepaintBoundary(
                  // the shot key only in shot runs: two Game Options at once share no parts (13 S52d)
                  key: optionsShot ? optionsShotKey : null,
                  child: Padding(
                    padding: optionsShot && !hosted ? const EdgeInsets.fromLTRB(40, 28, 40, 56) : EdgeInsets.zero,
                    child: Container(
                      key: const ValueKey<String>('game-options'),
                      width: hosted ? box.maxWidth : metrics.px(540),
                      height: hosted ? box.maxHeight : null,
                      constraints: hosted ? null : BoxConstraints(maxHeight: math.max(metrics.px(300), box.maxHeight - metrics.px(60))),
                      decoration: hosted
                          ? BoxDecoration(color: theme.content)
                          : oldLook(ctx) != null
                          // the Original look draws its own frame (08 G23b)
                          ? BoxDecoration(boxShadow: dialogShadows(theme))
                          : BoxDecoration(
                              borderRadius: BorderRadius.circular(metrics.px(8)),
                              border: Border.all(color: theme.edge),
                              boxShadow: dialogShadows(theme),
                            ),
                      clipBehavior: Clip.antiAlias,
                      child: GameOptionsBody(
                        lib: lib,
                        entry: entry,
                        iconOf: iconOf,
                        pickFile: pickFile,
                        pickImage: pickImage,
                        iconDir: iconDir,
                        settings: settings,
                        onSettingsChanged: onSettingsChanged,
                        onClose: close,
                        onSaved: onSaved,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  overlay.insert(e);
  PerfProbe.note('options inserted');
  WidgetsBinding.instance.addPostFrameCallback((_) => PerfProbe.note('options first frame'));
}

/// 13 S28b: Game Options in its own window: when the skin or the text step changes while it is open, the window takes
/// the size of the look as it is now (the Original look has its own height). Draws nothing.
class _OptionsWindowSize extends StatefulWidget {
  const _OptionsWindowSize({required this.lib, required this.entry});

  final AppLibrary lib;
  final LibraryEntry entry;

  @override
  State<_OptionsWindowSize> createState() => _OptionsWindowSizeState();
}

class _OptionsWindowSizeState extends State<_OptionsWindowSize> {
  Size? _had;

  @override
  Widget build(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final look = oldLook(context);
    final design = look == null ? gameOptionsWindowSize(widget.lib, widget.entry) : Size(540, oldOptionsHeight(look, widget.lib, widget.entry));
    final want = Size(m.px(design.width), m.px(design.height));
    final had = _had;
    _had = want;
    if (had != null && had != want) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(NativeWindow.of(context).setSize(want, centre: true));
        }
      });
    }
    return const SizedBox.shrink();
  }
}

const double _modernLaunchFieldHeight = 56.0;
const double _oldLaunchFieldHeight = 52.0;

bool _showCod2xOptionsRow(String gameKey, String exePath) =>
    Platform.isWindows && gameKey == 'callofduty2' && exePath.trim().isNotEmpty;

bool _showCod4xOptionsRow(String gameKey, String exePath) =>
    Platform.isWindows && gameKey == 'callofduty4' && exePath.trim().isNotEmpty;

/// Design size of the Game Options window for [entry]: fits all active sections without scrolling on desktop monitors
/// (the native window clamps to the monitor work area if a screen is shorter).
Size gameOptionsWindowSize(AppLibrary lib, LibraryEntry entry) {
  final o = GameOptions(lib.catalog, lib.fs, entry, versions: lib.versions);
  final d = OptionsDraft(o, lib.lib);
  final gold = const <String>{'halflife_won', 'halflife_steam'}.contains(o.preset?.key);
  final cod2x = _showCod2xOptionsRow(o.preset?.key ?? '', d.exe);
  final cod4x = _showCod4xOptionsRow(o.preset?.key ?? '', d.exe);
  final params = o.params(JoinTemplates(lib.catalog));
  var h = 646.0;
  if (d.hasMods) {
    final text = modNames(lib, d.mods).join(', ');
    final lines = math.min(3, math.max(1, (text.length / 72).ceil()));
    h += 38.0 + lines * 16.0;
  }
  if (gold) {
    h += 32.0;
  }
  if (cod2x || cod4x) {
    h += 36.0;
  }
  if (isLauncherGame(o.preset) && !isLauncherOnlyGame(o.preset)) {
    h += 32.0;
  }
  if (params.isNotEmpty) {
    final rows = (params.length + 1) ~/ 2;
    h += 54.0 + rows * 20.0;
  }
  if (entry.path.isNotEmpty) {
    h += 19.0;
  }
  if (entry.sizeBytes > 0) {
    h += 19.0;
  }
  return Size(540, h);
}

/// Game Options in its own window in the middle of the screen (the program); in the calling window in tests and check
/// runs. 13 S52i: never modal; one window per library entry (the open one comes to the front), several entries at once.
void openGameOptions(
  BuildContext context,
  AppLibrary lib,
  LibraryEntry entry, {
  required GameIconOf iconOf,
  Future<String?> Function(String title)? pickFile,
  Future<String?> Function(String title)? pickImage,
  String? iconDir,
  Map<String, String>? settings,
  VoidCallback? onSettingsChanged,
  VoidCallback? onSaved,
}) {
  // 13 S52d: the time from the click, its size worked out first
  WindowTiming.asked();
  unawaited(
    runInDialogWindow(
    context,
    title: optionsTitle(lib, entry),
    optionsOf: entry.id,
    size: oldLook(context) == null ? gameOptionsWindowSize(lib, entry) : Size(540, oldOptionsHeight(oldLook(context)!, lib, entry)),
    run: (host) {
      final done = Completer<void>();
      showGameOptions(
        host,
        lib,
        entry,
        iconOf: iconOf,
        pickFile: pickFile,
        pickImage: pickImage,
        iconDir: iconDir,
        settings: settings,
        onSettingsChanged: onSettingsChanged,
        onSaved: onSaved,
        onClosed: done.complete,
      );
      return done.future;
    },
  ),
  );
}

/// Opens `usergames` of [dataDir] (made if missing) in the file manager; returns the folder (08 G23).
String openUserGamesFolder(String dataDir, {DesktopPlatform? desktop}) {
  final dir = '$dataDir${Platform.pathSeparator}usergames';
  try {
    Directory(dir).createSync(recursive: true);
  } on FileSystemException {
    // the file manager says it is missing
  }
  (desktop ?? DesktopPlatform.current).openFolder(dir);
  return dir;
}

class GameOptionsBody extends StatefulWidget {
  const GameOptionsBody({
    super.key,
    required this.lib,
    required this.entry,
    required this.onClose,
    required this.iconOf,
    this.pickFile,
    this.onSaved,
    this.pickImage,
    this.iconDir,
    this.settings,
    this.onSettingsChanged,
  });

  /// The picture file dialog of Change icon...
  final Future<String?> Function(String title)? pickImage;

  /// Where Change icon... keeps its copies (default: icons in the data folder).
  final String? iconDir;

  /// Settings ini map for launcher games (`join.mode.<key>`).
  final Map<String, String>? settings;

  /// Persists changes written to [settings].
  final VoidCallback? onSettingsChanged;

  final AppLibrary lib;
  final GameIconOf iconOf;
  final LibraryEntry entry;
  final VoidCallback onClose;
  final VoidCallback? onSaved;
  final Future<String?> Function(String title)? pickFile;

  /// Add a version... (08 G23): opens `usergames` of the data folder; set at start. Null (tests): no button.
  static void Function()? openUserGames;

  @override
  State<GameOptionsBody> createState() => _GameOptionsBodyState();
}

class _GameOptionsBodyState extends State<GameOptionsBody> {
  late final GameOptions _o = GameOptions(widget.lib.catalog, widget.lib.fs, widget.entry, versions: widget.lib.versions);
  late final OptionsDraft _d = OptionsDraft(_o, widget.lib.lib, settings: widget.settings);
  late final TextEditingController _exe = TextEditingController(text: _d.exe);
  late final TextEditingController _config = TextEditingController(text: _d.config);
  late final TextEditingController _options = TextEditingController(text: _d.launchOptions);
  late final TextEditingController _id = TextEditingController(text: _d.launchId);
  late final TextEditingController _version = TextEditingController(text: _d.customVersion);
  late final JoinTemplates _templates = JoinTemplates(widget.lib.catalog);
  TemplateParam? _hoverParam;
  bool _cod2xBusy = false;
  String? _cod2xCacheKey;
  Cod2xReceipt? _cod2xReceipt;
  Cod2xTargetCheck? _cod2xCheck;
  bool _cod4xBusy = false;
  String? _cod4xCacheKey;
  Cod4xReceipt? _cod4xReceipt;
  Cod4xTargetCheck? _cod4xCheck;

  LibraryEntry _codOverlayTargetEntry() {
    final exe = _d.exe.trim();
    return LibraryEntry(id: widget.entry.id)
      ..gameKey = _d.preset?.key ?? widget.entry.gameKey
      ..exePath = exe
      ..path = pdir(exe)
      ..launchOptions = _options.text;
  }

  void _syncCod2xCache({bool force = false}) {
    final presetKey = _d.preset?.key ?? '';
    final exe = _d.exe.trim();
    final show = _showCod2xOptionsRow(presetKey, exe);
    final key = show ? '$presetKey|$exe' : '';
    if (!force && key == _cod2xCacheKey) return;
    _cod2xCacheKey = key;
    if (!show) {
      _cod2xReceipt = null;
      _cod2xCheck = null;
      return;
    }
    final target = _codOverlayTargetEntry();
    final inst = Cod2xInstaller(library: widget.lib);
    inst.recoverIfNeeded(target);
    final receipt = inst.receiptFor(target);
    _cod2xReceipt = receipt != null && receipt.isInstalled ? receipt : null;
    _cod2xCheck = _cod2xReceipt == null ? inst.inspectEntry(target) : null;
  }

  Future<void> _runCod2xInstall() async {
    if (_cod2xBusy) return;
    final target = _codOverlayTargetEntry();
    setState(() => _cod2xBusy = true);
    try {
      await runCod2xInstallUi(context, widget.lib, target);
    } finally {
      if (mounted) {
        setState(() {
          _cod2xBusy = false;
          _syncCod2xCache(force: true);
        });
      }
    }
  }

  Future<void> _runCod2xUninstall() async {
    if (_cod2xBusy) return;
    final target = _codOverlayTargetEntry();
    setState(() => _cod2xBusy = true);
    try {
      await runCod2xUninstallUi(context, widget.lib, target);
    } finally {
      if (mounted) {
        setState(() {
          _cod2xBusy = false;
          _syncCod2xCache(force: true);
        });
      }
    }
  }

  void _syncCod4xCache({bool force = false}) {
    final presetKey = _d.preset?.key ?? '';
    final exe = _d.exe.trim();
    final show = _showCod4xOptionsRow(presetKey, exe);
    final key = show ? '$presetKey|$exe' : '';
    if (!force && key == _cod4xCacheKey) return;
    _cod4xCacheKey = key;
    if (!show) {
      _cod4xReceipt = null;
      _cod4xCheck = null;
      return;
    }
    final target = _codOverlayTargetEntry();
    final inst = Cod4xInstaller(library: widget.lib);
    inst.recoverIfNeeded(target);
    final receipt = inst.receiptFor(target);
    _cod4xReceipt = receipt != null && receipt.isInstalled ? receipt : null;
    _cod4xCheck = _cod4xReceipt == null ? inst.inspectEntry(target) : null;
  }

  Future<void> _runCod4xInstall() async {
    if (_cod4xBusy) return;
    final target = _codOverlayTargetEntry();
    setState(() => _cod4xBusy = true);
    try {
      await runCod4xInstallUi(context, widget.lib, target);
    } finally {
      if (mounted) {
        setState(() {
          _cod4xBusy = false;
          _syncCod4xCache(force: true);
        });
      }
    }
  }

  Future<void> _runCod4xUninstall() async {
    if (_cod4xBusy) return;
    final target = _codOverlayTargetEntry();
    setState(() => _cod4xBusy = true);
    try {
      await runCod4xUninstallUi(context, widget.lib, target);
    } finally {
      if (mounted) {
        setState(() {
          _cod4xBusy = false;
          _syncCod4xCache(force: true);
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    widget.lib.changed.addListener(_libraryChanged);
    _syncCod2xCache(force: true);
    _syncCod4xCache(force: true);
  }

  /// 13 S52i: the entry was removed while its window is open (another window removed it): closed without saving. S52k:
  /// else its title (a rename, Show version in name) is drawn again; S52l: every value the user left alone in this
  /// window takes the entry's new value, a changed one keeps what the user set.
  void _libraryChanged() {
    final id = widget.entry.id;
    if (!mounted) {
      return;
    }
    if (!widget.lib.lib.entries.any((x) => x.id == id)) {
      widget.onClose();
      return;
    }
    _d
      ..exe = _exe.text
      ..config = _config.text
      ..launchOptions = _options.text
      ..launchId = _id.text
      ..customVersion = _version.text
      ..refresh();
    void follow(TextEditingController c, String v) {
      // only a field the user left alone changes: the caret of a typed one stays
      if (c.text != v) {
        c.text = v;
      }
    }

    setState(() {
      follow(_exe, _d.exe);
      follow(_config, _d.config);
      follow(_options, _d.launchOptions);
      follow(_id, _d.launchId);
      follow(_version, _d.customVersion);
    });
  }

  /// A file dialog of this window: it belongs to this window (13 S52i), which takes no input until it closes.
  Future<String?> _pick(Future<String?> Function(String title) pick, String title) async {
    final owner = await NativeWindow.of(context).handle();
    return withPickOwner(owner, () => pick(title));
  }

  @override
  void dispose() {
    widget.lib.changed.removeListener(_libraryChanged);
    _exe.dispose();
    _config.dispose();
    _options.dispose();
    _id.dispose();
    _version.dispose();
    super.dispose();
  }

  void _ok() {
    final pending = _icon;
    if (pending != null) {
      // the new picture is written only now (Cancel keeps the old one)
      final dir = widget.iconDir ?? '${widget.lib.lib.folder}${Platform.pathSeparator}icons';
      final (path, note) = saveIcon(
        pending,
        dir,
        widget.entry.id,
        write: (p, b) {
          Directory(dir).createSync(recursive: true);
          File(p).writeAsBytesSync(b, flush: true);
        },
      );
      if (path == null) {
        setState(() => _iconNote = note);
        return;
      }
      GameIcon.forget(userIconName(path));
      _d.iconFile = path;
    }
    _d
      ..exe = _exe.text
      ..config = _config.text
      ..launchOptions = _options.text
      ..launchId = _id.text
      ..customVersion = _version.text
      ..apply();
    if (_d.launcherGame && widget.settings != null) {
      widget.onSettingsChanged?.call();
    }
    widget.lib.detectVersions();
    // 08 G6c: every open window draws the saved entry, whichever window opened these options
    widget.lib.touched();
    widget.onSaved?.call();
    widget.onClose();
  }

  /// The dim example over the launch options: the join part of the planned start with the window's values (07 J1h).
  String get _example {
    _d
      ..exe = _exe.text
      ..config = _config.text
      ..launchOptions = _options.text
      ..launchId = _id.text;
    return _d.example(_templates);
  }

  static String _paramTooltip(TemplateParam p) {
    final flag = p.values.join(' ');
    return p.desc.isNotEmpty ? '${p.desc} ($flag)' : flag;
  }

  static String _paramHoverLine(TemplateParam p) {
    final flag = p.values.join(' ');
    return p.desc.isNotEmpty ? '$flag: ${p.desc}' : flag;
  }

  Widget _presetBox(double width) {
    final choices = <String>['', ...presetGames(widget.lib.catalog).map((d) => d.key)];
    if (_d.gameKey.isNotEmpty && !choices.contains(_d.gameKey) && _d.preset != null) {
      choices.insert(1, _d.gameKey);
    }
    String labelFor(String k) => k.isEmpty ? '(not assigned)' : (widget.lib.catalog.byKey(k)?.name ?? k);
    return ChoiceBox(
      key: const ValueKey<String>('options:preset'),
      value: choices.contains(_d.gameKey) ? _d.gameKey : '',
      choices: choices,
      width: width,
      iconOf: (k) => k.isEmpty ? '' : widget.iconOf(k),
      gameIcon: _d.preset == null ? null : widget.iconOf(_d.preset!.key),
      labelOf: labelFor,
      shownOf: labelFor,
      onChanged: (k) => setState(() {
        _d.gameKey = k;
        _hoverParam = null;
      }),
    );
  }

  String _iconNote = '';

  /// The picture of Change icon... until OK.
  IconPngs? _icon;

  /// Change icon...: a picture checked, decoded once and scaled to 32 and 16 px (08 G19); kept on OK.
  Future<void> _changeIcon() async {
    final pick = widget.pickImage;
    final src = pick == null ? null : await _pick(pick, 'Choose a picture for this game');
    if (src == null || !mounted) {
      return;
    }
    final (p, note) = await importIcon(src);
    if (!mounted) {
      return;
    }
    setState(() {
      _iconNote = note;
      if (p != null) {
        _icon = p;
      }
    });
  }

  Widget _iconPicture(LibraryEntry e) {
    final p = _icon;
    if (p != null) {
      return Image.memory(
        p.px32,
        key: const ValueKey<String>('options:icon-file'),
        width: 32,
        height: 32,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        isAntiAlias: true,
      );
    }
    final own = userIconName(_d.iconFile);
    if (own.isNotEmpty) {
      return KeyedSubtree(key: const ValueKey<String>('options:icon-file'), child: GameIcon(own, size: 32));
    }
    if (_d.iconFile.isNotEmpty) {
      // an IconFile of another kind (an older library): fitted into the 32 px place
      return Image.file(
        File(_d.iconFile),
        key: const ValueKey<String>('options:icon-file'),
        width: 32,
        height: 32,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => GameIcon(widget.iconOf(_d.gameKey, iconModOf(widget.lib.lib, e), e.id), size: 32),
      );
    }
    return GameIcon(widget.iconOf(_d.gameKey, iconModOf(widget.lib.lib, e), e.id), size: 32);
  }

  Future<void> _browse(TextEditingController c, String title) async {
    final pick = widget.pickFile;
    final p = pick == null ? null : await _pick(pick, title);
    if (p != null && mounted) {
      setState(() {
        c.text = p;
        if (identical(c, _exe)) {
          _d.exe = p;
          _hoverParam = null;
        } else if (identical(c, _config)) {
          _d.config = p;
        }
      });
    }
  }

  void _choose(BuildContext context, RenderBox b, List<(String, String)> items, String current, ValueChanged<String> set) {
    final anchorRect = b.localToGlobal(Offset.zero) & b.size;
    showMenuAt(
      context,
      b.localToGlobal(Offset(0, b.size.height + 2)),
      <MenuEntry>[
        for (final (v, label) in items) MenuEntry(label, checked: v == current, onTap: () => setState(() => set(v))),
      ],
      minWidth: 220,
      anchorRect: anchorRect,
      openerToken: context,
    );
  }

  @override
  Widget build(BuildContext context) {
    // the Original looks: the old window (08 G23b)
    final old = oldLook(context);
    if (old != null) {
      return _oldBody(context, old);
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final e = widget.entry;
    // the Half-Life engine only: every A2S game has the family goldsrc (Arma 3 would show a Half-Life version)
    final gold = const <String>{'halflife_won', 'halflife_steam'}.contains(_d.preset?.key);
    _syncCod2xCache();
    final showCod2x = _showCod2xOptionsRow(_d.preset?.key ?? '', _d.exe);
    final cod2xReceipt = _cod2xReceipt;
    final cod2xCheck = _cod2xCheck;
    _syncCod4xCache();
    final showCod4x = _showCod4xOptionsRow(_d.preset?.key ?? '', _d.exe);
    final cod4xReceipt = _cod4xReceipt;
    final cod4xCheck = _cod4xCheck;
    final params = _d.params(_templates);
    final mods = _d.hasMods ? _d.mods : const <LibraryEntry>[];
    Widget heading(String s) => Padding(
      padding: EdgeInsets.only(top: m.px(18), bottom: m.px(8)),
      child: Label(s, style: t.bodyBold, color: c.textSecondary),
    );
    Widget dim(String s, {bool wrap = false}) => s.isEmpty
        ? const SizedBox()
        : Padding(
            padding: EdgeInsets.only(top: m.px(4)),
            child: wrap
                ? PText(
                    s,
                    style: t.secondary.copyWith(color: c.textMuted),
                    softWrap: true,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  )
                : Label(s, style: t.secondary, color: c.textMuted),
          );
    Widget labelled(String label, Widget control, {Widget? after}) => Padding(
      padding: EdgeInsets.only(top: m.px(9)),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: m.px(130),
            child: Label(label, style: t.body, color: c.textSecondary),
          ),
          SizedBox(width: m.px(220), child: control),
          if (after != null) ...<Widget>[SizedBox(width: m.px(10)), Flexible(child: after)],
        ],
      ),
    );
    Widget combo(String key, String value, List<(String, String)> items, String current, ValueChanged<String> set) => Builder(
      builder: (cx) => ComboBox(
        value,
        key: ValueKey<String>('options:$key'),
        width: 220,
        onTap: () {
          final b = cx.findRenderObject() as RenderBox?;
          if (b != null) {
            _choose(cx, b, items, current, set);
          }
        },
      ),
    );
    String nameOf(String launcher) => GameOptions.launchers.where((x) => x.$1 == launcher).map((x) => x.$2).firstOrNull ?? launcher;
    final versions = _d.versionItems();
    final half = (params.length + 1) ~/ 2;
    Widget param(TemplateParam p) => Padding(
      padding: EdgeInsets.only(bottom: m.px(4)),
      child: HoverTip(
        message: () => _paramTooltip(p),
        child: CheckLabel(
          p.name,
          key: ValueKey<String>('options:param:${p.name}'),
          checked: GameOptions.paramOn(p, _options.text),
          onChanged: (v) => setState(() {
            final next = GameOptions.setParam(p, _options.text, v, all: params);
            _options.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
          }),
        ),
      ),
    );
    final configNote = _d.configNote;
    return ColoredBox(
      color: c.content,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TitleBar(title: optionsTitle(widget.lib, e), onClose: widget.onClose),
          Flexible(
            child: ScrollLane(
              builder: (context, ctl) => SingleChildScrollView(
                controller: ctl,
                padding: EdgeInsets.fromLTRB(m.px(20), m.px(10), m.px(20), m.px(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    labelled('Game preset:', _presetBox(220)),
                    dim(_d.presetNote),
                    heading('GAME EXECUTABLE'),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: SkinField(
                            key: const ValueKey<String>('options:exe'),
                            controller: _exe,
                            maxLength: 400,
                            onChanged: (v) => setState(() {
                              _d.exe = v;
                              _hoverParam = null;
                            }),
                          ),
                        ),
                        SizedBox(width: m.px(10)),
                        SkinButton(
                          key: const ValueKey<String>('options:browse-exe'),
                          label: 'Browse...',
                          minWidth: 80,
                          onTap: widget.pickFile == null ? null : () => unawaited(_browse(_exe, 'Choose the game program')),
                        ),
                      ],
                    ),
                    dim(_d.exeHint(nameOf(_d.launcher))),
                    labelled(
                      'Config program:',
                      SkinField(
                        key: const ValueKey<String>('options:config'),
                        controller: _config,
                        maxLength: 400,
                        onChanged: (v) => setState(() => _d.config = v),
                      ),
                      after: SkinButton(
                        label: 'Browse...',
                        minWidth: 80,
                        onTap: widget.pickFile == null ? null : () => unawaited(_browse(_config, 'Choose the config program')),
                      ),
                    ),
                    dim(configNote.isNotEmpty ? configNote : 'Optional: the setup program of the game.'),
                    if (_d.hasMods) ...<Widget>[
                      SizedBox(height: m.px(6)),
                      CheckLabel(
                        'Change executable for all mods (${mods.length})',
                        key: const ValueKey<String>('options:all-mods'),
                        checked: _d.allMods,
                        onChanged: (v) => setState(() => _d.allMods = v),
                      ),
                      dim(modNames(widget.lib, mods).join(', '), wrap: true),
                    ],
                    SizedBox(height: m.px(8)),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: CheckLabel(
                            'Show version in name',
                            key: const ValueKey<String>('options:show-version'),
                            checked: _d.showVersion,
                            onChanged: (v) => setState(() => _d.showVersion = v),
                          ),
                        ),
                        if (_d.isMod || _d.hasMods)
                          Expanded(
                            child: CheckLabel(
                              _d.listText,
                              key: const ValueKey<String>('options:listed'),
                              checked: _d.listed,
                              onChanged: (v) => setState(() => _d.listed = v),
                            ),
                          ),
                      ],
                    ),
                    // 08 G23f: the name shown in the lists only, never the Half-Life version of a join
                    labelled(
                      'Shown version:',
                      SkinField(
                        key: const ValueKey<String>('options:shown-version'),
                        controller: _version,
                        maxLength: maxShownVersion,
                        onChanged: (v) => setState(() => _d.customVersion = v),
                      ),
                    ),
                    dim('Empty: automatic'),
                    labelled(
                      'Start game with:',
                      combo('start', nameOf(_d.launcher), GameOptions.launchers, _d.launcher, (v) => _d.launcher = v),
                    ),
                    labelled(
                      'Join servers with:',
                      combo('join', nameOf(_d.joinLauncher), GameOptions.launchers, _d.joinLauncher, (v) => _d.joinLauncher = v),
                    ),
                    if (_d.launcherGame)
                      (() {
                        final modes = joinModesFor(_d.gameKey);
                        final names = joinModeNamesFor(_d.gameKey);
                        final currentMode = modes.contains(_d.joinMode) ? _d.joinMode : '';
                        return labelled(
                          'When joining a server:',
                          combo(
                            'join-mode',
                            names[modes.indexOf(currentMode).clamp(0, names.length - 1)],
                            [for (var i = 0; i < modes.length; i++) (modes[i], names[i])],
                            currentMode,
                            (v) => _d.joinMode = v,
                          ),
                        );
                      })(),
                    labelled('Steam app ID:', SkinField(key: const ValueKey<String>('options:id'), controller: _id, maxLength: 60, onChanged: (_) => setState(() {}))),
                    if (gold)
                      labelled(
                        'Half-Life version:',
                        combo(
                          'version',
                          versions[_d.versionIndex],
                          [for (var i = 0; i < versions.length; i++) ('$i', versions[i])],
                          '${_d.versionIndex}',
                          (v) => _d.pickVersion(int.parse(v)),
                        ),
                        after: GameOptionsBody.openUserGames == null
                            ? null
                            : SkinButton(
                                key: const ValueKey<String>('options:add-version'),
                                label: 'Add a version...',
                                kind: ButtonKind.subtle,
                                onTap: GameOptionsBody.openUserGames,
                              ),
                      ),
                    if (showCod2x)
                      labelled(
                        'CoD2x client:',
                        cod2xReceipt != null
                            ? SkinButton(
                                key: const ValueKey<String>('options:cod2x-remove'),
                                label: 'Remove CoD2x...',
                                onTap: _cod2xBusy ? null : () => unawaited(_runCod2xUninstall()),
                              )
                            : (cod2xCheck != null && cod2xCheck.canInstall
                                ? SkinButton(
                                    key: const ValueKey<String>('options:cod2x-install'),
                                    label: 'Install CoD2x...',
                                    onTap: _cod2xBusy ? null : () => unawaited(_runCod2xInstall()),
                                  )
                                : Label(
                                    cod2xCheck?.status == Cod2xTargetStatus.alreadyInstalled
                                        ? 'Installed'
                                        : (cod2xCheck?.exeKind == Cod2ExeKind.legacy
                                            ? 'Requires Patch 1.3'
                                            : 'Manual setup (GitHub)'),
                                    key: const ValueKey<String>('options:cod2x-status'),
                                    style: t.secondary,
                                    color: c.textMuted,
                                  )),
                      ),
                    if (showCod4x)
                      labelled(
                        'CoD4X client:',
                        cod4xReceipt != null
                            ? SkinButton(
                                key: const ValueKey<String>('options:cod4x-remove'),
                                label: 'Remove CoD4X...',
                                onTap: _cod4xBusy ? null : () => unawaited(_runCod4xUninstall()),
                              )
                            : (cod4xCheck != null && cod4xCheck.canInstall
                                ? SkinButton(
                                    key: const ValueKey<String>('options:cod4x-install'),
                                    label: 'Install CoD4X...',
                                    onTap: _cod4xBusy ? null : () => unawaited(_runCod4xInstall()),
                                  )
                                : Label(
                                    cod4xCheck?.status == Cod4xTargetStatus.alreadyInstalled
                                        ? 'Installed'
                                        : 'Manual setup (cod4x.ovh)',
                                    key: const ValueKey<String>('options:cod4x-status'),
                                    style: t.secondary,
                                    color: c.textMuted,
                                  )),
                      ),
                    if (params.isNotEmpty) ...<Widget>[
                      heading('GAME CONFIG (JOINING SERVERS)'),
                      Label('Parameters:', style: t.secondary, color: c.textMuted),
                      SizedBox(height: m.px(6)),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          SizedBox(width: m.px(8)),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[for (final p in params.take(half)) param(p)],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[for (final p in params.skip(half)) param(p)],
                            ),
                          ),
                        ],
                      ),
                    ],
                    heading('LAUNCH OPTIONS'),
                    Label(_example, style: t.secondary, color: c.textMuted),
                    SizedBox(height: m.px(6)),
                    SkinField(
                      key: const ValueKey<String>('options:launch'),
                      controller: _options,
                      maxLength: 1000,
                      rows: 3,
                      heightPx: m.px(_modernLaunchFieldHeight),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (e.path.isNotEmpty) dim(_d.location()),
                    if (e.sizeBytes > 0) dim(_d.sizeLine(e.sizeBytes)),
                    heading('ICON'),
                    Row(
                      children: <Widget>[
                        Container(
                          width: m.px(40),
                          height: m.px(40),
                          decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(m.px(4))),
                          alignment: Alignment.center,
                          child: _iconPicture(e),
                        ),
                        SizedBox(width: m.px(10)),
                        SkinButton(
                          key: const ValueKey<String>('options:icon-change'),
                          label: 'Change icon...',
                          minWidth: 100,
                          onTap: widget.pickImage == null ? null : () => unawaited(_changeIcon()),
                        ),
                        SizedBox(width: m.px(8)),
                        SkinButton(
                          key: const ValueKey<String>('options:icon-reset'),
                          label: 'Reset',
                          minWidth: 80,
                          onTap: _d.iconFile.isEmpty && _icon == null
                              ? null
                              : () => setState(() {
                                  _d.iconFile = '';
                                  _icon = null;
                                }),
                        ),
                        SizedBox(width: m.px(10)),
                        Flexible(
                          child: Label('.ico, .png, .bmp, .jpg, .gif', style: t.secondary, color: c.textMuted, ellipsis: true),
                        ),
                      ],
                    ),
                    if (_iconNote.isNotEmpty) dim(_iconNote),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(m.px(20), m.px(10), m.px(20), m.px(14)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                SkinButton(key: const ValueKey<String>('options:ok'), label: 'OK', kind: ButtonKind.primary, minWidth: 80, onTap: _ok),
                SizedBox(width: m.px(8)),
                SkinButton(key: const ValueKey<String>('options:cancel'), label: 'Cancel', minWidth: 80, onTap: widget.onClose),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The Original looks: the old Options window (08 G23b), a stack of rows with the old gaps (row 8, tight 4, group 16),
  /// as tall as its content; [oldOptionsHeight] is the same sum.
  Widget _oldBody(BuildContext context, String look) {
    final k = OldInk.of(context, look);
    final e = widget.entry;
    final gold = const <String>{'halflife_won', 'halflife_steam'}.contains(_d.preset?.key);
    _syncCod2xCache();
    final showCod2x = _showCod2xOptionsRow(_d.preset?.key ?? '', _d.exe);
    final cod2xReceipt = _cod2xReceipt;
    final cod2xCheck = _cod2xCheck;
    _syncCod4xCache();
    final showCod4x = _showCod4xOptionsRow(_d.preset?.key ?? '', _d.exe);
    final cod4xReceipt = _cod4xReceipt;
    final cod4xCheck = _cod4xCheck;
    final params = _d.params(_templates);
    final mods = _d.hasMods ? _d.mods : const <LibraryEntry>[];
    final pad = oldOptionsPad(look);
    Widget gap(double h) => SizedBox(height: h);
    // a line of old text in a box of its size: 16 high for size 13, 14 for size 11
    Widget line(String s, Color col, {double size = 11}) =>
        SizedBox(height: size >= 13 ? 16 : 14, child: OldText(s, look: look, color: col, size: size, width: 500));
    Widget heading(String s) => line(s, k.gold);
    // label column 130, the control, then a part 10 px after it; the label centred on the row
    Widget row(String label, Widget control, double h, {Widget? after, double width = 220}) => SizedBox(
      height: h,
      child: Row(
        children: <Widget>[
          SizedBox(width: 130, child: Center(heightFactor: 1, child: Align(alignment: Alignment.centerLeft, child: OldText(label, look: look, color: k.base, width: 128)))),
          SizedBox(width: width, child: Center(child: control)),
          if (after != null) ...<Widget>[const SizedBox(width: 10), Flexible(child: Align(alignment: Alignment.centerLeft, child: after))],
        ],
      ),
    );
    Widget combo(String key, String value, List<(String, String)> items, String current, ValueChanged<String> set, {double width = 220, String? icon}) => Builder(
      builder: (cx) => ComboBox(
        value,
        key: ValueKey<String>('options:$key'),
        width: width,
        gameIcon: icon,
        onTap: () {
          final b = cx.findRenderObject() as RenderBox?;
          if (b != null) {
            _choose(cx, b, items, current, set);
          }
        },
      ),
    );
    String nameOf(String launcher) => GameOptions.launchers.where((x) => x.$1 == launcher).map((x) => x.$2).firstOrNull ?? launcher;
    final versions = _d.versionItems();
    final half = (params.length + 1) ~/ 2;
    Widget param(TemplateParam p) => SizedBox(
      height: 20,
      child: Align(
        alignment: Alignment.topLeft,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hoverParam = p),
          onExit: (_) {
            if (_hoverParam == p) {
              setState(() => _hoverParam = null);
            }
          },
          child: HoverTip(
            message: () => _paramTooltip(p),
            child: CheckLabel(
              p.name,
              key: ValueKey<String>('options:param:${p.name}'),
              checked: GameOptions.paramOn(p, _options.text),
              onChanged: (v) => setState(() {
                final next = GameOptions.setParam(p, _options.text, v, all: params);
                _options.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
              }),
            ),
          ),
        ),
      ),
    );
    final configNote = _d.configNote;
    final exeHint = _d.exeHint(nameOf(_d.launcher));
    final exeBad = exeHint == GameOptions.missingFile || exeHint.startsWith('Not set');
    final modText = modNames(widget.lib, mods).join(', ');
    final checks = <Widget>[
      CheckLabel(
        'Show version in name',
        key: const ValueKey<String>('options:show-version'),
        checked: _d.showVersion,
        onChanged: (v) => setState(() => _d.showVersion = v),
      ),
      if (_d.isMod || _d.hasMods)
        CheckLabel(
          _d.listText,
          key: const ValueKey<String>('options:listed'),
          checked: _d.listed,
          onChanged: (v) => setState(() => _d.listed = v),
        ),
    ];
    final browseW = OldButton.widthOf(look, 'Browse...');
    final topPad = math.max(0.0, pad.top - RehlswTheme.metricsOf(context).heightTitleBar);
    final body = Padding(
      key: const ValueKey<String>('options:old-body'),
      padding: EdgeInsets.fromLTRB(20, topPad, 20, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          row('Game preset:', _presetBox(320), 22, width: 320),
          gap(4),
          line(_d.presetNote, k.dim),
          gap(16),
          heading('GAME EXECUTABLE'),
          gap(4),
          SizedBox(
            height: 24,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: SkinField(
                    key: const ValueKey<String>('options:exe'),
                    controller: _exe,
                    maxLength: 400,
                    heightPx: 22,
                    onChanged: (v) => setState(() {
                      _d.exe = v;
                      _hoverParam = null;
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                OldButton(
                  'Browse...',
                  key: const ValueKey<String>('options:browse-exe'),
                  look: look,
                  onTap: widget.pickFile == null ? null : () => unawaited(_browse(_exe, 'Choose the game program')),
                ),
              ],
            ),
          ),
          gap(4),
          line(exeHint, exeBad ? OldInk.error : k.dim),
          gap(8),
          row(
            'Config program:',
            SkinField(key: const ValueKey<String>('options:config'), controller: _config, maxLength: 400, heightPx: 22, onChanged: (v) => setState(() => _d.config = v)),
            24,
            after: SizedBox(
              width: math.max(browseW, 500 - 130 - 220 - 10),
              child: OldButton(
                'Browse...',
                look: look,
                minWidth: math.max(browseW, 500 - 130 - 220 - 10),
                onTap: widget.pickFile == null ? null : () => unawaited(_browse(_config, 'Choose the config program')),
              ),
            ),
          ),
          gap(4),
          line(configNote.isNotEmpty ? configNote : 'Optional: the setup program of the game.', k.dim),
          if (_d.hasMods) ...<Widget>[
            gap(4),
            SizedBox(
              height: 16,
              child: Align(
                alignment: Alignment.centerLeft,
                child: CheckLabel(
                  'Change executable for all mods (${mods.length})',
                  key: const ValueKey<String>('options:all-mods'),
                  checked: _d.allMods,
                  onChanged: (v) => setState(() => _d.allMods = v),
                ),
              ),
            ),
            gap(4),
            // the old line: the names cut at 80 characters
            line(modText.length > 80 ? '${modText.substring(0, 77)}...' : modText, k.dim),
          ],
          if (checks.isNotEmpty) ...<Widget>[
            gap(8),
            SizedBox(
              height: 16,
              child: Row(children: <Widget>[for (final w in checks) Expanded(child: Align(alignment: Alignment.centerLeft, child: w))]),
            ),
          ],
          gap(8),
          // 08 G23f: the name shown in the lists only, never the Half-Life version of a join
          row(
            'Shown version:',
            SkinField(
              key: const ValueKey<String>('options:shown-version'),
              controller: _version,
              maxLength: maxShownVersion,
              heightPx: 22,
              onChanged: (v) => setState(() => _d.customVersion = v),
            ),
            22,
            after: OldText('Empty: automatic', look: look, color: k.dim, size: 11),
          ),
          gap(8),
          row('Start game with:', combo('start', nameOf(_d.launcher), GameOptions.launchers, _d.launcher, (v) => _d.launcher = v), 22),
          gap(8),
          row('Join servers with:', combo('join', nameOf(_d.joinLauncher), GameOptions.launchers, _d.joinLauncher, (v) => _d.joinLauncher = v), 22),
          if (_d.launcherGame) ...<Widget>[
            gap(8),
            (() {
              final modes = joinModesFor(_d.gameKey);
              final names = joinModeNamesFor(_d.gameKey);
              final currentMode = modes.contains(_d.joinMode) ? _d.joinMode : '';
              return row(
                'When joining a server:',
                combo(
                  'join-mode',
                  names[modes.indexOf(currentMode).clamp(0, names.length - 1)],
                  [for (var i = 0; i < modes.length; i++) (modes[i], names[i])],
                  currentMode,
                  (v) => _d.joinMode = v,
                ),
                22,
              );
            })(),
          ],
          gap(8),
          row('Steam app ID:', SkinField(key: const ValueKey<String>('options:id'), controller: _id, maxLength: 60, heightPx: 22, onChanged: (_) => setState(() {})), 22),
          if (gold) ...<Widget>[
            gap(8),
            row(
              'Half-Life version:',
              combo(
                'version',
                versions[_d.versionIndex],
                [for (var i = 0; i < versions.length; i++) ('$i', versions[i])],
                '${_d.versionIndex}',
                (v) => _d.pickVersion(int.parse(v)),
              ),
              24,
              after: GameOptionsBody.openUserGames == null
                  ? null
                  : OldButton('Add a version...', key: const ValueKey<String>('options:add-version'), look: look, onTap: GameOptionsBody.openUserGames),
            ),
          ],
          if (showCod2x) ...<Widget>[
            gap(8),
            row(
              'CoD2x client:',
              cod2xReceipt != null
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: OldButton(
                        'Remove CoD2x...',
                        key: const ValueKey<String>('options:cod2x-remove'),
                        look: look,
                        onTap: _cod2xBusy ? null : () => unawaited(_runCod2xUninstall()),
                      ),
                    )
                  : (cod2xCheck != null && cod2xCheck.canInstall
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: OldButton(
                            'Install CoD2x...',
                            key: const ValueKey<String>('options:cod2x-install'),
                            look: look,
                            onTap: _cod2xBusy ? null : () => unawaited(_runCod2xInstall()),
                          ),
                        )
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: OldText(
                            cod2xCheck?.status == Cod2xTargetStatus.alreadyInstalled
                                ? 'Installed'
                                : (cod2xCheck?.exeKind == Cod2ExeKind.legacy
                                    ? 'Requires Patch 1.3'
                                    : 'Manual setup (GitHub)'),
                            key: const ValueKey<String>('options:cod2x-status'),
                            look: look,
                            color: k.dim,
                            size: 11,
                          ),
                        )),
              24,
            ),
          ],
          if (showCod4x) ...<Widget>[
            gap(8),
            row(
              'CoD4X client:',
              cod4xReceipt != null
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: OldButton(
                        'Remove CoD4X...',
                        key: const ValueKey<String>('options:cod4x-remove'),
                        look: look,
                        onTap: _cod4xBusy ? null : () => unawaited(_runCod4xUninstall()),
                      ),
                    )
                  : (cod4xCheck != null && cod4xCheck.canInstall
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: OldButton(
                            'Install CoD4X...',
                            key: const ValueKey<String>('options:cod4x-install'),
                            look: look,
                            onTap: _cod4xBusy ? null : () => unawaited(_runCod4xInstall()),
                          ),
                        )
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: OldText(
                            cod4xCheck?.status == Cod4xTargetStatus.alreadyInstalled
                                ? 'Installed'
                                : 'Manual setup (cod4x.ovh)',
                            key: const ValueKey<String>('options:cod4x-status'),
                            look: look,
                            color: k.dim,
                            size: 11,
                          ),
                        )),
              24,
            ),
          ],
          if (params.isNotEmpty) ...<Widget>[
            gap(16),
            heading('GAME CONFIG (JOINING SERVERS)'),
            gap(4),
            line('Parameters:', k.dim, size: 13),
            gap(6),
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: Column(children: <Widget>[for (final p in params.take(half)) param(p)])),
                  Expanded(child: Column(children: <Widget>[for (final p in params.skip(half)) param(p)])),
                ],
              ),
            ),
            // the old line of the parameter under the mouse (18 px tall, matching oldOptionsHeight)
            SizedBox(
              key: const ValueKey<String>('options:param-hover'),
              height: 18,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: _hoverParam == null
                    ? const SizedBox.shrink()
                    : SizedBox(
                        height: 14,
                        child: OldText(_paramHoverLine(_hoverParam!), look: look, color: k.dim, size: 11, width: 500),
                      ),
              ),
            ),
          ],
          gap(16),
          heading('LAUNCH OPTIONS'),
          gap(4),
          line(_example, k.dim),
          gap(4),
          SkinField(
            key: const ValueKey<String>('options:launch'),
            controller: _options,
            maxLength: 1000,
            rows: 3,
            heightPx: _oldLaunchFieldHeight,
            onChanged: (_) => setState(() {}),
          ),
          if (e.path.isNotEmpty) ...<Widget>[gap(8), line(_d.location(), k.dim)],
          if (e.sizeBytes > 0) ...<Widget>[gap(e.path.isNotEmpty ? 4 : 8), line(_d.sizeLine(e.sizeBytes), k.dim)],
          gap(16),
          heading('ICON'),
          gap(4),
          SizedBox(
            height: 40,
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(child: PxCanvas(sig: (look, k), paint: (canvas, size) => paintOldWell(canvas, Offset.zero & size, k))),
                      Positioned(left: 4, top: 4, width: 32, height: 32, child: _iconPicture(e)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OldButton(
                  'Change icon...',
                  key: const ValueKey<String>('options:icon-change'),
                  look: look,
                  onTap: widget.pickImage == null ? null : () => unawaited(_changeIcon()),
                ),
                const SizedBox(width: 8),
                OldButton(
                  'Reset',
                  key: const ValueKey<String>('options:icon-reset'),
                  look: look,
                  onTap: _d.iconFile.isEmpty && _icon == null
                      ? null
                      : () => setState(() {
                          _d.iconFile = '';
                          _icon = null;
                        }),
                ),
                const SizedBox(width: 8),
                Flexible(child: OldText('.ico, .png, .bmp, .jpg, .gif', look: look, color: k.dim, size: 11)),
              ],
            ),
          ),
          if (_iconNote.isNotEmpty) ...<Widget>[gap(4), line(_iconNote, k.dim)],
        ],
      ),
    );
    final titleBar = TitleBar(title: optionsTitle(widget.lib, e), onClose: widget.onClose);
    final buttons = Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, pad.bottom),
      child: SizedBox(
        height: 24,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            OldButton('OK', key: const ValueKey<String>('options:ok'), look: look, isDefault: true, onTap: _ok),
            const SizedBox(width: 8),
            OldButton('Cancel', key: const ValueKey<String>('options:cancel'), look: look, onTap: widget.onClose),
          ],
        ),
      ),
    );
    // Keep the title bar and OK/Cancel fixed while the fields scroll in short viewports.
    final scroll = LayoutBuilder(
      builder: (context, box) {
        if (!box.maxHeight.isFinite) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[titleBar, body, buttons],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            titleBar,
            Flexible(
              fit: box.hasTightHeight ? FlexFit.tight : FlexFit.loose,
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: body,
              ),
            ),
            buttons,
          ],
        );
      },
    );
    final ground = ColoredBox(color: k.window, child: scroll);
    if (DialogHost.of(context)) {
      return ground;
    }
    // inside another window (tests, check runs): the old window's raised bevel; its own window draws its frame
    final s = S3.of(context);
    return Stack(
      children: <Widget>[
        ground,
        Positioned.fill(
          child: IgnorePointer(child: PxCanvas(sig: s, paint: (canvas, size) => Px.bevel(canvas, Offset.zero & size, s, raised: true))),
        ),
      ],
    );
  }
}

/// Insets of the old Options window (old `Steam.Pad.Window`).
EdgeInsets oldOptionsPad(String look) => const EdgeInsets.fromLTRB(20, 40, 20, 16);

/// Height of the old Options window for [entry] in an Original look: the same sum as its stack (08 G23b).
double oldOptionsHeight(String look, AppLibrary lib, LibraryEntry entry) {
  final o = GameOptions(lib.catalog, lib.fs, entry, versions: lib.versions);
  final d = OptionsDraft(o, lib.lib);
  final gold = const <String>{'halflife_won', 'halflife_steam'}.contains(o.preset?.key);
  final cod2x = _showCod2xOptionsRow(o.preset?.key ?? '', d.exe);
  final cod4x = _showCod4xOptionsRow(o.preset?.key ?? '', d.exe);
  final params = o.params(JoinTemplates(lib.catalog));
  final pad = oldOptionsPad(look);
  var h = pad.top + 22 + (4 + 14) + (16 + 14) + (4 + 24) + (4 + 14) + (8 + 24) + (4 + 14);
  if (d.hasMods) {
    h += (4 + 16) + (4 + 14);
  }
  // Show version in name, or List (mods) as individual games(s): one of them always
  h += 8 + 16;
  // Shown version (G23f), Start game with, Join servers with, Steam app ID
  h += 4 * (8 + 22);
  if (isLauncherGame(o.preset) && !isLauncherOnlyGame(o.preset)) {
    h += 8 + 22;
  }
  if (gold) {
    h += 8 + 24;
  }
  if (cod2x || cod4x) {
    h += 8 + 24;
  }
  if (params.isNotEmpty) {
    h += (16 + 14) + (4 + 16) + 6 + ((params.length + 1) ~/ 2) * 20 + 18;
  }
  h += (16 + 14) + (4 + 14) + (4 + _oldLaunchFieldHeight);
  if (entry.path.isNotEmpty) {
    h += 8 + 14;
  }
  if (entry.sizeBytes > 0) {
    h += (entry.path.isNotEmpty ? 4 : 8) + 14;
  }
  h += (16 + 14) + (4 + 40) + (20 + 24) + pad.bottom;
  return h;
}
