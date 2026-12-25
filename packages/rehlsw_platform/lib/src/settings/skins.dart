/// Skins and themes (spec 13, skins), start window (start-window), window places (window-places).
library;

class Skin {
  const Skin(this.name, this.themes);
  final String name;
  final List<String> themes;
}

abstract final class Skins {
  /// Curated TrackerScheme themes available on all active skins.
  static const List<String> curatedThemes = [
    'Dark Grey',
    'Dark Glass',
    'Black & White',
    'Black',
    'Acid',
    'Grey & Orange',
    'Classic Dark',
    'Khaki',
    'Night',
    'Black & Gold',
    'Black & Red',
    'Moss',
    'Deep Blue',
    'Navy',
    'Black & Blue',
    'Gruvbox',
    'Paper',
    'Noir Glass',
    'Steel',
    'Slate Glass',
  ];

  /// In this order (S21).
  static const List<Skin> all = [
    Skin('reHLSW', ['reHLSW Bright', 'reHLSW Dark', ...curatedThemes]),
    Skin(retro, ['Retro Bright', 'Retro Dark', ...curatedThemes]),
    Skin('2003', ['2003 Original', ...curatedThemes]),
  ];

  /// Whether [theme] is one of the shared curated color themes.
  static bool isCurated(String? theme) => theme != null && curatedThemes.contains(theme);

  /// The one-window skin (S100e): the old app's Classic window in the modern reHLSW look (Retro Bright, Retro Dark).
  static const String retro = 'reHLSW Retro';

  /// Default (S25).
  static const String defaultSkin = 'reHLSW', defaultTheme = 'reHLSW Dark';

  /// The themes of reHLSW Retro in the modern look (S100v); Retro Dark is the skin's default.
  static const String retroBright = 'Retro Bright', retroDark = 'Retro Dark';

  /// The theme a skin starts with (S23, S100v): its first, but Retro Dark for reHLSW Retro.
  static String defaultThemeOf(Skin s) => s.name == retro ? retroDark : s.themes.first;

  static Skin? byName(String? n) {
    for (final s in all) {
      if (s.name == n) return s;
    }
    return null;
  }

  /// Removed skins Graphite / Tiger -> reHLSW, 2005 / 2007 -> 2003, Windows 2000 / XP -> reHLSW Retro Bright.
  static const Set<String> _removedToDefault = {'Graphite', 'Tiger'};
  static const Set<String> _removedTo2003 = {'2005', '2007'};
  static const Set<String> _removedWindowsSkins = {'Windows 2000', 'Windows XP'};

  static String movedTheme(String theme) => switch (theme) {
    'Graphite Bright' || 'Tiger Bright' => 'reHLSW Bright',
    'Graphite Dark' || 'Tiger Dark' => 'reHLSW Dark',
    '2003 Vector' || '2005 Original' || '2005 Vectorized' || '2007 Original' || '2007 Vectorized' => '2003 Original',
    // S100v: the one Modern theme of before was reHLSW Dark under its own name
    // S100w: the names of the same day before (Modern Bright, Modern Dark)
    'Modern' || 'Modern Dark' => retroDark,
    'Modern Bright' || 'Windows 2000' || 'Windows XP Blue' || 'Windows XP Silver' => retroBright,
    'Obsidian' || 'Noir' || 'Obsidian Glass' || 'Midnight' => 'Noir Glass',
    'Smoked Glass' || 'Smoke' || 'Espresso' => 'Dark Glass',
    'Slate' || 'Sven Slate' => 'Slate Glass',
    'Steel Blue' || 'Marine' || 'Steel Tactical' => 'Steel',
    'Deep Marine' || 'Ink' || 'Cyber Indigo' || 'Amethyst' || 'Kanagawa' => 'Navy',
    'Void' || 'Clear Dark' => 'Black',
    'Monochrome' => 'Black & White',
    'Source' => 'Grey & Orange',
    'Phantom' => 'Night',
    'Khaki Glass' => 'Khaki',
    'Sage' || 'Sage Glass' || 'Pine' || 'Phosphor CRT' || 'Everforest' => 'Moss',
    'Mist' || 'Swiss Blueprint' || 'Frost' || 'Parchment' || 'Gruvbox Light' || 'Alabaster' || 'Linen' || 'Stone' || 'Solar' => 'Paper',
    'Carbon' || 'Graphite' || 'Mocha' => 'Dark Grey',
    'Crimson' || 'Rose Pine' || 'Quake Crimson' => 'Black & Red',
    'Ice Steel' || 'Nord' => 'Black & Blue',
    'Cobalt' || 'Cobalt Glass' || 'Tokyo' => 'Deep Blue',
    'Gunmetal' || 'Olive' || 'Steam Olive' || 'Tactical Olive' => 'Classic Dark',
    'Amber' || 'Amber Glass' || 'Hazard Amber' => 'Black & Gold',
    'Gruvbox Dark' => 'Gruvbox',
    _ => theme,
  };

