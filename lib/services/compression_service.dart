import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

bool isHiddenOrDotDir(String path) {
  final parts = p.split(path);
  return parts.any((part) => part.startsWith('.'));
}

class CompressionService {
  final Function(String) log;

  CompressionService(this.log);

  // Find 7-Zip executable on Windows
  Future<String?> find7zipExecutable() async {
    try {
      final where = await Process.run('where', ['7z']);
      if (where.exitCode == 0) {
        final path = where.stdout
            .toString()
            .trim()
            .split(RegExp(r'[\r\n]'))
            .first;
        if (path.isNotEmpty) return path;
      }
    } catch (e) {
      // ignore
    }

    final candidates = [
      r'C:\Program Files\7-Zip\7z.exe',
      r'C:\Program Files (x86)\7-Zip\7z.exe',
    ];

    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }

    return null;
  }
}

const String backupMetaFileName = 'waddonsync_backup_meta.json';

/// Collects (archive path -> source file) pairs for every selected flavor.
///
/// Expected args: `flavors` (list of `WowFlavor.toArgs()` maps), the include
/// flags, and `excludeCaches`. Each flavor's files are stored under its folder
/// name (e.g. `_retail_/WTF/...`); an empty folder stores them at the top level.
Map<String, String> collectBackupEntries(Map<String, dynamic> args) {
  final flavors = (args['flavors'] as List).cast<Map>();
  final includeSavedVars = args['includeSavedVars'] as bool;
  final includeConfig = args['includeConfig'] as bool;
  final includeBindings = args['includeBindings'] as bool;
  final includeInterface = args['includeInterface'] as bool;
  final interfaceAddonsOnly = (args['interfaceAddonsOnly'] as bool?) ?? false;
  final excludeCaches = args['excludeCaches'] as bool;

  final entries = <String, String>{};

  for (final flavor in flavors) {
    final folder = flavor['folder'] as String;
    final wtfDir = flavor['wtfDir'] as String;
    final interfaceDir = flavor['interfaceDir'] as String;

    final wtfDirObj = Directory(wtfDir);
    if (wtfDirObj.existsSync()) {
      if (includeSavedVars || includeBindings) {
        for (final entity in wtfDirObj.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final rel = p.relative(entity.path, from: wtfDir);
          if (isHiddenOrDotDir(rel)) continue;
          final parts = p.split(rel).map((s) => s.toLowerCase()).toList();
          final baseName = p.basename(entity.path).toLowerCase();
          final isSavedVar = parts.contains('savedvariables');
          final isBinding =
              baseName.contains('binding') || baseName == 'bindings-cache.wtf';
          if ((includeSavedVars && isSavedVar) ||
              (includeBindings && isBinding)) {
            entries[p.join(folder, 'WTF', rel)] = entity.path;
          }
        }
      }

      if (includeConfig) {
        final cfg = File(p.join(wtfDir, 'Config.wtf'));
        if (cfg.existsSync()) {
          entries[p.join(folder, 'WTF', 'Config.wtf')] = cfg.path;
        }
      }
    }

    final interfaceDirObj = Directory(interfaceDir);
    if (includeInterface && interfaceDirObj.existsSync()) {
      for (final entity in interfaceDirObj.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: interfaceDir);
        if (isHiddenOrDotDir(rel)) continue;
        final parts = p.split(rel).map((s) => s.toLowerCase()).toList();
        if (interfaceAddonsOnly && (parts.isEmpty || parts.first != 'addons')) {
          continue;
        }
        if (excludeCaches &&
            (parts.contains('cache') || parts.contains('wdb'))) {
          continue;
        }
        entries[p.join(folder, 'Interface', rel)] = entity.path;
      }
    }
  }

  return entries;
}

/// Progress of building a backup: [stage] is 'copy' or 'compress',
/// [fraction] 0..1 (null when unknown).
typedef BackupProgress =
    void Function(String stage, double? fraction, String detail);

class BackupBuildResult {
  final File file;
  final int fileCount;

  /// Files that vanished or were locked while copying (an addon manager
  /// rewriting an addon at that moment). Left out of the backup.
  final List<String> skipped;
  BackupBuildResult(this.file, this.fileCount, this.skipped);
}

