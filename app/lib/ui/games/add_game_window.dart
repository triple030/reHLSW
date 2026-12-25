// Add a game (08 G50 to G62): one window, steps with Back and Next, drawn with the dialog parts of each skin (Place:
// texts, fields, combo boxes, check boxes, buttons). The model is AddGameFlow; this file only draws it and asks.
import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/io.dart' show IoLibFs;
import 'package:rehlsw_core/rehlsw_core.dart' show peIconOf, GameDef, GameIcons, OwnClient, OwnTemplate, QueryTemplateDef, ServerRecord, ShareRead, pjoin;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import '../../core/add_game.dart';
import '../../core/desktop.dart';
import '../../core/game_icon_import.dart';
import '../../core/games.dart' show presetGames;
import '../../core/library.dart';
import '../../core/new_game.dart';
import '../../theme/theme.dart';
import '../servers/bottom_parts.dart' show ChoiceBox;
import '../servers/join_dialogs.dart' show AppJoinUi;
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../window/native_window.dart';
import 'dialog_frame.dart';
import 'games_window.dart' show gameIconOf;

export '../../core/add_game.dart' show AddGameHooks;

/// The model of the program's library with the hooks wired once in main (the network's Find, the game files read
/// again, the shipped keys).
AddGameFlow addGameFlowOf(AppLibrary lib) => AddGameFlow(
  AddGameSys(
    lib: lib,
    dataDir: lib.lib.folder,
    shippedKeys: AddGameHooks.shippedKeys?.call() ?? const <String>{},
    gamesDir: AddGameHooks.gamesDir,
    ask: AddGameHooks.ask,
    decode: iconPngsOf,
    reload: AddGameHooks.reload,
    releaseAssets: lib.releases.listAssets,
    // 08 G19c: the same reader as the program icons of installed entries, off the UI thread
    exeIcon: (exe) => Isolate.run(() => peIconOf(const IoLibFs(), exe)),
  ),
);

const double addGameWidth = 540, addGameHeight = 480;

final Expando<GameIcons> _icons = Expando<GameIcons>();

/// Opens Add a game (its own window in the middle of the screen; in the calling window in tests). [file]: a dropped
/// program or game file; [editKey]: Edit game...; [advanced]: Settings > Master Servers New game... (13 S19d);
/// [server]: Add a server's answer (08 G62).
Future<void> showAddGameWindow(
  BuildContext context,
  AddGameFlow flow, {
  String file = '',
  String? editKey,
  bool advanced = false,
  String address = '',
  FoundServer? server,
  String name = '',
  void Function(String? id)? onAdded,
  Future<String?> Function(String title)? pickFile,
  Future<String?> Function(String title)? pickImage,
  Future<String?> Function(String title)? pickFolder,
  VoidCallback? onFind,
  Future<(List<int>?, int)> Function(QueryTemplateDef t, String host, int port)? tplAsk,
}) async {
  if (editKey != null) {
    flow.edit(editKey);
  }
  if (advanced) {
    flow
      ..advanced = true
      ..skipServers = true
      ..skipJoin = true
      ..step = AddStep.more;
  }
  if (server != null) {
    flow
      ..address = address
      ..found = [server]
      ..name = name
      ..step = AddStep.name;
  }
  if (file.isNotEmpty) {
    await flow.takeFile(file);
  }
  if (!context.mounted) {
    return;
  }
  await showWindowDialog<void>(
    context,
    name: 'add-game',
    width: addGameWidth,
    height: addGameHeight,
    title: flow.editKey != null ? 'Edit game' : 'Add a game',
    body: (ctx, close) => AddGameBody(
      flow: flow,
      close: close,
      onAdded: onAdded,
      pickFile: pickFile ?? DesktopPlatform.current.pickGameFile,
      pickImage: pickImage ?? DesktopPlatform.current.pickImage,
      onFind: onFind,
      tplAsk: tplAsk,
    ),
  );
}

/// The window's content: one step at a time.
class AddGameBody extends StatefulWidget {
  const AddGameBody({super.key, required this.flow, required this.close, this.onAdded, this.pickFile, this.pickImage, this.onFind, this.tplAsk});

  /// GD3a: the Test of an own query template (Advanced).
  final Future<(List<int>?, int)> Function(QueryTemplateDef t, String host, int port)? tplAsk;
  final AddGameFlow flow;
  final void Function([void]) close;
  final void Function(String? id)? onAdded;
  final Future<String?> Function(String title)? pickFile;
  final Future<String?> Function(String title)? pickImage;
  final VoidCallback? onFind;

