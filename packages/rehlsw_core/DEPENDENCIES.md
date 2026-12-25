# Dependencies of rehlsw_core

Runtime: none (Dart SDK only: dart:core, dart:convert, dart:io, dart:async, dart:typed_data; BSD-3-Clause).

Development only (tests, never shipped):

| Package | Licence | Why |
|---|---|---|
| test | BSD-3-Clause (Dart team) | test runner for the golden and fuzz tests |

The YAML reader is our own (the safe subset of docs/spec/01-game-catalog.md, exact messages), so the `yaml` package is not used.