/// Copies the selected files to a temp folder (in an isolate, reporting
/// progress), then packs them: 7-Zip when installed, ZIP otherwise.
Future<BackupBuildResult> buildBackupArchive({
  required Map<String, dynamic> args,
  required String outputPathNoExt,
  required Function(String) log,
  BackupProgress? onProgress,
}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_copyIsolate, [port.sendPort, args]);
  String? tempPath;
  var skipped = <String>[];
  var count = 0;
  Object? error;
  await for (final msg in port) {
    final m = msg as List;
    switch (m[0]) {
      case 'progress':
        final done = m[1] as int, total = m[2] as int;
        onProgress?.call(
          'copy',
          total == 0 ? 1 : done / total,
          'Collecting files · $done / $total',
        );
      case 'done':
        tempPath = m[1] as String;
        count = m[2] as int;
        skipped = (m[3] as List).cast<String>();
        port.close();
      case 'error':
        error = m[1];
        port.close();
    }
  }
  isolate.kill();
  if (error != null || tempPath == null) {
    throw Exception('Could not collect the files to back up: $error');
  }
  for (final sk in skipped) {
    await log('Skipped (changed while copying): $sk');
  }

  try {
    final cs = CompressionService(log);
    final exe = await cs.find7zipExecutable();
    if (exe != null) {
      final out = '$outputPathNoExt.7z';
      onProgress?.call('compress', 0, 'Compressing with 7-Zip');
      final ok = await _run7z(exe, tempPath, out, log, (pct) {
        onProgress?.call('compress', pct / 100, 'Compressing with 7-Zip');
      });
      if (ok) return BackupBuildResult(File(out), count, skipped);
      await log('7-Zip failed, falling back to ZIP...');
    }
    final out = '$outputPathNoExt.zip';
    onProgress?.call('compress', null, 'Compressing (ZIP)');
    await Isolate.run(() => _zipFolder(tempPath!, out));
    return BackupBuildResult(File(out), count, skipped);
  } finally {
    try {
      await Directory(tempPath).delete(recursive: true);
    } catch (e) {
      await log('Failed to clean up temp dir: $e');
    }
  }
}

Future<bool> _run7z(
  String exe,
  String dir,
  String out,
  Function(String) log,
  void Function(int pct) onPct,
) async {
  try {
    final f = File(out);
    if (await f.exists()) await f.delete();
    final proc = await Process.start(exe, [
      'a',
      '-t7z',
      '-mx=9',
      '-m0=lzma2',
      '-mfb=64',
      '-md=32m',
      '-ms=on',
      '-bsp1', // progress on stdout
      '-bso0',
      out,
      '.',
    ], workingDirectory: dir);
    final pctRe = RegExp(r'(\d{1,3})%');
    final errBuf = StringBuffer();
    proc.stderr.transform(const SystemEncoding().decoder).listen(errBuf.write);
    await for (final chunk in proc.stdout.transform(
      const SystemEncoding().decoder,
    )) {
      final all = pctRe.allMatches(chunk).toList();
      if (all.isNotEmpty) onPct(int.parse(all.last.group(1)!).clamp(0, 100));
    }
    final code = await proc.exitCode;
    if (code == 0 && await f.exists()) {
      final size = await f.length();
      await log(
        '7z archive created: $out (${(size / (1024 * 1024)).toStringAsFixed(2)} MB)',
      );
      return true;
    }
    await log('7-Zip failed (exit code $code): $errBuf');
  } catch (e, st) {
    await log('7-Zip exception: $e\n$st');
  }
  return false;
}

void _zipFolder(String dir, String out) {
  final encoder = ZipFileEncoder();
  encoder.create(out, level: Deflate.BEST_COMPRESSION);
  for (final e in Directory(
    dir,
  ).listSync(recursive: true, followLinks: false)) {
    if (e is File) {
      encoder.addFile(e, p.relative(e.path, from: dir).replaceAll('\\', '/'));
    }
  }
  encoder.close();
}

void _copyIsolate(List init) {
  final send = init[0] as SendPort;
  final args = (init[1] as Map).cast<String, dynamic>();
  try {
    final entries = collectBackupEntries(args);
    final tempDir = Directory.systemTemp.createTempSync('waddonsync-');
    final total = entries.length;
    var done = 0, copied = 0;
    final skipped = <String>[];
    var lastSent = DateTime.fromMillisecondsSinceEpoch(0);
    entries.forEach((storePath, sourcePath) {
      final dest = File(p.join(tempDir.path, storePath));
      try {
        dest.parent.createSync(recursive: true);
        File(sourcePath).copySync(dest.path);
        copied++;
      } on FileSystemException {
        skipped.add(sourcePath);
      }
      done++;
      final now = DateTime.now();
      if (now.difference(lastSent).inMilliseconds > 80 || done == total) {
        lastSent = now;
        send.send(['progress', done, total]);
      }
    });
    File(
      p.join(tempDir.path, backupMetaFileName),
    ).writeAsStringSync(args['meta'] as String);
    send.send(['done', tempDir.path, copied, skipped]);
  } catch (e) {
    send.send(['error', '$e']);
  }
}

/// MD5 of a file as hex (Google Drive's md5Checksum), computed in an isolate.
Future<String> fileMd5(String path) => Isolate.run(() {
  final out = _Md5Sink();
  final hasher = md5.startChunkedConversion(out);
  final raf = File(path).openSync();
  try {
    while (true) {
      final chunk = raf.readSync(1 << 20);
      if (chunk.isEmpty) break;
      hasher.add(chunk);
    }
  } finally {
    raf.closeSync();
  }
  hasher.close();
  return out.value.toString();
});

class _Md5Sink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
