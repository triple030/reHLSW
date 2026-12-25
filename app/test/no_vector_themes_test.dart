// 13 S24b: the Vector and Vectorized themes are gone; every classic kit is a pixel kit, so code for a classic kit
// without pixels is unreachable.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';

void main() {
  test('every shipped theme with a classic kit draws pixels', () {
    for (final e in classicSkinThemes.entries) {
      final kit = e.value.kit;
      if (kit?.classic == null) continue;
      expect(kit!.pixelArt, isTrue, reason: e.key);
    }
    expect(classicSkinThemes.keys.where((k) => k.contains('Vector')), isEmpty);
  });

  test('colour presets and sliders keep the kit of a classic skin (the shifted colours still draw pixels)', () {
    final ui = UiSettings.memory()..setSkin('2003');
    ui.setColourValues(ui.colourValues.copyWith(hue: 200));
    final kit = ui.colors.kit;
    expect(kit?.classic, '2003');
    expect(kit!.pixelArt, isTrue, reason: '2003');
  });
}