  @override
  State<AddGameBody> createState() => AddGameBodyState();
}

class AddGameBodyState extends State<AddGameBody> {
  AddGameFlow get f => widget.flow;
  late final TextEditingController _exe = TextEditingController(text: f.exe);
  late final TextEditingController _name = TextEditingController(text: f.name);
  late final TextEditingController _addr = TextEditingController(text: f.address);
  late final TextEditingController _other = TextEditingController(text: f.otherJoin);
  late final TextEditingController _ownPw = TextEditingController(text: f.ownPassword);
  late final TextEditingController _masters = TextEditingController(text: f.masters);
  late final TextEditingController _extra = TextEditingController(text: f.extra);
  late final TextEditingController _extra2 = TextEditingController(text: f.extra2);
  late final TextEditingController _ports = TextEditingController(text: f.lanPorts);
  late final TextEditingController _launch = TextEditingController(text: f.launchOptions);
  late final TextEditingController _link = TextEditingController(text: f.downloadLink);
  late final TextEditingController _sha = TextEditingController(text: f.downloadSha);
  late final TextEditingController _tplAddr = TextEditingController();
  List<String> _tplOut = const [];
  bool _busy = false;
  NativeWindow? _window;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 08 G50: a file dropped on this window
    final w = NativeWindow.of(context);
    if (!identical(w, _window)) {
      _window = w;
      w.acceptDrops((files) => unawaited(_drop(files)));
    }
  }

  @override
  void dispose() {
    _window?.acceptDrops(null);
    for (final c in [_exe, _name, _addr, _other, _ownPw, _masters, _extra, _extra2, _ports, _launch, _link, _sha, _tplAddr]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _drop(List<String> files) async {
    if (files.isEmpty || _busy || (f.step != AddStep.program && f.step != AddStep.import)) {
      return;
    }
    await _take(files.first);
  }

  Future<void> _take(String path) async {
    await f.takeFile(path);
    if (!mounted) {
      return;
    }
    _exe.text = f.exe;
    _name.text = f.name;
    _changed();
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  void _pull() {
    f
      ..name = _name.text
      ..address = _addr.text
      ..otherJoin = _other.text
      ..ownPassword = _ownPw.text
      ..masters = _masters.text
      ..extra = _extra.text
      ..extra2 = _extra2.text
      ..lanPorts = _ports.text
      ..launchOptions = _launch.text
      ..downloadLink = _link.text
      ..downloadSha = _sha.text;
  }

  void _push() {
    _name.text = f.name;
    _ports.text = f.lanPorts;
    _sha.text = f.downloadSha;
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) {
      return;
    }
    _pull();
    setState(() => _busy = true);
    try {
      await job();
    } finally {
      _busy = false;
      if (mounted) {
        _push();
        _changed();
      }
    }
  }

  void _done(String? id) {
    // a new or replaced picture of the game shows at once (08 G56)
    final k = f.addedKey.isNotEmpty ? f.addedKey : (f.editKey ?? '');
    if (k.isNotEmpty) {
      GameIcon.forget('file:${pjoin(f.sys.iconDir, 'game-$k')}');
    }
    widget.close();
    widget.onAdded?.call(id);
  }

  /// 08 G51a: a path typed into the program field counts at the buttons as at Enter. True when it was taken now and
  /// the window has something to show first (a recognised game, a tie, a problem, a game file): the button stops there.
  Future<bool> _typedProgram() async {
    if (f.step != AddStep.program || _exe.text.trim() == f.exe) {
      return false;
    }
    final picked = f.preset;
    await _take(_exe.text);
    return f.step != AddStep.program || f.exe.isEmpty || f.note.isNotEmpty || f.recognized != null || !identical(f.preset, picked);
  }

  Future<void> _next() => _run(() async {
    if (await _typedProgram()) {
      return;
    }
    await f.next();
  });

  /// Step 1 "Add" of a known game.
  Future<void> _addKnown() => _run(() async {
    if (await _typedProgram()) {
      return;
    }
    final id = f.addKnown();
    if (id != null) {
      _done(id);
    }
  });

  Future<void> _add() => _run(() async {
    if (f.step == AddStep.import) {
      var replace = false;
      if (f.importReplaces) {
        final a = await AppJoinUi(() => context, iconOf: (_) => '').ask('Add a game', '${f.imported!.game!.name} exists already. Replace it?', const ['Replace', 'Cancel']);
        if (a != 'Replace') {
          return;
        }
        replace = true;
      }
      if (f.applyImport(replace: replace) == null) {
        _done(null);
      }
      return;
    }
    if (await f.add() == null) {
      _done(f.addedId.isEmpty ? null : f.addedId);
    }
  });

  void _menu(BuildContext bx, List<String> labels, int cur, void Function(int) to, {double minWidth = 300}) {
    final b = bx.findRenderObject() as RenderBox?;
    if (b == null) {
      return;
    }
    final anchorRect = b.localToGlobal(Offset.zero) & b.size;
    showMenuAt(
      bx,
      b.localToGlobal(Offset(0, b.size.height + 2)),
      <MenuEntry>[
        for (final (i, s) in labels.indexed) MenuEntry(s, checked: i == cur, onTap: () => setState(() => to(i))),
      ],
      minWidth: minWidth,
      anchorRect: anchorRect,
      openerToken: bx,
    );
  }

  Widget _icon(IconPair? p, double x, double y) {
    final m = RehlswTheme.metricsOf(context);
    return Positioned(
      left: m.px(x),
      top: m.px(y),
      width: m.px(32),
      height: m.px(32),
      child: p == null
          ? const GameIcon('', size: 32, placeholder: true, key: ValueKey<String>('add-game:icon-none'))
          : Image.memory(p.px32, key: const ValueKey<String>('add-game:icon'), width: 32, height: 32, gaplessPlayback: true, filterQuality: FilterQuality.medium),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Place(context);
    const by = 450.0;
    final noteRed = f.note.isNotEmpty && !f.note.startsWith('Found:') && !f.note.startsWith('Asking') && !f.note.startsWith('These games fit');
    final parts = switch (f.step) {
      AddStep.program => _program(p),
      AddStep.name => _nameStep(p),
      AddStep.servers => _servers(p),
      AddStep.join => _join(p),
      AddStep.more => _more(p),
      AddStep.import => _import(p),
    };
    final first = f.step == AddStep.program || f.step == AddStep.import || (f.step == AddStep.name && f.editKey != null);
    return Stack(
      children: <Widget>[
        ...parts,
        if (f.note.isNotEmpty && f.step != AddStep.servers)
          p.text(20, 420, f.note, kind: noteRed ? DText.red : DText.sec, w: 500, key: const ValueKey<String>('add-game:note')),
        if (!first) p.button(264, 344, by, 'Back', key: const ValueKey<String>('add-game:back'), onTap: _busy ? null : () => setState(f.back)),
        if (f.step == AddStep.more || f.step == AddStep.import)
          p.button(352, 432, by, f.editKey != null ? 'Save' : 'Add', primary: true, key: const ValueKey<String>('add-game:add'), onTap: _busy ? null : () => unawaited(_add()))
        else if (f.step == AddStep.program && f.preset != null)
          p.button(352, 432, by, 'Add', primary: true, key: const ValueKey<String>('add-game:add'), onTap: _busy ? null : () => unawaited(_addKnown()))
        else
          p.button(352, 432, by, 'Next', primary: true, key: const ValueKey<String>('add-game:next'), onTap: _busy ? null : () => unawaited(_next())),
        p.button(440, 520, by, 'Cancel', key: const ValueKey<String>('add-game:cancel'), onTap: widget.close),
      ],
    );
  }

  // Step 1 (G51).

  List<Widget> _program(Place p) {
    final cat = f.sys.catalog;
    final presets = presetGames(cat);
    final heads = [for (final d in f.ties) d.name];
    final names = <String>['', ...heads, for (final d in presets) if (!heads.contains(d.name)) d.name];
    return <Widget>[
      p.text(20, 47, "Drop the game's .exe here or click Browse.", kind: DText.sec, w: 500),
      p.field(20, 430, 75, _exe, key: const ValueKey<String>('add-game:exe'), maxLength: 1024, focus: true, onSubmitted: (v) => unawaited(_run(() => _take(v)))),
      p.button(438, 520, 75, 'Browse...', key: const ValueKey<String>('add-game:browse'), onTap: widget.pickFile == null
          ? null
          : () => unawaited(() async {
              final path = await widget.pickFile!('Choose the game\'s program or a game file');
              if (path != null && mounted) {
                await _run(() => _take(path));
              }
            }())),
      if (f.recognized != null) p.text(20, 104, 'Recognized: ${f.recognized!.name}', kind: DText.bold, w: 500, key: const ValueKey<String>('add-game:recognized')),
      p.text(20, 140, 'Which game is it?', kind: DText.sec),
      p.at(
        180,
        129,
        ChoiceBox(
          key: const ValueKey<String>('add-game:preset'),
          value: f.preset?.name ?? '',
          choices: names,
          width: 340,
          // 08 G51c: the picture the Games window and the game picker show
          iconOf: _iconOfName,
          gameIcon: f.preset == null ? null : _iconOfName(f.preset!.name),
          labelOf: (n) => n.isEmpty ? '(other game)' : n,
          shownOf: (n) => n.isEmpty ? '(other game)' : n,
          onChanged: (n) => setState(() => f.preset = n.isEmpty ? null : cat.byName(n)),
        ),
        width: 340,
        height: 22,
      ),
      if (widget.onFind != null)
        p.button(20, 170, 450, 'Find installed games', key: const ValueKey<String>('add-game:find-installed'), onTap: () {
          widget.close();
          widget.onFind!();
        }),
    ];
  }

  /// The picture of the game named [n] (05 L14e: one place picks it); '' for "(other game)" and a name the catalog
  /// does not know.
  String _iconOfName(String n) {
    final cat = f.sys.catalog;
    final d = n.isEmpty ? null : cat.byName(n);
    if (d == null) {
      return '';
    }
    return AddGameHooks.iconOf?.call(d.key) ?? gameIconOf(cat, (k, [m = '', e = '']) => (_icons[cat] ??= GameIcons(cat)).of(k, m), d.key);
  }

  // Step 2 (G52).

  List<Widget> _nameStep(Place p) => <Widget>[
    p.text(20, 51, 'Name:', kind: DText.sec),
    p.field(120, 520, 51, _name, key: const ValueKey<String>('add-game:name'), focus: true, maxLength: 60, onSubmitted: (_) {
      if (!_busy) {
        unawaited(_next());
      }
    }),
    p.text(20, 95, 'Icon:', kind: DText.sec),
    _icon(f.icon, 120, 79),
    p.button(170, 260, 95, 'Change...', key: const ValueKey<String>('add-game:change-icon'), onTap: widget.pickImage == null
        ? null
        : () => unawaited(() async {
            final path = await widget.pickImage!('Choose a picture');
            if (path == null || !mounted) {
              return;
            }
            final (pngs, why) = await importIcon(path);
            if (!mounted) {
              return;
            }
            setState(() {
              if (pngs != null) {
                f.icon = pngs;
              }
              f.note = why;
            });
          }())),
    p.text(20, 130, f.exe.isEmpty ? 'No program yet: add it later with Add a game.' : 'The icon comes from the program file.', kind: DText.dim, w: 500),
    if (f.editKey == null && f.found.isEmpty)
      p.button(20, 180, 450, 'Add without servers', key: const ValueKey<String>('add-game:without'), onTap: _busy
          ? null
          : () => unawaited(_run(() async {
              if (await f.addWithoutServers() == null) {
                _done(f.addedId.isEmpty ? null : f.addedId);
              }
            }))),
  ];

  // Step 3 (G53).

  List<Widget> _servers(Place p) {
    final s = f.server;
    return <Widget>[
      p.text(20, 47, 'Does ${f.name.trim()} have servers? Paste the address of one.', kind: DText.sec, w: 500),
      p.field(20, 430, 75, _addr, key: const ValueKey<String>('add-game:address'), focus: true, maxLength: 260, onSubmitted: (_) => unawaited(_run(f.find))),
      p.button(438, 520, 75, 'Find', key: const ValueKey<String>('add-game:find'), onTap: _busy ? null : () => unawaited(_run(f.find))),
      if (f.note.isNotEmpty)
        p.text(20, 104, f.note, kind: f.found.isEmpty && !f.asking ? DText.red : DText.text, w: 500, key: const ValueKey<String>('add-game:found')),
      if (f.found.length > 1)
        Builder(
          builder: (bx) => p.combo(20, 520, 134, f.found[f.picked].line, key: const ValueKey<String>('add-game:answers'), onTap: () => _menu(bx, [for (final x in f.found) x.line], f.picked, f.pick, minWidth: 500)),
        ),
      if (s?.claimedBy != null && f.exe.isNotEmpty)
        p.button(20, 220, 164, 'Add to ${s!.claimedBy!.name}', key: const ValueKey<String>('add-game:add-to'), onTap: () {
          final id = f.addToClaimed();
          if (id != null) {
            _done(id);
          }
        }),
      p.button(20, 100, 450, 'Skip', key: const ValueKey<String>('add-game:skip'), onTap: _busy
          ? null
          : () => unawaited(_run(() async {
              f.skipFind();
              await f.next();
            }))),
    ];
  }

  // Step 4 (G54).

  List<Widget> _join(Place p) {
    final other = f.joinForm == 4, own = f.passwordForm == 5;
    String line(int j) {
      final v = f.previewOf(j);
      return '${joinForms[j].label}${v.isEmpty ? '' : '    $v'}';
    }

    return <Widget>[
      p.text(20, 47, 'How does ${f.name.trim()} connect to a server?', kind: DText.sec, w: 500),
      Builder(
        builder: (bx) => p.combo(20, 520, 75, joinForms[f.joinForm].label, key: const ValueKey<String>('add-game:join'), onTap: () {
          _pull();
          _menu(bx, [for (var j = 0; j < joinForms.length; j++) line(j)], f.joinForm, (i) => f.joinForm = i, minWidth: 500);
        }),
      ),
      if (other) ...<Widget>[
        p.field(20, 520, 105, _other, key: const ValueKey<String>('add-game:other'), maxLength: 200, onChanged: (_) => setState(_pull), onSubmitted: (_) {
          if (!_busy) {
            unawaited(_next());
          }
        }),
        p.text(20, 126, 'Placeholders: <ADDRPORT>, <HOST>, <PORT>, <PASSWORD>.', kind: DText.dim, w: 500),
      ],
      p.text(20, 155, 'Password:', kind: DText.sec),
      Builder(
        builder: (bx) => p.combo(120, 520, 155, passwordForms[f.passwordForm].label, key: const ValueKey<String>('add-game:password'), onTap: () {
          _menu(bx, [for (final x in passwordForms) x.label], f.passwordForm, (i) => f.passwordForm = i);
        }),
      ),
      if (own)
        p.field(120, 520, 185, _ownPw, key: const ValueKey<String>('add-game:own-password'), maxLength: 200, onChanged: (_) => setState(_pull), onSubmitted: (_) {
          if (!_busy) {
            unawaited(_next());
          }
        }),
      p.text(20, 220, 'Command line:', kind: DText.sec),
      p.text(20, 242, f.preview.isEmpty ? (f.templateProblem() ?? '') : f.preview, kind: f.preview.isEmpty ? DText.red : DText.text, w: 500, key: const ValueKey<String>('add-game:preview'), raw: f.preview.isNotEmpty),
      p.button(20, 100, 450, 'Skip', key: const ValueKey<String>('add-game:skip'), onTap: _busy
          ? null
          : () => unawaited(_run(() async {
              f.skipJoin = true;
              await f.next();
            }))),
    ];
  }

  // Step 5 (G55).

  List<Widget> _more(Place p) {
    final out = <Widget>[
      p.check(20, 47, 'Advanced', f.advanced, key: const ValueKey<String>('add-game:advanced'), onChanged: (v) => setState(() {
        _pull();
        f.advanced = v;
      })),
    ];
    var y = 77.0;
    if (f.advanced) {
      final fam = f.familyKey;
      final types = masterTypes(fam);
      final gs = fam == 'gs1' || fam == 'gs3', tpl = fam == 'tpl';
      Widget row(String label, Widget w) => Stack(children: <Widget>[p.text(20, y, label, kind: DText.sec), w]);
      // the place is taken here: [y] moves on before the builder runs
      Widget combo(double at, String value, String k, List<String> items, int cur, void Function(int) to) =>
          Builder(builder: (bx) => p.combo(180, 520, at, value, key: ValueKey<String>(k), onTap: () => _menu(bx, items, cur, to)));
      out.add(row('Protocol:', combo(y, newGameFamilies[f.family].$1, 'add-game:protocol', [for (final x in newGameFamilies) x.$1], f.family, (i) {
        f
          ..family = i
          ..masterType = 0;
      })));
      y += 30;
      if (tpl) {
        out
          ..add(p.button(20, 170, y, 'Open template file', key: const ValueKey<String>('add-game:tpl-open'), onTap: () {
            final dir = writeQueryTemplateOnce(const plat.IoFs(), f.sys.dataDir);
            DesktopPlatform.current.openFolder(dir);
            setState(() => _tplOut = <String>['Edit query-template.txt, save it, then press Test.']);
          }))
          ..add(p.field(180, 430, y, _tplAddr, key: const ValueKey<String>('add-game:tpl-addr'), maxLength: 60, onSubmitted: (_) => unawaited(_tplTest())))
          ..add(p.button(438, 520, y, 'Test', key: const ValueKey<String>('add-game:tpl-test'), onTap: () => unawaited(_tplTest())));
        y += 22;
        for (final l in _tplOut.take(2)) {
          out.add(p.text(20, y, l, kind: l.startsWith('[OK]') ? DText.text : DText.dim, w: 500, raw: l.startsWith('[OK]'), key: ValueKey<String>('add-game:tpl-out:$l')));
          y += 16;
        }
        y += 8;
      } else {
        if (types.isNotEmpty && !gs) {
          out.add(row('Master server type:', combo(y, types[f.masterType.clamp(0, types.length - 1)], 'add-game:type', types, f.masterType, (i) => f.masterType = i)));
          y += 30;
        }
        final xl = extraLabel(fam, f.masterType);
        if (!gs && !(fam == 'goldsrc' && f.masterType > 0)) {
          out.add(row('Master servers:', p.field(180, 520, y, _masters, key: const ValueKey<String>('add-game:masters'), maxLength: 700, onSubmitted: (_) {
            if (!_busy) {
              unawaited(_add());
            }
          })));
          y += 30;
        }
        if (xl.isNotEmpty) {
          out.add(row(xl, p.field(180, 520, y, _extra, key: const ValueKey<String>('add-game:extra'), maxLength: 40, onSubmitted: (_) {
            if (!_busy) {
              unawaited(_add());
            }
          })));
          y += 30;
        }
        if (gs) {
          out.add(row('GameSpy game key (6 chars):', p.field(180, 520, y, _extra2, key: const ValueKey<String>('add-game:extra2'), maxLength: 12, onSubmitted: (_) {
            if (!_busy) {
              unawaited(_add());
            }
          })));
          y += 30;
        }
      }
      out.add(row('LAN ports:', p.field(180, 520, y, _ports, key: const ValueKey<String>('add-game:ports'), maxLength: 40, onSubmitted: (_) {
        if (!_busy) {
          unawaited(_add());
        }
      })));
      y += 30;
      out.add(row('Launch options:', p.field(180, 520, y, _launch, key: const ValueKey<String>('add-game:launch'), maxLength: 200, onSubmitted: (_) {
        if (!_busy) {
          unawaited(_add());
        }
      })));
      y += 30;
      out
        ..add(p.text(20, y, 'Release link (GitHub):', kind: DText.sec, w: 160))
        ..add(p.field(180, 430, y, _link, key: const ValueKey<String>('add-game:link'), maxLength: 300, onChanged: (_) => setState(_pull), onSubmitted: (_) {
          if (!_busy) {
            unawaited(_run(f.readRelease));
          }
        }))
        ..add(p.button(438, 520, y, 'Read', key: const ValueKey<String>('add-game:read'), onTap: _busy ? null : () => unawaited(_run(f.readRelease))));
      y += 30;
      if (f.assets.isNotEmpty) {
        final a = f.assets[f.asset];
        out.add(row('File:', combo(y, '${a.name}  ${formatSizeShort(a.size)}', 'add-game:asset', [for (final x in f.assets) '${x.name}  ${formatSizeShort(x.size)}'], f.asset, f.pickAsset)));
      } else {
        out.add(row('SHA-256:', p.field(180, 520, y, _sha, key: const ValueKey<String>('add-game:sha'), maxLength: 64, onChanged: (_) => setState(_pull), onSubmitted: (_) {
          if (!_busy) {
            unawaited(_add());
          }
        })));
      }
      y += 30;
    }
    _pull();
    for (final (i, l) in f.summary().indexed) {
      out.add(p.text(20, y + 4 + 18.0 * i, l, kind: i == 0 ? DText.bold : DText.text, w: 500, key: ValueKey<String>('add-game:summary:$i')));
    }
    return out;
  }

  Future<void> _tplTest() async {
    final (t, why) = readQueryTemplate(const plat.IoFs(), f.sys.dataDir);
    if (t == null) {
      setState(() => _tplOut = <String>[why ?? "Press 'Open template file' first."]);
      return;
    }
    f.template = t;
    final a = parseTestAddress(_tplAddr.text);
    if (a == null) {
      setState(() => _tplOut = <String>['Enter the server as ip:port (the game port).']);
      return;
    }
    setState(() => _tplOut = <String>['Asking ${a.$1}:${a.$2 + t.portOffset} ...']);
    final r = widget.tplAsk == null ? (null, 0) : await widget.tplAsk!(t, a.$1, a.$2 + t.portOffset);
    if (mounted) {
      setState(() => _tplOut = templateTestLines(t, r.$1, r.$2, _tplAddr.text));
    }
  }

  // Import (G59).

  List<Widget> _import(Place p) {
    final g = f.imported?.game;
    return <Widget>[
      p.text(20, 47, 'This game file holds:', kind: DText.sec),
      _icon(f.importedIcon, 480, 40),
      for (final (i, l) in f.importLines().indexed) p.text(20, 77 + 20.0 * i, l, kind: i == 0 ? DText.bold : DText.text, w: 450, key: ValueKey<String>('add-game:import:$i')),
      p.text(20, 190, 'Nothing of it runs or downloads before you add it.', kind: DText.dim, w: 500),
      if (g != null && f.importReplaces) p.text(20, 210, '${g.name} exists already: Add replaces it.', kind: DText.red, w: 500),
    ];
  }
}

/// A short size for the file combo ("12.3 MB").
String formatSizeShort(int b) => b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';

/// Check runs `--show=dialog-add-game-STEP` (program, tie, name, servers, servers-many, join, more, advanced, import):
/// the window at that step with made up values; nothing is asked or written.
AddGameFlow sampleAddGameFlow(AppLibrary lib, String step) {
  final f = addGameFlowOf(lib)
    ..exe = r'C:\Games\Hut Shooter\hut.exe'
    ..name = 'Hut Shooter';
  const r = ServerRecord(name: 'Hut Arena', game: 'Quake 3 engine', players: 12, max: 16, map: 'hut1', pingMs: 31, host: '203.0.113.7', port: 29070);
  const r2 = ServerRecord(name: 'Hut Arena (A2S)', game: 'Hut', players: 12, max: 16, map: 'hut1', pingMs: 31, host: '203.0.113.7', port: 29070);
  switch (step) {
    case 'program':
      f.note = '';
    case 'tie':
      final two = lib.catalog.games.take(2).toList();
      f
        ..ties = two
        ..note = 'These games fit this program: ${two.map((d) => d.name).join(', ')}.';
    case 'name':
      f.step = AddStep.name;
    case 'servers' || 'servers-many':
      f
        ..step = AddStep.servers
        ..address = '203.0.113.7:29070'
        ..found = [const FoundServer(r, 'q3', null), if (step == 'servers-many') const FoundServer(r2, 'goldsrc', null)];
      f.note = f.found.length == 1 ? f.found.single.line : '${f.found.length} answers: pick the one that reads right.';
    case 'join':
      f
        ..step = AddStep.join
        ..found = [const FoundServer(r, 'q3', null)]
        ..passwordForm = 2;
    case 'more' || 'advanced':
      f
        ..step = AddStep.more
        ..found = [const FoundServer(r, 'q3', null)]
        ..passwordForm = 2
        ..lanPorts = '29070'
        ..advanced = step == 'advanced'
        ..family = 1
        ..masters = 'master.hut.example/27950/71'
        ..downloadLink = 'https://files.hut.example/hut-1.0.zip';
    case 'import':
      const g = GameDef(key: 'hutshooter', name: 'Hut Shooter', family: 'q3', lanPorts: [29070], onlineSource: 'dp:master.hut.example/27950/71', templateKey: 'own_hutshooter');
      const t = OwnTemplate(name: 'Hut Shooter', connect: ['+connect', '<CONNECTADDRPORT>'], password: ['+set', 'password', '<PASSWORD>']);
      const c = OwnClient(name: 'Hut Shooter 1.0', exe: 'hut.exe', url: 'https://files.hut.example/hut-1.0.zip', sha256: 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90');
      f
        ..imported = ShareRead(g, t, c)
        ..step = AddStep.import;
  }
  return f;
}
