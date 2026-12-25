import 'package:flutter/rendering.dart';

import '../../core/lang.dart';
import 'px2003.dart' show Px;
import 'px_paint.dart' show PxPaint;

/// Follows the fonts of the system: a face that arrives after a text was laid out changes that text. A `Text` follows
/// by itself, the texts [Px] and [PxPaint] keep do not. A second call changes nothing.
void watchSystemFonts() => PaintingBinding.instance.systemFonts
  ..removeListener(_fontsChanged)
  ..addListener(_fontsChanged);

void _fontsChanged() {
  Px.clearCache();
  PxPaint.clearCache();
  Lang.redraw();
}
