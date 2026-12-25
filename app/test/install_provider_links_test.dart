import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw/ui/widgets/menus.dart' show HoverTip;
import 'package:rehlsw_core/io.dart' show ioChunkInflater, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'games_dialogs_test.dart' show library;
import 'install_test.dart' show FakeDl, makeZip, sha;
import 'support.dart';

RehlswColors _colorsOf(String look) => switch (look) {
  're' => RehlswColors.dark,
  'Retro Bright' => RehlswColors.bright,
  'Retro Dark' => RehlswColors.dark,
  _ => classicSkinThemes['$look Original']!,
};

Future<BuildContext> _host(WidgetTester t, String look, {Size size = const Size(1000, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  final child = Overlay(
    initialEntries: [
      OverlayEntry(
        builder: (c) {
          ctx = c;
          return const SizedBox.expand();
        },
      ),
    ],
  );
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: _colorsOf(look),
        metrics: RehlswMetrics.design,
        child: child,
      ),
    ),
  );
  return ctx;
}

void main() {
  group('resolveReleasePageUrl', () {
    test('prefers explicit https page for every provider', () {
      expect(
        resolveReleasePageUrl(
          page: 'https://www.etlegacy.com/download',
          spec: 'url:https://www.etlegacy.com/download/file/793#${'a' * 64}',
        ),
        'https://www.etlegacy.com/download',
      );
      expect(
        resolveReleasePageUrl(
          page: 'https://sourceforge.net/projects/oarena/files/',
          spec: 'url:https://downloads.sourceforge.net/project/oarena/openarena-0.8.8.zip#${'b' * 64}',
        ),
        'https://sourceforge.net/projects/oarena/files/',
      );
      expect(
        resolveReleasePageUrl(
          page: 'https://www.openttd.org/downloads/openttd-releases/latest',
          spec: 'url:https://cdn.openttd.org/openttd-releases/15.3/openttd-15.3-windows-win64.zip#${'c' * 64}',
        ),
        'https://www.openttd.org/downloads/openttd-releases/latest',
      );
      expect(
        resolveReleasePageUrl(
          page: 'https://zandronum.com/download',
          spec: 'url:https://zandronum.com/downloads/zandronum3.2.1-win64-base.zip#${'d' * 64}',
        ),
        'https://zandronum.com/download',
      );
      expect(
        resolveReleasePageUrl(
          page: 'https://archive.org/details/warsow_151_unified',
          spec: 'url:https://archive.org/download/warsow_151_unified/warsow-1.51_unified.tar.gz#${'e' * 64}',
        ),
        'https://archive.org/details/warsow_151_unified',
      );
    });

    test('derives GitHub releases/tag or releases fallback when page is absent', () {
      expect(
        resolveReleasePageUrl(spec: 'github:QW-Group/ezquake-source/ezQuake-windows-x64.zip@3.6.9'),
        'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9',
      );
      expect(
        resolveReleasePageUrl(spec: 'github:ec-/Quake3e/quake3e-windows-mingw-x86_64.zip'),
        'https://github.com/ec-/Quake3e/releases',
      );
      for (final rolling in const <String>['latest', 'continuous', 'nightly', 'latest-build', 'devbuild', 'snapshot-1']) {
        expect(
          resolveReleasePageUrl(spec: 'github:owner/repo/app.zip@$rolling'),
          'https://github.com/owner/repo/releases',
          reason: rolling,
        );
      }
    });

    test('derives clean browseable URLs for direct, own, and host-only providers', () {
      final pin = '1' * 64;
      expect(
        resolveReleasePageUrl(spec: 'url:https://downloads.sourceforge.net/project/oarena/openarena-0.8.8.zip#$pin'),
        'https://sourceforge.net/projects/oarena/files/',
      );
      expect(
        resolveReleasePageUrl(spec: 'url:https://archive.org/download/warsow_151_unified/warsow-1.51_unified.tar.gz#$pin'),
        'https://archive.org/details/warsow_151_unified',
      );
      expect(
        resolveReleasePageUrl(spec: 'url:https://raw.githubusercontent.com/OldUnreal/FullGameInstallers/abc123/Linux/install-ut99.sh#$pin'),
        'https://github.com/OldUnreal/FullGameInstallers',
      );
      expect(
        resolveReleasePageUrl(spec: 'url:https://cdn.openttd.org/openttd-releases/15.3/openttd-15.3-windows-win64.zip#$pin'),
        'https://cdn.openttd.org/openttd-releases/15.3/',
      );
      expect(
        resolveReleasePageUrl(spec: 'own:https://files.example.org/builds/client.zip#$pin'),
        'https://files.example.org/builds/',
      );
      expect(resolveReleasePageUrl(host: 'github.com'), 'https://github.com/');
      expect(resolveReleasePageUrl(host: 'www.etlegacy.com'), 'https://www.etlegacy.com/');
    });

    test('rejects unsafe schemes, local hosts, and control characters', () {
      expect(resolveReleasePageUrl(page: 'javascript:alert(1)'), isNull);
      expect(resolveReleasePageUrl(page: 'http://example.com/download'), isNull);
      expect(resolveReleasePageUrl(page: 'https://example.com/a b'), isNull);
      expect(resolveReleasePageUrl(host: 'localhost'), isNull);
      expect(resolveReleasePageUrl(host: '127.0.0.1'), isNull);
      expect(resolveReleasePageUrl(host: ''), isNull);
    });

    test('every shipped manifest client and extra on Windows and Linux resolves to a safe browseable https URL', () {
      final dir = Directory('../data/gamedownloader');
      final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.yml')).toList()..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);
      const rawExts = <String>['.exe', '.zip', '.7z', '.tar.gz', '.tar.bz2', '.pk3', '.appimage', '.sh'];
      for (final os in const <String>['windows', 'linux']) {
        for (final f in files) {
          final name = f.uri.pathSegments.last;
          final clients = parseManifests(f.readAsStringSync(), name, os).where((c) => c.supported).toList();
          for (final c in clients) {
            final clientUrl = resolveReleasePageUrl(
              page: c.client?.page ?? (c.steamApp > 0 ? c.storePage : null),
              spec: c.source,
            );
            expect(clientUrl, isNotNull, reason: '$os / $name / ${c.name}');
            expect(clientUrl, startsWith('https://'), reason: '$os / $name / ${c.name}');
            final lower = clientUrl!.toLowerCase();
            for (final ext in rawExts) {
              expect(lower.endsWith(ext), isFalse, reason: '$os / $name / ${c.name}: $clientUrl');
            }
            for (final e in c.extras) {
              final extraUrl = resolveReleasePageUrl(page: e.page, spec: e.spec);
              expect(extraUrl, isNotNull, reason: '$os / $name / ${c.name} / ${e.name}');
              expect(extraUrl, startsWith('https://'), reason: '$os / $name / ${c.name} / ${e.name}');
              final extraLower = extraUrl!.toLowerCase();
              for (final ext in rawExts) {
                expect(extraLower.endsWith(ext), isFalse, reason: '$os / $name / ${c.name} / ${e.name}: $extraUrl');
              }
            }
          }
        }
      }
    });
  });

  group('showProgress host provider link', () {
    const cases = <({String name, String host, String hostUrl, String label, String expected})>[
      (
        name: 'GitHub release tag',
        host: 'github.com',
        hostUrl: 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9',
        label: 'OFFICIAL RELEASE',
        expected: 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9',
      ),
      (
        name: 'SourceForge',
        host: 'downloads.sourceforge.net',
        hostUrl: 'https://sourceforge.net/projects/sauerbraten/files/',
        label: 'OFFICIAL RELEASE',
        expected: 'https://sourceforge.net/projects/sauerbraten/files/',
      ),
      (
        name: 'ET: Legacy',
        host: 'www.etlegacy.com',
        hostUrl: 'https://www.etlegacy.com/download',
        label: 'OFFICIAL RELEASE',
        expected: 'https://www.etlegacy.com/download',
      ),
      (
        name: 'OpenTTD',
        host: 'cdn.openttd.org',
        hostUrl: 'https://www.openttd.org/downloads/openttd-releases/latest',
        label: 'OFFICIAL RELEASE',
        expected: 'https://www.openttd.org/downloads/openttd-releases/latest',
      ),
      (
        name: 'Zandronum',
        host: 'zandronum.com',
        hostUrl: 'https://zandronum.com/download',
        label: 'OFFICIAL RELEASE',
        expected: 'https://zandronum.com/download',
      ),
      (
        name: 'Archive.org',
        host: 'archive.org',
        hostUrl: 'https://archive.org/details/warsow_151_unified',
        label: 'OFFICIAL RELEASE',
        expected: 'https://archive.org/details/warsow_151_unified',
      ),
      (
        name: 'Own download fallback host',
        host: 'files.example.org',
        hostUrl: '',
        label: 'DOWNLOAD FROM',
        expected: 'https://files.example.org/',
      ),
    ];

    for (final look in const <String>['re', 'Retro Bright', 'Retro Dark', '2003']) {
      testWidgets('clickable across all providers with click cursor and tooltip ($look)', (t) async {
        final ctx = await _host(t, look);
        for (final c in cases) {
          final opened = <String>[];
          final job = JobState()
            ..host = c.host
            ..hostUrl = c.hostUrl
            ..hostLabel = c.label
            ..done = true;
          final closed = showProgress(ctx, c.name, job, openPage: opened.add);
          await t.pumpAndSettle();

          final link = find.byKey(const ValueKey<String>('dialog:host:link'));
          expect(link, findsOneWidget, reason: '$look / ${c.name}');
          final interactive = t.widget<Interactive>(link);
          expect(interactive.cursor, SystemMouseCursors.click, reason: '$look / ${c.name}');

          // Hovering exposes the exact destination URL in HoverTip.
          final gesture = await t.createGesture(kind: PointerDeviceKind.mouse);
          await gesture.addPointer(location: Offset.zero);
          await t.pump();
          await gesture.moveTo(t.getCenter(link));
          await t.pump(const Duration(milliseconds: 550));
          expect(find.text(c.expected), findsOneWidget, reason: '$look / ${c.name} tooltip');
          await gesture.moveTo(Offset.zero);
          await t.pump();
          await gesture.removePointer();

          // Clicking opens the exact destination URL without closing or cancelling.
          await t.tap(link);
          await t.pump();
          expect(opened, <String>[c.expected], reason: '$look / ${c.name}');
          expect(job.cancelled, isFalse);

          await t.tap(find.byKey(const ValueKey<String>('dialog-button:Close')));
          await t.pumpAndSettle();
          await closed;
        }
      });
    }
  });

  group('showOfficialInstall provider links', () {
    testWidgets('modern skin: clickable source links for GitHub and non-GitHub providers with tooltip and without toggling controls', (t) async {
      final ctx = await _host(t, 're');
      final lib = library();

      const checks = <({String key, String? client, String expectedUrl})>[
        (key: 'quakeworld', client: 'ezQuake', expectedUrl: 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9'),
        (key: 'quake3', client: 'Quake3e', expectedUrl: 'https://github.com/ec-/Quake3e/releases/tag/2026-10-14'),
        (key: 'openarena', client: null, expectedUrl: 'https://sourceforge.net/projects/oarena/files/'),
        (key: 'wolfenstein_et', client: null, expectedUrl: 'https://www.etlegacy.com/download'),
        (key: 'openttd', client: null, expectedUrl: 'https://www.openttd.org/downloads/openttd-releases/latest'),
        (key: 'doom', client: 'Zandronum', expectedUrl: 'https://zandronum.com/download'),
        (key: 'warsow', client: 'Warsow 2.1.2', expectedUrl: 'https://warsow.net/download'),
      ];

      for (final c in checks) {
        final d = lib.catalog.byKey(c.key)!;
        final clients = lib.clientsOf(c.key).where((m) => m.steamApp == 0).toList();
        final pick = c.client == null ? 0 : clients.indexWhere((m) => m.name == c.client);
        expect(pick, greaterThanOrEqualTo(0), reason: '${c.key} / ${c.client}');
        final plan = InstallPlan(d, clients, client: pick);
        final opened = <String>[];
        final ticksBefore = Set<int>.of(plan.ticked);

        final dialog = showOfficialInstall(
          ctx,
          plan,
          target: 'C:\\Games\\${plan.folder}',
          free: (_) => '50 GB free',
          openPage: opened.add,
        );
        await t.pumpAndSettle();

        final link = find.byKey(ValueKey<String>('official:link:${c.expectedUrl}'));
        expect(link, findsOneWidget, reason: '${c.key}: expected link ${c.expectedUrl}');
        expect(t.widget<Interactive>(link).cursor, SystemMouseCursors.click);
        final tip = t.widget<HoverTip>(find.ancestor(of: link, matching: find.byType(HoverTip)).first);
        expect(tip.message(), c.expectedUrl);

        await t.tap(link);
        await t.pump();
        expect(opened, <String>[c.expectedUrl], reason: c.key);
        expect(plan.client, pick, reason: 'clicking source link must not switch client');
        expect(plan.ticked, ticksBefore, reason: 'clicking source link must not toggle extras');

        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
        await t.pumpAndSettle();
        expect(await dialog, isNull);
      }
    });

    for (final look in const <String>['re', 'Retro Bright', 'Retro Dark']) {
      testWidgets('$look skin: checkbox extra rows display clickable source URLs with tooltip and separate hit target from checkbox', (t) async {
        final ctx = await _host(t, look);
        final lib = library();

        const extraChecks = <({String key, String extraName, String expectedUrl})>[
          (
            key: 'quake3',
            extraName: 'DeFRaG 1.91.31',
            expectedUrl: 'https://q3defrag.org/files/defrag/',
          ),
          (
            key: 'openttd',
            extraName: 'OpenGFX 8.0 (base graphics)',
            expectedUrl: 'https://www.openttd.org/downloads/opengfx-releases/latest',
          ),
          (
            key: 'wolfenstein_et',
            extraName: 'Wolfenstein: ET 2.60b base data (pak0.pk3)',
            expectedUrl: 'https://www.etlegacy.com/download',
          ),
        ];

        for (final c in extraChecks) {
          final d = lib.catalog.byKey(c.key)!;
          final clients = lib.clientsOf(c.key).where((m) => m.steamApp == 0).toList();
          final plan = InstallPlan(d, clients);
          final extraIdx = plan.extras.indexWhere((e) => e.name == c.extraName);
          expect(extraIdx, greaterThanOrEqualTo(0), reason: '$look / ${c.key} / ${c.extraName}');
          final checkedBefore = plan.ticked.contains(extraIdx);
          final opened = <String>[];

          final dialog = showOfficialInstall(
            ctx,
            plan,
            target: 'C:\\Games\\${plan.folder}',
            free: (_) => '50 GB free',
            openPage: opened.add,
          );
          await t.pumpAndSettle();

          final linkKey = ValueKey<String>('official:extra-link:$extraIdx:${c.expectedUrl}');
          final link = find.byKey(linkKey);
          expect(link, findsOneWidget, reason: '$look / ${c.key} / ${c.extraName}');
          expect(t.widget<Interactive>(link).cursor, SystemMouseCursors.click);
          final tip = t.widget<HoverTip>(find.ancestor(of: link, matching: find.byType(HoverTip)).first);
          expect(tip.message(), c.expectedUrl);

          // Clicking the URL opens the page WITHOUT toggling the checkbox.
          await t.tap(link);
          await t.pump();
          expect(opened, <String>[c.expectedUrl], reason: '$look / ${c.extraName}');
          expect(plan.ticked.contains(extraIdx), checkedBefore, reason: 'clicking extra URL must not toggle checkbox');

          // Clicking the checkbox/title toggles the checkbox WITHOUT opening the page.
          final checkRow = find.byKey(ValueKey<String>('official:extra:${c.extraName}'));
          expect(checkRow, findsOneWidget);
          await t.tap(checkRow);
          await t.pump();
          expect(plan.ticked.contains(extraIdx), !checkedBefore, reason: 'clicking checkbox/title must toggle checkbox');
          expect(opened.length, 1);

          await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
          await t.pumpAndSettle();
          expect(await dialog, isNull);
        }
      });
    }

    testWidgets('Windows Xash3D install dialog shows manual GitHub release links and no Valve HLDS depot item', (t) async {
      final ctx = await _host(t, 're');
      final lib = library();
      final d = lib.catalog.byKey('halflife_xash3d')!;
      final clients = lib.clientsOf('halflife_xash3d');
      final plan = InstallPlan(d, clients);
      final opened = <String>[];

      final dialog = showOfficialInstall(
        ctx,
        plan,
        target: r'C:\Games\HalfLifeXash3D',
        free: (_) => '50 GB free',
        openPage: opened.add,
      );
      await t.pumpAndSettle();

      expect(plan.extras.map((e) => e.name).toList(), ['Xash3D 64-bit game libraries (GitHub releases)', 'Half-Life on Steam']);
      expect(find.text('Valve HLDS (AppID 90)'), findsNothing);
      expect(find.text('HLSDK Portable (64-bit)'), findsNothing);
      expect(find.text('github.com/FWGS/xash3d-fwgs/releases'), findsOneWidget);
      expect(plan.manifest.info, 'Manual download from GitHub releases (rolling build)');
      expect(plan.manifest.notes, isNotEmpty);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pumpAndSettle();
      expect(await dialog, isNull);
    });

    testWidgets('Linux Xash3D install dialog shows manual GitHub release links and no Valve HLDS depot item', (t) async {
      final ctx = await _host(t, 're');
      final yml = File('../data/gamedownloader/valve_hl.yml').readAsStringSync();
      final clients = parseManifests(yml, 'valve_hl.yml', 'linux');
      final plan = InstallPlan(catalog.byKey('halflife_xash3d')!, clients);
      final opened = <String>[];

      final dialog = showOfficialInstall(
        ctx,
        plan,
        target: '/home/player/Games/HalfLifeXash3D',
        free: (_) => '50 GB free',
        openPage: opened.add,
      );
      await t.pumpAndSettle();

      expect(
        plan.extras.map((e) => e.name).toList(),
        ['Xash3D 64-bit game libraries (GitHub releases)', 'Half-Life on Steam'],
      );
      expect(find.text('Valve HLDS (AppID 90)'), findsNothing);
      expect(find.text('Xash3D 64-bit game libraries (GitHub releases)'), findsOneWidget);
      expect(find.text('github.com/FWGS/xash3d-fwgs/releases'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pumpAndSettle();
      expect(await dialog, isNull);
    });

    for (final look in const <String>['2003']) {
      testWidgets('classic $look skin: clickable source URL underneath client and checkbox extras opens URL without toggling checkbox, while clicking checkbox/title toggles without opening URL', (t) async {
        final ctx = await _host(t, look);
        final lib = library();
        final d = lib.catalog.byKey('openttd')!;
        final clients = lib.clientsOf('openttd').where((m) => m.steamApp == 0).toList();
        final plan = InstallPlan(d, clients);
        final opened = <String>[];

        final dialog = showOfficialInstall(
          ctx,
          plan,
          target: r'C:\Games\OpenTTD',
          free: (_) => '50 GB free',
          openPage: opened.add,
        );
        await t.pumpAndSettle();

        final list = find.byKey(const ValueKey<String>('official:options'));
        expect(list, findsOneWidget);
        final top = t.getTopLeft(list);
        final gfxIndex = plan.extras.indexWhere((e) => e.name == 'OpenGFX 8.0 (base graphics)');
        expect(gfxIndex, greaterThanOrEqualTo(0));
        final gfxBefore = plan.ticked.contains(gfxIndex);

        // Hover over the OpenGFX clickable URL sub-line -> shows exact full URL tooltip.
        final rows = plan.rows();
        final clientLinkIdx = rows.indexWhere((r) => r.kind == 'link' && !r.forExtra);
        final extraIdxRow = rows.indexWhere((r) => r.kind == 'extra' && r.index == gfxIndex);
        final extraLinkIdx = rows.indexWhere((r) => r.kind == 'link' && r.forExtra && r.index == gfxIndex);
        expect(clientLinkIdx, greaterThan(0));
        expect(extraIdxRow, greaterThan(0));
        expect(extraLinkIdx, greaterThan(extraIdxRow));
        double yOf(int idx) => idx * 17.0 + 13.0;

        final gesture = await t.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        await t.pump();
        await gesture.moveTo(top + Offset(80, yOf(extraLinkIdx)));
        await t.pump(const Duration(milliseconds: 550));
        expect(find.text('https://www.openttd.org/downloads/opengfx-releases/latest'), findsOneWidget);
        await gesture.moveTo(Offset.zero);
        await t.pump();
        await gesture.removePointer();

        // Click the client URL sub-line -> opens OpenTTD releases URL.
        await t.tapAt(top + Offset(80, yOf(clientLinkIdx)));
        await t.pump();
        expect(opened, <String>['https://www.openttd.org/downloads/openttd-releases/latest']);

        // Click the OpenGFX URL sub-line -> opens URL WITHOUT toggling checkbox.
        await t.tapAt(top + Offset(80, yOf(extraLinkIdx)));
        await t.pump();
        expect(opened.last, 'https://www.openttd.org/downloads/opengfx-releases/latest');
        expect(plan.ticked.contains(gfxIndex), gfxBefore, reason: 'clicking extra URL must not toggle checkbox');

        // Click the OpenGFX checkbox/title -> toggles checkbox WITHOUT opening URL.
        await t.tapAt(top + Offset(60, yOf(extraIdxRow)));
        await t.pump();
        expect(plan.ticked.contains(gfxIndex), !gfxBefore, reason: 'clicking title must toggle checkbox');
        expect(opened.length, 2);

        await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
        await t.pumpAndSettle();
        expect(await dialog, isNull);
      });
    }
  });

  group('showRedist provider links', () {
    testWidgets('clicking runtime entry opens its official download page without starting install', (t) async {
      final ctx = await _host(t, 're');
      final cat = library();
      final missing = <RedistEntry>[cat.redist['directx9']!];
      final opened = <String>[];
      var installed = false;

      final dialog = showRedist(
        ctx,
        'Call of Duty 4',
        missing,
        install: (_, _, _) async {
          installed = true;
          return null;
        },
        remember: (_) {},
        openPage: opened.add,
      );
      await t.pumpAndSettle();

      final dxLink = find.byKey(const ValueKey<String>('redist:directx9'));
      expect(dxLink, findsOneWidget);
      expect(t.widget<Interactive>(dxLink).cursor, SystemMouseCursors.click);
      final tip = t.widget<HoverTip>(find.ancestor(of: dxLink, matching: find.byType(HoverTip)).first);
      expect(tip.message(), 'https://www.microsoft.com/download/details.aspx?id=8109');

      await t.tap(dxLink);
      await t.pump();
      expect(opened, <String>['https://www.microsoft.com/download/details.aspx?id=8109']);
      expect(installed, isFalse);

      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
      await t.pumpAndSettle();
      expect(await dialog, 'cancel');
    });
  });

  group('runInstall populates job.host and job.hostUrl', () {
    test('populates exact provider URL for GitHub, SourceForge, and ET: Legacy installs', () async {
      final app = library();
      for (final (key, clientName, expectedHost, expectedUrl) in const <(String, String, String, String)>[
        ('quakeworld', 'ezQuake', 'github.com', 'https://github.com/QW-Group/ezquake-source/releases/tag/3.6.9'),
        ('openarena', 'OpenArena 0.8.8', 'downloads.sourceforge.net', 'https://sourceforge.net/projects/oarena/files/'),
        ('wolfenstein_et', 'ET: Legacy', 'www.etlegacy.com', 'https://www.etlegacy.com/download'),
      ]) {
        final clients = app.clientsOf(key).where((m) => m.steamApp == 0).toList();
        final idx = clients.indexWhere((m) => m.name == clientName);
        final plan = InstallPlan(catalog.byKey(key)!, clients, client: idx)..ticked.clear();
        final fs = MemLibFs();
        final lib = Library(fs, '/user');
        final dl = FakeDl();
        final zip = makeZip([(pname(plan.manifest.exe), <int>[0x4D, 0x5A, 0, 0], false)]);
        dl.file('https://dl.example.test/c.zip', zip);
        final env = InstallEnv(
          fs: fs,
          library: lib,
          downloader: Downloader(dl),
          resolve: (s) async => ReleaseAsset(
            url: 'https://dl.example.test/c.zip',
            size: zip.length,
            sha256: sha(zip),
            release: 'v1',
            name: 'client.zip',
          ),
          downloadDir: '/user/downloads',
          inflate: lanInflate,
          stream: ioChunkInflater,
          newId: () => '00000000-0000-4000-8000-000000000001',
        );
        final job = JobState();
        await runInstall(plan, '/games/${plan.folder}', env, job);
        expect(job.host, expectedHost, reason: key);
        expect(job.hostUrl, expectedUrl, reason: key);
      }
    });
  });
}
