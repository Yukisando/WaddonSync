import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_paths.dart';

/// Settings > Advanced > Uninstall (every ColdSnap Windows app has it).
/// Removes everything WaddonSync put on this PC and nothing the user made:
/// the installed app (Inno Setup uninstaller: files, Start menu, its
/// Installed apps entry), settings + log + local backup copies, the Google
/// sign-in, temp files. Saves on Google Drive and WoW files stay.
/// Keep this list in step with the confirm text in Settings.
class Uninstaller {
  static String get _exeDir => p.dirname(Platform.resolvedExecutable);
  static File get _innoUninstaller => File(p.join(_exeDir, 'unins000.exe'));

  /// Starts a hidden PowerShell that waits for WaddonSync to quit, then
  /// removes it; quits the app. Returns an error message if it could not start.
  static Future<String?> run(Function(String) log) async {
    final roaming = Platform.environment['APPDATA'] ?? '';
    final dirs = <String>[
      AppPaths.dataDir.path,
      AppPaths.tokenFile.parent.path,
      AppPaths.tempDir.path,
    ];
    String q(String s) => "'${s.replaceAll("'", "''")}'";
    final script = StringBuffer()
      ..writeln(r"$ErrorActionPreference = 'SilentlyContinue'")
      ..writeln('Wait-Process -Id $pid -Timeout 30');
    if (await _innoUninstaller.exists()) {
      script.writeln(
        'Start-Process -FilePath ${q(_innoUninstaller.path)} '
        "-ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -Wait",
      );
    }
    for (final d in dirs) {
      script.writeln('Remove-Item -LiteralPath ${q(d)} -Recurse -Force');
    }
    // Leftover temp folders from interrupted backups / restores.
    script.writeln(
      r"Get-ChildItem $env:TEMP -Directory | Where-Object { $_.Name -like 'waddonsync-*' -or $_.Name -like 'waddonsync_extract_*' -or $_.Name -like 'waddonsync_update_stage_*' } | Remove-Item -Recurse -Force",
    );
    // The parent "com.example" folder only if nothing else lives there.
    final parent = p.join(roaming, 'com.example');
    script.writeln(
      'if (-not (Get-ChildItem -LiteralPath ${q(parent)} -Force)) '
      '{ Remove-Item -LiteralPath ${q(parent)} -Force }',
    );
    // Remove this script itself.
    script.writeln(
      r'Remove-Item -LiteralPath $MyInvocation.MyCommand.Path -Force',
    );

    try {
      final file = File(
        p.join(Directory.systemTemp.path, 'waddonsync-uninstall.ps1'),
      );
      await file.writeAsString(script.toString(), flush: true);
      await log('Uninstalling WaddonSync');
      await Process.start('powershell.exe', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        file.path,
      ], mode: ProcessStartMode.detached);
    } catch (e) {
      return 'Could not start the uninstall: $e';
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }
}
