/// Golden cases of areas 13 to 16 (the platform's part of 16): one test per case, named by its id.
/// An area is done when all its cases pass.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'golden/runner.dart';
import 'golden/security_adapter.dart';
import 'golden/settings_adapter.dart';
import 'golden/updates_adapter.dart';

final List<AreaAdapter> adapters = [SettingsAdapter(), UpdatesAdapter(), SecurityAdapter()];

void main() {
  for (final a in adapters) {
    group(a.area, () {
      for (final c in loadCases(a.area)) {
        if (a is SecurityAdapter && !SecurityAdapter.owned.contains(c.id)) continue;
        // the user-agent case is recorded on Windows (its os and version are this machine's)
        test(c.id, skip: c.id == 'user-agent' && !Platform.isWindows ? 'recorded on Windows' : false, () async {
          final act = await a.run(c);
          final exp = a.expectedFor(c);
          final d = jsonDiff(exp, act);
          if (d != null) fail('${c.id}: $d');
        });
      }
    });
  }
}
