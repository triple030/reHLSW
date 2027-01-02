import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/cod2x_installer.dart';
import '../../core/desktop.dart';
import '../../core/install.dart';
import '../../core/library.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../servers/join_dialogs.dart' show AppJoinUi;
import '../widgets/controls.dart';
import 'dialog_frame.dart';
import 'games_dialogs.dart' show showProgress;

/// True when running on desktop Windows (where the opt-in CoD2x overlay installer is supported).
bool get isWindowsCod2xHost => Platform.isWindows;

/// Explicit opt-in consent dialog shown before any CoD2x download starts.
/// Names `github.com/callofduty2x/CoD2x` (`v1.4.6.8`), notes the Stock 1.3 requirement, discloses CoD2x's
/// built-in updater (`master.cod2x.me/api/updater/check`), explains reversible uninstall, and keeps Cancel default.
Future<bool> showCod2xConsentDialog(
  BuildContext context, {
  required String gameDir,
}) async {
  const intro =
      'CoD2x is a third-party client modification downloaded from official github.com/callofduty2x/CoD2x Releases (v1.4.6.8, 2.5 MB, SHA-256 verified). Stock Call of Duty 2 Patch 1.3 is required.';
  const source = 'github.com/callofduty2x/CoD2x (v1.4.6.8)';
  const disclosure =
      'On launch, CoD2x includes a built-in auto-updater (master.cod2x.me/api/updater/check) that may update mss32.dll in place outside reHLSW download verification.';
  const backupInfo =
      'Your stock mss32.dll is copied to mss32_original.dll before installing CoD2x, and you can remove CoD2x and restore stock mss32.dll later in Game Options.';

  final r = await showWindowDialog<bool>(
    context,
    name: 'cod2x-consent',
    width: 520,
    height: 356,
    title: 'Install CoD2x',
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
                    para(source, dim: true, raw: true),
                    SizedBox(height: gap),
                    para('Game folder: $gameDir', dim: true, raw: true),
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
                    'Install CoD2x',
                    key: const ValueKey<String>('cod2x-consent:install'),
                    look: old,
                    minWidth: 110,
                    isDefault: false,
                    onTap: () => close(true),
                  ),
                  OldButton(
                    'Cancel',
                    key: const ValueKey<String>('cod2x-consent:cancel'),
                    look: old,
                    minWidth: 80,
                    isDefault: true,
                    onTap: () => close(false),
                  ),
                ] else ...<Widget>[
                  SkinButton(
                    key: const ValueKey<String>('cod2x-consent:install'),
                    label: 'Install CoD2x',
                    kind: ButtonKind.normal,
                    minWidth: 110,
                    onTap: () => close(true),
                  ),
                  SkinButton(
                    key: const ValueKey<String>('cod2x-consent:cancel'),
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

Future<void> _showCod2xNote(BuildContext context, String title, String message) async {
  await AppJoinUi(() => context, iconOf: (_) => '').note(title, <String>[message]);
}

/// Runs the Windows opt-in CoD2x 1-click install UI (preflight -> consent dialog -> progress dialog).
/// Returns true only when CoD2x was verified and installed cleanly.
Future<bool> runCod2xInstallUi(
  BuildContext context,
  AppLibrary library,
  LibraryEntry entry, {
  Cod2xInstaller? installer,
  void Function(String url)? openPage,
}) async {
  final inst = installer ?? Cod2xInstaller(library: library);
  inst.recoverIfNeeded(entry);
  final check = inst.inspectEntry(entry);
  if (!check.canInstall && check.status != Cod2xTargetStatus.alreadyInstalled) {
    if (context.mounted) {
      await _showCod2xNote(context, 'Install CoD2x', check.reason);
    }
    return false;
  }
  if (check.status == Cod2xTargetStatus.alreadyInstalled) {
    library.detectVersions(force: true);
    return true;
  }
  if (!context.mounted) return false;
  final agreed = await showCod2xConsentDialog(context, gameDir: check.gameDir);
  if (!agreed || !context.mounted) return false;

  final job = JobState();
  final runFuture = inst.install(entry, job);
  await showProgress(
    context,
    'CoD2x',
    job,
    openPage: openPage ?? DesktopPlatform.current.openHttpsUrl,
  );
  final outcome = await runFuture;
  return outcome.ok;
}

/// Runs the reversible CoD2x removal UI from Game Options.
Future<bool> runCod2xUninstallUi(
  BuildContext context,
  AppLibrary library,
  LibraryEntry entry, {
  Cod2xInstaller? installer,
}) async {
  final inst = installer ?? Cod2xInstaller(library: library);
  if (!context.mounted) return false;
  final ask = AppJoinUi(() => context, iconOf: (_) => '').ask;
  final confirm = await ask(
    'Remove CoD2x',
    'Remove CoD2x from this Call of Duty 2 installation and restore your stock mss32.dll?',
    const <String>['Remove CoD2x', 'Cancel'],
  );
  if (confirm != 'Remove CoD2x' || !context.mounted) return false;

  final res = await inst.uninstall(entry);
  if (!context.mounted) return res.ok;
  if (!res.ok) {
    await _showCod2xNote(context, 'Remove CoD2x', res.error);
    return false;
  }
  await _showCod2xNote(context, 'Remove CoD2x', 'CoD2x was removed and stock mss32.dll was restored.');
  return true;
}
