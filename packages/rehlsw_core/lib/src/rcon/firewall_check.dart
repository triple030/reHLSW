/// Pure diagnostic helper for the 15-second no-log firewall check on Linux (ufw/firewalld) and Windows.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../common/system_tool_io.dart';

/// Diagnostic firewall status for a local live-log listening port.
enum FirewallStatus {
  open,
  blocked,
  inactive,
  unknown,
}

/// Diagnostic result returned when no live-log packets arrive within the timeout window.
class FirewallDiagnosis {
  const FirewallDiagnosis({
    required this.status,
    required this.backend,
    required this.port,
    required this.protocol,
    required this.summary,
    required this.allowCommand,
    this.alternativeCommand = '',
  });

  final FirewallStatus status;
  final String backend;
  final int port;
  final String protocol;
  final String summary;
  final String allowCommand;
  final String alternativeCommand;
}

/// Result of running a read-only external command (injectable for tests).
class FirewallCommandResult {
  const FirewallCommandResult(this.exitCode, this.stdout, [this.stderr = '']);
  final int exitCode;
  final String stdout;
  final String stderr;
}

typedef FirewallCommandRunner = Future<FirewallCommandResult?> Function(String executable, List<String> args);
typedef FirewallFileReader = Future<String?> Function(String path);

Future<FirewallCommandResult?> _defaultRunCommand(String executable, List<String> args) async {
  try {
    final resolved = Platform.isWindows && !executable.contains(r'\') && !executable.contains('/')
        ? windowsTool(executable.toLowerCase().endsWith('.exe') ? executable : '$executable.exe')
        : executable;
    final proc = await Process.start(resolved, args);
    final outBuf = StringBuffer();
    final errBuf = StringBuffer();
    final outSub = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(
      (chunk) {
        if (outBuf.length < 64 * 1024) outBuf.write(chunk);
      },
      onError: (Object _) {},
    );
    final errSub = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(
      (chunk) {
        if (errBuf.length < 16 * 1024) errBuf.write(chunk);
      },
      onError: (Object _) {},
    );
    var timedOut = false;
    final timer = Timer(const Duration(seconds: 3), () {
      timedOut = true;
      try {
        proc.kill();
      } on Object {
        // ignore
      }
    });
    try {
      final code = await proc.exitCode;
      await outSub.asFuture<void>().timeout(const Duration(milliseconds: 200), onTimeout: () {});
      await errSub.asFuture<void>().timeout(const Duration(milliseconds: 200), onTimeout: () {});
      if (timedOut) return null;
      return FirewallCommandResult(code, outBuf.toString(), errBuf.toString());
    } finally {
      timer.cancel();
      await outSub.cancel();
      await errSub.cancel();
    }
  } on Object {
    return null;
  }
}

Future<String?> _defaultReadFile(String path) async {
  try {
    final f = File(path);
    if (!await f.exists()) return null;
    return await f.readAsString();
  } on Object {
    return null;
  }
}

/// Parses `/etc/ufw/ufw.conf` and returns true if `ENABLED=yes`.
bool isUfwConfigEnabled(String ufwConf) =>
    RegExp(r'^\s*ENABLED\s*=\s*yes\b', caseSensitive: false, multiLine: true).hasMatch(ufwConf);

/// Checks whether `ufw status` output explicitly allows [port]/[proto] (or a port range covering [port]).
bool isUfwPortAllowed(String ufwStatusOutput, int port, String protocol) {
  final proto = protocol.toLowerCase();
  for (final raw in ufwStatusOutput.split('\n')) {
    final line = raw.trim();
    if (!RegExp(r'\bALLOW\b', caseSensitive: false).hasMatch(line)) continue;
    if (RegExp(r'\bALLOW\s+OUT\b', caseSensitive: false).hasMatch(line)) continue;
    final single = RegExp(r'^(\d{1,5})(?:/(udp|tcp))?\b', caseSensitive: false).firstMatch(line);
    if (single != null) {
      final p = int.tryParse(single.group(1)!);
      final pr = single.group(2)?.toLowerCase();
      if (p == port && (pr == null || pr == proto)) return true;
    }
    final range = RegExp(r'^(\d{1,5}):(\d{1,5})/(udp|tcp)\b', caseSensitive: false).firstMatch(line);
    if (range != null) {
      final lo = int.tryParse(range.group(1)!) ?? -1;
      final hi = int.tryParse(range.group(2)!) ?? -1;
      final pr = range.group(3)!.toLowerCase();
      if (port >= lo && port <= hi && pr == proto) return true;
    }
  }
  return false;
}

/// Generates the exact PowerShell `New-NetFirewallRule` command for Windows Defender Firewall.
String windowsPowerShellAllowCommand(int port, String protocol) {
  final proto = protocol.toUpperCase();
  return 'New-NetFirewallRule -DisplayName "reHLSW Live Log ($proto $port)" -Direction Inbound -Protocol $proto -LocalPort $port -Action Allow';
}

/// Generates the exact `netsh advfirewall` command for Windows Defender Firewall.
String windowsNetshAllowCommand(int port, String protocol) {
  final proto = protocol.toUpperCase();
  return 'netsh advfirewall firewall add rule name="reHLSW Live Log ($proto $port)" dir=in action=allow protocol=$proto localport=$port';
}

final RegExp _winRegEnableFwRx = RegExp(r'\bEnableFirewall\s+REG_DWORD\s+0x([0-9a-fA-F]+)', caseSensitive: false);
final RegExp _netshOnTokenRx = RegExp(
  r'(?:^|\s)(?:ON|EIN|AKTIV|ACTIF|ACTIVADO|ATIVADO|ATTIVO|AAN|WŁ|WŁĄCZONY|ВКЛ|オン|开启|启用|開啟|켜기|PÅ|AÇIK|ZAP|ZAPNUTO)(?:\s*$)',
  caseSensitive: false,
);
final RegExp _netshOffTokenRx = RegExp(
  r'(?:^|\s)(?:OFF|AUS|INAKTIV|INACTIF|DESACTIVADO|DESATIVADO|DISATTIVO|UIT|WYŁ|WYŁĄCZONY|ВЫКЛ|オフ|关闭|禁用|關閉|끄기|AV|KAPALI|VYP|VYPNUTO)(?:\s*$)',
  caseSensitive: false,
);

/// Parses localized `netsh advfirewall show allprofiles state` output.
/// Returns `true` if any profile is enabled, `false` if profiles were parsed and all are disabled, or `null` if unknown.
bool? parseNetshFirewallState(String stdout) {
  var sawOn = false;
  var sawOff = false;
  for (final raw in stdout.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('-')) continue;
    // State lines have at least two columns (label + state value) separated by whitespace.
    if (!line.contains(' ') && !line.contains('\t')) continue;
    if (_netshOnTokenRx.hasMatch(line)) {
      sawOn = true;
    } else if (_netshOffTokenRx.hasMatch(line)) {
      sawOff = true;
    }
  }
  if (sawOn) return true;
  if (sawOff) return false;
  return null;
}

