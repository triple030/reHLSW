import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/classic/old_parts.dart';
import 'package:rehlsw/ui/games/cod4x_dialogs.dart';
import 'package:rehlsw/ui/widgets/controls.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

Future<BuildContext> _host(WidgetTester t, {RehlswColors? colors}) async {
  late BuildContext ctx;
  await t.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RehlswTheme(
        colors: colors ?? RehlswColors.dark,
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
  return ctx;
}

void main() {
  for (final cfg in <(String, RehlswColors)>[
    ('Modern Dark', RehlswColors.dark),
    ('2003 Original', classicSkinThemes['2003 Original']!),
  ]) {
    testWidgets('CoD4X consent dialog discloses sources/auto-updater and returns false on Cancel, true on Install (${cfg.$1})', (t) async {
      t.view.physicalSize = const Size(900, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final ctx = await _host(t, colors: cfg.$2);
      final cancelFut = showCod4xConsentDialog(
        ctx,
        gameDir: r'C:\Games\CoD4',
        appDataDir: r'C:\Users\Alice\AppData\Local\CallofDuty4MW',
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('dialog:cod4x-consent')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('cod4x-consent:install')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('cod4x-consent:cancel')), findsOneWidget);
      final texts = <String>[
        for (final p in t.widgetList<PText>(find.byType(PText))) p.data ?? '',
        for (final o in t.widgetList<OldLines>(find.byType(OldLines))) o.text,
      ].join('\n');
      expect(texts, contains('callofduty4x/CoD4x-mss (1.0.2)'));
      expect(texts, contains('callofduty4x/CoD4x-launcher (1.1.3)'));
      expect(texts, contains('callofduty4x/CoD4x_Client_pub (21.8)'));
      expect(texts, contains('launcher.dll'));
      expect(texts, contains('miles32.dll'));
      expect(texts, contains('iw3mp.exe'));
      expect(texts, contains(r'C:\Games\CoD4'));
      await t.tap(find.byKey(const ValueKey<String>('cod4x-consent:cancel')));
      await t.pumpAndSettle();
      expect(await cancelFut, isFalse);

      final acceptFut = showCod4xConsentDialog(
        ctx,
        gameDir: r'C:\Games\CoD4',
        appDataDir: r'C:\Users\Alice\AppData\Local\CallofDuty4MW',
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey<String>('cod4x-consent:install')));
      await t.pumpAndSettle();
      expect(await acceptFut, isTrue);
    });
  }
}
