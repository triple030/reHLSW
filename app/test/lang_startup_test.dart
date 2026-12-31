import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => Lang.use('English', const <String, String>{}));

  test('Lang.loadStartupRemote bounds stalled fetch to budget and applies reactively when completed later', () async {
    final fs = plat.MemFs()..write('/shipped/lang/German.txt', utf8.encode('@name = Deutsch\nSettings => Einstellungen\n'));
    final langs = Lang.files(fs, '/shipped', '/user');
    final gate = Completer<void>();
    const selected = 'German';

    final sw = Stopwatch()..start();
    await Lang.loadStartupRemote(
      langs,
      requested: selected,
      currentLanguage: () => selected,
      budget: const Duration(milliseconds: 50),
      fetchNames: () => gate.future,
    );
    sw.stop();

    expect(sw.elapsedMilliseconds, lessThan(500), reason: 'cold start must not stall waiting for hung language fetch');
    expect(Lang.key, 'English', reason: 'falls back to English until remote language arrives');

    // Completing the in-flight fetch updates the active language reactively.
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(Lang.key, 'German');
    expect(Lang.tr('Settings'), 'Einstellungen');
  });

  test('Lang.loadStartupRemote does not clobber a manual language switch made after timeout', () async {
    final fs = plat.MemFs()
      ..write('/shipped/lang/German.txt', utf8.encode('@name = Deutsch\nSettings => Einstellungen\n'))
      ..write('/shipped/lang/French.txt', utf8.encode('@name = Francais\nSettings => Parametres\n'));
    final langs = Lang.files(fs, '/shipped', '/user');
    final gate = Completer<void>();
    var selected = 'German';

    await Lang.loadStartupRemote(
      langs,
      requested: selected,
      currentLanguage: () => selected,
      budget: const Duration(milliseconds: 30),
      fetchNames: () => gate.future,
    );
    expect(Lang.key, 'English');

    // User switches manually to French before the slow startup German fetch resolves.
    selected = 'French';
    await Lang.loadNow(langs, 'French');
    expect(Lang.key, 'French');

    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(Lang.key, 'French');
    expect(Lang.tr('Settings'), 'Parametres');
  });

  test('Lang.loadStartupRemote does not clobber cross-tab switch to English during stage-2 language load', () async {
    final fs = plat.MemFs()..write('/shipped/lang/German.txt', utf8.encode('@name = Deutsch\nSettings => Einstellungen\n'));
    final langs = Lang.files(fs, '/shipped', '/user');
    final fileGate = Completer<void>();
    var selected = 'German';

    await Lang.loadStartupRemote(
      langs,
      requested: selected,
      currentLanguage: () => selected,
      budget: const Duration(milliseconds: 30),
      fetchNames: () async {},
      loadLanguage: (l, key, {stillWanted}) async {
        await fileGate.future;
        await Lang.loadNow(l, key, stillWanted: stillWanted);
      },
    );
    expect(Lang.key, 'English');

    // Another tab changes saved language back to English while German.txt is still in flight.
    selected = 'English';
    fileGate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(Lang.key, 'English');
    expect(Lang.tr('Settings'), 'Settings');
  });
}
