// 08 GD14: the install windows in the Original looks are the old app's (gold blocks, host box, log, options list).
// Pixel values measured in the old pictures `themes-after/LOOK/03-games` (13-progress-done, 19b-redist-two, 09-*).
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/px2003.dart';
import 'package:rehlsw/ui/games/dialog_old.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showTextDialog;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show library;

RehlswColors colorsOf(String look) => look == 're' ? RehlswColors.dark : classicSkinThemes['$look Original']!;

Future<BuildContext> host(WidgetTester t, String look, {Size size = const Size(1000, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: colorsOf(look),
        metrics: RehlswMetrics.design,
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (c) {
                ctx = c;
                return const SizedBox.expand();
              },
            ),
          ],
        ),
      ),
    ),
  );
  return ctx;
}

Future<List<int>> pixelsOf(WidgetTester t, GlobalKey key) async {
  late List<int> out;
  await t.runAsync(() async {
    final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    final data = (await image.toByteData())!;
    out = <int>[for (var i = 0; i < data.lengthInBytes; i += 4) data.getUint32(i) >> 8];
  });
  return out;
}

void main() {
  for (final look in const <String>['2003']) {
    testWidgets('$look: Installing has the old gold block bar, host box and log, the old window size', (t) async {
      final ctx = await host(t, look);
      final job = JobState()
        ..host = 'github.com'
        ..step('Installed.', 1)
        ..say('Installed.');
      unawaited(showProgress(ctx, 'QuakeWorld', job));
      await t.pumpAndSettle();
      final bar = t.widget<OldProgress>(find.byType(OldProgress));
      expect(bar.blocks, isTrue);
      expect(find.byType(OldHost), findsOneWidget);
      expect(find.byType(OldLog), findsOneWidget);
      // the old window: 392 x 490 (the design's is 2 px taller)
      expect(t.getSize(find.byKey(const ValueKey<String>('dialog:progress'))), const Size(392, 490));
      // the bar of the old window: 352 x 22 at 20, 64
      final r = t.getRect(find.byType(OldProgress));
      final top = t.getTopLeft(find.byKey(const ValueKey<String>('dialog:progress')));
      expect(r.size, const Size(352, 22));
      expect(r.topLeft - top, const Offset(20, 64));
      // Live transfer detail sits cleanly between the bar and the button while running.
      job.step('Downloading Sauerbraten 2020-12-21 (official installer, 971 MB) ...', 0.35, detail: '120.4 / 971.0 MB (12.5 MB/s)');
      await t.pump();
      final detail = t.getRect(find.byKey(const ValueKey<String>('progress:detail')));
      final cancel = t.getRect(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      expect(detail.top, greaterThanOrEqualTo(r.bottom));
      expect(detail.bottom, lessThanOrEqualTo(cancel.top));
      expect(detail.width, 352);
    });

    testWidgets('$look: the dialog title bar has the arrow, Minimize and Close as every old window', (t) async {
      final ctx = await host(t, look);
      unawaited(showMoveLibrary(ctx, JobState()));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('caption:Minimize')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('caption:Close')), findsOneWidget);
    });

    testWidgets('$look: Missing component and Moving library keep the solid olive bar', (t) async {
      final ctx = await host(t, look);
      unawaited(showMoveLibrary(ctx, JobState()..fraction = 0.4));
      await t.pumpAndSettle();
      expect(t.widget<OldProgress>(find.byType(OldProgress)).blocks, isFalse);
    });

    testWidgets('$look: a check box with its label is the old one', (t) async {
      await host(t, look);
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(colors: colorsOf(look), child: CheckLabel('Do not ask again for this game', checked: false, onChanged: (_) {})),
        ),
      );
      expect(find.byType(PxCheck), findsOneWidget);
      expect(find.byType(CheckBox), findsNothing);
    });
  }

  testWidgets('reHLSW keeps its own parts', (t) async {
    final ctx = await host(t, 're');
    unawaited(showProgress(ctx, 'QuakeWorld', JobState()..host = 'github.com'));
    await t.pumpAndSettle();
    expect(find.byType(OldProgress), findsNothing);
    expect(find.byType(OldHost), findsNothing);
    expect(t.getSize(find.byKey(const ValueKey<String>('dialog:progress'))), const Size(392, 492));
  });

  testWidgets('2003: the gold blocks as the old picture, 8 px, 2 apart, 3 in, 34 in a full 352 px bar', (t) async {
    final key = GlobalKey();
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: classic2003Original,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: const SizedBox(width: 352, height: 22, child: OldProgress(look: '2003', fraction: 1, blocks: true)),
            ),
          ),
        ),
      ),
    );
    final px = await pixelsOf(t, key);
    int at(int x, int y) => px[y * 352 + x];
    // 13-progress-done.png, the bar at 20, 64: the sunken edge, the list colour, gold c4b550 blocks
    expect(at(0, 0), 0x282E22);
    expect(at(351, 21), 0x889180);
    expect(at(1, 1), 0x3E4637);
    expect(<int>[for (var x = 1; x < 15; x++) at(x, 3)], <int>[
      0x3E4637, 0x3E4637, 0xC4B550, 0xC4B550, 0xC4B550, 0xC4B550, 0xC4B550, 0xC4B550, 0xC4B550, 0xC4B550, 0x3E4637, 0x3E4637, 0xC4B550, 0xC4B550, //
    ]);
    expect(at(3, 2), 0x3E4637);
    expect(at(3, 18), 0xC4B550);
    expect(at(3, 19), 0x3E4637);
    expect(OldProgress.blockCount(352, 1), 34);
    expect(at(3 + 33 * 10 + 7, 10), 0xC4B550);
    expect(at(3 + 34 * 10, 10), 0x3E4637);
  });

  test('the old options list includes clickable source URL sub-lines under client and extras', () {
    final lib = library();
    final d = lib.catalog.byKey('quakeworld')!;
    final all = lib.clientsOf('quakeworld').where((m) => m.steamApp == 0).toList();
    // ezQuake + nQuake with selected client link sub-line, plus unezQuake adds one 20 px row
    final plan = InstallPlan(d, all.where((m) => m.name != 'unezQuake').toList());
    final options = OldOptionList.of(plan.rows());
    expect(options.where((o) => o.row.kind == 'link'), isEmpty);
    expect(options.expand((o) => o.sub).where((s) => s.page != null).length, 1);
    final now = InstallPlan(d, all);
    expect(all.map((m) => m.name), ['ezQuake', 'nQuake', 'unezQuake']);
    expect(OldOptionList.heightOf(OldOptionList.of(now.rows())), OldOptionList.heightOf(options) + 20);
    expect(officialHeightOld(now), officialHeightOld(plan) + 20);

    // Quake 3 has clickable source URL sub-lines under both the selected client and downloadable extras
    final q3 = lib.catalog.byKey('quake3')!;
    final q3Plan = InstallPlan(q3, lib.clientsOf('quake3').where((m) => m.steamApp == 0).toList());
    final q3Options = OldOptionList.of(q3Plan.rows());
    expect(q3Options.where((o) => o.row.kind == 'link'), isEmpty);
    expect(q3Options.expand((o) => o.sub).where((s) => s.page != null).length, 3);
  });

  testWidgets('2003 official install: a tap on an add-on row ticks it, a tap on another client reopens with it', (t) async {
    final ctx = await host(t, '2003');
    final lib = library();
    final d = lib.catalog.byKey('quake3')!;
    final plan = InstallPlan(d, lib.clientsOf('quake3').where((m) => m.steamApp == 0).toList());
    final before = plan.rows().where((r) => r.kind == 'extra' && r.checked).length;
    unawaited(showOfficialInstall(ctx, plan, target: r'C:\Games\Quake3Arena', free: (_) => '1 GB free'));
    await t.pumpAndSettle();
    final list = find.byKey(const ValueKey<String>('official:options'));
    expect(list, findsOneWidget);
    final options = OldOptionList.of(plan.rows());
    double dy = 6;
    for (final o in options) {
      if (o.row.kind == 'extra' && !o.row.checked) {
        dy += 10;
        break;
      }
      dy += o.height;
    }
    final top = t.getTopLeft(list);
    await t.tapAt(top + Offset(200, dy));
    await t.pump();
    expect(plan.rows().where((r) => r.kind == 'extra' && r.checked).length, before + 1);
  });

  test('the official layout under the list follows the old pictures (09, 09c, 09d, 09e)', () {
    // official: list ends 436, one note, no folder button: buttons 514, window 554
    var a = oldOfficialPlaces(436, 1, false);
    expect(a.notes, <double>[490]);
    expect((a.open, a.buttons, a.height), (null, 514.0, 554.0));
    // xash: list ends 284, one note, Open install folder at 346, buttons 390, window 430
    a = oldOfficialPlaces(284, 1, true);
    expect((a.open, a.buttons, a.height), (346.0, 390.0, 430.0));
    // jk2: list ends 310, two notes, folder 390, buttons 434, window 474
    a = oldOfficialPlaces(310, 2, true);
    expect(a.notes, <double>[364, 382]);
    expect((a.open, a.buttons, a.height), (390.0, 434.0, 474.0));
    // warsow: list ends 370, no notes: buttons 430, window 470
    a = oldOfficialPlaces(370, 0, false);
    expect((a.buttons, a.height), (430.0, 470.0));
  });

  for (final look in const <String>['2003']) {
    testWidgets('$look: a switch with its label is the old check box, a section title the old gold one, a choice bar the old one', (t) async {
      var on = false;
      var seg = 'LAN';
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: colorsOf(look),
            child: StatefulBuilder(
              builder: (context, set) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ToggleSwitch(value: on, label: 'My status message', onChanged: (v) => set(() => on = v)),
                  const SectionHeading('Friends & IRC can see'),
                  SizedBox(
                    width: 254,
                    child: SegmentedBar<String>(items: const <(String, String)>[('LAN', 'LAN'), ('IRC', 'IRC')], selected: seg, onChanged: (v) => set(() => seg = v)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      // no pill switch: the old check box takes the click
      expect(find.byType(PxCheck), findsOneWidget);
      await t.tap(find.text('My status message').evaluate().isEmpty ? find.byType(PxCheck) : find.text('My status message'));
      await t.pump();
      expect(on, isTrue);
      // the title is painted (capitals, gold), not a reHLSW label
      expect(find.text('Friends & IRC can see'), findsNothing);
      expect(t.getSize(find.byType(SectionHeading)).height, 16);
      // the old bar is 24 high; a click on IRC chooses it
      expect(t.getSize(find.byType(SegmentedBar<String>)).height, 24);
      await t.tap(find.byKey(const ValueKey<String>('seg:IRC')));
      await t.pump();
      expect(seg, 'IRC');
    });
  }

  for (final look in const <String>['2003', 're']) {
    testWidgets('$look: a prompt is the old dialog in the Original looks: title bar, the default button first (S98g)', (t) async {
      final ctx = await host(t, look);
      String? got;
      showTextDialog(ctx, title: 'Add a server', label: 'IP:port', ok: 'Add', onOk: (v) => got = v);
      await t.pumpAndSettle();
      final add = t.getTopLeft(find.byKey(const ValueKey<String>('dialog-button:Add')));
      final cancel = t.getTopLeft(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      if (look == 're') {
        expect(add.dx, greaterThan(cancel.dx));
        expect(find.byKey(const ValueKey<String>('caption:Minimize')), findsNothing);
      } else {
        expect(add.dx, lessThan(cancel.dx));
        expect(find.byKey(const ValueKey<String>('caption:Minimize')), findsOneWidget);
      }
      await t.enterText(find.byType(EditableText), '10.0.0.1:27960');
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Add')));
      await t.pumpAndSettle();
      expect(got, '10.0.0.1:27960');
    });
  }

  for (final cancel in const <bool>[false, true]) {
    testWidgets('GD7: an install shows Preparing to play before Installing; Cancel there stops it (${cancel ? 'cancel' : 'wait'})', (t) async {
      final ctx = await host(t, 're');
      final flows = GamesFlows(library(), plat.Settings(), sys: GamesSys(windows: false));
      final r = flows.install(ctx, 'quakeworld');
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Install')));
      await t.pump();
      expect(find.text('Preparing to play QuakeWorld.'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing);
      if (cancel) {
        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
        await t.pump();
        expect(await r, isNull);
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing);
        await t.pump(GamesFlows.preparingTime);
      } else {
        await t.pump(GamesFlows.preparingTime + const Duration(milliseconds: 50));
        await t.pump();
        expect(find.text('Preparing to play QuakeWorld.'), findsNothing);
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
      }
    });
  }

  for (final look in const <String>['2003']) {
    testWidgets('$look official install: Install and Cancel buttons stay well inside bottom margin (not clipped)', (t) async {
      final ctx = await host(t, look);
      final lib = library();
      final d = lib.catalog.byKey('multitheftauto')!;
      final plan = InstallPlan(d, lib.clientsOf('multitheftauto').where((m) => m.steamApp == 0).toList());
      unawaited(showOfficialInstall(ctx, plan, target: r'C:\Games\MultiTheftAuto', free: (_) => '80 GB free'));
      await t.pumpAndSettle();
      final dlg = t.getRect(find.byKey(const ValueKey<String>('dialog:official')));
      final installBtn = t.getRect(find.byKey(const ValueKey<String>('dialog-button:Install')));
      final cancelBtn = t.getRect(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      expect(dlg.bottom - installBtn.bottom, greaterThanOrEqualTo(12), reason: '$look: Install button too close to bottom edge');
      expect(dlg.bottom - cancelBtn.bottom, greaterThanOrEqualTo(12), reason: '$look: Cancel button too close to bottom edge');
    });
  }
}
