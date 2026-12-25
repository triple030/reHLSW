import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/credits.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/games/games_dialogs.dart';
import 'package:rehlsw/ui/home/about_windows.dart';
import 'package:rehlsw/ui/settings/settings_window.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3Net;
import 'support.dart';

ClientManifest _client(String name, String source, {bool isDefault = false, List<ClientItem> extras = const <ClientItem>[]}) => ClientManifest()
  ..game = 'quake3'
  ..name = name
  ..isDefault = isDefault
  ..items.addAll(<ClientItem>[
    ClientItem(name: name, spec: source, required: true),
    ...extras,
  ]);

void main() {
  test('UX-A1a: InstallPlan resolves new client extras and disk size after chooseClient', () async {
    final g = catalog.byKey('quake3')!;
    final c1 = _client(
      'Client One',
      'gh:a/one:one.zip',
      isDefault: true,
      extras: <ClientItem>[
        ClientItem(name: 'Extra One', spec: 'gh:a/one:extra1.zip', isDefault: true),
      ],
    );
    final c2 = _client(
      'Client Two',
      'gh:b/two:two.zip',
      extras: <ClientItem>[
        ClientItem(name: 'Extra Two', spec: 'gh:b/two:extra2.zip', isDefault: true),
      ],
    );
    final plan = InstallPlan(g, <ClientManifest>[c1, c2]);
    Future<ReleaseAsset> resolve(String spec) async => ReleaseAsset(
      url: 'https://example.invalid/$spec',
      name: spec.split(':').last,
      release: '1.0',
      size: 1024 * 1024,
    );
    Future<int?> diskOf(ClientItem item, ReleaseAsset a) async => a.size * 2;

    await plan.lookUp(resolve, diskOf: diskOf);
    expect(plan.diskLine(), 'On disk: 4 MB');

    plan.chooseClient(1);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final extraRow = plan.rows().firstWhere((r) => r.kind == 'extra' && r.text == 'Extra Two');
    expect(extraRow.size, isNot('...'));
    expect(plan.diskLine(), 'On disk: 4 MB');
  });

  testWidgets('UX-A1b: showOfficialInstall preserves user-edited target folder across client switch', (t) async {
    final g = catalog.byKey('quake3')!;
    final c1 = _client('Client One', 'gh:a/one:one.zip', isDefault: true);
    final c2 = _client('Client Two', 'gh:b/two:two.zip');
    final plan = InstallPlan(g, <ClientManifest>[c1, c2]);
    late BuildContext hostCtx;
    await t.pumpWidget(RehlswHost(child: Builder(builder: (c) {
      hostCtx = c;
      return const SizedBox();
    })));
    await t.pump();

    final future = showOfficialInstall(
      hostCtx,
      plan,
      target: r'C:\Games\Quake3Arena',
      free: (_) => '50 GB free',
    );
    await t.pumpAndSettle();

    await t.enterText(find.byKey(const ValueKey<String>('official:path')), r'D:\MyCustomGames\Quake3Arena');
    await t.pump();

    await t.tap(find.byKey(const ValueKey<String>('official:client:Client Two')));
    await t.pumpAndSettle();

    final field = t.widget<EditableText>(find.descendant(
      of: find.byKey(const ValueKey<String>('official:path')),
      matching: find.byType(EditableText),
    ));
    expect(field.controller.text, r'D:\MyCustomGames\Quake3Arena');

    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
    await t.pumpAndSettle();
    expect(await future, isNull);
  });

  testWidgets('UX-A3: Settings Games list scrolls to bottom on End key', (t) async {
    final m = model(net: q3Net());
    final ctl = SettingsController(ui: UiSettings(m.settings), catalog: catalog, fs: plat.MemFs(), userDir: '/user', initialTab: SettingsTab.games);
    addTearDown(ctl.dispose);
    await t.pumpWidget(RehlswHost(
      child: SizedBox(
        width: SettingsWindow.defaultSize.width,
        height: SettingsWindow.defaultSize.height,
        child: SettingsWindow(ctl: ctl, iconOf: (_) => 'quake3', onClose: () {}),
      ),
    ));
    await t.pumpAndSettle();

    final rows = ctl.supportedGames;
    expect(rows.length, greaterThan(30));
    await t.tap(find.byKey(ValueKey<String>('settings:supported:${rows[1].game.key}')));
    await t.pump();

    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pumpAndSettle();

    expect(ctl.selectedSupportedKey, rows.last.game.key);
    final scroll = t.state<ScrollableState>(find.descendant(
      of: find.byKey(const ValueKey<String>('settings-window')),
      matching: find.byType(Scrollable),
    ).last);
    expect(scroll.position.pixels, greaterThan(0));
  });

  testWidgets('UX-A5: closing showPlainInstall while pickFolder is pending does not throw', (t) async {
    late BuildContext hostCtx;
    await t.pumpWidget(RehlswHost(child: Builder(builder: (c) {
      hostCtx = c;
      return const SizedBox();
    })));
    await t.pump();

    final pending = Completer<String?>();
    final future = showPlainInstall(
      hostCtx,
      game: 'Quake III',
      size: '50 MB',
      root: r'C:\Games\Q3',
      free: (_) => '10 GB free',
      pickFolder: () => pending.future,
    );
    await t.pumpAndSettle();

    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Browse...')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey<String>('dialog-button:Cancel')));
    await t.pumpAndSettle();
    expect(await future, isNull);

    pending.complete(r'D:\LateFolder');
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('UX-A6: CreditsText is a StatefulWidget that disposes recognizers', (t) async {
    const widget = CreditsText(lines: <CreditsLine>[
      CreditsLine(0, <CreditsPiece>[
        (text: 'Project ', url: ''),
        (text: 'rehlsw.example.test', url: 'https://rehlsw.example.test'),
      ]),
    ]);
    expect(widget, isA<StatefulWidget>());
    await t.pumpWidget(const RehlswHost(child: SizedBox(width: 460, height: 200, child: widget)));
    await t.pump();
    await t.pumpWidget(const RehlswHost(child: SizedBox()));
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