  /// The skin and theme a start uses (S24): unknown or missing skin = the default; a theme of another skin = the first theme of the skin (S23).
  static ({String skin, String theme}) resolve(String? skin, String? theme) {
    if (_removedToDefault.contains(skin)) {
      skin = defaultSkin;
      theme = theme == null ? null : movedTheme(theme);
    } else if (_removedTo2003.contains(skin)) {
      return (skin: '2003', theme: '2003 Original');
    } else if (_removedWindowsSkins.contains(skin)) {
      return (skin: retro, theme: retroBright);
    }
    final s = byName(skin);
    if (s == null) return (skin: defaultSkin, theme: defaultTheme);
    if (theme != null) theme = movedTheme(theme);
    return (skin: s.name, theme: s.themes.contains(theme) ? theme! : defaultThemeOf(s));
  }

  /// Choosing a skin keeps a shared curated theme when supported, otherwise selects its default theme (S23).
  static String themeOnSkinChange(String skin, [String? currentTheme]) {
    final s = byName(skin);
    if (s == null) return defaultTheme;
    if (currentTheme != null && isCurated(currentTheme) && s.themes.contains(currentTheme)) {
      return currentTheme;
    }
    return defaultThemeOf(s);
  }

  /// Original themes draw the pixel font atlas (S22); every other theme vector text.
  static bool isPixel(String theme) => theme.endsWith(' Original');

  /// A stored skin whose saved theme can be a colour preset or Custom (S77): not a removed Windows skin (they had none).
  static bool takesPresets(String? storedSkin) => !_removedWindowsSkins.contains(storedSkin);

  /// Legacy theme renames before migration.
  static const Map<String, String> _renamed = {
    '2005 Clay': '2005',
  };

  /// An old `ui.theme` value as skin and theme (S26): the classic olive looks to 2003 Original, everything else the default.
  static ({String skin, String theme}) migrate(String? old) {
    final n = _renamed[old] ?? old ?? '';
    if (n == '2003 (default)' ||
        n == '2004 Grey' ||
        n == '2005' ||
        n == '2005 original' ||
        n == '2005 unified' ||
        n == '2007' ||
        n == '2007 original' ||
        n == '2007 unified' ||
        n.startsWith('2007 Flat ')) {
      return (skin: '2003', theme: '2003 Original');
    }
    return (skin: defaultSkin, theme: defaultTheme);
  }
}

/// What opens at start (13 S40 to S45).
class StartPlan {
  const StartPlan(this.opens, {required this.mainMenu});

  /// Window names in order (the newest last, in front).
  final List<String> opens;

  /// The old skins' main menu shows (without a tray, or when nothing else opens).
  final bool mainMenu;

  static const List<String> choices = ['Main', 'Last', 'Servers', 'Games', 'Settings'];
  static const List<String> kept = ['Servers', 'Games'];

