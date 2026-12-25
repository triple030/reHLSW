// The install flow behind the Games dialogs, in every look (08 GD5, GD7, GD8).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/dialog_old.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/games/games_flows.dart';
import 'package:rehlsw/ui/servers/join_dialogs.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart' show showTextDialog;
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show library;
import 'install_old_look_test.dart' show host;
import 'px2003_test.dart' show loadFaces;

void main() {
  questionOrder();
  keyboardReach();
  for (final look in const <String>['re', '2003']) {
    for (final how in const <String>['Cancel', 'Escape']) {
      testWidgets('$look: $how in Preparing to play stops the install before anything is written', (t) async {
        final ctx = await host(t, look);
        final app = library();
        final flows = GamesFlows(app, plat.Settings(), sys: GamesSys(windows: false));
        final r = flows.install(ctx, 'quakeworld');
        await t.pump(const Duration(milliseconds: 100));
        final target = t.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey<String>('official:path')), matching: find.byType(EditableText))).controller.text;
        expect(target, isNotEmpty);
        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Install')));
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsOneWidget);
        if (how == 'Cancel') {
          await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
        } else {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await t.pump();
        expect(await r, isNull);
        // the 900 ms end after a cancel opens nothing
        await t.pump(GamesFlows.preparingTime + const Duration(milliseconds: 50));
        await t.pump();
        expect(find.byKey(const ValueKey<String>('dialog:progress')), findsNothing);
        expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsNothing);
        expect(app.lib.entries, isEmpty);
        expect(app.lib.fs.dirExists(target), isFalse);
      });
    }

    testWidgets('$look: a double click on Install opens Preparing to play once, then one Installing window', (t) async {
      final ctx = await host(t, look);
      final flows = GamesFlows(library(), plat.Settings(), sys: GamesSys(windows: false));
      unawaited(flows.install(ctx, 'quakeworld'));
      await t.pump(const Duration(milliseconds: 100));
      final b = find.byKey(const ValueKey<String>('dialog-button:Install'));
      final at = t.getCenter(b);
      await t.tapAt(at);
      await t.tapAt(at);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:preparing')), findsOneWidget);
      await t.pump(GamesFlows.preparingTime + const Duration(milliseconds: 50));
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
      // Escape on Installing asks the job to stop (the window stays for its log)
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.byKey(const ValueKey<String>('dialog:progress')), findsOneWidget);
    });

    testWidgets('$look: a double click on a prompt button runs its action once, nothing thrown', (t) async {
      final ctx = await host(t, look);
      var n = 0;
      showTextDialog(ctx, title: 'New list', label: 'Name:', text: 'LAN', ok: 'Create', onOk: (_) => n++);
      await t.pump();
      final at = t.getCenter(find.byKey(const ValueKey<String>('dialog-button:Create')));
      await t.tapAt(at);
      await t.tapAt(at);
      await t.pump();
      expect((n, find.byKey(const ValueKey<String>('dialog:New list')).evaluate().length), (1, 0));
    });

    testWidgets('$look: a double click on a question button answers once, nothing thrown', (t) async {
      final ctx = await host(t, look);
      final asked = AppJoinUi(() => ctx, iconOf: (_) => '').ask('Remove from library', 'Remove Quake?', const ['Remove', 'Cancel']);
      await t.pump();
      final at = t.getCenter(find.byKey(const ValueKey<String>('join-button:Remove')));
      await t.tapAt(at);
      await t.tapAt(at);
      await t.pump();
      expect(await asked, 'Remove');
    });
  }
}

void questionOrder() {
  for (final look in const <String>['re', '2003']) {
    testWidgets('$look: a question shows its default button first (13 S98g)', (t) async {
      // the real faces: the test font would make three old buttons wider than the dialog
      await t.runAsync(loadFaces);
      final ctx = await host(t, look);
      unawaited(AppJoinUi(() => ctx, iconOf: (_) => '').ask('Uninstall', 'Uninstall Quake?', const ['Uninstall', 'Remove from list', 'Cancel']));
      await t.pump();
      Offset at(String l) => t.getTopLeft(find.byKey(ValueKey<String>('join-button:$l')));
      bool before(Offset a, Offset b) => a.dy < b.dy || (a.dy == b.dy && a.dx < b.dx);
      expect(before(at('Uninstall'), at('Remove from list')) && before(at('Remove from list'), at('Cancel')), isTrue);
      if (look == '2003') {
        expect(at('Uninstall').dx < at('Remove from list').dx && at('Remove from list').dx < at('Cancel').dx, isTrue);
      }
      await t.tap(find.byKey(const ValueKey<String>('join-button:Cancel')));
      await t.pump();
      // Short labels fit on a single row even in Flutter's Ahem test font, verifying horizontal left-to-right order.
      unawaited(AppJoinUi(() => ctx, iconOf: (_) => '').ask('Confirm', 'Continue?', const ['Yes', 'No', 'Cancel']));
      await t.pump();
      expect(at('Yes').dx < at('No').dx && at('No').dx < at('Cancel').dx, isTrue);
    });
  }
}


void keyboardReach() {
  for (final look in const <String>['2003']) {
    testWidgets('$look: the old options list and the old choice bar work by keyboard alone (13 S56a)', (t) async {
      final ctx = await host(t, look);
      final app = library();
      final d = app.catalog.byKey('quake3')!;
      final plan = InstallPlan(d, app.clientsOf('quake3').where((m) => m.steamApp == 0).toList());
      unawaited(showOfficialInstall(ctx, plan, target: r'C:\Games\Quake3Arena', free: (_) => ''));
      await t.pumpAndSettle();
      final list = find.byKey(const ValueKey<String>('official:options'));
      final rows = find.descendant(of: list, matching: find.byType(KeyTap));
      // every row but the titles: 4 clients, game data, DeFRaG
      expect(rows.evaluate().length, OldOptionList.of(plan.rows()).where((o) => !o.heading).length);
      final before = plan.rows().where((r) => r.kind == 'extra' && r.checked).length;
      // DeFRaG 1.91.31: the 8th non-heading row (4 clients + Patch data + Steam + GOG + DeFRaG)
      Focus.of(t.element(find.descendant(of: rows.at(7), matching: find.byType(SizedBox)).first)).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(plan.rows().where((r) => r.kind == 'extra' && r.checked).length, before + 1);

      String? got;
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: classicSkinThemes['$look Original']!,
            child: SizedBox(width: 300, child: SegmentedBar<String>(items: const [('a', 'Internet'), ('b', 'LAN'), ('c', 'IRC')], selected: 'a', onChanged: (v) => got = v)),
          ),
        ),
      );
      Focus.of(t.element(find.byKey(const ValueKey<String>('seg:IRC')))).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(got, 'c');
    });
  }
}
