// Regression tests for toggling "Show version in name" in Game Options across skins:
// - initial checkbox state matches the Games list even with hidden Steam app duplicates
// - ticking Show version in name immediately displays the version on the right side of the Games row
// - entries with cleaned-empty client names (e.g. OldUnreal) still show their release or exe version
// - unticking Show version in name immediately hides the version again
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'journey_support_b.dart';
import 'skins_support.dart';

const String _hlExeId = '11111111-0000-4000-8000-000000000001';
const String _hlAppId = '11111111-0000-4000-8000-000000000002';
const String _utId = '11111111-0000-4000-8000-000000000003';

Future<void> _step(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

String _noteOf(Shell s, String id) => gameRows(s.w.lib).mine.firstWhere((r) => r.id == id).version;

bool _checked(WidgetTester t, String k) => t.widget<CheckLabel>(key(k)).checked;

Future<void> _openOptionsFor(WidgetTester t, Shell s, String id) async {
  await t.tapAt(gameRowOf(t, s.w.lib, id), buttons: kSecondaryButton);
  await _step(t);
  await t.tap(key('games-menu:Options...'));
  await _step(t);
  expect(key('options:show-version'), findsOneWidget);
}

void main() {
  const skins = <String>['reHLSW', 'Retro Bright', 'Retro Dark', '2003'];

  for (final skin in skins) {
    testWidgets('$skin: toggling Show version in name shows and hides version live on Games rows', (t) async {
      final hlExe = LibraryEntry(id: _hlExeId)
        ..title = 'Half-Life (Steam)'
        ..gameKey = 'halflife_steam'
        ..exePath = 'C:/Program Files (x86)/Steam/steamapps/common/Half-Life/hl.exe';
      final hlApp = LibraryEntry(id: _hlAppId)
        ..title = 'Half-Life (Steam)'
        ..gameKey = 'halflife_steam'
        ..steamAppId = 70;
      final ut = LibraryEntry(id: _utId)
        ..title = 'Unreal Tournament'
        ..gameKey = 'ut99'
        ..exePath = 'C:/Games/UT/System/UnrealTournament.exe'
        ..clientName = 'UT99 GOTY (OldUnreal)'
        ..clientRelease = '469d';

      final s = await pumpShell(t, skin, entries: <LibraryEntry>[hlExe, hlApp, ut]);
      putExe(s.w, hlExe.exePath);
      putExe(s.w, ut.exePath);
      await openGames(t, skin);

      // Initially neither row shows a version note on the right.
      expect(_noteOf(s, _hlExeId), '', reason: '$skin: lone Steam HL has no note initially');
      expect(_noteOf(s, _utId), '', reason: '$skin: OldUnreal UT99 without buildVersion has no note initially');
      if (skin == 'reHLSW' || isRetro(skin)) {
        expect(key('game-version:Half-Life'), findsNothing);
        expect(key('game-version:Unreal Tournament'), findsNothing);
      }

      // Open Game Options for Half-Life (Steam): checkbox must start unchecked despite hidden app 70 duplicate.
      await _openOptionsFor(t, s, _hlExeId);
      expect(_checked(t, 'options:show-version'), isFalse, reason: '$skin: checkbox matches hidden version in list');
      await t.ensureVisible(key('options:show-version'));
      await t.tap(key('options:show-version'));
      await t.pump();
      expect(_checked(t, 'options:show-version'), isTrue);
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await _step(t);

      // Games list updates live without reopening.
      expect(_noteOf(s, _hlExeId), 'Steam', reason: '$skin: Steam note appears after ticking Show version in name');
      if (skin == 'reHLSW' || isRetro(skin)) {
        expect(shownText(t, 'game-version:Half-Life'), 'Steam', reason: '$skin: rendered on right side of row');
      }

      // Untick Show version in name and confirm it disappears live.
      await _openOptionsFor(t, s, _hlExeId);
      expect(_checked(t, 'options:show-version'), isTrue);
      await t.ensureVisible(key('options:show-version'));
      await t.tap(key('options:show-version'));
      await t.pump();
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await _step(t);

      expect(_noteOf(s, _hlExeId), '', reason: '$skin: Steam note hides after unticking');
      if (skin == 'reHLSW' || isRetro(skin)) {
        expect(key('game-version:Half-Life'), findsNothing);
      }

      // Open Game Options for Unreal Tournament (OldUnreal wrapper) and toggle Show version in name.
      await _openOptionsFor(t, s, _utId);
      expect(_checked(t, 'options:show-version'), isFalse);
      await t.ensureVisible(key('options:show-version'));
      await t.tap(key('options:show-version'));
      await t.pump();
      await t.ensureVisible(key('options:ok'));
      await t.tap(key('options:ok'));
      await _step(t);

      expect(_noteOf(s, _utId), '469d', reason: '$skin: clientRelease appears when Show version in name is ticked');
      if (skin == 'reHLSW' || isRetro(skin)) {
        expect(shownText(t, 'game-version:Unreal Tournament'), '469d', reason: '$skin: rendered on right side of row');
      }

      expect(takeErrors(t), '');
      await endShell(t);
    });
  }
}
