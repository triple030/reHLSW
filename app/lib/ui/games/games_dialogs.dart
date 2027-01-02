import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../../core/games.dart' show entryName;
import '../../core/install.dart';
import '../../core/lang.dart' show tr;
import '../../core/new_game.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';
import 'dialog_frame.dart';
import 'dialog_old.dart';

/// GD1 Rename: the own name of an entry, only in this client; empty restores the original. True when changed.
Future<bool> showRename(BuildContext context, Library lib, LibraryEntry e) async {
  final name = entryName(lib, e);
  final ctl = TextEditingController(text: name)..selection = TextSelection(baseOffset: 0, extentOffset: name.length);
  final r = await showWindowDialog<bool>(
    context,
    name: 'rename',
    width: 380,
    height: 167,
    title: 'Rename',
    body: (ctx, close) {
      final p = Place(ctx);
      void ok() {
        lib.rename(e.id, ctl.text);
        close(true);
      }

      return Stack(
        children: <Widget>[
          p.text(20, 47, 'New name (only in this client):', kind: DText.sec),
          p.field(20, 360, 72, ctl, focus: true, key: const ValueKey<String>('rename:field'), maxLength: 200, onSubmitted: (_) => ok()),
          p.text(20, 97, 'Leave it empty to restore the original name.', kind: DText.dim),
          p.button(192, 272, 136, 'OK', primary: true, onTap: ok),
          p.button(280, 360, 136, 'Cancel', onTap: () => close(false)),
        ],
      );
    },
  );
  ctl.dispose();
  return r ?? false;
}

/// GD2 How to start GAME?: Directly or Launcher, "Remember my choice". Null on Cancel.
Future<(String, bool)?> showLauncherChoice(BuildContext context, String game) {
  var remember = false;
  final isArmaOrDayz = game == 'Arma 3' || game == 'DayZ';
  final launcherLine = isArmaOrDayz
      ? 'Launcher: opens the $game Launcher for this server. The server address is also copied to the clipboard.'
      : 'Launcher: only the launcher opens. The server address is copied to the clipboard for you.';
  return showWindowDialog<(String, bool)>(
    context,
    name: 'launcher',
    width: 420,
    height: 177,
    title: 'How to start $game?',
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, set) {
        final p = Place(ctx);
        return Stack(
          children: <Widget>[
            p.text(20, 47, 'Directly: $game starts and joins this server.', kind: DText.sec, w: 380),
            // one sentence, translated whole, then wrapped (13 S65)
            p.lines(20, 64, launcherLine, w: 380),
            p.check(20, 105, 'Remember my choice', remember, key: const ValueKey<String>('launcher:remember'), onChanged: (v) => set(() => remember = v)),
            p.button(144, 224, 146, 'Directly', primary: true, onTap: () => close(('Directly', remember))),
            p.button(232, 312, 146, 'Launcher', onTap: () => close(('Launcher', remember))),
            p.button(320, 400, 146, 'Cancel', onTap: close),
          ],
        );
      },
    ),
  );
}

int _versionQuestionPrimaryIndex(List<String> buttons) {
  for (final preferred in const <String>[
    'Choose other version',
    'Install CoD2x',
    'Open CoD2x GitHub',
    'Install CoD4X',
    'Open cod4x.ovh',
    'Start anyway',
  ]) {
    final idx = buttons.indexOf(preferred);
    if (idx >= 0) return idx;
  }
  return buttons.indexWhere((b) => b != 'Cancel');
}

