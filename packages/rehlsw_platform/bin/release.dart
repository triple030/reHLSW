/// Release tool: builds the signed update.json, reading the private key only from the environment (REHLSW_UPDATE_KEY, PEM), never from a file argument.
///   release manifest VERSION BASEURL OUTDIR win-x64=FILE [linux-x64=FILE] [notes=FILE]   also OUTDIR/releases.txt for the intake
///   release notes FILE        prints the notes as they go into the list (no key needed)
library;

import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';

/// The exit code: 0 done, 1 refused (the return value of main is not the exit code of the VM).
void main(List<String> args) => exitCode = run(args);

int run(List<String> args) {
  try {
    if (args.length == 2 && args[0] == 'notes') {
      for (final n in ReleaseManifest.readNotes(File(args[1]).readAsStringSync())) {
        stdout.writeln('## ${n.version}\n${n.text}\n');
      }
      return 0;
    }
    if (args.length >= 5 && args[0] == 'manifest') {
      final files = <String, (String, List<int>)>{};
      var notes = <UpdateNote>[];
      for (final a in args.skip(4)) {
        final eq = a.indexOf('=');
        if (eq <= 0) throw DataError('files as win-x64=PATH or linux-x64=PATH: $a');
        final k = a.substring(0, eq), path = a.substring(eq + 1);
        if (!File(path).existsSync()) throw DataError('no such file: $path');
        if (k == 'notes') {
          notes = ReleaseManifest.readNotes(File(path).readAsStringSync());
        } else {
          files[k] = (baseName(path), File(path).readAsBytesSync());
        }
      }
      final pem = envVar(Platform.environment, 'UPDATE_KEY');
      final payload = ReleaseManifest.payload(version: args[1], baseUrl: args[2], files: files, notes: notes, now: DateTime.now().toUtc());
      final text = ReleaseManifest.sign(payload, pem);
      final priv = p256PrivateKeyFromPem(pem!);
      if (priv == null) throw DataError('REHLSW_UPDATE_KEY is not a P-256 private key.');
      final pub = p256PublicKeyBase64(priv);
      if (envVar(Platform.environment, 'CHECK_RELEASE_KEY') == '1' &&
          !releaseTrustedKeys.values.where((k) => k.isNotEmpty).contains(pub)) {
        throw DataError('REHLSW_UPDATE_KEY public key does not match any key in releaseTrustedKeys in update_list.dart');
      }
      final checkSource = UpdateSource(updateUrl: '${args[2].replaceAll(RegExp(r'/+$'), '')}/update.json');
      for (final rid in files.keys) {
        final verified = UpdateList.read(text, current: '0.0.0', rid: rid, publicKey: pub, lastPublished: '', source: checkSource);
        if (verified == null || verified.version != args[1]) {
          throw DataError('self-check failed for $rid');
        }
      }
      Directory(args[3]).createSync(recursive: true);
      File('${args[3]}/update.json').writeAsStringSync(text);
      stdout.writeln('written ${args[3]}/update.json for ${args[1]}: ${files.keys.join(', ')}');
      final n = writeReleases('${args[3]}/releases.txt', [args[1], for (final x in notes) x.version]);
      stdout.writeln('written ${args[3]}/releases.txt: $n versions (copy it to the server config)');
      return 0;
    }
  } on DataError catch (e) {
    stderr.writeln(e.message);
    return 1;
  }
  stderr.writeln('release manifest VERSION BASEURL OUTDIR win-x64=FILE [linux-x64=FILE] [notes=FILE] | notes FILE');
  return 1;
}

/// The released versions for the intake: the ones already in [path] and [add], one N.N.N per line in version order; returns how many.
int writeReleases(String path, List<String> add) {
  final rx = RegExp(r'^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}$');
  final f = File(path);
  final have = f.existsSync() ? f.readAsLinesSync().map((l) => l.trim()) : const <String>[];
  final all = {...have, ...add}.where(rx.hasMatch).toList()
    ..sort((a, b) {
      final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
      for (var i = 0; i < 3; i++) {
        if (x[i] != y[i]) return x[i].compareTo(y[i]);
      }
      return 0;
    });
  f.writeAsStringSync('${all.join('\n')}\n');
  return all.length;
}
