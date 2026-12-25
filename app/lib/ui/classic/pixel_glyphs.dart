import 'dart:ui';

import '../../theme/tokens.g.dart';

/// Pixel glyphs of the 2003 skin: x, y, 0xRRGGBB per pixel.
abstract final class PixelGlyphs {
  static const List<int> close = <int>[
    0, 0, 0x717B69, 1, 0, 0x7B8573, 8, 0, 0x7B8573, 9, 0, 0x717B69, 0, 1, 0x7B8573, 1, 1, 0x889180, 2, 1, 0x838C7B,
    7, 1, 0x838C7B, 8, 1, 0x889180, 9, 1, 0x7B8573, 1, 2, 0x838C7B, 2, 2, 0x889180, 3, 2, 0x838C7B, 6, 2, 0x838C7B,
    7, 2, 0x889180, 8, 2, 0x838C7B, 2, 3, 0x838C7B, 3, 3, 0x889180, 4, 3, 0x838C7B, 5, 3, 0x838C7B, 6, 3, 0x889180,
    7, 3, 0x838C7B, 3, 4, 0x838C7B, 4, 4, 0x889180, 5, 4, 0x889180, 6, 4, 0x838C7B, 3, 5, 0x838C7B, 4, 5, 0x889180,
    5, 5, 0x889180, 6, 5, 0x838C7B, 2, 6, 0x838C7B, 3, 6, 0x889180, 4, 6, 0x838C7B, 5, 6, 0x838C7B, 6, 6, 0x889180,
    7, 6, 0x838C7B, 1, 7, 0x838C7B, 2, 7, 0x889180, 3, 7, 0x838C7B, 6, 7, 0x838C7B, 7, 7, 0x889180, 8, 7, 0x838C7B,
    0, 8, 0x7B8573, 1, 8, 0x889180, 2, 8, 0x838C7B, 7, 8, 0x838C7B, 8, 8, 0x889180, 9, 8, 0x7B8573, 0, 9, 0x717B69,
    1, 9, 0x7B8573, 8, 9, 0x7B8573, 9, 9, 0x717B69,
  ];

  static const List<int> minimize = <int>[
    0, 0, 0x65705D, 1, 0, 0x798371, 2, 0, 0x798371, 3, 0, 0x798371, 4, 0, 0x798371, 5, 0, 0x798371, 6, 0, 0x798371,
    7, 0, 0x747D6B, 0, 1, 0x6D7865, 1, 1, 0x889180, 2, 1, 0x889180, 3, 1, 0x889180, 4, 1, 0x889180, 5, 1, 0x889180,
    6, 1, 0x889180, 7, 1, 0x818A79, 1, 2, 0x6D7865, 2, 2, 0x6D7865, 3, 2, 0x6D7865, 4, 2, 0x6D7865, 5, 2, 0x6D7865,
    6, 2, 0x6D7865, 7, 2, 0x6A7462,
  ];

  static const List<int> grip = <int>[
    20, 9, 0x6C7564, 19, 10, 0x6C7564, 20, 10, 0x889180, 18, 11, 0x6C7564, 19, 11, 0x889180, 20, 11, 0x798371,
    17, 12, 0x6C7564, 18, 12, 0x889180, 19, 12, 0x798371, 16, 13, 0x6C7564, 17, 13, 0x889180, 18, 13, 0x798371,
    20, 13, 0x808978, 15, 14, 0x6C7564, 16, 14, 0x889180, 17, 14, 0x798371, 19, 14, 0x808978, 20, 14, 0x818978,
    14, 15, 0x6C7564, 15, 15, 0x889180, 16, 15, 0x798371, 18, 15, 0x808978, 19, 15, 0x818978, 13, 16, 0x6C7564,
    14, 16, 0x889180, 15, 16, 0x798371, 17, 16, 0x808978, 18, 16, 0x7E8876, 20, 16, 0x767F6E, 12, 17, 0x6C7564,
    13, 17, 0x889180, 14, 17, 0x798371, 16, 17, 0x808978, 17, 17, 0x7E8876, 19, 17, 0x767F6E, 20, 17, 0x828B79,
    11, 18, 0x6C7564, 12, 18, 0x889180, 13, 18, 0x7B8573, 15, 18, 0x808978, 16, 18, 0x7E8876, 18, 18, 0x788171,
    19, 18, 0x828B79, 10, 19, 0x6C7564, 11, 19, 0x889180, 12, 19, 0x7B8573, 14, 19, 0x808978, 15, 19, 0x7E8876,
    17, 19, 0x788171, 18, 19, 0x828B79,
  ];

