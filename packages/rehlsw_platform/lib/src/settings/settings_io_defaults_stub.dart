/// What SettingsStore uses when nothing is given, on the web: no error stream and no blocking wait.
library;

void defaultErrorLine(String line) {}

void defaultPause(Duration d) {}

bool get defaultIsWindows => false;
