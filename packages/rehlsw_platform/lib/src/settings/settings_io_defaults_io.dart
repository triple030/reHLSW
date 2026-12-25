/// What SettingsStore uses when nothing is given, on the desktop.
library;

import 'dart:io';

void defaultErrorLine(String line) => stderr.writeln(line);

void defaultPause(Duration d) => sleep(d);

bool get defaultIsWindows => Platform.isWindows;
