// 13 S52g: a new window sends no picture to the graphics card in its first frames. Every place in the app that makes a
// picture (an upload through the engine, or a raster snapshot) is known here with the reason it is no part of a
// window's opening; a new one fails until it is drawn as flat shapes (S52e) or its reason is written here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// File (under lib/) and why its pictures are no part of a window's first frames.
const Map<String, String> allowed = <String, String>{
  'core/geo_service.dart': 'single 3:2 country flag atlas decoded once asynchronously at start, never per window opening',
  'main.dart': 'check runs only: the shots of the windows (--shot)',
  'theme/kit.dart': 'the kit skins only; no shipped skin has a kit since Tiger went (13 S24a)',
  'theme/kit_raster.dart': 'the kit skins only; no shipped skin has a kit since Tiger went (13 S24a)',
  'ui/win/win_style.dart': 'the dotted scroll bar track of Windows 2000: one 2 x 2 picture per colour pair and program run',
  'ui/classic/pixel_parts.dart': 'the 16 px logo mark: read once per program run',
  'ui/games/add_game_window.dart': "the user's own icon, shown once it is chosen",
  'ui/games/game_options.dart': "the user's own icon of the game (decoded once, kept by the engine's image cache)",
  'ui/home/about_windows.dart': 'the credits logo asset (kept by the image cache after its first use)',
  'ui/servers/join_dialogs.dart': 'the logo mark asset (kept by the image cache after its first use)',
  'ui/widgets/paint_io.dart': 'the game icons: decoded at the start (GameIconCache.warm), own icons through the image cache',
  'ui/widgets/paint_web.dart': 'the game icons of the web version: one atlas decoded at the start (GameIconCache.warm), drawn from as it is',
  'ui/win/win_parts.dart': 'the tool bar pictures of the Windows themes: read once per program run, at the start',
  'web/web_stage.dart': 'Web Lite only: desktop shortcut logo asset on the web stage, never used in desktop window openings',
};

final RegExp makesPicture = RegExp(
  r'decodeImageFromPixels\(|decodeImageFromList\(|instantiateImageCodec\(|toImageSync\(|\.toImage\(|'
  r'Image\.(memory|asset|file|network)\(|(Asset|Memory|File|Network)Image\(|ImageShader\(',
);

void main() {
  test('13 S52g: only the known places make a picture; every part of a look is drawn as flat shapes', () {
    final lib = Directory('lib');
    final found = <String, int>{};
    for (final f in lib.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) {
        continue;
      }
      final rel = f.path.substring(lib.path.length + 1).replaceAll(r'\', '/');
      final n = makesPicture.allMatches(f.readAsStringSync()).length;
      if (n > 0) {
        found[rel] = n;
      }
    }
    final unknown = <String>[for (final k in found.keys) if (!allowed.containsKey(k)) k]..sort();
    expect(unknown, isEmpty, reason: 'these files make pictures: draw their parts as flat shapes (13 S52e, S52g) or give the reason here');
    for (final k in <String>['ui/win/xp_theme.dart', 'ui/win/win_look.dart', 'ui/win/win_frame.dart', 'ui/win/win_shell.dart', 'ui/settings/settings_0507.dart', 'ui/classic/skin_parts.dart', 'ui/classic/soft_canvas.dart']) {
      expect(found[k], isNull, reason: '$k draws its parts as flat shapes');
    }
  });
}
