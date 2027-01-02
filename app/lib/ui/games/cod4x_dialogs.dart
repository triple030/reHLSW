import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/cod4x_installer.dart';
import '../../core/desktop.dart';
import '../../core/install.dart';
import '../../core/library.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../servers/join_dialogs.dart' show AppJoinUi;
import '../widgets/controls.dart';
import 'dialog_frame.dart';
import 'games_dialogs.dart' show showProgress;

/// True when running on desktop Windows (where the opt-in CoD4X overlay installer is supported).
bool get isWindowsCod4xHost => Platform.isWindows;

/// Explicit opt-in consent dialog shown before any CoD4X download starts.
/// Lists official GitHub release sources, discloses launcher.dll self-update and iw3mp.exe replacement behavior,
/// and keeps Cancel as the default button.
Future<bool> showCod4xConsentDialog(
  BuildContext context, {
  required String gameDir,
  required String appDataDir,
}) async {
  const intro = 'CoD4X is a third-party client modification downloaded from official callofduty4x GitHub Releases (7 SHA-256 verified files, 6.7 MB):';
  const sources =
      'callofduty4x/CoD4x-mss (1.0.2)\ncallofduty4x/CoD4x-launcher (1.1.3)\ncallofduty4x/CoD4x_Client_pub (21.8)';
  const disclosure =
      'On launch, CoD4X launcher.dll may check for updates, replace iw3mp.exe with an LAA-patched build, and ask for administrator rights. Those later changes happen outside reHLSW download verification.';
  const backupInfo =
      'Your stock mss32.dll is copied to miles32.dll, iw3mp.exe is backed up in reHLSW data, and you can remove CoD4X later in Game Options.';

  final r = await showWindowDialog<bool>(
    context,
    name: 'cod4x-consent',
    width: 520,
    height: 368,
    title: 'Install CoD4X',
    belowTitleBar: true,
    body: (ctx, close) {
      final c = RehlswTheme.of(ctx);
      final m = RehlswTheme.metricsOf(ctx);
      final t = RehlswTheme.textOf(ctx);
      final old = oldLook(ctx);

      Widget para(String s, {bool dim = false, bool raw = false}) => old != null
          ? OldLines(
              s,
              look: old,
              color: dim ? OldInk.of(ctx, old).dim : OldInk.of(ctx, old).base,
              size: dim ? 11 : 13,
              maxLines: null,
              raw: raw,
            )
          : PText(
              s,
              style: (dim ? t.secondary : t.body).copyWith(color: dim ? c.textMuted : c.textSecondary),
              softWrap: true,
              raw: raw,
            );

      final padH = old != null ? 20.0 : m.px(20);
      final padTop = old != null ? 12.0 : m.px(14);
      final padBot = old != null ? 14.0 : m.px(16);
      final gap = old != null ? 8.0 : m.px(8);

      return Padding(
        padding: EdgeInsets.fromLTRB(padH, padTop, padH, padBot),
        child: Column(
          mainAxisSize: MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    para(intro),
                    SizedBox(height: gap),
                    para(sources, dim: true, raw: true),
                    SizedBox(height: gap),
                    para('Game folder: $gameDir', dim: true, raw: true),
                    SizedBox(height: math.max(2.0, gap / 2)),
                    para('AppData folder: $appDataDir', dim: true, raw: true),
                    SizedBox(height: gap),
                    para(disclosure),
                    SizedBox(height: gap),
                    para(backupInfo, dim: true),
                  ],
                ),
              ),
            ),
            SizedBox(height: old != null ? 12.0 : m.px(14)),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: gap,
              runSpacing: old != null ? 6.0 : m.px(6),
              children: <Widget>[
                if (old != null) ...<Widget>[
                  OldButton(
                    'Install CoD4X',
                    key: const ValueKey<String>('cod4x-consent:install'),
                    look: old,
                    minWidth: 110,
                    isDefault: false,
                    onTap: () => close(true),
                  ),
                  OldButton(
                    'Cancel',
                    key: const ValueKey<String>('cod4x-consent:cancel'),
                    look: old,
                    minWidth: 80,
                    isDefault: true,
                    onTap: () => close(false),
                  ),
                ] else ...<Widget>[
                  SkinButton(
                    key: const ValueKey<String>('cod4x-consent:install'),
                    label: 'Install CoD4X',
                    kind: ButtonKind.normal,
                    minWidth: 110,
                    onTap: () => close(true),
                  ),
                  SkinButton(
                    key: const ValueKey<String>('cod4x-consent:cancel'),
                    label: 'Cancel',
                    kind: ButtonKind.primary,
                    minWidth: 80,
                    onTap: () => close(false),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    },
  );
  return r == true;
}

Future<void> _showCod4xNote(BuildContext context, String title, String message) async {
  await AppJoinUi(() => context, iconOf: (_) => '').note(title, <String>[message]);
}

/// Runs the Windows opt-in CoD4X 1-click install UI (preflight -> consent dialog -> progress dialog).
/// Returns true only when CoD4X was verified and installed cleanly.
Future<bool> runCod4xInstallUi(
  BuildContext context,
  AppLibrary library,
  LibraryEntry entry, {
  Cod4xInstaller? installer,
  void Function(String url)? openPage,
}) async {
  final inst = installer ?? Cod4xInstaller(library: library);
  inst.recoverIfNeeded(entry);
  final check = inst.inspectEntry(entry);
  if (!check.canInstall && check.status != Cod4xTargetStatus.alreadyInstalled) {
    if (context.mounted) {
      await _showCod4xNote(context, 'Install CoD4X', check.reason);
    }
    return false;
  }
  if (check.status == Cod4xTargetStatus.alreadyInstalled) {
    library.detectVersions(force: true);
    return true;
  }
  if (!context.mounted) return false;
  final agreed = await showCod4xConsentDialog(
    context,
    gameDir: check.gameDir,
    appDataDir: check.appDataCod4Dir,
  );
  if (!agreed || !context.mounted) return false;

  final job = JobState();
  final runFuture = inst.install(entry, job);
  await showProgress(
    context,
    'CoD4X',
    job,
    openPage: openPage ?? DesktopPlatform.current.openHttpsUrl,
  );
  final outcome = await runFuture;
  return outcome.ok;
}

/// Runs the reversible CoD4X removal UI from Game Options, including optional original `iw3mp.exe` restore.
Future<bool> runCod4xUninstallUi(
  BuildContext context,
  AppLibrary library,
  LibraryEntry entry, {
  Cod4xInstaller? installer,
}) async {
  final inst = installer ?? Cod4xInstaller(library: library);
  if (!context.mounted) return false;
  final ask = AppJoinUi(() => context, iconOf: (_) => '').ask;
  final confirm = await ask(
    'Remove CoD4X',
    'Remove CoD4X from this Call of Duty 4 installation and restore your stock mss32.dll?',
    const <String>['Remove CoD4X', 'Cancel'],
  );
  if (confirm != 'Remove CoD4X' || !context.mounted) return false;

  final res = await inst.uninstall(entry);
  if (!context.mounted) return res.ok;
  if (!res.ok) {
    await _showCod4xNote(context, 'Remove CoD4X', res.error);
    return false;
  }
  if (res.iw3mpModified && res.iw3mpBackupPath.isNotEmpty) {
    final restore = await ask(
      'Restore iw3mp.exe?',
      'iw3mp.exe was modified after CoD4X was installed (likely by CoD4X launcher.dll). Restore your backed-up original iw3mp.exe?',
      const <String>['Restore iw3mp.exe', 'Keep current'],
    );
    if (restore == 'Restore iw3mp.exe' && context.mounted) {
      final err = await inst.restoreIw3mp(
        entry,
        backupPath: res.iw3mpBackupPath,
        expectedSha256: res.origIw3mpSha256,
      );
      if (err != null && context.mounted) {
        await _showCod4xNote(context, 'Restore iw3mp.exe?', err);
      }
    }
  }
  if (context.mounted) {
    await _showCod4xNote(context, 'Remove CoD4X', 'CoD4X was removed and stock mss32.dll was restored.');
  }
  return true;
}