  static const List<int> arrowUp = <int>[
    7, 6, 0x838E79, 6, 7, 0x8E9884, 7, 7, 0xA0AA95, 8, 7, 0x949E89, 5, 8, 0x8E9884, 6, 8, 0xA0AA95, 7, 8, 0xA0AA95,
    8, 8, 0xA0AA95, 9, 8, 0x949E89, 4, 9, 0x8E9884, 5, 9, 0xA0AA95, 6, 9, 0xA0AA95, 7, 9, 0xA0AA95, 8, 9, 0xA0AA95,
    9, 9, 0xA0AA95, 10, 9, 0x949E89, 3, 10, 0x7F8A75, 4, 10, 0x97A18C, 5, 10, 0x97A18C, 6, 10, 0x97A18C,
    7, 10, 0x97A18C, 8, 10, 0x97A18C, 9, 10, 0x97A18C, 10, 10, 0x97A18C, 11, 10, 0x87917D,
  ];

  static const List<int> arrowDown = <int>[
    3, 5, 0x7F8A75, 4, 5, 0x99A38E, 5, 5, 0x99A38E, 6, 5, 0x99A38E, 7, 5, 0x99A38E, 8, 5, 0x99A38E, 9, 5, 0x99A38E,
    10, 5, 0x99A38E, 11, 5, 0x87917D, 4, 6, 0x8E9884, 5, 6, 0xA0AA95, 6, 6, 0xA0AA95, 7, 6, 0xA0AA95, 8, 6, 0xA0AA95,
    9, 6, 0xA0AA95, 10, 6, 0x949E89, 5, 7, 0x8E9884, 6, 7, 0xA0AA95, 7, 7, 0xA0AA95, 8, 7, 0xA0AA95, 9, 7, 0x949E89,
    6, 8, 0x8E9884, 7, 8, 0xA0AA95, 8, 8, 0x949E89, 7, 9, 0x838E79,
  ];

  static final List<int> _allSourceColors = <int>{
    for (final g in <List<int>>[close, minimize, grip, arrowUp, arrowDown])
      for (var i = 2; i < g.length; i += 3) g[i],
  }.toList(growable: false);

  static (int, int, int, bool)? _swapKey;
  static Map<int, int>? _swapCache;

  /// Palette swap for themed 2003 skins; null for 2003 Original so original pixels stay bit-identical.
  static Map<int, int>? swapFor(RehlswColors c) {
    final light = c.role('frame/light') ?? c.etchLight;
    final winRgb = c.content.toARGB32() & 0xFFFFFF;
    final lightRgb = light.toARGB32() & 0xFFFFFF;
    final dimRgb = c.textSecondary.toARGB32() & 0xFFFFFF;
    if (winRgb == 0x4C5844 && lightRgb == 0x889180 && dimRgb == 0xA0AA95 && c.isDark) {
      return null;
    }
    final key = (winRgb, lightRgb, dimRgb, c.isDark);
    if (_swapKey == key) {
      return _swapCache;
    }
    int mixRgb(int a, int b, double t) {
      final u = t.clamp(0.0, 1.0);
      final r = (((a >> 16) & 0xFF) + (((b >> 16) & 0xFF) - ((a >> 16) & 0xFF)) * u).round();
      final g = (((a >> 8) & 0xFF) + (((b >> 8) & 0xFF) - ((a >> 8) & 0xFF)) * u).round();
      final bl = ((a & 0xFF) + ((b & 0xFF) - (a & 0xFF)) * u).round();
      return (r << 16) | (g << 8) | bl;
    }

    final glyphPeak = c.isDark ? lightRgb : dimRgb;
    final map = <int, int>{};
    for (final src in _allSourceColors) {
      final g = (src >> 8) & 0xFF;
      if (g > 145) {
        map[src] = mixRgb(winRgb, dimRgb, (g - 120) / 50.0);
      } else {
        map[src] = mixRgb(winRgb, glyphPeak, (g - 88) / 57.0);
      }
    }
    _swapKey = key;
    return _swapCache = map;
  }

  /// Paints [glyph] with its top left corner at [at]; [swap] replaces colours (a look's palette).
  static void paint(Canvas canvas, List<int> glyph, Offset at, {Map<int, int>? swap}) {
    final p = Paint()..isAntiAlias = false;
    for (var i = 0; i + 2 < glyph.length; i += 3) {
      p.color = Color(0xFF000000 | (swap?[glyph[i + 2]] ?? glyph[i + 2]));
      canvas.drawRect(Rect.fromLTWH(at.dx + glyph[i], at.dy + glyph[i + 1], 1, 1), p);
    }
  }
}