  /// [start]: app.startWindow, [last]: app.lastWindow. Main or any unrecognized window name falls back to Servers (S45).
  static StartPlan of(String? start, String last, {required bool tray}) {
    var s = start ?? 'Servers';
    if (!choices.contains(s) || s == 'Main') s = 'Servers';
    final opens = s == 'Last' ? lastWindows(last) : [s];
    return StartPlan(opens, mainMenu: opens.isEmpty || !tray);
  }

  /// The kept names of app.lastWindow, in order.
  static List<String> lastWindows(String last) =>
      [for (final w in last.split(',').map((x) => x.trim())) if (kept.contains(w)) w];
}

/// app.lastWindow (S41): opened windows in order, a window closed by hand drops out; ending the program or a launch keeps them.
class LastWindows {
  LastWindows([String value = '']) : _list = StartPlan.lastWindows(value);
  final List<String> _list;

  void opened(String w) {
    if (!StartPlan.kept.contains(w)) return;
    _list
      ..remove(w)
      ..add(w);
  }

  void closedByHand(String w) => _list.remove(w);
  String get value => _list.join(',');
}

/// Which windows remember what (S50 to S52).
abstract final class WindowPlaces {
  static const List<String> rememberPlaceAndSize = ['Servers', 'Games'];
  static const List<String> keepsPlace = ['main window (main menu of old skins)'];
  static const List<String> centredEveryTime = [
    'Settings', 'Server info', 'game options', 'Choose a version', 'Server password', 'Server sources', 'Update', //
    "What's New", 'notices', 'every other dialog',
  ];
  static const String besideRule =
      'right of the active window at its top edge, then left of it, then beside the others; never over a window; no room: centre';

  static bool remembersPlace(String window) => rememberPlaceAndSize.contains(window);
}

class Rect {
  const Rect(this.x, this.y, this.w, this.h);
  final int x, y, w, h;
  int get right => x + w;
  int get bottom => y + h;
  bool contains(int px, int py) => px >= x && px < right && py >= y && py < bottom;
  bool overlaps(Rect o) => x < o.right && o.x < right && y < o.bottom && o.y < bottom;
  bool inside(Rect o) => x >= o.x && y >= o.y && right <= o.right && bottom <= o.bottom;
  @override
  String toString() => '$x,$y,$w,$h';
}

/// A remembered place "x,y,width,height" (S53, S55): position null = placed as new.
class Geometry {
  const Geometry(this.x, this.y, this.w, this.h, {required this.positioned, this.legacy = false});
  final int x, y, w, h;
  final bool positioned;

  /// `10,255` is a legacy value: no position.
  final bool legacy;

  static Geometry? read(String? stored, List<Rect> workAreas, {int minW = 0, int minH = 0}) {
    final p = (stored ?? '').split(',');
    if (p.length != 4) return null;
    final n = [for (final x in p) int.tryParse(x.trim())];
    if (n.any((v) => v == null || v.abs() > 100000)) return null;
    final x = n[0]!, y = n[1]!;
    final w = n[2]! < minW ? minW : n[2]!, h = n[3]! < minH ? minH : n[3]!;
    if (w <= 0 || h <= 0) return null;
    final legacy = x == 10 && y == 255;
    final cx = x + n[2]! ~/ 2, cy = y + 16;
    final onScreen = workAreas.any((a) => a.contains(cx, cy));
    return Geometry(x, y, w, h, positioned: !legacy && onScreen, legacy: legacy);
  }

  /// A window without a remembered place beside the open ones (S50): same top edge as the active one, right first, then left,
  /// then beside the others, never over a window; no room: null (the middle of the screen).
  static Rect? beside(Rect active, List<Rect> others, int w, int h, List<Rect> workAreas) {
    final all = [active, ...others];
    bool free(Rect r) => workAreas.any(r.inside) && !all.any(r.overlaps);
    for (final a in all) {
      for (final r in [Rect(a.right, a.y, w, h), Rect(a.x - w, a.y, w, h)]) {
        if (free(r)) return r;
      }
    }
    return null;
  }
}
