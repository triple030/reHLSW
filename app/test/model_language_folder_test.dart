// 13 S19, S65: the language folder buttons of Settings say so when the data folder takes no file, and never throw.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/settings_controller.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

void main() {
  test('13 S65 a read only data folder: the template button gives a note, not an exception', () {
    final fs = plat.MemFs()..readOnlyDirs.add('/user/lang');
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: fs, userDir: '/user');
    addTearDown(ctl.dispose);
    ctl.createLanguageTemplate();
    expect(ctl.noteError, isTrue);
    expect(ctl.note, startsWith('Could not'));
  });

  test('13 S65 the template is written when the folder takes files', () {
    final fs = plat.MemFs();
    final ctl = SettingsController(ui: UiSettings.memory(), catalog: catalog, fs: fs, userDir: '/user');
    addTearDown(ctl.dispose);
    ctl.createLanguageTemplate();
    expect(ctl.noteError, isFalse);
    expect(fs.exists('/user/lang/_template.txt'), isTrue);
  });
}
