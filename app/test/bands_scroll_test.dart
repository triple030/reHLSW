// 13 S34b: at the largest text step in a small window the bands under the server list keep their least heights and
// scroll under the list's header and one row; nothing of the Servers window overflows.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'ux/ux_crawl.dart' show uxMaxText;
import 'ux/ux_world.dart' show inScene;

void main() {
  for (final look in const <String>['reHLSW', 'Retro Dark']) {
    for (final scene in const <String>['servers-info', 'servers-rcon', 'servers-filters']) {
      testWidgets('13 S34b $look $scene: the bands scroll under the list at the largest text step, no overflow', (t) async {
        final errs = <String>[];
        final old = FlutterError.onError;
        FlutterError.onError = (d) {
          final s = d.toString();
          // the list and the band stack; the bands' own rows are checked by their tests
          if (s.contains('servers_window.dart') ||
              s.contains('servers_window_dialogs.dart') ||
              s.contains('servers_window_hosts.dart') ||
              s.contains('servers_window_menus.dart') ||
              s.contains('servers_window_qa.dart') ||
              s.contains('server_list.dart') ||
              s.contains('server_list_columns.dart') ||
              s.contains('server_list_controller.dart') ||
              s.contains('server_list_format.dart')) {
            errs.add(s.split('\n').first);
          }
        };
        try {
          await inScene(t, look, scene, (w) async {
            expect(find.byKey(const ValueKey<String>('vscroll:bands')), findsOneWidget, reason: 'the bands scroll in their own lane');
          }, textStep: uxMaxText);
        } finally {
          FlutterError.onError = old;
        }
        expect(errs, isEmpty);
      });
    }
  }

  for (final look in const <String>['reHLSW', 'Retro Dark', 'Windows XP Silver']) {
    testWidgets('13 S34a $look: the Preview and Filters bands have no overflow at any text step', (t) async {
      final errs = <String>[];
      final old = FlutterError.onError;
      try {
        for (var step = plat.Settings().chatFont.range.min; step <= uxMaxText; step++) {
          for (final scene in const <String>['servers-info', 'servers-filters']) {
            FlutterError.onError = (d) {
              final s = d.toString();
              if (s.contains('servers_window.dart') ||
                  s.contains('servers_window_dialogs.dart') ||
                  s.contains('servers_window_hosts.dart') ||
                  s.contains('servers_window_menus.dart') ||
                  s.contains('servers_window_qa.dart') ||
                  s.contains('server_list.dart') ||
                  s.contains('server_list_columns.dart') ||
                  s.contains('server_list_controller.dart') ||
                  s.contains('server_list_format.dart') ||
                  s.contains('details_band.dart') ||
                  s.contains('details_controller.dart') ||
                  s.contains('details_tables.dart') ||
                  s.contains('details_ping_graph.dart') ||
                  s.contains('filter_band.dart')) {
                errs.add('step $step $scene: ${s.split(String.fromCharCode(10)).first}');
              }
            };
            await inScene(t, look, scene, (w) async {}, textStep: step);
            FlutterError.onError = old;
          }
        }
      } finally {
        FlutterError.onError = old;
      }
      expect(errs, isEmpty);
    });
  }

  testWidgets('13 S34b reHLSW servers-info: at text step 0 the bands stand without a scroll lane', (t) async {
    await inScene(t, 'reHLSW', 'servers-info', (w) async {
      expect(find.byKey(const ValueKey<String>('vscroll:bands')), findsNothing);
    });
  });
}
