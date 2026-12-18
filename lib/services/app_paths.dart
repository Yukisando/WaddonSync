import 'dart:io';

import 'package:path/path.dart' as p;

/// Where WaddonSync keeps its files. Fixed paths (not derived from the exe's
/// company/product names), so renaming the exe metadata never moves them.
class AppPaths {
  static String get _roaming =>
      Platform.environment['APPDATA'] ??
      p.join(Platform.environment['USERPROFILE'] ?? '.', 'AppData', 'Roaming');

  /// Settings, log, update state and local backup copies.
  static Directory get dataDir => Directory(
    p.join(_roaming, 'com.example', 'com.waddonsync', 'WaddonSync'),
  );

  /// The Google sign-in, DPAPI-encrypted (the file flutter_secure_storage
  /// used before 1.2.0, same format, so nobody has to sign in again).
  static File get tokenFile => File(
    p.join(_roaming, 'com.example', 'waddonsync', 'flutter_secure_storage.dat'),
  );

  /// Scratch space (update downloads, extracted backups).
  static Directory get tempDir =>
      Directory(p.join(Directory.systemTemp.path, 'WaddonSync'));

  static Future<File> dataFile(String name) async {
    final d = dataDir;
    if (!await d.exists()) await d.create(recursive: true);
    return File(p.join(d.path, name));
  }
}
