// 13 S98k (About / Credits).
import 'dart:async';

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/credits.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/home/about_windows.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'games_dialogs_test.dart' show host;
import 'names_test.dart' show foreignName;

void main() {
  group('Credits (S98k)', () {
    test('lines: version, headings, https links anywhere in a line, gaps; no dead masters or trace of the reference tool', () {
      final l = creditsLines('1.0.0');
      expect(l.first.text, 'Author: triple');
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
        expect(x.text.contains('—') || x.text.contains('–') || x.text.contains(';'), isFalse, reason: x.text);
        expect(x.text.contains('http://'), isFalse, reason: x.text);
        for (final p in x.pieces) {
          expect(p.url.isEmpty || (p.url.startsWith('https://') && Uri.tryParse(p.url)?.host.isNotEmpty == true), isTrue, reason: p.url);
        }
      }
      // an http link stays text
      expect(creditsLines('1', text: '[a](http://x.org)').single.pieces.single.url, '');
    });

    testWidgets('window: the text, a link click opens its address, Close', (t) async {
      final opened = <String>[];
      final old = openAboutLink;
      openAboutLink = opened.add;
      addTearDown(() => openAboutLink = old);
      final ctx = await host(t);
      unawaited(showCredits(ctx, version: '1.0.0'));
      await t.pumpAndSettle();
      expect(find.text('Credits'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('credits:logo')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('credits:disclaimer')), findsOneWidget);
      final rich = t.widget<RichText>(find.descendant(of: find.byKey(const ValueKey<String>('credits-line:0')), matching: find.byType(RichText)));
      final span = (rich.text as TextSpan).children!.whereType<TextSpan>().expand((s) => s.children ?? [s]).whereType<TextSpan>().firstWhere((s) => s.text == 'triple');
      (span.recognizer! as TapGestureRecognizer).onTap!();
      expect(opened, ['https://github.com/triple030']);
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
      });
    }
  });
}
