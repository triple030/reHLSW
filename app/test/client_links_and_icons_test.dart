import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/games.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'fixtures/owner_library.dart';
import 'library_test.dart' show library;
import 'support.dart';

void main() {
  test('iconModOf maps retail cstrike.exe to cstrike and CS <= 1.3 plain cstrike to cstrike_beta', () {
    final lib = library(entries: ownerEntries());
    final retail = LibraryEntry(id: 'retail-cs15')
      ..gameKey = 'halflife_won'
      ..title = 'Counter-Strike 1.5 retail (WON 1.1.1.0)'
      ..exePath = r'C:\Games\Counter-Strike\cstrike.exe'
      ..launchOptions = '-console';
    expect(lib.lib.modOf(retail), '');
    expect(iconModOf(lib.lib, retail), 'cstrike');

    final cs13Plain = LibraryEntry(id: 'won-cs13-plain')
      ..gameKey = 'halflife_won'
      ..title = 'Counter-Strike 1.3 (WON 1.1.0.8)'
      ..exePath = r'C:\Games\Half-Life 1.1.0.8\hl.exe'
      ..launchOptions = '-game cstrike';
    expect(iconModOf(lib.lib, cs13Plain), 'cstrike_beta');
  });

  test('ServersModel.iconOfRow gives hl_csbeta for CS <= 1.3 even when folder is cstrike', () {
    final m = model();
    ListRow row(String name, String game, String folder, String version, int proto) => ListRow(
      ServerRecord(
        host: '198.51.100.1',
        port: 27015,
        queryPort: 27015,
        name: name,
        game: game,
        folder: folder,
        version: version,
        proto: proto,
        map: 'de_dust2',
        players: 4,
        max: 16,
        pingMs: 30,
      ),
      query: const Endpoint('198.51.100.1', 27015),
    );

    expect(m.iconOfRow(row('CS 1.1 Server', 'Half-Life (WON)', 'cstrike', '1.1.0.7', 43)), 'hl_csbeta');
    expect(m.iconOfRow(row('CS Beta 7.1', 'Half-Life (WON)', 'cstrk71', '1.1.1.0', 46)), 'hl_csbeta');
    expect(m.iconOfRow(row('CS 1.3 Server', 'Half-Life (WON)', 'cstrike', '1.1.0.8', 45)), 'hl_csbeta');
    expect(m.iconOfRow(row('CS 1.3 Mod', 'Half-Life (WON)', 'cstrike13', '1.1.1.0', 46)), 'hl_csbeta');
    expect(m.iconOfRow(row('CS 1.4 Server', 'Half-Life (WON)', 'cstrike', '1.1.0.9', 46)), 'hl_cs');
    expect(m.iconOfRow(row('CS 1.5 Server', 'Half-Life (WON)', 'cstrike', '1.1.1.0', 46)), 'hl_cs');
    expect(m.iconOfRow(row('HL Steam', 'Half-Life (Steam)', 'valve', '1.1.2.2', 48)), 'hl_steam');
    expect(m.iconOfRow(row('HL WON', 'Half-Life (WON)', 'valve', '1.1.1.0', 46)), 'hl');
  });

  testWidgets('OfficialInstall shows a clickable https source link for the selected client', (tester) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final lib = library();
    final openttd = lib.catalog.byKey('openttd')!;
    final clients = lib.clientsOf('openttd');
    final plan = InstallPlan(openttd, clients);
    String? openedUrl;

    var shown = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RehlswTheme(
          colors: RehlswColors.dark,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (context) => Builder(
                  builder: (context) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (shown) {
                        return;
                      }
                      shown = true;
                      unawaited(
                        showOfficialInstall(
                          context,
                          plan,
                          target: r'C:\Games\OpenTTD',
                          free: (_) => '100 GB free',
                          openPage: (u) => openedUrl = u,
                        ),
                      );
                    });
                    return const SizedBox();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    const expectedUrl = 'https://www.openttd.org/downloads/openttd-releases/latest';
    final link = find.byKey(const ValueKey<String>('official:link:$expectedUrl'));
    expect(link, findsOneWidget);
    await tester.tap(link);
    await tester.pump();
    expect(openedUrl, expectedUrl);
  });
}
