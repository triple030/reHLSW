// Old app `ServersTable` (`PanelH > 0`): the count line stays under the list while the filter bar or the Rcon band is
// open (2003 skin, Rcon band open, filter bar closed: it must not cut "Games" or hide "Settings"); with both closed it
// stands in the button row left of Quick refresh (05 L23, L24d, test `filters_gold_test` for the buttons). Every
// classic skin follows the same rule.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'history_remove_test.dart' show joined;
import 'qa_fonts.dart' show loadRealFonts;
import 'support.dart';

void main() {
  for (final skin in ['2003']) {
    for (final (filters, rcon) in [(false, false), (true, false), (false, true), (true, true)]) {
      final under = filters || rcon;
      testWidgets('$skin, filter bar ${filters ? 'open' : 'closed'}, rcon ${rcon ? 'open' : 'closed'}: count line ${under ? 'under the list' : 'in the button row'}', (t) async {
        final m = joined(plat.MemFs());
        m.settings
          ..set('ui.skin', skin)
          ..set('ui.theme', '$skin Original');
        final ui = UiSettings(m.settings)
          ..setFilters(filters)
          ..setRcon(rcon);
        // the real faces: the count line fits the row as on Windows (the square test face is far wider, 05 L23b)
        await t.runAsync(loadRealFonts);
        await pumpApp(t, m, ui: ui, size: const Size(1600, 1000));
        await t.pump();
        final quick = t.getRect(find.text('Quick refresh'));
        // the footer's count line of 2003
        final count = t.getRect(find.byKey(const ValueKey<String>('count-line')).last);
        if (under) {
          expect(count.bottom, lessThanOrEqualTo(quick.top), reason: 'count line $count beside the buttons $quick');
        } else {
          expect(count.top, lessThan(quick.bottom), reason: 'count line $count not in the button row $quick');
          expect(count.bottom, greaterThan(quick.top), reason: 'count line $count not in the button row $quick');
          expect(count.right, lessThanOrEqualTo(quick.left), reason: 'count line left of Quick refresh');
        }
      });
    }
  }
}
