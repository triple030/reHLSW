/// Text size steps (13 text-size): one step for the whole program (S31).
library;

class ChatFont {
  const ChatFont(this.name, this.atlasKey, this.lineHeight, this.base);
  final String name;
  final int atlasKey, lineHeight, base;

  /// Fine steps (real pixel sizes) for the Tahoma faces, whole scales 1x to 4x for the others (S32).
  List<(int key, int scale)> get steps => atlasKey == 13 || atlasKey == 11 || atlasKey == 10
      ? [for (final k in ChatFonts.tahomaKeys) (k, 1)]
      : [for (var s = 1; s <= 4; s++) (atlasKey, s)];

  int get _zero => steps.indexWhere((s) => s.$1 == atlasKey && s.$2 == 1);

  /// The steps this font allows (S34).
  ({int min, int max}) get range => (min: -_zero, max: steps.length - 1 - _zero);

  int clampStep(int step) => step.clamp(range.min, range.max);

  /// Pixel metrics at a step: atlas key, scale, line height (size + 3), base line.
  ({int key, int scale, int lineHeight, int base}) metrics(int step) {
    final st = steps;
    final (key, scale) = st[(_zero + step).clamp(0, st.length - 1)];
    final bm = ChatFonts._baseMetrics[key];
    final lh = bm?.$1 ?? key - 2000 + 3, bl = bm?.$2 ?? key - 2000;
    return (key: key, scale: scale, lineHeight: lh * scale, base: bl * scale);
  }
}

abstract final class ChatFonts {
  static const String defaultName = 'Tahoma (small)';

  /// One step for the whole program, applied at once (S31).
  static const String scope = 'every open window at once';
  static const List<ChatFont> all = [
    ChatFont('Fixedsys', 15, 16, 13),
    ChatFont('Courier New', 113, 15, 12),
    ChatFont('Tahoma', 13, 16, 13),
    ChatFont('Tahoma (small)', 11, 14, 11),
  ];
  static final List<String> names = [for (final f in all) f.name];

  /// Atlas keys of the Tahoma steps: 10, 11, 13 are atlas faces, 20NN real pixel sizes NN.
  static const List<int> tahomaKeys = [10, 11, 2012, 13, 2014, 2015, 2016, 2017, 2018, 2020, 2022, 2024, 2026, 2028, 2032];
  static const Map<int, (int, int)> _baseMetrics = {10: (13, 10), 11: (14, 11), 13: (16, 13), 15: (16, 13), 113: (15, 12)};

  /// The font of a name; an unknown name is the default font (S16: never Fixedsys).
  static ChatFont byName(String? n) => all.firstWhere((f) => f.name == n, orElse: () => all.firstWhere((f) => f.name == defaultName));

  /// Pixel size of the Tahoma face at a step (step 0 = 13 px).
  static int tahomaPx(int step) => byName('Tahoma').metrics(byName('Tahoma').clampStep(step)).base;

  /// Vector themes: a step moves the base text size by the pixels of the Tahoma step (S33).
  static int vectorDelta(int step) => tahomaPx(step) - 13;
}

/// Size presets (13 S75): the list metrics of `ui.density` compact | default | large (an old `design` reads as
/// compact). Ctrl+Plus and Ctrl+Minus zoom on top (S76): the text factor scales every list metric, in
/// whole pixels; icons stay 16 or 32 px.
class SizePreset {
  const SizePreset._(this.name, this.row, this.header, this.text, this.pad, this.infoRow, this.bandHeader);
  final String name;

  /// List row, list header, text size, cell padding, band info row, band table header (px at zoom 1).
  final int row, header, pad, infoRow, bandHeader;
  final double text;

  static const SizePreset compact = SizePreset._('compact', 17, 18, 11, 5, 20, 18);
  static const SizePreset normal = SizePreset._('default', 20, 21, 11.5, 5, 20, 21);
  static const SizePreset large = SizePreset._('large', 23, 24, 12.5, 6, 22, 24);
  static const List<SizePreset> all = [compact, normal, large];

  /// The `ui.density` value; empty or unknown is compact.
  static SizePreset of(String? v) => switch (v) {
        'default' => normal,
        'large' => large,
        _ => compact,
      };

  /// The text factor of a zoom of [textPx] pixels (S76).
  double zoom(int textPx) => (text + textPx) / text;

  /// A preset length at a zoom, whole pixels.
  int scaled(num px, int textPx) => (px * zoom(textPx)).round();
}