/// 07 J13f Version not supported (and CoD4 preflight questions): wraps body text cleanly across Modern, 2003 Original,
/// and narrow viewports with Remember my choice (closed = Cancel).
Future<(String, bool)> showVersionQuestion(BuildContext context, String title, String text, List<String> buttons) async {
  var remember = false;
  final m = RehlswTheme.metricsOf(context);
  final old = oldLook(context);
  final scale = m.px(1);
  final face = RehlswTheme.textOf(context).bodyBold;
  final bodyFace = RehlswTheme.textOf(context).body;
  double need(String b) {
    if (old != null) {
      return OldButton.widthOf(old, b, minWidth: b == 'Cancel' ? 70.0 : 90.0);
    }
    final tp = TextPainter(
      text: TextSpan(text: tr(b), style: PixelFont.isPixel(face) ? PixelFont.resolve(face) : face),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final w = tp.width / scale;
    tp.dispose();
    return math.max(b == 'Cancel' ? 70.0 : 90.0, w + 38).ceilToDouble();
  }

  final widths = [for (final b in buttons) need(b)];
  final singleRowBtnW = widths.fold<double>(0.0, (a, w) => a + w) + math.max(0, widths.length - 1) * 8.0;
  final width = math.min(640.0, math.max(460.0, singleRowBtnW + 44.0));
  final contentW = width - 40.0;

  final double textH;
  if (old != null) {
    final wrapped = OldLines.wrapLines(old, text, contentW, size: 13);
    textH = math.max(1, wrapped.length) * 17.0 + 4.0;
  } else {
    final resolvedBody = PixelFont.isPixel(bodyFace) ? PixelFont.resolve(bodyFace) : bodyFace;
    final tp = TextPainter(
      text: TextSpan(text: tr(text), style: resolvedBody),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(120.0, (contentW - 6.0) * scale));
    textH = (tp.height / scale).ceilToDouble() + 4.0;
    tp.dispose();
  }

  var btnRows = 1;
  var curRowW = 0.0;
  for (final w in widths) {
    final itemW = w + 6.0;
    final next = curRowW == 0 ? itemW : curRowW + 8.0 + itemW;
    if (curRowW > 0 && next > contentW) {
      btnRows++;
      curRowW = itemW;
    } else {
      curRowW = next;
    }
  }
  final btnH = old != null ? 24.0 : math.max(28.0, m.heightButton / scale);
  final buttonsH = btnRows * btnH + (btnRows - 1) * 8.0;
  final titleH = old != null ? 30.0 : (m.heightTitleBar / scale);
  final checkH = old != null ? 18.0 : 24.0;
  final height = math.min(540.0, math.max(172.0, titleH + 14.0 + textH + 12.0 + checkH + 16.0 + buttonsH + 18.0));
  final primaryIdx = _versionQuestionPrimaryIndex(buttons);

  final r = await showWindowDialog<(String, bool)>(
    context,
    name: 'version-question',
    width: width,
    height: height,
    title: title,
    belowTitleBar: true,
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, set) {
        final c = RehlswTheme.of(ctx);
        final cm = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        final curOld = oldLook(ctx);
        final padH = curOld != null ? 20.0 : cm.px(20);
        final padTop = curOld != null ? 12.0 : cm.px(14);
        final padBot = curOld != null ? 14.0 : cm.px(16);
        final gap = curOld != null ? 8.0 : cm.px(8);
        final bodyWidget = curOld != null
            ? OldLines(
                text,
                key: const ValueKey<String>('version:text'),
                look: curOld,
                color: OldInk.of(ctx, curOld).dim,
                size: 13,
                maxLines: null,
              )
            : PText(
                text,
                key: const ValueKey<String>('version:text'),
                style: t.body.copyWith(color: c.textSecondary),
                softWrap: true,
              );
        return Padding(
          padding: EdgeInsets.fromLTRB(padH, padTop, padH, padBot),
          child: Column(
            mainAxisSize: MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      bodyWidget,
                      SizedBox(height: curOld != null ? 10.0 : cm.px(12)),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: CheckLabel(
                          'Remember my choice',
                          key: const ValueKey<String>('version:remember'),
                          checked: remember,
                          onChanged: (v) => set(() => remember = v),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: curOld != null ? 12.0 : cm.px(14)),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: gap,
                runSpacing: curOld != null ? 6.0 : cm.px(6),
                children: <Widget>[
                  for (var i = 0; i < buttons.length; i++)
                    curOld != null
                        ? OldButton(
                            buttons[i],
                            key: ValueKey<String>('version:${buttons[i]}'),
                            look: curOld,
                            minWidth: widths[i],
                            isDefault: i == primaryIdx,
                            onTap: () => close((buttons[i], buttons[i] != 'Cancel' && remember)),
                          )
                        : SkinButton(
                            key: ValueKey<String>('version:${buttons[i]}'),
                            label: buttons[i],
                            kind: i == primaryIdx ? ButtonKind.primary : ButtonKind.normal,
                            minWidth: widths[i],
                            onTap: () => close((buttons[i], buttons[i] != 'Cancel' && remember)),
                          ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
  return r ?? ('Cancel', false);
}

/// GD3 New game: a game of the user's (games_user.yml, 01 rule 45). [add] writes it (null = done, else the reason shown).
/// GD3a: [fs] and [dataDir] hold the query template file, [openFolder] opens its folder, [ask] queries a server by it.
Future<void> showNewGame(
  BuildContext context,
  Catalog catalog, {
  required String? Function(GameDef g) add,
  VoidCallback? onFind,
  plat.Fs? fs,
  String dataDir = '',
  void Function(String dir)? openFolder,
  Future<(List<int>?, int)> Function(QueryTemplateDef t, String host, int port)? ask,
}) async {
  final name = TextEditingController(), masters = TextEditingController(), extra = TextEditingController();
  final extra2 = TextEditingController(), tplAddr = TextEditingController();
  var tplOut = <String>[];
  final ports = TextEditingController(text: '27015'), join = TextEditingController(text: '+connect <ADDRPORT>');
  var fam = 0, type = 0;
  var note = '';
  await showWindowDialog<void>(
    context,
    name: 'new-game',
    width: 540,
    height: 408,
    title: 'New game',
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, set) {
        final p = Place(ctx);
        final f = newGameFamilies[fam].$2;
        final types = masterTypes(f);
        final gs = f == 'gs1' || f == 'gs3', tpl = f == 'tpl';
        // GD3a: GameSpy games use the shared GameSpy masters, a template carries its own list
        final entriesOn = !(f == 'goldsrc' && type > 0) && !gs && !tpl;
        void pick(BuildContext bx, List<String> items, int cur, void Function(int) to) {
          final b = bx.findRenderObject() as RenderBox?;
          if (b == null) {
            return;
          }
          final anchorRect = b.localToGlobal(Offset.zero) & b.size;
          showMenuAt(
            bx,
            b.localToGlobal(Offset(0, b.size.height + 2)),
            <MenuEntry>[
              for (final (i, s) in items.indexed) MenuEntry(s, checked: i == cur, onTap: () => set(() => to(i))),
            ],
            minWidth: 300,
            anchorRect: anchorRect,
            openerToken: bx,
          );
        }

        QueryTemplateDef? template() {
          if (fs == null) {
            return null;
          }
          final (t, why) = readQueryTemplate(fs, dataDir);
          if (why != null) {
            set(() => note = why);
          }
          return t;
        }

        Future<void> test() async {
          final t = template();
          if (t == null) {
            return;
          }
          final a = parseTestAddress(tplAddr.text);
          if (a == null) {
            set(() => tplOut = <String>['Enter the server as ip:port (the game port).']);
            return;
          }
          set(() => tplOut = <String>['Asking ${a.$1}:${a.$2 + t.portOffset} (${t.transport}) ...']);
          final r = ask == null ? (null, 0) : await ask(t, a.$1, a.$2 + t.portOffset);
          if (!ctx.mounted) {
            return;
          }
          set(() => tplOut = templateTestLines(t, r.$1, r.$2, tplAddr.text));
        }

        void ok() {
          final tp = tpl ? template() : null;
          if (tpl && tp == null) {
            if (note.isEmpty) {
              set(() => note = "Press 'Open template file' first.");
            }
            return;
          }
          final (g, why) = newGameDef(
            catalog,
            name: name.text,
            family: fam,
            masterType: type,
            masters: masters.text,
            extra: extra.text,
            extra2: extra2.text,
            ports: ports.text,
            join: join.text,
            template: tp,
          );
          final err = why ?? add(g!);
          if (err != null) {
            set(() => note = err);
            return;
          }
          close();
        }

        final xl = extraLabel(f, type);
        return Stack(
          children: <Widget>[
            p.text(20, 51, 'Name:', kind: DText.sec),
            p.field(180, 520, 51, name, key: const ValueKey<String>('new-game:name'), focus: true, maxLength: 60),
            p.text(20, 81, 'Protocol:', kind: DText.sec),
            Builder(
              builder: (bx) => p.combo(180, 520, 81, newGameFamilies[fam].$1, key: const ValueKey<String>('new-game:protocol'), onTap: () {
                pick(bx, [for (final x in newGameFamilies) x.$1], fam, (i) {
                  fam = i;
                  type = 0;
                });
              }),
            ),
            p.text(180, 101, tpl ? 'Own query: ${newGameFamilies[fam].$3}.' : 'Master servers use ${newGameFamilies[fam].$3}.', kind: DText.dim),
            if (types.isNotEmpty) ...<Widget>[
              p.text(20, 129, 'Master server type:', kind: DText.sec),
              Builder(
                builder: (bx) => p.combo(180, 520, 129, types[type.clamp(0, types.length - 1)], key: const ValueKey<String>('new-game:type'), onTap: () => pick(bx, types, type, (i) => type = i)),
              ),
            ],
            // GD3a: the game name and key of a GameSpy list
            if (gs) ...<Widget>[
              p.text(20, 158, 'GameSpy game name:', kind: DText.sec),
              p.field(180, 520, 158, extra, key: const ValueKey<String>('new-game:extra'), maxLength: 24),
              p.text(20, 188, 'GameSpy game key (6 chars):', kind: DText.sec),
              p.field(180, 520, 188, extra2, key: const ValueKey<String>('new-game:extra2'), maxLength: 12),
            ],
            // GD3a: an own query template in a text file, tested against a server
            if (tpl) ...<Widget>[
              p.text(20, 129, 'Describe the query in a small text file (request, answer format, fields).', kind: DText.dim, w: 500),
              p.text(20, 146, 'Save the file, then test it against a server below.', kind: DText.dim, w: 500),
              p.button(20, 170, 172, 'Open template file', key: const ValueKey<String>('new-game:tpl-open'), onTap: fs == null
                  ? null
                  : () {
                      final dir = writeQueryTemplateOnce(fs, dataDir);
                      openFolder?.call(dir);
                      set(() => tplOut = <String>['Edit query-template.txt in the folder that opened, save it, then press Test.']);
                    }),
              p.text(20, 205, 'Test server ip:port:', kind: DText.sec),
              p.field(180, 452, 205, tplAddr, key: const ValueKey<String>('new-game:tpl-addr'), maxLength: 60),
              p.button(460, 520, 205, 'Test', key: const ValueKey<String>('new-game:tpl-test'), onTap: () => unawaited(test())),
              for (final (i, l) in tplOut.take(2).indexed)
                p.text(20, 229 + 15.0 * i, l, kind: l.startsWith('[OK]') ? DText.text : DText.dim, w: 500, key: ValueKey<String>('new-game:tpl-out:$i')),
            ],
            if (entriesOn) ...<Widget>[
              p.text(20, 158, 'Master servers:', kind: DText.sec),
              p.field(180, 520, 168, masters, h: 41, y0: 148, key: const ValueKey<String>('new-game:masters'), maxLength: 700),
              p.text(180, 199, mastersNote(f), kind: DText.dim, w: 340),
            ],
            if (xl.isNotEmpty && !gs) ...<Widget>[
              p.text(20, 227, xl, kind: DText.sec),
              p.field(180, 520, 227, extra, key: const ValueKey<String>('new-game:extra'), maxLength: 40),
            ],
            p.text(20, 265, 'Query / LAN port(s):', kind: DText.sec),
            p.field(180, 520, 265, ports, key: const ValueKey<String>('new-game:ports'), maxLength: 40),
            p.text(20, 295, 'Join arguments:', kind: DText.sec),
            p.field(180, 520, 295, join, key: const ValueKey<String>('new-game:join'), maxLength: 160),
            p.text(20, 316, 'Passed to the program of this game. <ADDRPORT> = ip:port, also <IP>, <PORT>.', kind: DText.dim, w: 500),
            if (note.isNotEmpty) p.text(20, 340, note, kind: DText.red, w: 500, key: const ValueKey<String>('new-game:note')),
            p.button(20, 170, 378, 'Find installed games', onTap: onFind == null
                ? null
                : () {
                    close();
                    onFind();
                  }),
            p.button(350, 432, 378, 'Add game', primary: true, onTap: ok),
            p.button(440, 520, 378, 'Cancel', onTap: close),
          ],
        );
      },
    ),
  );
  for (final c in [name, masters, extra, extra2, tplAddr, ports, join]) {
    c.dispose();
  }
}

/// GD4 Install (a plain installer): name, download size, folder, shortcuts, free space. The chosen folder or null.
Future<(String, bool, bool)?> showPlainInstall(BuildContext context, {required String game, required String size, required String root, required String Function(String path) free, Future<String?> Function()? pickFolder}) async {
  final path = TextEditingController(text: root);
  var desk = false, app = true;
  final r = await showWindowDialog<(String, bool, bool)>(
    context,
    name: 'install',
    width: 440,
    height: 244,
    title: 'Install - $game',
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, set) {
        final p = Place(ctx);
        return Stack(
          children: <Widget>[
            p.text(20, 47, game),
            p.text(20, 62, size, kind: DText.dim),
            p.text(20, 78, 'INSTALL TO', kind: DText.head),
            p.field(20, 420, 103, path, key: const ValueKey<String>('install:path'), maxLength: 400, onChanged: (_) => set(() {})),
            p.check(20, 128, 'Create desktop shortcut', desk, onChanged: (v) => set(() => desk = v)),
            p.check(20, 150, 'Create an application shortcut', app, onChanged: (v) => set(() => app = v)),
            p.text(20, 174, free(path.text), kind: DText.dim),
            p.button(20, 100, 213, 'Browse...', onTap: pickFolder == null
                ? null
                : () async {
                    final f = await pickFolder();
                    if (f != null && ctx.mounted) {
                      set(() => path.text = f);
                    }
                  }),
            p.button(252, 335, 213, 'Install', primary: true, onTap: () => close((path.text.trim(), desk, app))),
            p.button(343, 420, 213, 'Cancel', onTap: close),
          ],
        );
      },
    ),
  );
  path.dispose();
  return r;
}

/// Where the rows of the official OPTIONS list sit (old line centres): (row, centre y) from [y0], and the list's bottom.
(List<(InstallRow, double)>, double) optionRows(List<InstallRow> rows, double y0) {
  final out = <(InstallRow, double)>[];
  double? y;
  String prev = '';
  for (final r in rows) {
    final step = switch ((prev, r.kind)) {
      ('', _) => 16.0,
      (_, 'heading') => prev == 'note' || prev == 'link' ? 18.0 : 21.0,
      ('heading', _) => 19.0,
      ('note' || 'link', 'note' || 'link') => 14.0,
      ('extra', 'link') => 16.0,
      (_, 'note' || 'link') => 17.0,
      ('link', _) => 19.0,
      ('note', _) => 17.0,
      _ => 20.0,
    };
    y = (y ?? y0) + step;
    out.add((r, y));
    prev = r.kind;
  }
  return (out, (y ?? y0) + 15);
}

/// The height of the official install window for [plan] (design: by + 29 + 2).
double officialHeight(InstallPlan plan) => _officialLayout(plan).by + 31;

/// The height of the old official install window (the Original looks, 08 GD14).
double officialHeightOld(InstallPlan plan) =>
    oldOfficialPlaces(152 + OldOptionList.heightOf(OldOptionList.of(plan.rows())), plan.notes.length, false).height;

/// 08 GD5a: the least height of the options list: a title and 3 rows.
const double officialListMin = 100;

double _shrink(double list) => math.max(0, list - officialListMin);

/// The least height of the official install window ([officialHeight] with the least list).
double officialMinHeight(InstallPlan plan) => officialHeight(plan) - _shrink(_officialLayout(plan).list);

/// The least height of the old official install window ([officialHeightOld] with the least list).
double officialMinHeightOld(InstallPlan plan) => officialHeightOld(plan) - _shrink(OldOptionList.heightOf(OldOptionList.of(plan.rows())));

/// Tests: the screen height (logical px) the install window is cut to.
@visibleForTesting
double? debugScreenHeight;

/// 08 GD5a: the screen height less 120 px (task bar and margin), design px: the window never gets taller.
double? officialRoom(BuildContext context) {
  var h = debugScreenHeight;
  if (h == null) {
    final v = View.maybeOf(context);
    if (v != null) {
      var d = v.platformDispatcher.displays.firstOrNull;
      try {
        d = v.display;
      } on Object {
        // Secondary views on Linux (fl_view_new_for_engine) may lack a displayId mapping.
      }
      h = d == null || !d.devicePixelRatio.isFinite || d.devicePixelRatio <= 0 || !d.size.height.isFinite
          ? null
          : d.size.height / d.devicePixelRatio;
    }
  }
  return h == null || !h.isFinite || h <= 120 ? null : (h - 120) / RehlswTheme.metricsOf(context).px(1);
}

/// (rows with y, the list's natural height, its bottom, line y of the notes start, button y); [list]: another list height.
({List<(InstallRow, double)> rows, double list, double bottom, double notesAt, double by}) _officialLayout(InstallPlan plan, {double? list}) {
  final (rows, natBottom) = optionRows(plan.rows(), 152);
  final bottom = list == null ? natBottom : 152 + list;
  final sizes = bottom + 14;
  var y = sizes + 16;
  final notesAt = sizes + 36;
  if (plan.notes.isNotEmpty) {
    y = notesAt + 18 * (plan.notes.length - 1);
  }
  final by = y + (plan.notes.isEmpty ? 41 : 39);
  return (rows: rows, list: natBottom - 152, bottom: bottom, notesAt: notesAt, by: by);
}

/// The pause after the last key in a path field of GD5 before the disk is asked about the typed folder.
const Duration officialTypingPause = Duration(milliseconds: 250);

/// GD5 Install (official client): INSTALL TO, OPTIONS (client choice, add-ons, game data pages), optional copy from
/// an existing folder (when the manifest declares `game-data`), sizes, notes. Returns the folder to install into, or
/// null. A click on another client reopens the window with its own extras (old app).
Future<String?> showOfficialInstall(
  BuildContext context,
  InstallPlan plan, {
  required String target,
  required String Function(String path) free,
  Future<String?> Function()? pickFolder,
  Future<String?> Function()? pickDataFolder,
  void Function(String path)? openFolder,
  void Function(String url)? openPage,
  String? Function(String path)? check,
  String Function(String root)? targetFor,
  List<GameDataCandidate> Function(ClientManifest manifest, String target)? dataCandidatesFor,
  GameDataCheck Function(GameDataSpec spec, String source, String target)? validateData,
}) async {
  final path = TextEditingController(text: target);
  final dataSpec = plan.manifest.gameData;
  List<GameDataCandidate> candidatesFor(String curTarget) =>
      dataSpec == null ? const <GameDataCandidate>[] : (dataCandidatesFor?.call(plan.manifest, curTarget) ?? const <GameDataCandidate>[]);
  var candidates = candidatesFor(target);
  var candidatesAt = target;
  // The folder check and the search for local installs read the disk. The check is kept for the two paths it was made
  // for, and while a path is typed both wait for a pause.
  ((String, String), GameDataCheck)? checked;
  Timer? typing;
  var userEditedDataPath = plan.gameDataSource.trim().isNotEmpty;
  final initialDataPath = userEditedDataPath ? plan.gameDataSource.trim() : (candidates.isNotEmpty ? candidates.first.path : '');
  final dataPath = TextEditingController(text: initialDataPath);
  var copyData = dataSpec != null && plan.copyGameData;
  var note = '';
  var reopen = -1;
  final old = oldLook(context);
  // 08 GD5a: the window is cut to the screen and resizable across all skins
  final natural = old == null ? officialHeight(plan) : officialHeightOld(plan) + 2;
  final least = old == null ? officialMinHeight(plan) : officialMinHeightOld(plan) + 2;
  final outside = old == null ? 0.0 : -2.0;
  final room = officialRoom(context);
  final dataExtra = dataSpec == null ? 0.0 : 28.0;
  final pureManualOnly = plan.chosen.isEmpty && dataSpec == null;
  final preferred = pureManualOnly
      ? math.max(260.0, natural - 78.0)
      : math.max(520.0 + dataExtra, natural + 48 + dataExtra);
  final minH = pureManualOnly
      ? math.min(260.0, math.max(220.0, least - 78.0))
      : math.min(440.0, math.max(380.0, least));
  final height = room == null ? preferred : math.max(minH, math.min(preferred, room - outside));
  final minSizeH = math.min(pureManualOnly ? 260.0 : 440.0, old == null ? height : height - 2);
  final r = await showWindowDialog<String>(
    context,
    name: 'official',
    width: 520,
    height: height,
    minSize: Size(480, minSizeH),
    allowMaximize: false,
    belowTitleBar: true,
    title: plan.title,
    body: (ctx, close) => ListenableBuilder(
      listenable: plan,
      builder: (ctx, _) => StatefulBuilder(
        builder: (ctx, set) {
          final p = Place(ctx);
          final c = p.c, m = p.m, t = p.t;
          final hs = plan.style;
          final look = p.look;
          final planRows = plan.rows();
          final curTarget = path.text.trim();

          // [fresh]: asks the disk again (Install, a picked folder), else the kept answer serves the same two paths
          // and, while a path is typed, the paths before the first key.
          GameDataCheck? checkData({bool fresh = false}) {
            if (dataSpec == null) {
              return null;
            }
            final src = dataPath.text.trim();
            final key = (src, path.text.trim());
            final kept = checked;
            if (!fresh && kept != null && (kept.$1 == key || (typing?.isActive ?? false))) {
              return kept.$2;
            }
            final GameDataCheck res;
            if (validateData != null) {
              res = validateData(dataSpec, src, key.$2);
            } else if (src.isEmpty) {
              res = const GameDataCheck(valid: false, error: 'Choose a folder.');
            } else if (!isRooted(src)) {
              res = const GameDataCheck(valid: false, error: 'Give the full path of a folder.');
            } else {
              final found = dataSpec.requireAll.isNotEmpty ? dataSpec.requireAll : dataSpec.requireAny.take(1).toList();
              res = GameDataCheck(valid: true, resolvedRoot: src, found: found);
            }
            checked = (key, res);
            return res;
          }

          // an unticked box needs no check
          final dataCheck = copyData ? checkData() : null;
          final hasDownloads = plan.chosen.isNotEmpty;
          final manualOnlyNoCopy = !hasDownloads && !copyData;
          final downloadPage = resolveReleasePageUrl(
            page: plan.manifest.client?.page ?? (plan.manifest.steamApp > 0 ? plan.manifest.storePage : null),
            spec: plan.manifest.source,
          );
          final canInstall = !copyData || (dataCheck?.valid ?? false);

          void openDownloadPage() {
            if (downloadPage != null && openPage != null) {
              openPage(downloadPage);
              close();
            }
          }

          ({String text, bool error}) dataStatus() {
            if (dataSpec == null) {
              return (text: '', error: false);
            }
            if (!copyData) {
              if (candidates.length == 1) {
                return (text: '1 local folder detected. Tick to copy.', error: false);
              }
              if (candidates.length > 1) {
                return (text: '${candidates.length} local folders detected. Tick to choose one or browse.', error: false);
              }
              final req = dataSpec.requirementSummary();
              return (text: req.isEmpty ? '' : 'Needs: $req', error: false);
            }
            if (dataCheck != null && dataCheck.valid) {
              final foundText = dataCheck.found.isNotEmpty ? dataCheck.found.join(', ') : dataSpec.requirementSummary();
              return (text: 'Ready: $foundText', error: false);
            }
            return (text: dataCheck?.error ?? 'Choose a folder.', error: true);
          }

          void refreshCandidates(String nextTarget) {
            if (nextTarget != candidatesAt) {
              candidatesAt = nextTarget;
              candidates = candidatesFor(nextTarget);
            }
            if (!userEditedDataPath && dataPath.text.trim().isEmpty && candidates.isNotEmpty) {
              dataPath.text = candidates.first.path;
            }
          }

          // A typed path: the local installs and the folder check follow once the typing pauses, not at every key.
          void typed() {
            typing?.cancel();
            typing = Timer(officialTypingPause, () {
              if (ctx.mounted) {
                set(() => refreshCandidates(path.text.trim()));
              }
            });
          }

          void install() {
            final liveTarget = path.text.trim();
            final liveData = copyData ? checkData(fresh: true) : null;
            if (copyData && !(liveData?.valid ?? false)) {
              // the fresh answer is shown
              set(() {});
              return;
            }
            final why = check?.call(liveTarget);
            if (why != null) {
              set(() => note = why);
              return;
            }
            plan
              ..copyGameData = dataSpec != null && copyData
              ..gameDataSource = (dataSpec != null && copyData) ? dataPath.text.trim() : '';
            close(liveTarget);
          }

          Future<void> browse() async {
            final f = await pickFolder!();
            if (f != null && ctx.mounted) {
              set(() {
                final next = targetFor?.call(f) ?? pjoin(f, plan.folder);
                path.text = next;
                note = '';
                checked = null;
                refreshCandidates(next);
              });
            }
          }

          Future<void> browseData() async {
            final picker = pickDataFolder ?? pickFolder;
            if (picker == null) {
              return;
            }
            final f = await picker();
            if (f != null && ctx.mounted) {
              set(() {
                dataPath.text = f;
                userEditedDataPath = true;
                checked = null;
              });
            }
          }

          void pickDetected(BuildContext bx) {
            final b = bx.findRenderObject() as RenderBox?;
            if (b == null || candidates.isEmpty) {
              return;
            }
            final curNorm = pnorm(dataPath.text.trim());
            final anchorRect = b.localToGlobal(Offset.zero) & b.size;
            showMenuAt(
              bx,
              b.localToGlobal(Offset(0, b.size.height + 2)),
              <MenuEntry>[
                for (final (idx, cand) in candidates.indexed)
                  MenuEntry(
                    '${cand.label} (${cand.path})',
                    key: ValueKey<String>('official:data-candidate:$idx'),
                    checked: curNorm.isNotEmpty && curNorm == pnorm(cand.path),
                    raw: true,
                    onTap: () => set(() {
                      dataPath.text = cand.path;
                      userEditedDataPath = true;
                      checked = null;
                    }),
                  ),
              ],
              minWidth: 320,
              anchorRect: anchorRect,
              openerToken: bx,
            );
          }

          final ds = dataStatus();
          final hasDataPicker = (pickDataFolder ?? pickFolder) != null;
          final diskText = plan.diskLine();

          if (look != null) {
            final k = OldInk.of(ctx, look);
            final options = OldOptionList.of(planRows);
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: FlexMiddleColumn(
                minMiddle: copyData ? 60 : officialListMin,
                top: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (!manualOnlyNoCopy) ...<Widget>[
                      OldText(headingText('Install to', hs), look: look, color: k.gold, size: 11),
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: SkinField(
                              key: const ValueKey<String>('official:path'),
                              controller: path,
                              maxLength: 400,
                              heightPx: 24,
                              onChanged: (_) => set(() {
                                note = '';
                                typed();
                              }),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SkinButton(
                            key: const ValueKey<String>('dialog-button:Browse...'),
                            label: 'Browse...',
                            minWidth: 80,
                            heightPx: 24,
                            onTap: pickFolder == null ? null : browse,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      OldLines(
                        note.isNotEmpty ? note : free(curTarget),
                        key: const ValueKey<String>('official:note'),
                        look: look,
                        color: note.isNotEmpty ? OldInk.error : k.dim,
                        size: 11,
                        maxLines: 3,
                      ),
                      const SizedBox(height: 6),
                    ],
                    OldText(headingText('Options', hs), look: look, color: k.gold, size: 11),
                    const SizedBox(height: 4),
                  ],
                ),
                middle: OldOptions(
                  key: const ValueKey<String>('official:options'),
                  look: look,
                  options: options,
                  onRow: (r) {
                    if (r.kind == 'client') {
                      if (r.index != plan.client) {
                        reopen = r.index;
                        close();
                      }
                    } else if (r.kind == 'extra' && r.enabled) {
                      plan.tick(r.index, !r.checked);
                    }
                  },
                  onLink: openPage == null ? null : (r) => openPage(r.page!),
                ),
                bottom: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const SizedBox(height: 6),
                    if (hasDownloads && plan.extras.isNotEmpty) ...<Widget>[
                      OldLines(plan.downloadLine(), key: const ValueKey<String>('official:download'), look: look, color: k.white, size: 11, maxLines: 2),
                      if (diskText.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        OldLines(diskText, key: const ValueKey<String>('official:disk'), look: look, color: k.white, size: 11, maxLines: 2),
                      ],
                    ],
                    if (dataSpec != null) ...<Widget>[
                      const SizedBox(height: 5),
                      CheckLabel(
                        'Copy game files from existing folder',
                        key: const ValueKey<String>('official:data-copy'),
                        checked: copyData,
                        onChanged: (v) => set(() {
                          copyData = v;
                          checked = null;
                        }),
                      ),
                      if (copyData) ...<Widget>[
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: SkinField(
                                key: const ValueKey<String>('official:data-path'),
                                controller: dataPath,
                                maxLength: 400,
                                heightPx: 24,
                                showEnd: true,
                                onChanged: (_) => set(() {
                                  userEditedDataPath = true;
                                  typed();
                                }),
                              ),
                            ),
                            if (candidates.isNotEmpty) ...<Widget>[
                              const SizedBox(width: 6),
                              Builder(
                                builder: (bx) => SkinButton(
                                  key: const ValueKey<String>('official:data-detected'),
                                  label: 'Detected...',
                                  minWidth: 74,
                                  heightPx: 24,
                                  onTap: () => pickDetected(bx),
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                            SkinButton(
                              key: const ValueKey<String>('official:data-browse'),
                              label: 'Browse...',
                              minWidth: 74,
                              heightPx: 24,
                              onTap: hasDataPicker ? browseData : null,
                            ),
                          ],
                        ),
                        if (ds.text.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 3),
                          OldLines(
                            ds.text,
                            key: const ValueKey<String>('official:data-status'),
                            look: look,
                            color: ds.error ? OldInk.error : k.dim,
                            size: 11,
                            maxLines: 2,
                          ),
                        ],
                      ],
                    ],
                    for (final (i, n) in plan.notes.indexed) ...<Widget>[
                      SizedBox(height: i == 0 ? 6 : 3),
                      OldNote(
                        key: ValueKey<String>('official:notice:$i'),
                        look: look,
                        parts: [for (final x in noteParts(n)) (x.$1, x.$2 != null && x.$2!.startsWith('https://') ? x.$2 : null)],
                        onLink: (target) => openPage?.call(target),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        if (manualOnlyNoCopy)
                          SkinButton(
                            key: const ValueKey<String>('dialog-button:Open download page'),
                            label: 'Open download page',
                            kind: ButtonKind.primary,
                            minWidth: 140,
                            heightPx: 24,
                            onTap: downloadPage != null && openPage != null ? openDownloadPage : null,
                          )
                        else
                          SkinButton(
                            key: const ValueKey<String>('dialog-button:Install'),
                            label: 'Install',
                            kind: ButtonKind.primary,
                            minWidth: 80,
                            heightPx: 24,
                            onTap: canInstall ? install : null,
                          ),
                        const SizedBox(width: 8),
                        SkinButton(
                          key: const ValueKey<String>('dialog-button:Cancel'),
                          label: 'Cancel',
                          minWidth: 80,
                          heightPx: 24,
                          onTap: close,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }

          Widget optionItem(InstallRow r, {required bool first}) {
            switch (r.kind) {
              case 'heading':
                return Padding(
                  padding: EdgeInsets.only(top: first ? 0 : m.px(6), bottom: m.px(3)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Label(r.text, style: t.secondary.copyWith(fontWeight: FontWeight.w700), color: c.textMuted),
                      SizedBox(height: m.px(0.5)),
                      SizedBox(height: 1, child: ColoredBox(color: c.separator)),
                    ],
                  ),
                );
              case 'note':
                return Padding(
                  padding: EdgeInsets.only(left: m.px(23), top: m.px(1)),
                  child: PText(r.text, style: t.secondary.copyWith(color: c.textMuted), softWrap: true),
                );
              case 'link':
                return Padding(
                  padding: EdgeInsets.only(left: m.px(23), top: m.px(1), bottom: m.px(1)),
                  child: HoverTip(
                    message: () => r.page,
                    child: Interactive(
                      key: ValueKey<String>(r.forExtra ? 'official:extra-link:${r.index}:${r.page ?? r.text}' : 'official:link:${r.page ?? r.text}'),
                      cursor: r.page != null && openPage != null ? SystemMouseCursors.click : MouseCursor.defer,
                      onTap: r.page == null || openPage == null ? null : () => openPage(r.page!),
                      builder: (ctx, s) => Label(
                        r.text,
                        style: t.secondary.copyWith(
                          decoration: s == Pointer.rest ? TextDecoration.none : TextDecoration.underline,
                          decorationColor: c.link,
                        ),
                        color: s == Pointer.rest ? c.textSecondary : c.link,
                        ellipsis: true,
                        raw: true,
                      ),
                    ),
                  ),
                );
              case 'web':
                return KeyTap(
                  onTap: r.page == null
                      ? null
                      : () {
                          openPage?.call(r.page!);
                        },
                  child: Padding(
                    padding: EdgeInsets.only(left: m.px(23), top: m.px(1), bottom: m.px(1)),
                    child: HoverTip(
                      message: () => r.page,
                      child: Interactive(
                        key: ValueKey<String>('official:web:${r.text}'),
                        cursor: r.page != null && openPage != null ? SystemMouseCursors.click : MouseCursor.defer,
                        onTap: r.page == null || openPage == null ? null : () => openPage(r.page!),
                        builder: (ctx, s) => Row(
                          children: <Widget>[
                            Expanded(
                              child: Label(
                                r.text,
                                style: t.body.copyWith(
                                  decoration: s == Pointer.rest ? TextDecoration.none : TextDecoration.underline,
                                  decorationColor: c.link,
                                ),
                                color: c.link,
                                ellipsis: true,
                              ),
                            ),
                            SizedBox(width: m.px(8)),
                            Label(r.size, style: t.secondary, color: c.textMuted),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              default:
                final client = r.kind == 'client';
                void tap() {
                  if (client) {
                    if (r.index != plan.client) {
                      reopen = r.index;
                      close();
                    }
                  } else if (r.enabled) {
                    plan.tick(r.index, !r.checked);
                  }
                }

                Widget line = GestureDetector(
                  key: ValueKey<String>('official:${r.kind}:${r.text}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: tap,
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: m.px(1.5)),
                    child: Row(
                      children: <Widget>[
                        if (client) RadioMark(on: r.checked) else CheckBox(checked: r.checked, onChanged: r.enabled ? (_) => tap() : null),
                        SizedBox(width: m.px(10)),
                        Expanded(child: Label(r.text, style: t.body, color: r.enabled ? c.text : c.textDisabled, ellipsis: true)),
                        SizedBox(width: m.px(8)),
                        Label(r.size, key: ValueKey<String>('official:size:${r.text}'), style: t.body, color: c.textMuted),
                      ],
                    ),
                  ),
                );
                // Tab reaches a client row, which comes into view (08 GD5a)
                line = KeyTap(onTap: client ? tap : null, child: line);
                if (r.page != null && r.page!.isNotEmpty) {
                  line = HoverTip(message: () => r.page, child: line);
                }
                return line;
            }
          }

          Widget noticeWidget(int i, String n) {
            final parts = noteParts(n);
            final full = parts.map((x) => x.$1).join();
            final link = parts.where((x) => x.$2 != null && x.$2!.startsWith('https://')).firstOrNull;
            final style = t.secondary.copyWith(color: c.textMuted);
            if (link != null && full.contains(link.$1)) {
              final at = full.indexOf(link.$1);
              return InlineLinkText(
                key: ValueKey<String>('official:notice:$i'),
                before: full.substring(0, at),
                link: link.$1,
                after: full.substring(at + link.$1.length),
                style: style,
                linkColor: c.link,
                onTap: () => openPage?.call(link.$2!),
                wrap: true,
              );
            }
            return PText(full, key: ValueKey<String>('official:notice:$i'), style: style, softWrap: true);
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(m.px(20), m.px(10), m.px(20), m.px(14)),
            child: FlexMiddleColumn(
              minMiddle: m.px(copyData ? 60 : officialListMin),
              top: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (!manualOnlyNoCopy) ...<Widget>[
                    PText(headingText('Install to', hs), style: t.bodyBold.copyWith(color: c.textSecondary), softWrap: true),
                    SizedBox(height: m.px(4)),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: SkinField(
                            key: const ValueKey<String>('official:path'),
                            controller: path,
                            maxLength: 400,
                            heightPx: m.px(22),
                            onChanged: (_) => set(() {
                              note = '';
                              typed();
                            }),
                          ),
                        ),
                        SizedBox(width: m.px(10)),
                        SkinButton(
                          key: const ValueKey<String>('dialog-button:Browse...'),
                          label: 'Browse...',
                          minWidth: 80,
                          heightPx: m.px(22),
                          onTap: pickFolder == null ? null : browse,
                        ),
                      ],
                    ),
                    SizedBox(height: m.px(4)),
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: m.px(15)),
                      child: PText(
                        note.isNotEmpty ? note : free(path.text.trim()),
                        key: const ValueKey<String>('official:note'),
                        style: t.secondary.copyWith(color: note.isNotEmpty ? c.danger : c.textMuted),
                        softWrap: true,
                      ),
                    ),
                    SizedBox(height: m.px(10)),
                  ],
                  PText(headingText('Options', hs), style: t.bodyBold.copyWith(color: c.textSecondary), softWrap: true),
                  SizedBox(height: m.px(4)),
                ],
              ),
              middle: ListWell(
                key: const ValueKey<String>('official:options'),
                decoration: BoxDecoration(color: c.list, borderRadius: BorderRadius.circular(m.radiusCard)),
                child: ScrollLane(
                  barKey: const ValueKey<String>('official:options:bar'),
                  builder: (ctx, ctl) => SingleChildScrollView(
                    key: const ValueKey<String>('official:options:scroll'),
                    controller: ctl,
                    padding: EdgeInsets.symmetric(horizontal: m.px(10), vertical: m.px(6)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (final (idx, r) in planRows.indexed) optionItem(r, first: idx == 0),
                      ],
                    ),
                  ),
                ),
              ),
              bottom: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (hasDownloads) ...<Widget>[
                    SizedBox(height: m.px(8)),
                    PText(plan.downloadLine(), key: const ValueKey<String>('official:download'), style: t.body.copyWith(color: c.textSecondary), softWrap: true),
                    if (diskText.isNotEmpty) ...<Widget>[
                      SizedBox(height: m.px(2)),
                      PText(diskText, key: const ValueKey<String>('official:disk'), style: t.body.copyWith(color: c.textSecondary), softWrap: true),
                    ],
                  ],
                  if (dataSpec != null) ...<Widget>[
                    SizedBox(height: m.px(6)),
                    CheckLabel(
                      'Copy game files from existing folder',
                      key: const ValueKey<String>('official:data-copy'),
                      checked: copyData,
                      onChanged: (v) => set(() {
                        copyData = v;
                        checked = null;
                      }),
                    ),
                    if (copyData) ...<Widget>[
                      SizedBox(height: m.px(4)),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: SkinField(
                              key: const ValueKey<String>('official:data-path'),
                              controller: dataPath,
                              maxLength: 400,
                              heightPx: m.px(22),
                              showEnd: true,
                              onChanged: (_) => set(() {
                                userEditedDataPath = true;
                                typed();
                              }),
                            ),
                          ),
                          if (candidates.isNotEmpty) ...<Widget>[
                            SizedBox(width: m.px(6)),
                            Builder(
                              builder: (bx) => SkinButton(
                                key: const ValueKey<String>('official:data-detected'),
                                label: 'Detected...',
                                minWidth: 74,
                                heightPx: m.px(22),
                                onTap: () => pickDetected(bx),
                              ),
                            ),
                          ],
                          SizedBox(width: m.px(6)),
                          SkinButton(
                            key: const ValueKey<String>('official:data-browse'),
                            label: 'Browse...',
                            minWidth: 74,
                            heightPx: m.px(22),
                            onTap: hasDataPicker ? browseData : null,
                          ),
                        ],
                      ),
                      if (ds.text.isNotEmpty) ...<Widget>[
                        SizedBox(height: m.px(3)),
                        PText(
                          ds.text,
                          key: const ValueKey<String>('official:data-status'),
                          style: t.secondary.copyWith(color: ds.error ? c.danger : c.textMuted),
                          softWrap: true,
                        ),
                      ],
                    ],
                  ],
                  for (final (i, n) in plan.notes.indexed) ...<Widget>[
                    SizedBox(height: m.px(i == 0 ? 6 : 3)),
                    noticeWidget(i, n),
                  ],
                  SizedBox(height: m.px(12)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      if (manualOnlyNoCopy)
                        SkinButton(
                          key: const ValueKey<String>('dialog-button:Open download page'),
                          label: 'Open download page',
                          kind: ButtonKind.primary,
                          minWidth: 140,
                          heightPx: m.px(22),
                          onTap: downloadPage != null && openPage != null ? openDownloadPage : null,
                        )
                      else
                        SkinButton(
                          key: const ValueKey<String>('dialog-button:Install'),
                          label: 'Install',
                          kind: ButtonKind.primary,
                          minWidth: 83,
                          heightPx: m.px(22),
                          onTap: canInstall ? install : null,
                        ),
                      SizedBox(width: m.px(8)),
                      SkinButton(
                        key: const ValueKey<String>('dialog-button:Cancel'),
                        label: 'Cancel',
                        minWidth: 77,
                        heightPx: m.px(22),
                        onTap: close,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
  final again = reopen;
  final edited = path.text.trim();
  final editedData = dataPath.text.trim();
  final prevFolder = plan.folder;
  typing?.cancel();
  path.dispose();
  dataPath.dispose();
  if (again >= 0 && context.mounted) {
    plan
      ..copyGameData = copyData
      ..gameDataSource = userEditedDataPath ? editedData : '';
    plan.chooseClient(again);
    final root = pdir(edited.isEmpty ? target : edited);
    final String nextTarget;
    if (edited.isEmpty || edited == target || (pname(edited) == prevFolder && root.isNotEmpty)) {
      nextTarget = root.isNotEmpty ? (targetFor?.call(root) ?? pjoin(root, plan.folder)) : target;
    } else {
      nextTarget = edited;
    }
    return showOfficialInstall(
      context,
      plan,
      target: nextTarget,
      free: free,
      pickFolder: pickFolder,
      pickDataFolder: pickDataFolder,
      openFolder: openFolder,
      openPage: openPage,
      check: check,
      targetFor: targetFor,
      dataCandidatesFor: dataCandidatesFor,
      validateData: validateData,
    );
  }
  return r;
}

/// GD6 License: the title, the text read from the maker's page, Open license page, I Agree / I Disagree.
Future<bool> showLicense(BuildContext context, String title, Future<List<String>> lines, {VoidCallback? openPage}) async {
  var text = <String>['Loading the license ...'];
  var loaded = false;
  final r = await showWindowDialog<bool>(
    context,
    name: 'license',
    width: 440,
    height: 353,
    title: 'License',
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, set) {
        if (!loaded) {
          loaded = true;
          unawaited(
            lines.then((l) {
              if (ctx.mounted) {
                set(() => text = l.isEmpty ? <String>['The license page gave no text. Open it to read it.'] : l);
              }
            }, onError: (Object e) {
              logFailure('License text', e);
              if (ctx.mounted) {
                set(() => text = <String>['The license could not be loaded.']);
              }
            }),
          );
        }
        final p = Place(ctx);
        return Stack(
          children: <Widget>[
            p.text(20, 47, title, kind: DText.bold, w: 400),
            p.box(20, 61, 420, 290, [for (final l in text) (l, DText.sec)], key: const ValueKey<String>('license:text')),
            // wide enough for their labels in every skin (80 px cut "I Disagree", 130 px cut "Open license page" in 2003)
            p.button(20, 170, 322, 'Open license page', onTap: openPage),
            p.button(236, 326, 322, licenceAgree, primary: true, onTap: () => close(true)),
            p.button(334, 420, 322, licenceDisagree, onTap: () => close(false)),
          ],
        );
      },
    ),
  );
  return r ?? false;
}

/// GD7 Preparing to play: one line and Cancel; [until] closes it.
Future<bool> showPreparing(BuildContext context, String game, {Future<void>? until}) async {
  // the body is built again at every rebuild: the end of the wait closes the window once
  var waiting = false;
  final r = await showWindowDialog<bool>(
    context,
    name: 'preparing',
    width: 350,
    height: 119,
    title: '$game - reHLSW',
    body: (ctx, close) {
      if (!waiting) {
        waiting = true;
        unawaited(until?.then((_) => close(true), onError: (Object _) => close(false)));
      }
      final p = Place(ctx);
      return Stack(
        children: <Widget>[
          p.text(20, 47, 'Preparing to play $game.', kind: DText.sec, w: 310),
          p.button(250, 330, 88, 'Cancel', onTap: () => close(false)),
        ],
      );
    },
  );
  return r ?? false;
}

List<(String, DText)> _logLines(JobState job) => [for (final l in job.log) (l.text, l.error ? DText.red : DText.sec)];

/// Esc and the title bar's close button of a job's window (08 GD8a): what its button does, Cancel while the job runs
/// (the window stays and tells the outcome), Close when it is done.
VoidCallback _jobEscape(JobState job, void Function()? Function() close) => () {
  if (job.done) {
    close()?.call();
  } else {
    job.cancel();
  }
};

/// Completion state shown inside [showProgress] once installation finishes cleanly.
class InstallCompletion {
  const InstallCompletion({
    required this.headline,
    this.folder = '',
    this.canLaunch = false,
    this.showOpenFolder = false,
    this.note = '',
    this.releaseUrl,
    this.onLaunch,
  });

  final String headline;
  final String folder;
  final bool canLaunch;
  final bool showOpenFolder;
  final String note;
  final String? releaseUrl;
  final VoidCallback? onLaunch;
}

String _shortReleaseUrl(String url) => url.startsWith('https://') ? url.substring(8) : url;

/// GD8 Installing GAME: status, progress, Cancel (Close / Launch / Open folder when done), the content host, the log.
/// When [completion] is provided and installation finishes cleanly, keeps the dialog open in a clear completion state
/// showing the install folder and either Launch + Close (when the executable exists) or the manual note, clickable
/// release link, Open folder + Close (when the executable is manual or absent).
/// When [openFolder] is given without [completion], shows "Open install folder" once installation succeeds.
/// When [openPage] is given, clicking the content host box opens the release or provider page.
/// When [closeOnSuccess] is true, closes automatically once the job finishes without error.
Future<void> showProgress(
  BuildContext context,
  String game,
  JobState job, {
  VoidCallback? openFolder,
  void Function(String url)? openPage,
  bool closeOnSuccess = false,
  ValueListenable<InstallCompletion?>? completion,
}) {
  void Function()? closer;
  final listenable = completion == null ? job : Listenable.merge(<Listenable>[job, completion]);
  return showWindowDialog<void>(
    context,
    name: 'progress',
    width: 392,
    height: 492,
    minSize: const Size(392, 360),
    belowTitleBar: true,
    title: 'Installing $game',
    onEscape: _jobEscape(job, () => closer),
    body: (ctx, close) => ListenableBuilder(
      listenable: listenable,
      builder: (ctx, _) {
        closer = close;
        final p = Place(ctx, fixed: true);
        final c = p.c, m = p.m, t = p.t;
        final look = p.look;
        final hostUrl = resolveReleasePageUrl(page: job.hostUrl, host: job.host);
        final succeeded = job.done && job.problem == null;
        if (closeOnSuccess && succeeded) {
          scheduleMicrotask(close);
        }
        final comp = succeeded ? completion?.value : null;
        final releaseUrl = comp?.releaseUrl;
        final hasLink = releaseUrl != null && releaseUrl.isNotEmpty && openPage != null;
        final hasNote = comp != null && comp.note.isNotEmpty;
        final hasManual = comp != null && !comp.canLaunch && (hasNote || hasLink);
        final statusText = job.done && job.problem != null
            ? job.problem!
            : (comp != null && comp.headline.isNotEmpty ? comp.headline : job.status);
        final showFolderLine = comp != null && comp.folder.isNotEmpty;
        final btnH = look != null ? 24.0 : m.px(22);

        Widget actionBtn(String label, {required double minWidth, bool primary = false, VoidCallback? onTap}) => SkinButton(
          key: ValueKey<String>('dialog-button:$label'),
          label: label,
          kind: primary ? ButtonKind.primary : ButtonKind.normal,
          minWidth: minWidth,
          heightPx: btnH,
          onTap: onTap,
        );

        final List<Widget> actionRowChildren;
        if (!job.done) {
          actionRowChildren = <Widget>[
            const Spacer(),
            actionBtn('Cancel', minWidth: 90, onTap: job.cancel),
          ];
        } else if (comp != null && comp.canLaunch) {
          actionRowChildren = <Widget>[
            if (comp.showOpenFolder && openFolder != null) actionBtn('Open folder', minWidth: 120, onTap: openFolder),
            const Spacer(),
            actionBtn('Launch', minWidth: 90, primary: true, onTap: () {
              comp.onLaunch?.call();
              close();
            }),
            SizedBox(width: look != null ? 8 : m.px(8)),
            actionBtn('Close', minWidth: 90, onTap: close),
          ];
        } else if (comp != null) {
          final showFolderBtn = comp.showOpenFolder && openFolder != null;
          actionRowChildren = <Widget>[
            const Spacer(),
            if (showFolderBtn) ...<Widget>[
              actionBtn('Open folder', minWidth: 120, primary: true, onTap: openFolder),
              SizedBox(width: look != null ? 8 : m.px(8)),
            ],
            actionBtn('Close', minWidth: 90, primary: !showFolderBtn && look == null, onTap: close),
          ];
        } else {
          // Legacy direct caller without completion state.
          actionRowChildren = <Widget>[
            if (succeeded && openFolder != null) actionBtn('Open install folder', minWidth: 150, onTap: openFolder),
            const Spacer(),
            // the old window's Close was no default button
            actionBtn('Close', minWidth: 90, primary: look == null, onTap: close),
          ];
        }

        final Widget statusWidget;
        final Widget? detailWidget;
        final Widget? folderWidget;
        final Widget? manualNoteWidget;
        final Widget? releaseLinkWidget;
        final Widget hostLabelWidget;

        if (look != null) {
          final k = OldInk.of(ctx, look);
          final statusCol = job.done && job.problem != null ? OldInk.error : (comp != null ? k.base : k.dim);
          statusWidget = OldLines(statusText, key: const ValueKey<String>('progress:status'), look: look, color: statusCol, size: 13, maxLines: 3);
          detailWidget = !job.done && job.detail.isNotEmpty
              ? OldLines(job.detail, key: const ValueKey<String>('progress:detail'), look: look, color: k.dim, size: 13, maxLines: 2, raw: true)
              : null;
          folderWidget = showFolderLine
              ? OldLines('Folder: ${comp.folder}', key: const ValueKey<String>('progress:folder'), look: look, color: k.dim, size: 11, maxLines: 3)
              : null;
          manualNoteWidget = hasManual && hasNote
              ? OldLines(comp.note, key: const ValueKey<String>('progress:manual-note'), look: look, color: k.dim, size: 11, maxLines: 4, raw: true)
              : null;
          if (hasManual && hasLink) {
            Widget link = Interactive(
              key: const ValueKey<String>('progress:release-link'),
              cursor: SystemMouseCursors.click,
              onTap: () => openPage(releaseUrl),
              builder: (ctx, _) => OldNote(
                look: look,
                parts: <(String, String?)>[(_shortReleaseUrl(releaseUrl), releaseUrl)],
                raw: true,
              ),
            );
            if (Overlay.maybeOf(ctx) != null) {
              link = HoverTip(message: () => releaseUrl, child: link);
            }
            releaseLinkWidget = link;
          } else {
            releaseLinkWidget = null;
          }
          hostLabelWidget = OldText('Content hosting provided by:', look: look, color: k.dim, size: 11);
        } else {
          final statusStyle = (comp != null ? t.bodyBold : t.body).copyWith(
            color: job.done && job.problem != null ? c.danger : (comp != null ? c.text : c.textSecondary),
          );
          statusWidget = PText(statusText, key: const ValueKey<String>('progress:status'), style: statusStyle, softWrap: true);
          detailWidget = !job.done && job.detail.isNotEmpty
              ? PText(job.detail, key: const ValueKey<String>('progress:detail'), style: t.body.copyWith(color: c.textSecondary), softWrap: true, raw: true)
              : null;
          folderWidget = showFolderLine
              ? PText('Folder: ${comp.folder}', key: const ValueKey<String>('progress:folder'), style: t.secondary.copyWith(color: c.textMuted), softWrap: true)
              : null;
          manualNoteWidget = hasManual && hasNote
              ? PText(comp.note, key: const ValueKey<String>('progress:manual-note'), style: t.secondary.copyWith(color: c.textMuted), softWrap: true, raw: true)
              : null;
          if (hasManual && hasLink) {
            Widget link = Interactive(
              key: const ValueKey<String>('progress:release-link'),
              cursor: SystemMouseCursors.click,
              onTap: () => openPage(releaseUrl),
              builder: (ctx, s) {
                final active = s != Pointer.rest;
                return PText(
                  _shortReleaseUrl(releaseUrl),
                  style: t.secondary.copyWith(
                    color: active ? c.link : c.textMuted,
                    decoration: active ? TextDecoration.underline : TextDecoration.none,
                    decorationColor: c.link,
                  ),
                  softWrap: true,
                  raw: true,
                );
              },
            );
            if (Overlay.maybeOf(ctx) != null) {
              link = HoverTip(message: () => releaseUrl, child: link);
            }
            releaseLinkWidget = link;
          } else {
            releaseLinkWidget = null;
          }
          hostLabelWidget = PText('Content hosting provided by:', style: t.secondary.copyWith(color: c.textMuted), softWrap: true);
        }

        return Padding(
          padding: look != null
              ? const EdgeInsets.fromLTRB(20, 10, 20, 18)
              : EdgeInsets.fromLTRB(m.px(20), m.px(12), m.px(20), m.px(18)),
          child: FlexMiddleColumn(
            minMiddle: look != null ? 60 : m.px(60),
            top: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                statusWidget,
                SizedBox(height: look != null ? 5 : m.px(8)),
                p.progressBar(job.fraction, key: const ValueKey<String>('progress:bar'), blocks: true),
                if (detailWidget != null) ...<Widget>[
                  SizedBox(height: look != null ? 8 : m.px(8)),
                  detailWidget,
                ],
                if (folderWidget != null) ...<Widget>[
                  SizedBox(height: look != null ? 8 : m.px(8)),
                  folderWidget,
                ],
                if (manualNoteWidget != null) ...<Widget>[
                  SizedBox(height: look != null ? 4 : m.px(4)),
                  manualNoteWidget,
                ],
                if (releaseLinkWidget != null) ...<Widget>[
                  SizedBox(height: look != null ? 4 : m.px(4)),
                  releaseLinkWidget,
                ],
                SizedBox(height: look != null ? 10 : m.px(10)),
                Row(children: actionRowChildren),
                SizedBox(height: look != null ? 12 : m.px(12)),
                hostLabelWidget,
                SizedBox(height: look != null ? 4 : m.px(4)),
                SizedBox(
                  height: look != null ? 56 : m.px(55),
                  child: p.hostBox(
                    job.host,
                    label: job.hostLabel,
                    url: hostUrl,
                    onOpen: hostUrl != null && openPage != null ? () => openPage(hostUrl) : null,
                  ),
                ),
                SizedBox(height: look != null ? 9 : m.px(9)),
              ],
            ),
            middle: p.logBox(_logLines(job), key: const ValueKey<String>('progress:log')),
            bottom: const SizedBox.shrink(),
          ),
        );
      },
    ),
  );
}

/// Shows an actionable dialog when a game entry's executable is missing on disk.
Future<void> showMissingExecutable(
  BuildContext context, {
  required String title,
  required String message,
  String note = '',
  String? releaseUrl,
  VoidCallback? openFolder,
  void Function(String url)? openPage,
}) {
  final hasNote = note.trim().isNotEmpty;
  final hasLink = releaseUrl != null && releaseUrl.trim().isNotEmpty && openPage != null;
  var y = 48.0;
  final msgY = y;
  y += 38.0;
  final noteY = y;
  if (hasNote) {
    y += 34.0;
  }
  final linkY = y;
  if (hasLink) {
    y += 22.0;
  }
  final by = y + 18.0;
  final height = by + 31.0;

  return showWindowDialog<void>(
    context,
    name: 'missing-exe',
    width: 440,
    height: height,
    title: title.trim().isNotEmpty ? title : 'Launch',
    body: (ctx, close) {
      final p = Place(ctx);
      return Stack(
        children: <Widget>[
          p.lines(20, msgY, message, w: 400, maxLines: 2, kind: DText.sec, key: const ValueKey<String>('missing-exe:message')),
          if (hasNote)
            p.lines(20, noteY, note, w: 400, maxLines: 2, kind: DText.dim, key: const ValueKey<String>('missing-exe:note'), raw: true),
          if (hasLink)
            p.linkLine(
              20,
              linkY,
              _shortReleaseUrl(releaseUrl),
              w: 400,
              url: releaseUrl,
              onTap: () => openPage(releaseUrl),
              key: const ValueKey<String>('missing-exe:link'),
              kind: DText.dim,
              raw: true,
            ),
          if (openFolder != null) p.button(200, 332, by, 'Open folder', primary: true, onTap: openFolder),
          p.button(340, 420, by, 'Close', primary: openFolder == null && p.look == null, onTap: close),
        ],
      );
    },
  );
}

/// GD9 Uninstalling GAME: status, progress, Cancel (Close when done), the log with the folder. Cancel, Esc and the system
/// close stop the uninstall between files and the window stays to tell it (GD9b, 13 S52m).
Future<void> showUninstall(BuildContext context, String game, JobState job) {
  void Function()? closer;
  return showWindowDialog<void>(
    context,
    name: 'uninstall',
    width: 392,
    height: 332,
    title: 'Uninstalling $game',
    onEscape: _jobEscape(job, () => closer),
    fixed: true,
    body: (ctx, close) => ListenableBuilder(
      listenable: job,
      builder: (ctx, _) {
        closer = close;
        final p = Place(ctx, fixed: true);
        return Stack(
          children: <Widget>[
            p.text(20, 47, job.problem ?? job.status, kind: job.problem != null ? DText.red : DText.sec, w: 352, key: const ValueKey<String>('uninstall:status')),
            p.progress(20, 372, 75, job.fraction, blocks: true),
            if (job.done) p.button(282, 372, 131, 'Close', primary: true, onTap: close) else p.button(282, 372, 131, 'Cancel', onTap: job.cancel),
            p.box(20, 152, 372, 314, _logLines(job), key: const ValueKey<String>('uninstall:log')),
          ],
        );
      },
    ),
  );
}

/// GD10 Install log - GAME: the problem in danger, the log, Copy to clipboard, Close.
Future<void> showProblemLog(BuildContext context, String game, String problem, JobState job) => showWindowDialog<void>(
  context,
  name: 'problem-log',
  width: 560,
  height: 353,
  title: 'Install log - $game',
  body: (ctx, close) {
    final p = Place(ctx);
    return Stack(
      children: <Widget>[
        p.text(20, 47, problem, kind: DText.red, w: 520, key: const ValueKey<String>('problem:text')),
        p.box(20, 61, 540, 290, _logLines(job), key: const ValueKey<String>('problem:log')),
        p.button(326, 451, 322, 'Copy to clipboard', onTap: () => unawaited(Clipboard.setData(ClipboardData(text: '$problem\r\n${job.text}')))),
        p.button(458, 540, 322, 'Close', primary: true, onTap: close),
      ],
    );
  },
);

/// GD11 Moving library: status, progress, Cancel.
Future<void> showMoveLibrary(BuildContext context, JobState job) {
  void Function()? closer;
  return showWindowDialog<void>(
  context,
  name: 'move-library',
  width: 420,
  height: 149,
  title: 'Moving library',
  onEscape: _jobEscape(job, () => closer),
  body: (ctx, close) => ListenableBuilder(
    listenable: job,
    builder: (ctx, _) {
      closer = close;
      final p = Place(ctx);
      if (job.done && job.problem == null) {
        scheduleMicrotask(close);
      }
      return Stack(
        children: <Widget>[
          p.text(20, 47, job.problem ?? job.status, kind: job.problem != null ? DText.red : DText.sec, w: 380, key: const ValueKey<String>('move:status')),
          p.progress(20, 400, 75, job.fraction),
          p.button(320, 400, 118, job.done ? 'Close' : 'Cancel', onTap: job.done ? close : job.cancel),
        ],
      );
    },
  ),
  );
}

/// GD13 Missing component: the runtimes a game misses, each with its size; Install runs [install] for each (progress and
/// status while it downloads), Start anyway, Cancel. Returns install (all in), start or cancel; [skip] keeps "Do not ask again".
/// Cancel and Start anyway while it runs stop the download and start nothing more (GD8c); a started installer ends by itself.
Future<String> showRedist(
  BuildContext context,
  String game,
  List<RedistEntry> missing, {
  required Future<String?> Function(RedistEntry e, void Function(String status, double f) report, Future<void> cancel) install,
  required void Function(bool skip) remember,
  void Function(String url)? openPage,
  String status0 = '',
  double? frac0,
}) async {
  var skip = false;
  var busy = false;
  double? frac = frac0;
  var status = status0;
  var error = false;
  final stop = Completer<void>();
  void Function([String? value])? closer;
  void stopJob() {
    if (!stop.isCompleted) {
      stop.complete();
    }
  }

  final two = missing.length > 1;
  final h = two ? 243.0 : 174.0;
  final r = await showWindowDialog<String>(
    context,
    name: 'redist',
    width: 420,
    height: h + 17.0 * (missing.length > 2 ? missing.length - 2 : 0),
    title: 'Missing component',
    // Esc and the system close are its Cancel (13 S52m): the download stops too
    onEscape: () {
      remember(skip);
      stopJob();
      closer?.call('cancel');
    },
    body: (ctx, close) => StatefulBuilder(
      builder: (ctx, set) {
        closer = close;
        final p = Place(ctx);
        final extra = 17.0 * (missing.length > 2 ? missing.length - 2 : 0);
        final small = two ? 97.0 + extra : 79.0;
        final by = (two ? 212.0 : 143.0) + extra;
        final checkY = two ? 149.0 + extra : 102.0;
        Future<void> run() async {
          if (busy) {
            return;
          }
          remember(skip);
          set(() => busy = true);
          for (final e in missing) {
            if (stop.isCompleted) {
              return;
            }
            final err = await install(e, (s, f) {
              if (ctx.mounted && !stop.isCompleted) {
                set(() {
                  status = '$s ${e.name}';
                  frac = f;
                  error = false;
                });
              }
            }, stop.future);
            if (stop.isCompleted || !ctx.mounted) {
              return;
            }
            if (err != null) {
              set(() {
                status = '${e.name}: $err';
                error = true;
                busy = false;
              });
              return;
            }
          }
          if (!stop.isCompleted && ctx.mounted) {
            close('install');
          }
        }

        return Stack(
          children: <Widget>[
            p.text(20, 47, '$game: missing on this computer:', kind: DText.sec, w: 380, oldKind: DText.text),
            for (final (i, e) in missing.indexed)
              () {
                final text = '${e.name}  (${formatSize(e.size)})';
                final url = resolveReleasePageUrl(page: e.page, spec: e.url);
                if (openPage != null && url != null) {
                  return p.linkLine(
                    20,
                    64 + 17.0 * i,
                    text,
                    w: 380,
                    url: url,
                    onTap: () => openPage(url),
                    key: ValueKey<String>('redist:${e.key}'),
                    oldKind: DText.sec,
                  );
                }
                return p.text(20, 64 + 17.0 * i, text, w: 380, key: ValueKey<String>('redist:${e.key}'), oldKind: DText.sec);
              }(),
            // one component: the status takes the place of the note while it downloads
            if (two || status.isEmpty)
              p.text(20, small, 'Official installer, checked before it runs.', kind: DText.dim)
            else
              p.text(20, small, status, kind: error ? DText.red : DText.dim, w: 380, key: const ValueKey<String>('redist:status')),
            if (two) p.progress(20, 400, 124 + extra, frac ?? 0, key: const ValueKey<String>('redist:bar')),
            p.check(20, checkY, 'Do not ask again for this game', skip, key: const ValueKey<String>('redist:skip'), onChanged: (v) => set(() => skip = v)),
            if (two) p.text(20, checkY + 23, status, kind: error ? DText.red : DText.dim, w: 380, key: const ValueKey<String>('redist:status')),
            p.button(126, 206, by, 'Install', primary: true, onTap: busy ? null : () => unawaited(run())),
            p.button(214, 312, by, 'Start anyway', onTap: () {
              remember(skip);
              stopJob();
              close('start');
            }),
            p.button(320, 400, by, 'Cancel', onTap: () {
              remember(skip);
              stopJob();
              close('cancel');
            }),
          ],
        );
      },
    ),
  );
  stopJob();
  return r ?? 'cancel';
}