/// Language-independent parser for `reg query ...\FirewallPolicy /s /v EnableFirewall`.
/// Returns `true` when any profile has EnableFirewall != 0, `false` when at least one profile is 0 and none are non-zero, else `null`.
bool? parseWindowsRegistryFirewallState(String stdout) {
  var sawAny = false;
  for (final m in _winRegEnableFwRx.allMatches(stdout)) {
    final val = int.tryParse(m.group(1)!, radix: 16);
    if (val == null) continue;
    sawAny = true;
    if (val != 0) return true;
  }
  return sawAny ? false : null;
}

/// Runs a read-only local firewall diagnosis for [port] and [protocol] (`'udp'` or `'tcp'`).
/// Never modifies firewall rules; only reports status and the exact command the user can run.
Future<FirewallDiagnosis> checkLocalFirewall({
  required int port,
  String protocol = 'udp',
  String? osOverride,
  FirewallCommandRunner? runCommand,
  FirewallFileReader? readFile,
}) async {
  final proto = protocol.trim().toLowerCase() == 'tcp' ? 'tcp' : 'udp';
  final os = (osOverride ?? Platform.operatingSystem).toLowerCase();
  final run = runCommand ?? _defaultRunCommand;
  final read = readFile ?? _defaultReadFile;

  if (port < 1 || port > 65535) {
    return FirewallDiagnosis(
      status: FirewallStatus.unknown,
      backend: 'none',
      port: port,
      protocol: proto,
      summary: 'Invalid port number.',
      allowCommand: '',
    );
  }

  if (os == 'windows') {
    final psCmd = windowsPowerShellAllowCommand(port, proto);
    final netshCmd = windowsNetshAllowCommand(port, proto);
    bool? active;

    // 1. Try `netsh advfirewall show allprofiles state` with multi-language state parsing (EN/DE/ES/FR/etc.).
    final stateRes = await run('netsh', const ['advfirewall', 'show', 'allprofiles', 'state']);
    if (stateRes != null && stateRes.exitCode == 0) {
      active = parseNetshFirewallState(stateRes.stdout);
    }

    // 2. Fallback to language-independent Windows Registry check (`EnableFirewall` REG_DWORD) when netsh failed or was ambiguous.
    if (active == null) {
      final regRes = await run('reg', const [
        'query',
        r'HKLM\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy',
        '/s',
        '/v',
        'EnableFirewall',
      ]);
      if (regRes != null && regRes.exitCode == 0) {
        active = parseWindowsRegistryFirewallState(regRes.stdout);
      }
    }

    if (active == false) {
      return FirewallDiagnosis(
        status: FirewallStatus.inactive,
        backend: 'windows_firewall',
        port: port,
        protocol: proto,
        summary: 'Windows Firewall appears disabled across profiles. Check router NAT/port forwarding for ${proto.toUpperCase()} $port.',
        allowCommand: psCmd,
        alternativeCommand: netshCmd,
      );
    }
    if (active == true) {
      return FirewallDiagnosis(
        status: FirewallStatus.blocked,
        backend: 'windows_firewall',
        port: port,
        protocol: proto,
        summary: 'Windows Firewall is active and may block inbound ${proto.toUpperCase()} port $port. Run the command below in an elevated PowerShell.',
        allowCommand: psCmd,
        alternativeCommand: netshCmd,
      );
    }
    return FirewallDiagnosis(
      status: FirewallStatus.unknown,
      backend: 'windows_firewall',
      port: port,
      protocol: proto,
      summary: 'Allow inbound ${proto.toUpperCase()} port $port in Windows Firewall if no live log packets arrive.',
      allowCommand: psCmd,
      alternativeCommand: netshCmd,
    );
  }

  if (os == 'linux') {
    // 1. Check UFW (`/etc/ufw/ufw.conf` + `ufw status`)
    final ufwConf = await read('/etc/ufw/ufw.conf');
    if (ufwConf != null && isUfwConfigEnabled(ufwConf)) {
      final ufwCmd = 'sudo ufw allow $port/$proto';
      final ufwStatus = await run('ufw', const ['status']);
      if (ufwStatus != null && ufwStatus.exitCode == 0) {
        if (RegExp(r'Status:\s*inactive', caseSensitive: false).hasMatch(ufwStatus.stdout)) {
          return FirewallDiagnosis(
            status: FirewallStatus.inactive,
            backend: 'ufw',
            port: port,
            protocol: proto,
            summary: 'UFW is inactive.',
            allowCommand: ufwCmd,
          );
        }
        if (isUfwPortAllowed(ufwStatus.stdout, port, proto)) {
          return FirewallDiagnosis(
            status: FirewallStatus.open,
            backend: 'ufw',
            port: port,
            protocol: proto,
            summary: 'UFW allows inbound $port/$proto.',
            allowCommand: ufwCmd,
          );
        }
        return FirewallDiagnosis(
          status: FirewallStatus.blocked,
          backend: 'ufw',
          port: port,
          protocol: proto,
          summary: 'UFW is enabled and port $port/$proto is not allowed.',
          allowCommand: ufwCmd,
        );
      }
      return FirewallDiagnosis(
        status: FirewallStatus.unknown,
        backend: 'ufw',
        port: port,
        protocol: proto,
        summary: 'UFW is enabled in /etc/ufw/ufw.conf (root required to inspect rules). Allow port $port/$proto with UFW if needed.',
        allowCommand: ufwCmd,
      );
    }

    // 2. Check firewalld (`firewall-cmd --state` + `firewall-cmd --query-port`)
    final fwState = await run('firewall-cmd', const ['--state']);
    if (fwState != null && fwState.exitCode == 0 && fwState.stdout.toLowerCase().contains('running')) {
      final fwCmd = 'sudo firewall-cmd --add-port=$port/$proto --permanent && sudo firewall-cmd --reload';
      final q = await run('firewall-cmd', ['--query-port=$port/$proto']);
      if (q != null && q.exitCode == 0 && q.stdout.trim().toLowerCase() == 'yes') {
        return FirewallDiagnosis(
          status: FirewallStatus.open,
          backend: 'firewalld',
          port: port,
          protocol: proto,
          summary: 'firewalld allows inbound $port/$proto.',
          allowCommand: fwCmd,
        );
      }
      return FirewallDiagnosis(
        status: FirewallStatus.blocked,
        backend: 'firewalld',
        port: port,
        protocol: proto,
        summary: 'firewalld is running and port $port/$proto is not open.',
        allowCommand: fwCmd,
      );
    }

    return FirewallDiagnosis(
      status: FirewallStatus.unknown,
      backend: 'none',
      port: port,
      protocol: proto,
      summary: 'No active ufw or firewalld detected. Check iptables/nftables and router port forwarding for $port/$proto.',
      allowCommand: 'sudo ufw allow $port/$proto',
      alternativeCommand: 'sudo firewall-cmd --add-port=$port/$proto --permanent && sudo firewall-cmd --reload',
    );
  }

  return FirewallDiagnosis(
    status: FirewallStatus.unknown,
    backend: os,
    port: port,
    protocol: proto,
    summary: 'Allow inbound ${proto.toUpperCase()} port $port in your local firewall and router.',
    allowCommand: '',
  );
}
