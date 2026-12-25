# Dependencies of rehlsw_platform

Runtime (all open source, pinned in pubspec.lock):

| Package | Licence | Why |
|---|---|---|
| crypto | BSD-3-Clause (Dart team) | SHA-256 (streamed while a download is written), HMAC for HKDF |
| pointycastle | MIT (Bouncy Castle) | ECDSA P-256 verify of update lists and content indexes (IEEE P1363 r and s, as the old app signs), AES-256-GCM of the Linux secret files |
| ffi | BSD-3-Clause (Dart team) | Windows DPAPI (crypt32 CryptProtectData), Windows version for the User-Agent |
| rehlsw_core | own (path) | the one display text cleaner of 16 X10 (`common.dart`), the one server list service client (`rehlsw_core.dart`, `io.dart`) |

Transitive: collection, convert, typed_data, meta (BSD-3-Clause, Dart team).

Development only (tests, never shipped):

| Package | Licence | Why |
|---|---|---|
| test | BSD-3-Clause (Dart team) | golden and fuzz runner |

Choices: Ed25519 is not used: the old app and its release key are ECDSA P-256 over SHA-256 (14 U2), so the same key signs for both apps.
HKDF is written on `crypto` (RFC 5869, one block). Linux secrets use the spec's own file format (16 X31) instead of libsecret:
the old app's files are read in place and no desktop keyring is needed.
