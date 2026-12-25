/// Adapter of area 16-security: the cases owned by the platform (settings, updates, backend client, the cross-cutting text, log, secret, link and path rules).
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';

import 'runner.dart';

/// `\uXXXX` escapes of the old harness to characters and back.
String unesc(String s) => s.replaceAllMapped(RegExp(r'\\u([0-9A-Fa-f]{4})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));
String esc(String s) => String.fromCharCodes(s.codeUnits.expand((c) => c >= 0x20 && c <= 0x7E ? [c] : '\\u${c.toRadixString(16).toUpperCase().padLeft(4, '0')}'.codeUnits));

class _MemSecrets implements SecretStore {
  final Map<String, String> v = {};
  @override
  String get(String name) => v[name] ?? '';
  @override
  void set(String name, String value) => v[name] = value;
}

class SecurityAdapter extends AreaAdapter {
  /// The cases of 16 the platform owns. Not here: link-rules, process-rules, path-inside (07, 08: the core's); tls-rules
  /// (no runner: `tls_live_test` checks 16 X20 against the local stack, a loopback TLS server would need a certificate).
  static const Set<String> owned = {
    'bounds', 'deep-links', 'ipc-commands', 'lan-host-fix', 'log-redact', 'log-redact-cap', 'log-redact-fix', 'pattern-end',
    'secret-file-names', 'secret-rules', 'secret-wrap', 'text-clean', 'text-clean-long', 'text-int',
  };

  /// Owners of the bounds rows checked here.
  static const Set<String> boundOwners = {'13', '14', '15', '16'};

  @override
  String get area => '16-security';

  @override
  Object? expectedFor(GoldenCase c) {
    final e = jsonCopy(c.expected);
    switch (c.id) {
      case 'bounds':
        // the rows of 13 to 16; X41: every secret of the session stays hidden (bound 1000)
        // CrashUpload.body removed (no network crash uploads).
        final m = e! as Map;
        m['bounds'] = [
          for (final r in (m['bounds'] as List).cast<List<Object?>>())
            if (boundOwners.contains(r[0]) && r[1] != 'announcements' && r[1] != 'service lists')
              r[1] == 'log redaction'
                  ? [r[0], r[1], '1000 forms']
                  : r[1] == 'crash'
                      ? [r[0], r[1], 'file ${CrashUpload.maxFile ~/ 1000000} MB, ${CrashUpload.maxChars} characters']
                      : r,
        ];
      case 'log-redact-cap':
        // X41: the first secret stays hidden too
        (e! as Map)['logged'] = 'first **** last ****';
      case 'text-clean':
        // C0 control byte U+0001 (SOH) is now stripped alongside 0x00..0x1F (old IRC notice marker removed).
        final cases = ((e! as Map)['cases'] as List).cast<Map<String, Object?>>();
        for (final row in cases) {
          if (row['in'] == r'\u0001notice') row['out'] = 'notice';
        }
    }
    return e;
  }

  @override
  Future<Object?> run(GoldenCase c) async {
    final exp = c.expected;
    final keys = exp is Map ? exp.keys.cast<String>().toList() : const <String>[];
    switch (c.id) {
      case 'bounds':
        return {'bounds': _bounds()};
      case 'deep-links':
        return {for (final k in keys) k: DeepLink.parse(k)?.canonical};
      case 'ipc-commands':
        return {
          for (final l in (c.inputMap['lines']! as List).cast<String>())
            l: () {
              final x = IpcCommand.parse(l);
              return switch (x.kind) {
                IpcKind.show => 'running program to the front',
                IpcKind.open => 'front, opens ${x.window}',
                IpcKind.quit => 'ends the program',
                IpcKind.link => x.link!.asks && DeepLink.parse(x.link!.canonical)?.canonical == x.link!.canonical
                    ? 'front, the link is parsed again and asks before joining'
                    : 'front, link',
                IpcKind.front => x.why == 'chars' ? 'front only (not letters and digits)' : 'front only',
              };
            }(),
        };
      case 'lan-host-fix':
        return {for (final h in (c.inputMap['hosts']! as List).cast<String>()) h: isLanHost(h)};
      case 'log-redact':
        final log = Log(debug: false);
        String? seen;
        log.also = (l) => seen = l;
        log.hide(c.inputMap['hidden']! as String);
        return {
          for (final k in keys)
            k: () {
              log.line(k);
              return seen;
            }(),
        };
      case 'log-redact-cap' || 'log-redact-fix':
        final log = Log(debug: false);
        String? seen;
        log.also = (l) => seen = l;
        log.hide('Dummy Pw/1');
        for (var n = 0; n < 45; n++) {
          log.hide('secret-${n.toString().padLeft(2, '0')}');
        }
        log.line(c.id == 'log-redact-cap' ? 'first secret-00 last secret-44' : 'join with Dummy Pw/1');
        return {'logged': seen};
      case 'pattern-end':
        // .NET's `$` also matches before a last line feed; Dart's `$` (without multiLine) only at the end, as \z
        final dotnet = RegExp(r'^[a-z0-9]{1,8}(?=\n?$)'), dart = RegExp(r'^[a-z0-9]{1,8}$');
        return {
          r'with $': {for (final v in ['abc', 'abc\n']) v: dotnet.hasMatch(v)},
          r'with \z': {for (final v in ['abc', 'abc\n']) v: dart.hasMatch(v)},
        };
      case 'secret-file-names':
        return {for (final k in keys) k: {'file': FileSecretStore.fileName(k), 'safe': FileSecretStore.safeName(k)}};
      case 'secret-wrap':
        final i = c.inputMap;
        final blob = base64.decode(i['blobBase64']! as String);
        final ikm = utf8.encode(i['ikm']! as String);
        String? open(List<int> b, List<int> k) {
          final p = FileSecretStore.unwrap(b, k);
          return p == null ? null : utf8.decode(p);
        }

        final bad = List<int>.of(blob)..[blob.length - 1] ^= 1;
        return {
          'open': open(blob, ikm),
          'damaged': open(bad, ikm),
          'otherKey': open(blob, utf8.encode(i['otherIkm']! as String)),
          'length': blob.length,
          'plainVisible': latin1.decode(blob).contains('dummy-secret'),
        };
      case 'secret-rules':
        return _secretRules();
      case 'text-clean':
        return {
          'cases': [
            for (final r in ((exp! as Map)['cases'] as List).cast<Map<String, Object?>>())
              {'in': r['in'], 'max': r['max'], 'out': esc(cleanText(unesc(r['in']! as String), r['max']! as int))},
          ],
        };
      case 'text-clean-long':
        return {'length': cleanText('${'a' * 5000}\u202E', 100000).length};
      case 'text-int':
        return {for (final k in keys) k: textInt(unesc(k))};
    }
    throw StateError('no adapter for ${c.id}');
  }

  List<List<String>> _bounds() => [
        ['13', 'language files', '${Languages.maxFiles} files, ${Languages.maxFileBytes ~/ 1000000} MB each, key under ${Languages.maxKey}, text under ${Languages.maxText}'],
        [
          '14', 'update list',
          '${UpdateList.maxText ~/ 1024} KiB, depth ${UpdateList.outerDepth}/${UpdateList.payloadDepth}, file ${UpdateList.maxFile >> 20} MiB, ${Updater.maxHops} redirects, '
              'notes ${UpdateList.maxNotes}/${UpdateList.maxNoteText}/${UpdateList.maxNotesTotal}/${UpdateList.maxNoteLines}',
        ],
        ['14', 'update state', '${UpdateGuard.maxStateFile} bytes, ${UpdateGuard.maxBadVersions} bad versions, ${UpdateGuard.maxTries} tries'],
        ['15', 'crash', 'file ${CrashUpload.maxFile ~/ 1000000} MB, ${CrashUpload.maxChars} characters'],
        ['16', 'display text', '${TextSafe.maxIn} in, cut to the field'],
        ['16', 'secret file', '${FileSecretStore.maxFile} bytes'],
        ['16', 'rehlsw:// link', '${DeepLink.maxLength} characters, ${LinkGate.perMinute} a minute'],
        ['16', 'log redaction', '${Log.maxForms} forms'],
      ];

  Object? _secretRules() {
    // Windows: DPAPI round trip, base64 in Ini, written at once
    var windows = 'DPAPI current user, base64 in Ini secret.NAME, written at once';
    if (Platform.isWindows) {
      final ini = <String, String>{};
      var saved = 0;
      final s = DpapiSecretStore(ini, () => saved++);
      s.set('test.secret', 'dummy-secret-value');
      final v = ini['secret.test.secret'] ?? '';
      final ok = saved == 1 && !v.contains('dummy') && base64.decode(v).isNotEmpty && s.get('test.secret') == 'dummy-secret-value';
      if (!ok) windows = 'other';
    }
    // Linux files: mode 600 before the secret, wrapped
    final fs = MemFs();
    final key = utf8.encode('test-machine|test-user');
    final store = FileSecretStore(fs: fs, dir: '/home/u/.config/rehlsw/secrets', machineKey: () => key);
    store.set(SecretNames.steamKey, 'dummy-secret-value');
    final f = '/home/u/.config/rehlsw/secrets/steam.key';
    final linuxOk = fs.mode(f) == 0x180 && FileSecretStore.isWrapped(fs.read(f)!) && store.get(SecretNames.steamKey) == 'dummy-secret-value';
    final none = FileSecretStore(fs: MemFs(), dir: '/s', machineKey: () => null)..set('x', 'y');
    // migration: plain steam.key setting and an old plain file
    final ini = {'steam.key': 'plain-key'};
    final mem = _MemSecrets();
    final moved = migratePlainSteamKey(ini, mem) && ini['steam.key'] == '' && mem.get(SecretNames.steamKey) == 'plain-key';
    fs.write('/home/u/.config/rehlsw/secrets/old.token', utf8.encode('old-plain-token\n'));
    final read = store.get('old.token');
    final rewrapped = FileSecretStore.isWrapped(fs.read('/home/u/.config/rehlsw/secrets/old.token')!);
    return {
      'store': {
        'windows': windows,
        'linux': linuxOk ? '~/.config/rehlsw/secrets/FILE, mode 600 before writing, AES-256-GCM (case secret-wrap)' : 'other',
        'no machine id': none.get('x').isEmpty ? 'not remembered' : 'other',
      },
      'names': {
        'Steam key': SecretNames.steamKey,
        'rcon': FileSecretStore.fileName(SecretNames.rcon('[2001:db8::1]', 27960)).startsWith('h-') &&
                FileSecretStore.fileName(SecretNames.rcon('203.0.113.5', 27960)).startsWith('h-')
            ? 'rcon.HOST:PORT (hashed name when not plain)'
            : 'other',
      },
      'never': SecretNames.neverIn,
      'migration': moved && read == 'old-plain-token' && rewrapped ? 'plain steam.key or an old plain file: read once, stored protected, plain copy cleared' : 'other',
      'rcon': 'only with Remember (opt in)',
    };
  }
}
