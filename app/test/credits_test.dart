// 13 S98k (About / Credits).
import 'dart:async';

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/credits.dart';
import 'package:rehlsw/core/version.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/home/about_windows.dart';
import 'package:rehlsw/ui/widgets/paint.dart' show LogoMarkPainter, RehlswAppBadge;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show host;
import 'names_test.dart' show foreignName;

void main() {
  group('Credits (S98k)', () {
    test('lines: version, headings, https links anywhere in a line, gaps; no dead masters or trace of the reference tool', () {
      final l = creditsLines('1.0.0');
      expect(l[0].text, 'Copyright (C) 2026 triple030 and reHLSW contributors');
      expect(l[1].text, 'Licensed under GNU AGPL-3.0-or-later. Comes with ABSOLUTELY NO WARRANTY.');
      expect(l[2].text, 'Source code: github.com/triple030/reHLSW');
      expect(l[2].pieces.last, (text: 'github.com/triple030/reHLSW', url: 'https://github.com/triple030/reHLSW'));
      expect(l[4].text, 'Author: triple');
      expect(
        l.where((x) => x.kind == 1).map((x) => x.text),
        ['BUILT WITH', 'COMMUNITY MASTER SERVERS', 'DATA & LICENSES', 'GAME ICONS AND TRADEMARKS', 'THANKS & SHOUTOUT'],
      );
      final takedown = l.firstWhere((x) => x.text.startsWith('Rights-holder removal requests:'));
      expect(takedown.text, contains('rehlsw@proton.me'));
      expect(takedown.pieces.where((p) => p.url.isNotEmpty).map((p) => p.url), ['https://github.com/triple030/reHLSW/issues']);
      final author = l.firstWhere((x) => x.text.startsWith('Author'));
      expect(author.pieces.last, (text: 'triple', url: 'https://github.com/triple030'));
      final mixed = l.firstWhere((x) => x.text.startsWith('Juri Hahn'));
      expect(mixed.pieces.map((p) => p.url), ['', 'https://gs4u.net']);
      expect(l.any((x) => x.text.startsWith('master.hypercoop.tk - ')), isTrue);
      expect(l.any((x) => x.text == 'M. Duivenvoorde for master.hypercoop.tk'), isTrue);
      expect(l.any((x) => x.text.contains('hyper.nl')), isFalse);
      expect(l.any((x) => x.text.contains('q2servers.com')), isFalse);
      expect(l.any((x) => x.text.contains('cod4x.ovh')), isFalse);
      expect(l.any((x) => x.text.startsWith('posix - ')), isTrue);
      expect(l.any((x) => x.text.contains('WineTahoma') && x.text.contains('LGPL-2.1-or-later, based on Bitstream Vera Sans, Bitstream Inc., 2003')), isTrue);
      expect(l.any((x) => x.text.contains('api.steampowered.com')), isTrue);
      expect(l.any((x) => x.pieces.any((p) => p.url == 'https://www.openttd.org')), isTrue);
      expect(l.any((x) => x.pieces.any((p) => p.url == 'https://www.urbanterror.info')), isTrue);
      expect(l.any((x) => x.pieces.any((p) => p.url == 'https://dpmaster.deathmask.net')), isTrue);
      expect(l.any((x) => x.pieces.any((p) => p.url == 'https://db-ip.com')), isTrue);
      final xash = l.firstWhere((x) => x.text.contains('Xash3D FWGS and their server list'));
      expect(xash.text, 'a1batross (FWGS) for Xash3D FWGS and their server list');
      expect(xash.pieces.where((p) => p.url.isNotEmpty).map((p) => p.url), ['https://github.com/a1batross', 'https://github.com/FWGS']);
      final rehlds = l.firstWhere((x) => x.text.startsWith('ReHLDS team'));
      expect(rehlds.pieces.first, (text: 'ReHLDS team', url: 'https://github.com/rehlds/ReHLDS'));
      final wdServers = l.firstWhere((x) => x.text.startsWith('Wardog Servers by @xcausxn'));
      expect(wdServers.pieces.where((p) => p.url.isNotEmpty).map((p) => p.url), ['https://wardogservers.com', 'https://discord.gg/ER5bkkm7ba']);
      final wdList = l.firstWhere((x) => x.text.startsWith('WARDOGS Server List by @inch'));
      expect(wdList.pieces.where((p) => p.url.isNotEmpty).map((p) => p.url), ['https://wardogserverlist.com', 'https://creativecommons.org/licenses/by/4.0/']);
      expect(l.any((x) => x.text.startsWith('@xcausxn for Wardog Servers')), isTrue);
      expect(l.any((x) => x.text.startsWith('@inch for WARDOGS Server List')), isTrue);
      expect(l.last.kind, isNot(2));
      for (final x in l) {
        expect(foreignName.hasMatch(x.text), isFalse, reason: x.text);
        expect(x.text.contains('\u2014') || x.text.contains('\u2013') || x.text.contains(';'), isFalse, reason: x.text);
        expect(x.text.contains('http://'), isFalse, reason: x.text);
        for (final p in x.pieces) {
          expect(p.url.isEmpty || (p.url.startsWith('https://') && Uri.tryParse(p.url)?.host.isNotEmpty == true), isTrue, reason: p.url);
        }
      }
      // an http link stays text
      expect(creditsLines('1', text: '[a](http://x.org)').single.pieces.single.url, '');
    });

    test('only explicit markdown https links are clickable and dead or bare hostnames stay plain text', () {
      final l = creditsLines('1.1.0');
      final linkedUrls = <String>{
        for (final line in l)
          for (final p in line.pieces)
            if (p.url.isNotEmpty) p.url,
      };
      const expectedAliveLinks = <String>[
        'https://baseq.fr',
        'https://frag-net.com',
        'https://ofpisnotdead.com',
        'https://excessiveplus.net',
        'https://etmaster.net',
        'https://1fxmod.org',
        'https://stvef.org',
        'https://quakehub.net',
        'https://cstrike.ndlp.info',
        'https://betastrike.net',
        'https://open.mp',
      ];
      for (final u in expectedAliveLinks) {
        expect(linkedUrls, contains(u), reason: 'missing verified explicit link $u');
      }
      const forbiddenLinks = <String>[
        'https://api.steampowered.com',
        'https://master.hypercoop.tk',
        'https://won2.steamlessproject.nl',
        'https://sauerbraten.org',
        'https://noccer.de',
        'https://hosthpc.com',
        'https://avp2msp.com',
        'https://retro-core.de',
        'https://fodquake.net',
        'https://daggolin.de',
        'https://tjps.eu',
        'https://forbidden.gg',
        'https://worldofpadman.com',
        'https://eisbaer.essentrix.net',
        'https://hl.la10cy.net',
        'https://qtracker.com',
        'https://www.smokin-guns.org',
        'https://order-of-phalanx.net',
        'https://cs16.net',
        'https://www.open.mp',
      ];
      for (final u in forbiddenLinks) {
        expect(linkedUrls, isNot(contains(u)), reason: 'dead or bare host should not be linked: $u');
      }
      // BaseQ.fr keeps original display casing while linking lowercase https://baseq.fr.
      final baseqLine = l.firstWhere((x) => x.text.contains('Ch0wW from BaseQ.fr'));
      expect(baseqLine.pieces, contains((text: 'BaseQ.fr', url: 'https://baseq.fr')));
      // Plain-text hostnames remain present in copy without link pieces.
      final eisbaerLine = l.firstWhere((x) => x.text.contains('eisbaer.essentrix.net'));
      expect(eisbaerLine.pieces.where((p) => p.url.isNotEmpty), isEmpty);
      // Bare hostnames, emails, versions, files, and http URLs never auto-link.
      const bareInput = 'example.com, api.steampowered.com, hl.exe, rehlsw@proton.me, http://legacy.org, v2.1.0';
      final parsed = creditsLines('1.1.0', text: bareInput).single;
      expect(parsed.pieces.where((p) => p.url.isNotEmpty), isEmpty);
    });

    test('AppBuildInfo formats dart-define build metadata and local dev fallbacks cleanly', () {
      const release = AppBuildInfo(
        version: '1.1.0',
        date: '2026-12-30',
        commit: '6ba7c39',
        platform: 'Windows',
        arch: 'x64',
        mode: 'release',
      );
      expect(release.buildDateLine, 'Build date: 2026-12-30 UTC');
      expect(release.buildInfoLine, 'Build info: Windows x64, release, 6ba7c39');

      const webBuild = AppBuildInfo(
        version: '1.1.0',
        date: '2026-12-30 UTC',
        commit: 'abc1234',
        platform: 'Web',
        arch: 'web',
        mode: 'release',
      );
      expect(webBuild.buildDateLine, 'Build date: 2026-12-30 UTC');
      expect(webBuild.buildInfoLine, 'Build info: Web, release, abc1234');

      const localDev = AppBuildInfo(
        version: '1.1.0',
        date: '',
        commit: '',
        platform: 'Windows',
        arch: '',
        mode: 'debug',
      );
      expect(localDev.buildDateLine, 'Build date: local dev build');
      expect(localDev.buildInfoLine, 'Build info: Windows, debug, local');
    });

    testWidgets('window: the text, build info, a link click opens its address, Close', (t) async {
      final opened = <String>[];
      final old = openAboutLink;
      openAboutLink = opened.add;
      addTearDown(() => openAboutLink = old);
      final ctx = await host(t);
      const customInfo = AppBuildInfo(
        version: '1.0.0',
        date: '2026-12-30',
        commit: '6ba7c39',
        platform: 'Windows',
        arch: 'x64',
        mode: 'release',
      );
      unawaited(showCredits(ctx, version: '1.0.0', buildInfo: customInfo));
      await t.pumpAndSettle();
      expect(find.text('Credits'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('credits:logo')), findsOneWidget);
      final markFinder = find.byKey(const ValueKey<String>('credits:mark'));
      expect(markFinder, findsOneWidget);
      expect(t.widget<RehlswAppBadge>(markFinder).size, greaterThan(0));
      final markPaint = t.widget<CustomPaint>(find.descendant(of: markFinder, matching: find.byType(CustomPaint)));
      final painter = markPaint.painter! as LogoMarkPainter;
      expect(painter.plate, const Color(0xFF1E1E22));
      expect(painter.head, const Color(0xFFFFB020));
      expect(painter.nine, const Color(0xFFFFFFFF));
      expect(t.getSize(markFinder).width, greaterThan(0));
      expect(t.getSize(markFinder).height, greaterThan(0));
      expect(find.byKey(const ValueKey<String>('credits:build-date')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('credits:build-info')), findsOneWidget);
      expect(find.text('Build date: 2026-12-30 UTC'), findsOneWidget);
      expect(find.text('Build info: Windows x64, release, 6ba7c39'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('credits:disclaimer')), findsOneWidget);
      final srcRich = t.widget<RichText>(find.descendant(of: find.byKey(const ValueKey<String>('credits-line:2')), matching: find.byType(RichText)));
      final srcSpan = (srcRich.text as TextSpan).children!.whereType<TextSpan>().expand((s) => s.children ?? [s]).whereType<TextSpan>().firstWhere((s) => s.text == 'github.com/triple030/reHLSW');
      (srcSpan.recognizer! as TapGestureRecognizer).onTap!();
      final rich = t.widget<RichText>(find.descendant(of: find.byKey(const ValueKey<String>('credits-line:4')), matching: find.byType(RichText)));
      final span = (rich.text as TextSpan).children!.whereType<TextSpan>().expand((s) => s.children ?? [s]).whereType<TextSpan>().firstWhere((s) => s.text == 'triple');
      (span.recognizer! as TapGestureRecognizer).onTap!();
      expect(opened, ['https://github.com/triple030/reHLSW', 'https://github.com/triple030']);
      await t.tap(find.byKey(const ValueKey<String>('dialog-button:Close')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('credits:text')), findsNothing);
    });

    for (final cfg in <(String, RehlswColors, plat.SizePreset, int)>[
      ('reHLSW Dark default', RehlswColors.dark, plat.SizePreset.normal, 0),
      ('reHLSW Bright large step 2', RehlswColors.bright, plat.SizePreset.large, 2),
      ('2003 Original', classicSkinThemes['2003 Original']!, plat.SizePreset.normal, 0),
    ]) {
      testWidgets('header logo fits inside dialog without overflow: ${cfg.$1}', (t) async {
        t.view.physicalSize = const Size(900, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        BuildContext? ctx;
        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RehlswTheme(
              colors: cfg.$2,
              metrics: metricsFor(preset: cfg.$3, textPx: cfg.$4),
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => Builder(
                      builder: (c) {
                        ctx = c;
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        unawaited(showCredits(ctx!, version: '1.0.0'));
        await t.pumpAndSettle();
        final dlgRect = t.getRect(find.byKey(const ValueKey<String>('dialog:credits')));
        final logoRect = t.getRect(find.byKey(const ValueKey<String>('credits:logo')));
        final textRect = t.getRect(find.byKey(const ValueKey<String>('credits:text')));
        final closeRect = t.getRect(find.byKey(const ValueKey<String>('dialog-button:Close')));
        expect(logoRect.left, greaterThanOrEqualTo(dlgRect.left));
        expect(logoRect.right, lessThanOrEqualTo(dlgRect.right));
        expect(logoRect.bottom, lessThanOrEqualTo(textRect.top));
        expect(textRect.bottom, lessThanOrEqualTo(closeRect.top));
        expect(closeRect.bottom, lessThanOrEqualTo(dlgRect.bottom));
        if (cfg.$1 == '2003 Original') {
          final dateText = t.widget<Text>(
            find.descendant(of: find.byKey(const ValueKey<String>('credits:build-date')), matching: find.byType(Text)),
          );
          final infoText = t.widget<Text>(
            find.descendant(of: find.byKey(const ValueKey<String>('credits:build-info')), matching: find.byType(Text)),
          );
          expect(dateText.style!.fontFamily, startsWith('Px Tahoma '));
          expect(infoText.style!.fontFamily, startsWith('Px Tahoma '));
        }
      });
    }

    for (final dpr in const <double>[1.0, 1.25, 1.5, 2.0]) {
      testWidgets('vector badge and header fit cleanly at ${dpr}x DPR without overflow', (t) async {
        t.view.physicalSize = Size(900 * dpr, 800 * dpr);
        t.view.devicePixelRatio = dpr;
        addTearDown(t.view.reset);
        BuildContext? ctx;
        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: RehlswTheme(
              colors: RehlswColors.dark,
              metrics: metricsFor(preset: plat.SizePreset.normal, textPx: 0),
              child: Overlay(
                initialEntries: <OverlayEntry>[
                  OverlayEntry(
                    builder: (_) => Builder(
                      builder: (c) {
                        ctx = c;
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        unawaited(showCredits(ctx!, version: '1.1.0'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        final dlgRect = t.getRect(find.byKey(const ValueKey<String>('dialog:credits')));
        final markRect = t.getRect(find.byKey(const ValueKey<String>('credits:mark')));
        final logoRect = t.getRect(find.byKey(const ValueKey<String>('credits:logo')));
        expect(markRect.size, const Size.square(40));
        expect(
          find.byKey(const ValueKey<String>('credits:mark')),
          paints
            ..rrect(
              rrect: RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 40, 40), const Radius.circular(40 * 0.14)),
              color: const Color(0xFF1E1E22),
            )
            ..path(color: const Color(0xFFFFB020))
            ..path(color: const Color(0xFFFFFFFF)),
        );
        expect(logoRect.left, greaterThanOrEqualTo(dlgRect.left));
        expect(logoRect.right, lessThanOrEqualTo(dlgRect.right));
      });
    }
  });
}
