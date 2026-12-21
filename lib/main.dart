import 'dart:io';
import 'dart:convert';
import 'dart:async';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

// Services
import 'services/app_paths.dart';
import 'services/google_drive_service.dart';
import 'services/compression_service.dart';
import 'services/uninstaller.dart';
import 'services/updater.dart';
import 'services/wow_installation.dart';
import 'ui/task_dialog.dart';
import 'ui/theme.dart';
import 'ui/toast.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };
  await Updater.init();

  runZonedGuarded(() => runApp(const MyApp()), (error, stack) {
    debugPrint('Unhandled Zone error: $error');
    debugPrint('$stack');
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WaddonSync',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Palette.build(dark: false)),
      darkTheme: buildTheme(Palette.build(dark: true)),
      themeMode: ThemeMode.system,
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  // WoW folders ("World of Warcraft" roots), possibly on different drives:
  // Retail on D:, Classic on C:... Game versions are gathered from all.
  List<String> wowRoots = [];
  String? lastZipPath;

  bool isWorking = false;
  // Small progress card for quick work (listing saves); long work uses the
  // blocking task dialog.
  String _taskLabel = '';
  double? _taskProgress;

  List<WowFlavor> detectedFlavors = [];
  // Flavor folders the user chose to back up. Null until loaded from settings
  // or defaulted, so a fresh install selects every detected version.
  Set<String>? _selectedFlavorFolders;
  // Flavor folders chosen in the last restore dialog (defaults to backup selection).
  Set<String>? _applyFlavorFolders;

  Set<String> get selectedFlavorFolders => _selectedFlavorFolders ?? {};

  List<WowFlavor> get selectedFlavors => detectedFlavors
      .where((f) => selectedFlavorFolders.contains(f.folder))
      .toList();

  bool get hasWowFolder => wowRoots.isNotEmpty;

  /// The penguin's bubble: what the app is doing or what needs doing.
  /// Running blocking tasks speak for themselves (TaskController.live).
  String get _mascotLine {
    final up = _updater;
    if (up.installing) return 'Downloading the update! ${up.percent}%';
    if (isWorking) {
      return switch (_taskLabel) {
        'Loading your Google Drive saves...' => 'Looking at your Drive saves!',
        'Downloading backup from Google Drive...' => 'Downloading!',
        'Finding your latest backup...' => 'Finding your latest backup!',
        _ => 'Working on it!',
      };
    }
    if (!hasWowFolder) {
      return 'I can\'t find World of Warcraft. Try "Find on all drives".';
    }
    if (detectedFlavors.isEmpty) {
      return 'No game versions in there. Point me at the folder that holds '
          '_retail_ or _classic_.';
    }
    if (selectedFlavors.isEmpty) return 'Tick a game version to back it up.';
    if (up.available case final a?) {
      return 'Update available! Version ${a.version}. Click me to install it.';
    }
    if (up.checking) return 'Checking for updates...';
    if (up.error != null) return 'Couldn\'t check for updates.';
    if (up.upToDate) return 'You\'re up to date! (${Updater.current})';
    return 'Ready! $_versionsLabel selected.';
  }

  VoidCallback? get _mascotTap =>
      _updater.available != null && !_updater.installing && !isWorking
      ? _installUpdate
      : null;

  /// Adds a WoW folder. Returns how many new game versions it brought.
  int _addWowRoot(String path) {
    final root = normalizeWowRoot(path);
    if (wowRoots.any((r) => samePath(r, root))) return 0;
    final before = detectedFlavors.map((f) => f.folder).toSet();
    wowRoots = [...wowRoots, root];
    _rescanFlavors();
    final added = detectedFlavors
        .where((f) => !before.contains(f.folder))
        .map((f) => f.folder);
    // New versions start selected.
    if (_selectedFlavorFolders != null) {
      _selectedFlavorFolders = {..._selectedFlavorFolders!, ...added};
    }
    return added.length;
  }

  void _removeWowRoot(String root) {
    wowRoots = wowRoots.where((r) => !samePath(r, root)).toList();
    _rescanFlavors();
  }

  void _rescanFlavors() {
    detectedFlavors = detectWowFlavorsInRoots(wowRoots);
    if (_selectedFlavorFolders == null && detectedFlavors.isNotEmpty) {
      _selectedFlavorFolders = detectedFlavors.map((f) => f.folder).toSet();
    }
  }

  // Backup options
  bool includeSavedVars = true;
  bool includeConfig = false; // default off
  bool includeBindings = true;
  bool includeInterface = true; // default on
  bool interfaceAddonsOnly = true; // default on — only include AddOns subfolder
  bool excludeCaches = true;

  // Apply options (for restoring backups)
  bool applySavedVars = true;
  bool applyConfig = false; // default off when applying
  bool applyBindings = true;
  bool applyInterface = true;
  bool applyInterfaceAddonsOnly =
      true; // default on — only apply AddOns subfolder
  bool cleanApply = true; // Clean mode: delete before applying

  // Google Drive service
  GoogleDriveService? _driveService;
  late final Updater _updater = Updater(_appendLog);
  bool _settingsLoaded = false;
  bool _scannedDrives = false;

  // Live log streaming
  final List<String> _liveLogs = [];
  StreamController<String>? _logController;
  StreamSubscription<String>? _logSubscription;
  final ScrollController _logScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _logController = StreamController<String>.broadcast();
    _logSubscription = _logController!.stream.listen((line) {
      if (!mounted) return;
      setState(() {
        _liveLogs.add(line);
        if (_liveLogs.length > 400) _liveLogs.removeAt(0);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          if (_logScrollController.hasClients) {
            _logScrollController.jumpTo(
              _logScrollController.position.maxScrollExtent,
            );
          }
        } catch (_) {}
      });
    });

    _driveService = GoogleDriveService(_appendLog);
    _updater.onNewRelease = _showUpdateAvailable;
    _updater.addListener(_onUpdaterChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final isNew = !await (await _getLocalFile('settings.json')).exists();
      await _loadSettings();
      await _attemptAutoDetect();
      await _refreshLocalBackups();
      await _appendLog('App launch version: ${Updater.current}');
      await _welcome(isNew);
      // Debug builds only: WADDONSYNC_TOAST_DEMO=1 shows both toast kinds.
      if (kDebugMode && Platform.environment['WADDONSYNC_TOAST_DEMO'] == '1') {
        _showUpdateAvailable(
          const Release(AppVersion(9, 9, 9), 'v9.9.9', '', null, 0),
        );
        Future<void>.delayed(
          const Duration(seconds: 14),
          () => Toasts.notice('Log copied to the clipboard.'),
        );
      }
      _updater.start();
    });
  }

  void _onUpdaterChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _updater.removeListener(_onUpdaterChanged);
    _updater.dispose();
    _logSubscription?.cancel();
    _logController?.close();
    _logScrollController.dispose();
    super.dispose();
  }

  Future<File> _getLocalFile(String name) => AppPaths.dataFile(name);

  // ---- cards (the skeleton's welcome / updated / update available) ----

  /// First start of this version: "installed" on a fresh PC, "updated" after
  /// an update. Remembered in update_state.json, so it shows once.
  Future<void> _welcome(bool isNew) async {
    final f = await _getLocalFile('update_state.json');
    Map<String, dynamic> state = {};
    try {
      if (await f.exists()) state = jsonDecode(await f.readAsString());
    } catch (_) {}
    final last = AppVersion.parse(state['lastVersion'] as String?);
    final current = Updater.current;
    final updated = isNew
        ? false
        : (last == null || last < current)
        ? true
        : null;
    if (last != current) {
      state['lastVersion'] = '$current';
      await f.writeAsString(jsonEncode(state), flush: true);
    }
    if (updated == null || !mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (updated) {
      Toasts.show(
        'WaddonSync updated!',
        'Version $current  ·  Click to see what\'s new',
        ToastOptions(
          picture: true,
          onClick: () => Updater.openUrl(Updater.releaseUrl(current)),
          onRightClick: _showSettings,
        ),
      );
    } else {
      Toasts.show(
        'WaddonSync installed!',
        'Click to open Settings',
        ToastOptions(picture: true, onClick: _showSettings),
      );
    }
  }

  /// A new release: click = update now, right-click = Settings, stays 12 s.
  void _showUpdateAvailable(Release r) {
    Toasts.show(
      'Update available!',
      'WaddonSync ${r.version}  ·  Click to update now',
      ToastOptions(
        picture: true,
        onClick: _installUpdate,
        onRightClick: _showSettings,
        showMs: 12000,
      ),
    );
  }

  Future<void> _installUpdate() async {
    if (TaskController.busy) {
      Toasts.notice(
        'Finish the backup or restore first, then update.',
        kind: ToastKind.warning,
      );
      return;
    }
    Toasts.show(
      'Updating WaddonSync...',
      'It restarts by itself in a moment',
      ToastOptions(onRightClick: _showSettings),
    );
    final err = await _updater.install();
    if (err != null) Toasts.notice(err, kind: ToastKind.error);
  }

  /// Finds WoW folders on every drive when none is set yet.
  /// Runs once per install (and for copies updated from 1.1, which knew one
  /// folder only), then only when asked.
  Future<void> _attemptAutoDetect({bool force = false}) async {
    if (_scannedDrives && !force) return;
    final found = await findWowRoots();
    if (!mounted) return;
    var added = 0;
    final before = detectedFlavors.map((f) => f.folder).toSet();
    setState(() {
      for (final r in found) {
        added += _addWowRoot(r);
      }
    });
    _scannedDrives = true;
    await _saveSettings();
    if (!force && added > 0 && before.isNotEmpty) {
      final news = detectedFlavors.where((f) => !before.contains(f.folder));
      Toasts.notice(
        'Also found ${news.map((f) => '${f.label} (${f.root})').join(', ')}.',
        title: 'More game versions found',
      );
    }
    if (force) {
      Toasts.notice(
        added > 0
            ? 'Found $added new game version${added == 1 ? '' : 's'}.'
            : found.isEmpty
            ? 'No World of Warcraft folder found. Add it by hand.'
            : 'Nothing new: every WoW folder found is already listed.',
        kind: found.isEmpty ? ToastKind.warning : ToastKind.info,
      );
    }
  }

  Future<void> _loadSettings() async {
    try {
      final f = await _getLocalFile('settings.json');
      if (!await f.exists()) return;
      final m = json.decode(await f.readAsString()) as Map<String, dynamic>;
      setState(() {
        includeSavedVars = (m['includeSavedVars'] as bool?) ?? includeSavedVars;
        includeConfig = (m['includeConfig'] as bool?) ?? includeConfig;
        includeBindings = (m['includeBindings'] as bool?) ?? includeBindings;
        includeInterface = (m['includeInterface'] as bool?) ?? includeInterface;
        interfaceAddonsOnly =
            (m['interfaceAddonsOnly'] as bool?) ?? interfaceAddonsOnly;
        excludeCaches = (m['excludeCaches'] as bool?) ?? excludeCaches;
        _scannedDrives = (m['scannedDrives'] as bool?) ?? false;
        final savedFlavors = m['selectedFlavors'] as List?;
        if (savedFlavors != null) {
          _selectedFlavorFolders = savedFlavors.cast<String>().toSet();
        }
        // 1.1 kept one folder (wowRootPath); 1.2 keeps a list.
        final roots =
            (m['wowRoots'] as List?)?.cast<String>() ??
            [if (m['wowRootPath'] is String) m['wowRootPath'] as String];
        wowRoots = [];
        for (final r in roots) {
          final root = normalizeWowRoot(r);
          if (!wowRoots.any((x) => samePath(x, root))) wowRoots.add(root);
        }
        _rescanFlavors();
      });
    } catch (e) {
      await _appendLog('Could not read settings: $e');
    } finally {
      _settingsLoaded = true;
    }
  }

  Future<void> _saveSettings() async {
    if (!_settingsLoaded) return;
    try {
      final f = await _getLocalFile('settings.json');
      final obj = {
        'includeSavedVars': includeSavedVars,
        'includeConfig': includeConfig,
        'includeBindings': includeBindings,
        'includeInterface': includeInterface,
        'interfaceAddonsOnly': interfaceAddonsOnly,
        'excludeCaches': excludeCaches,
        'wowRoots': wowRoots,
        'scannedDrives': _scannedDrives,
        'selectedFlavors': selectedFlavorFolders.toList(),
      };
      await f.writeAsString(json.encode(obj));
    } catch (e) {
      Toasts.notice('Could not save settings: $e', kind: ToastKind.error);
    }
  }

  void _setTask(String label, {double? progress}) {
    if (!mounted) return;
    setState(() {
      _taskLabel = label;
      _taskProgress = progress;
    });
  }

  void _clearTask() => _setTask('');

  /// Memory-card style picker: "New save" or one of the saves already on
  /// Google Drive to overwrite. Returns null when cancelled.
  Future<_SaveSlot?> _pickSaveSlot() async {
    _driveService ??= GoogleDriveService(_appendLog);
    _setTask('Loading your Google Drive saves...');
    List<Map<String, dynamic>> saves = [];
    try {
      final ok = await _driveService!.initialize();
      if (!ok) {
        _clearTask();
        if (!mounted) return null;
        Toasts.notice(
          'Could not connect to Google Drive.',
          kind: ToastKind.error,
        );
        return null;
      }
      saves = await _driveService!.listBackups();
    } finally {
      _clearTask();
    }
    if (!mounted) return null;

    String fmtSize(dynamic raw) {
      final b = int.tryParse('${raw ?? ''}') ?? 0;
      if (b <= 0) return '';
      final mb = b / (1024 * 1024);
      return mb >= 1024
          ? '${(mb / 1024).toStringAsFixed(2)} GB'
          : '${mb.toStringAsFixed(1)} MB';
    }

    String fmtDate(dynamic raw) {
      final d = DateTime.tryParse('${raw ?? ''}')?.toLocal();
      if (d == null) return '';
      String two(int n) => n.toString().padLeft(2, '0');
      return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
    }

    return showDialog<_SaveSlot>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: const Text('Choose a save slot'),
          content: SizedBox(
            width: 460,
            child: ListView(
              shrinkWrap: true,
              children: [
                Card(
                  color: scheme.primaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.add_circle_outline),
                    title: const Text('New save'),
                    subtitle: const Text('Keep every existing save'),
                    onTap: () => Navigator.of(ctx).pop(const _SaveSlot(null)),
                  ),
                ),
                if (saves.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                    child: Text('Or overwrite a save'),
                  ),
                  for (var i = 0; i < saves.length; i++)
                    Card(
                      child: ListTile(
                        leading: CircleAvatar(child: Text('${i + 1}')),
                        title: Text(
                          fmtDate(
                            saves[i]['modifiedTime'] ?? saves[i]['createdTime'],
                          ).ifEmpty('${saves[i]['name']}'),
                        ),
                        subtitle: Text(
                          [
                            '${saves[i]['name'] ?? ''}',
                            fmtSize(saves[i]['size']),
                          ].where((t) => t.isNotEmpty).join(' · '),
                        ),
                        trailing: const Icon(Icons.save_as_outlined),
                        onTap: () async {
                          final yes = await showDialog<bool>(
                            context: ctx,
                            builder: (c2) => AlertDialog(
                              title: const Text('Overwrite this save?'),
                              content: Text(
                                'Save ${i + 1} will be replaced by your current '
                                'setup. The old content cannot be recovered.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(c2).pop(false),
                                  child: const Text('Cancel'),
                                ),
                                TextButton(
                                  onPressed: () => Navigator.of(c2).pop(true),
                                  child: const Text('Overwrite'),
                                ),
                              ],
                            ),
                          );
                          if (yes == true && ctx.mounted) {
                            Navigator.of(
                              ctx,
                            ).pop(_SaveSlot(saves[i]['fileId'] as String?));
                          }
                        },
                      ),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  // Upload to Google Drive
  Future<Map<String, String?>?> uploadToDrive(
    File file, {
    String? overwriteFileId,
    String? versionsLabel,
    void Function(int sent, int total)? onProgress,
  }) async {
    try {
      if (_driveService == null) {
        await _appendLog('Initializing Google Drive service...');
        _driveService = GoogleDriveService(_appendLog);
      }

      // Initialize if not already authenticated
      final isAuth = await _driveService!.isAuthenticated();
      if (!isAuth) {
        await _appendLog('Google Drive authentication required');
        final initialized = await _driveService!.initialize();
        if (!initialized) {
          return {'error': 'Failed to authenticate with Google Drive'};
        }
      } else {
        // Ensure Drive service is initialized
        final initialized = await _driveService!.initialize();
        if (!initialized) {
          return {'error': 'Failed to initialize Google Drive service'};
        }
      }

      // Upload file
      await _appendLog('Uploading to Google Drive...');
      final result = await _driveService!.uploadFile(
        file,
        overwriteFileId: overwriteFileId,
        versionsLabel: versionsLabel,
        onProgress: onProgress,
      );

      return result;
    } catch (e, st) {
      await _appendLog('Google Drive upload error: $e\n$st');
      return {'error': 'Upload failed: $e'};
    }
  }

  // Download from Google Drive
  Future<File?> downloadFromDrive(String fileId, String savePath) async {
    try {
      _driveService ??= GoogleDriveService(_appendLog);

      await _appendLog('Downloading from Google Drive...');
      final file = await _driveService!.downloadFile(fileId, savePath);

      return file;
    } catch (e, st) {
      await _appendLog('Google Drive download error: $e\n$st');
      return null;
    }
  }

  // Logging helpers: append to a local log file and read logs for UI copy/export
  Future<File> _getLogFile() async => await _getLocalFile('app.log');

  Future<void> _appendLog(String message) async {
    try {
      final f = await _getLogFile();
      final ts = DateTime.now().toIso8601String();
      final line = '[$ts] $message\n';
      await f.writeAsString(line, mode: FileMode.append, flush: true);
      // Also print to console for convenience
      // ignore: avoid_print
      print(line);
      // Push to live log stream for UI clients
      try {
        _logController?.add(line);
      } catch (_) {}
    } catch (e) {
      // best-effort logging only
    }
  }

  // Clear the live app log (truncate)
  Future<void> _clearLogs() async {
    try {
      final f = await _getLogFile();
      if (await f.exists()) {
        await f.writeAsString('', flush: true);
      }
    } catch (e) {
      // best effort
    }
  }

  // Keep at most 2 local backups (both .zip and .7z).
  Future<void> _pruneLocalBackups(Directory appDir) async {
    try {
      final backups = appDir.listSync().whereType<File>().where((f) {
        final ext = p.extension(f.path).toLowerCase();
        return ext == '.zip' || ext == '.7z';
      }).toList();
      backups.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
      );
      for (final f in backups.skip(2)) {
        try {
          await f.delete();
          await _appendLog('Pruned old backup: ${f.path}');
        } catch (_) {
          // ignore individual delete failures
        }
      }
    } catch (e) {
      await _appendLog('Failed to prune backups: $e');
    }
  }

  Future<bool> _checkNetwork({String host = 'www.google.com'}) async {
    try {
      final res = await InternetAddress.lookup(
        host,
      ).timeout(const Duration(seconds: 5));
      if (res.isNotEmpty) return true;
      return false;
    } catch (e) {
      await _appendLog('Network check failed for $host: $e');
      return false;
    }
  }

  Future<void> pickWowRootFolder() async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select a World of Warcraft folder',
    );
    if (result == null) return;
    final root = normalizeWowRoot(result);
    if (wowRoots.any((r) => samePath(r, root))) {
      Toasts.notice('This folder is already in the list.');
      return;
    }
    if (detectWowFlavors(root).isEmpty) {
      Toasts.notice(
        'No game version found in $root. Pick the "World of Warcraft" '
        'folder that holds _retail_, _classic_...',
        kind: ToastKind.warning,
      );
      return;
    }
    late int added;
    setState(() => added = _addWowRoot(root));
    await _saveSettings();
    Toasts.notice(
      added > 0
          ? 'Added $added game version${added == 1 ? '' : 's'} from $root.'
          : 'Folder added. Its game versions were already listed from another folder.',
    );
  }

  String get _versionsLabel => selectedFlavors.map((f) => f.label).join(', ');

  /// Builds the backup archive, reporting progress on [task] steps
  /// [copyStep] (collect files) and [copyStep] + 1 (compress).
  Future<BackupBuildResult> _buildBackup(
    TaskController task,
    int copyStep,
  ) async {
    final flavors = selectedFlavors;
    if (flavors.isEmpty) throw TaskFailure('No game version is selected.');
    final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final args = <String, dynamic>{
      'flavors': flavors.map((f) => f.toArgs()).toList(),
      'includeSavedVars': includeSavedVars,
      'includeConfig': includeConfig,
      'includeBindings': includeBindings,
      'includeInterface': includeInterface,
      'interfaceAddonsOnly': interfaceAddonsOnly,
      'excludeCaches': excludeCaches,
      'meta': jsonEncode({
        'backupId': const Uuid().v4(),
        'timestamp': timestamp,
        'formatVersion': 2,
        'flavors': flavors.map((f) => f.folder).toList(),
      }),
    };
    await _appendLog('Backing up: $_versionsLabel');
    task.step(copyStep, detail: 'Listing files...');
    final out = await _getLocalFile('waddonsync_backup_$timestamp');
    try {
      final result = await buildBackupArchive(
        args: args,
        outputPathNoExt: out.path,
        log: _appendLog,
        onProgress: (stage, fraction, detail) {
          if (stage == 'copy') {
            task.progress(fraction, detail: detail);
          } else if (task.currentStep != copyStep + 1) {
            task.step(copyStep + 1, detail: detail, progress: fraction);
          } else {
            task.progress(fraction, detail: detail);
          }
        },
      );
      if (result.fileCount == 0) {
        throw TaskFailure(
          'Nothing to back up: the selected options found no files.',
        );
      }
      await _pruneLocalBackups(result.file.parent);
      if (mounted) setState(() => lastZipPath = result.file.path);
      return result;
    } on TaskFailure {
      rethrow;
    } catch (e) {
      await _appendLog('Backup failed: $e');
      throw TaskFailure('The backup could not be made.', details: '$e');
    }
  }

  List<String> _skippedLines(BackupBuildResult b) => b.skipped.isEmpty
      ? const []
      : [
          '${b.skipped.length} file${b.skipped.length == 1 ? ' was' : 's were'} '
              'left out: they changed while copying (an addon updating?). '
              'The log lists them.',
        ];

  /// "Create backup": a local backup on this PC.
  Future<void> handleCreateZip() async {
    if (!hasWowFolder || selectedFlavors.isEmpty) return;
    await runBlockingTask<void>(
      context,
      title: 'Backing up',
      steps: const ['Collect the files', 'Compress the backup'],
      body: (task) async {
        final b = await _buildBackup(task, 0);
        task.succeed(
          'Backup saved on this PC.',
          lines: [
            '${_versionsLabel.ifEmpty('Backup')} · ${b.fileCount} files · '
                '${_sizeLabel(await b.file.length())}',
            ..._skippedLines(b),
          ],
          warning: b.skipped.isNotEmpty,
        );
      },
    );
  }

  /// "Back up to Google Drive": pick the save slot first, then everything
  /// runs behind the blocking dialog until it is checked online.
  Future<void> handleUploadAndRegister() async {
    if (!hasWowFolder || selectedFlavors.isEmpty) return;
    final slot = await _pickSaveSlot();
    if (slot == null || !mounted) return;
    await runBlockingTask<void>(
      context,
      title: 'Backing up to Google Drive',
      steps: const [
        'Collect the files',
        'Compress the backup',
        'Connect to Google Drive',
        'Upload',
        'Check the save on Google Drive',
      ],
      body: (task) async {
        final b = await _buildBackup(task, 0);
        final lines = await _uploadAndCheck(
          task,
          b.file,
          slot: slot,
          firstStep: 2,
          versionsLabel: _versionsLabel,
        );
        task.succeed(
          slot.fileId == null
              ? 'Saved on Google Drive in a new slot, and checked.'
              : 'Save overwritten on Google Drive, and checked.',
          lines: [...lines, ..._skippedLines(b)],
          warning: b.skipped.isNotEmpty,
        );
      },
    );
  }

  /// Uploads an existing backup file (from Manage backups).
  Future<void> uploadFileAndRegister(
    File zip, {
    _SaveSlot? slot,
    String? versionsLabel,
  }) async {
    slot ??= await _pickSaveSlot();
    if (slot == null || !mounted) return;
    final chosen = slot;
    await runBlockingTask<void>(
      context,
      title: 'Uploading to Google Drive',
      steps: const [
        'Connect to Google Drive',
        'Upload',
        'Check the save on Google Drive',
      ],
      body: (task) async {
        final lines = await _uploadAndCheck(
          task,
          zip,
          slot: chosen,
          firstStep: 0,
          versionsLabel: versionsLabel,
        );
        task.succeed(
          chosen.fileId == null
              ? 'Saved on Google Drive in a new slot, and checked.'
              : 'Save overwritten on Google Drive, and checked.',
          lines: lines,
        );
      },
    );
  }

  /// Connect, upload with progress, then read the file back from Drive and
  /// compare size and MD5 with the local file. Returns summary lines.
  Future<List<String>> _uploadAndCheck(
    TaskController task,
    File zip, {
    required _SaveSlot slot,
    required int firstStep,
    String? versionsLabel,
  }) async {
    task.step(firstStep, detail: 'Signing in...');
    if (!await _checkNetwork(host: 'www.googleapis.com')) {
      throw TaskFailure(
        'No connection to Google Drive. Check your internet connection, '
        'then press Retry.',
      );
    }
    _driveService ??= GoogleDriveService(_appendLog);
    if (!await _driveService!.initialize()) {
      throw TaskFailure(
        'Could not sign in to Google Drive. Press Retry to sign in again.',
      );
    }

    final total = await zip.length();
    final totalMb = total / (1024 * 1024);
    task.step(firstStep + 1, detail: 'Starting upload...', progress: 0);
    final localMd5 = fileMd5(zip.path); // runs while uploading
    final result = await _driveService!.uploadFile(
      zip,
      overwriteFileId: slot.fileId,
      versionsLabel: versionsLabel,
      onProgress: (sent, all) {
        final f = all > 0 ? sent / all : 0.0;
        task.progress(
          // the last chunk is acknowledged after the file is read: hold 99 %
          f >= 1 ? 0.99 : f,
          detail:
              '${(sent / (1024 * 1024)).toStringAsFixed(1)} / '
              '${totalMb.toStringAsFixed(1)} MB',
        );
      },
    );
    final fileId = result?['fileId'];
    if (fileId == null) {
      throw TaskFailure(
        'The upload did not finish. Nothing was changed on Google Drive '
        'unless it said so. Press Retry.',
        details: result?['error'],
      );
    }
    task.progress(1, detail: 'Uploaded');

    task.step(
      firstStep + 2,
      detail: 'Reading the save back from Google Drive...',
    );
    final info = await _driveService!.fileInfo(fileId);
    if (info == null || info.trashed) {
      throw TaskFailure(
        'Google Drive does not show the save. Press Retry to upload again.',
      );
    }
    final md5Local = await localMd5;
    if (info.size != total || (info.md5 != null && info.md5 != md5Local)) {
      await _appendLog(
        'Check failed: Drive size ${info.size} md5 ${info.md5}, '
        'local size $total md5 $md5Local',
      );
      throw TaskFailure(
        'The copy on Google Drive does not match this backup '
        '(${_sizeLabel(info.size)} online, ${_sizeLabel(total)} here). '
        'Press Retry to upload it again.',
      );
    }
    await _appendLog(
      'Upload checked on Drive: $fileId (${info.size} bytes, md5 ${info.md5})',
    );
    return [
      '${versionsLabel?.ifEmpty('Backup') ?? 'Backup'} · ${_sizeLabel(total)}',
      info.md5 != null
          ? 'Same size and checksum as the backup on this PC.'
          : 'Same size as the backup on this PC.',
    ];
  }

  // ---- Settings (the skeleton's layout: header + credit, cards, Advanced) ----

  bool _settingsOpen = false;

  Future<void> _showSettings() async {
    if (_settingsOpen || !mounted) return;
    _settingsOpen = true;
    if (_updater.available == null) unawaited(_updater.check(quiet: true));
    var advanced = false;
    var confirmUninstall = false;
    var uninstalling = false;
    Future<bool> signedIn =
        _driveService?.isAuthenticated() ?? Future.value(false);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => ListenableBuilder(
            listenable: _updater,
            builder: (ctx, _) {
              final c = Palette.of(ctx);
              final up = _updater;
              final badge = up.installing
                  ? 'Updating... ${up.percent}%'
                  : up.available != null
                  ? 'Update available: ${up.available!.version}'
                  : null;
              final updateButtonText = up.installing
                  ? 'Updating... ${up.percent}%'
                  : up.checking
                  ? 'Checking...'
                  : up.available != null
                  ? 'Update to ${up.available!.version}'
                  : 'Check for updates';
              final updateHint =
                  up.error ??
                  (up.installing
                      ? 'Downloading from GitHub. WaddonSync restarts by itself.'
                      : up.available != null
                      ? 'Version ${up.available!.version} is ready to install.'
                      : up.upToDate
                      ? 'You have the latest version.'
                      : 'Updates come from the WaddonSync releases on GitHub.');

              Widget driveCard() => Section(
                title: 'Google Drive',
                info:
                    'Saves go to the "WaddonSync Backups" folder of your Google '
                    'Drive. Only WaddonSync\'s own files can be seen by the app.',
                child: FutureBuilder<bool>(
                  future: signedIn,
                  builder: (ctx, snap) {
                    final yes = snap.data ?? false;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              yes ? Icons.cloud_done : Icons.cloud_off,
                              size: 18,
                              color: yes ? Palette.success : c.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              !snap.hasData
                                  ? 'Checking...'
                                  : yes
                                  ? 'Signed in'
                                  : 'Not signed in',
                              style: TextStyle(color: c.text),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _openDriveFolder,
                              child: const Text('Open my Drive'),
                            ),
                            OutlinedButton(
                              onPressed: () async {
                                await _driveService?.logout();
                                _driveService = GoogleDriveService(_appendLog);
                                final ok = await _driveService!.initialize();
                                Toasts.notice(
                                  ok
                                      ? 'Signed in to Google Drive.'
                                      : 'Google sign-in did not finish.',
                                  kind: ok
                                      ? ToastKind.success
                                      : ToastKind.error,
                                );
                                setLocal(() => signedIn = Future.value(ok));
                              },
                              child: Text(yes ? 'Sign in again' : 'Sign in'),
                            ),
                            if (yes)
                              TextButton(
                                onPressed: () async {
                                  await _driveService?.logout();
                                  Toasts.notice('Signed out of Google Drive.');
                                  setLocal(
                                    () => signedIn = Future.value(false),
                                  );
                                },
                                child: const Text('Sign out'),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              );

              Widget backupsCard() => Section(
                title: 'Backups on this PC',
                info:
                    'WaddonSync keeps your two newest backups on this PC, '
                    'next to its settings.',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _openLocalBackupFolder,
                      child: const Text('Open the backup folder'),
                    ),
                  ],
                ),
              );

              Widget updatesCard() => Section(
                title: 'Updates',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Version ${Updater.current}',
                          style: TextStyle(color: c.text),
                        ),
                        const Spacer(),
                        if (up.available != null)
                          FilledButton(
                            onPressed: up.installing ? null : _installUpdate,
                            child: Text(updateButtonText),
                          )
                        else
                          OutlinedButton(
                            onPressed: up.checking || up.installing
                                ? null
                                : () => _updater.check(),
                            child: Text(updateButtonText),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      updateHint,
                      style: TextStyle(
                        fontSize: 12,
                        color: up.error != null
                            ? Palette.error
                            : c.textSecondary,
                      ),
                    ),
                  ],
                ),
              );

              Widget logCard() => Section(
                title: 'Log',
                info:
                    'What WaddonSync did, step by step. Useful when something fails.',
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _showLiveLog,
                      child: const Text('Show the log'),
                    ),
                  ],
                ),
              );

              Widget uninstallCard() => Section(
                title: 'Uninstall',
                child: !confirmUninstall
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          onPressed: () =>
                              setLocal(() => confirmUninstall = true),
                          child: const Text('Uninstall...'),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'This removes WaddonSync from this PC: the app, its '
                            'Start menu entry, its settings, the Google sign-in, '
                            'the backup copies kept on this PC and its temporary '
                            'files.',
                            style: TextStyle(color: c.text),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Your saves on Google Drive and your WoW addons and '
                            'settings stay.',
                            style: TextStyle(
                              color: c.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              OutlinedButton(
                                autofocus: true,
                                onPressed: uninstalling
                                    ? null
                                    : () => setLocal(
                                        () => confirmUninstall = false,
                                      ),
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Palette.error,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: uninstalling
                                    ? null
                                    : () async {
                                        setLocal(() => uninstalling = true);
                                        final err = await Uninstaller.run(
                                          _appendLog,
                                        );
                                        if (err != null) {
                                          Toasts.notice(
                                            err,
                                            kind: ToastKind.error,
                                          );
                                          setLocal(() => uninstalling = false);
                                        }
                                      },
                                child: Text(
                                  uninstalling
                                      ? 'Removing...'
                                      : 'Remove WaddonSync',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
              );

              return Dialog(
                insetPadding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 760,
                    maxHeight: 680,
                  ),
                  child: Container(
                    color: c.window,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Image.asset(
                                'assets/app_icon.png',
                                width: 36,
                                height: 36,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Settings',
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w600,
                                  color: c.text,
                                ),
                              ),
                              const Spacer(),
                              const CreditBadge(),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Close',
                                icon: const Icon(Icons.close),
                                onPressed: () => Navigator.of(ctx).pop(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          _twoColumns(driveCard(), backupsCard()),
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () =>
                                      setLocal(() => advanced = !advanced),
                                  child: Text(
                                    advanced
                                        ? 'Hide advanced settings ▴'
                                        : 'Advanced settings ▾',
                                    style: TextStyle(
                                      color: c.text,
                                      fontSize: 14,
                                      decoration: TextDecoration.underline,
                                      decorationColor: c.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                              if (badge != null && !advanced) ...[
                                const SizedBox(width: 12),
                                Pill(
                                  badge,
                                  dot: c.accent,
                                  onTap: () => setLocal(() => advanced = true),
                                ),
                              ],
                            ],
                          ),
                          if (advanced) ...[
                            const SizedBox(height: 16),
                            _twoColumns(
                              Column(
                                children: [
                                  updatesCard(),
                                  const SizedBox(height: 16),
                                  uninstallCard(),
                                ],
                              ),
                              logCard(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    } finally {
      _settingsOpen = false;
    }
  }

  Widget _twoColumns(Widget a, Widget b) => LayoutBuilder(
    builder: (ctx, box) => box.maxWidth < 620
        ? Column(children: [a, const SizedBox(height: 16), b])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 16),
              Expanded(child: b),
            ],
          ),
  );

  void _showLiveLog() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                children: [
                  const Text(
                    'Log',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: _liveLogs.join()),
                      );
                      Toasts.notice('Log copied to the clipboard.');
                    },
                    child: const Text('Copy all'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final f = await _getLogFile();
                      await Process.run('explorer', [
                        '/select,',
                        p.normalize(f.path),
                      ]);
                    },
                    child: const Text('Open the log file'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await _clearLogs();
                      setState(() => _liveLogs.clear());
                    },
                    child: const Text('Clear'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
            const Divider(height: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: StreamBuilder<String>(
                  stream: _logController?.stream,
                  builder: (context, snapshot) => ListView.builder(
                    controller: _logScrollController,
                    itemCount: _liveLogs.length,
                    itemBuilder: (ctx2, idx) => Text(
                      _liveLogs[idx],
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Restore helpers ---
  Future<bool> _extractArchive(File archiveFile, String destPath) async {
    final ext = p.extension(archiveFile.path).toLowerCase();

    if (ext == '.zip') {
      try {
        final bytes = await archiveFile.readAsBytes();
        final arch = ZipDecoder().decodeBytes(bytes);
        for (final file in arch) {
          final outPath = p.join(destPath, file.name);
          if (file.isFile) {
            final outFile = File(outPath);
            outFile.parent.createSync(recursive: true);
            final content = file.content as List<int>;
            await outFile.writeAsBytes(content, flush: true);
          } else {
            Directory(outPath).createSync(recursive: true);
          }
        }
        return true;
      } catch (e, st) {
        await _appendLog('ZIP extraction failed: $e\n$st');
        return false;
      }
    } else if (ext == '.7z') {
      try {
        final cs = CompressionService(_appendLog);
        final exe = await cs.find7zipExecutable();
        if (exe == null) {
          await _appendLog('7z executable not found');
          return false;
        }
        final proc = await Process.run(exe, [
          'x',
          archiveFile.path,
          '-o$destPath',
          '-y',
        ]);
        if (proc.exitCode == 0) return true;
        await _appendLog(
          '7z extraction failed: ${proc.stdout}\n${proc.stderr}',
        );
        return false;
      } catch (e, st) {
        await _appendLog('7z extraction error: $e\n$st');
        return false;
      }
    }

    await _appendLog('Unsupported archive format: $ext');
    return false;
  }

  Future<void> _copyDirectoryContents(Directory src, Directory dest) async {
    if (!await dest.exists()) await dest.create(recursive: true);

    await for (final entity in src.list(recursive: true, followLinks: false)) {
      final rel = p.relative(entity.path, from: src.path);
      final targetPath = p.join(dest.path, rel);

      if (entity is File) {
        final targetFile = File(targetPath);
        if (await targetFile.exists()) await targetFile.delete();
        await targetFile.parent.create(recursive: true);
        await entity.copy(targetFile.path);
      } else if (entity is Directory) {
        final d = Directory(targetPath);
        if (!await d.exists()) await d.create(recursive: true);
      }
    }
  }

  Future<void> _refreshLocalBackups() async {
    try {
      final folder = AppPaths.dataDir;
      if (!await folder.exists()) {
        setState(() => lastZipPath = null);
        return;
      }
      final zips = folder.listSync().whereType<File>().where((f) {
        final ext = p.extension(f.path).toLowerCase();
        return ext == '.zip' || ext == '.7z';
      }).toList();
      zips.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
      );
      if (zips.isNotEmpty) {
        setState(() => lastZipPath = zips.first.path);
        await _appendLog(
          'Refreshed local backups - newest: ${zips.first.path}',
        );
      } else {
        setState(() => lastZipPath = null);
      }
    } catch (e, st) {
      await _appendLog('Failed to refresh local backups: $e\n$st');
    }
  }

  // Opens the local backups folder (creates it if necessary). If a latest backup
  // exists it will be selected, otherwise the folder is simply opened.
  Future<void> _openLocalBackupFolder() async {
    try {
      final folder = AppPaths.dataDir;
      if (!await folder.exists()) await folder.create(recursive: true);

      if (lastZipPath != null && File(lastZipPath!).existsSync()) {
        await Process.run('explorer', [
          '/select,',
          p.normalize(File(lastZipPath!).path),
        ]);
      } else {
        await Process.run('explorer', [p.normalize(folder.path)]);
      }
    } catch (e) {
      if (!mounted) return;
      Toasts.notice('Failed to open backup folder: $e', kind: ToastKind.error);
    }
  }

  // Backups without a flavor list predate multi-version support (retail only).
  String _describeMetaFlavors(Map<String, dynamic> meta) {
    final flavors = (meta['flavors'] as List?)?.cast<String>();
    if (flavors == null || flavors.isEmpty) return flavorLabel(retailFolder);
    return flavors.map(flavorLabel).join(', ');
  }

  /// Opens the "WaddonSync Backups" folder on Google Drive in the browser.
  Future<void> _openDriveFolder() async {
    _driveService ??= GoogleDriveService(_appendLog);
    var url = _driveService!.backupFolderUrl;
    if (url == null) {
      final ok = await _driveService!.initialize();
      if (ok) url = _driveService!.backupFolderUrl;
    }
    final opened = await launchUrl(
      Uri.parse(url ?? 'https://drive.google.com/drive/my-drive'),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      Toasts.notice('Could not open Google Drive.', kind: ToastKind.error);
    }
  }

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// When the backup was made: from the file name (`waddonsync_backup_<ISO>`),
  /// else the given fallback timestamp.
  DateTime? _backupDate(String name, String? fallback) {
    final m = RegExp(
      r'(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})',
    ).firstMatch(name);
    if (m != null) {
      return DateTime(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
        int.parse(m.group(4)!),
        int.parse(m.group(5)!),
        int.parse(m.group(6)!),
      );
    }
    return DateTime.tryParse(fallback ?? '')?.toLocal();
  }

  String _friendlyDate(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} '
        '${d.year} · ${two(d.hour)}:${two(d.minute)}';
  }

  String _ageLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final days = today.difference(day).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return '$days days ago';
    if (days < 30) {
      final w = days ~/ 7;
      return w == 1 ? '1 week ago' : '$w weeks ago';
    }
    if (days < 365) {
      final mo = days ~/ 30;
      return mo == 1 ? '1 month ago' : '$mo months ago';
    }
    final y = days ~/ 365;
    return y == 1 ? '1 year ago' : '$y years ago';
  }

  String _sizeLabel(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(2)} GB'
        : '${mb.toStringAsFixed(1)} MB';
  }

  Widget _pill(String text, Color bg, Color fg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w600),
    ),
  );

  Widget _sectionHeader(
    BuildContext ctx,
    IconData icon,
    String title,
    int count,
    Widget? action,
  ) {
    final scheme = Theme.of(ctx).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 0, 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: 8),
          Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(width: 8),
          _pill(
            '$count',
            scheme.surfaceContainerHighest,
            scheme.onSurfaceVariant,
          ),
          const Spacer(),
          ?action,
        ],
      ),
    );
  }

  /// One backup row: radio, readable date + age, versions and size, actions.
  /// Backups older than 30 days get a warning-tinted age so they stand out
  /// as safe to delete.
  Widget _backupTile({
    required BuildContext ctx,
    required bool selected,
    required VoidCallback onSelect,
    required String fileName,
    required DateTime? when,
    required int sizeBytes,
    required String? versions,
    required bool isLatest,
    required List<Widget> actions,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    final text = Theme.of(ctx).textTheme;
    final old = when != null && DateTime.now().difference(when).inDays >= 30;
    final details = [
      if (versions != null && versions.isNotEmpty) versions,
      if (sizeBytes > 0) _sizeLabel(sizeBytes),
    ].join('  ·  ');
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: selected ? scheme.secondaryContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: selected ? scheme.primary : scheme.outline,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Tooltip(
                  message: fileName,
                  waitDuration: const Duration(milliseconds: 600),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            when == null ? fileName : _friendlyDate(when),
                            style: text.titleMedium?.copyWith(
                              color: old ? scheme.onSurfaceVariant : null,
                            ),
                          ),
                          if (isLatest)
                            _pill('Latest', scheme.primary, scheme.onPrimary),
                          if (when != null)
                            _pill(
                              _ageLabel(when),
                              old
                                  ? scheme.errorContainer
                                  : scheme.surfaceContainerHighest,
                              old
                                  ? scheme.onErrorContainer
                                  : scheme.onSurfaceVariant,
                            ),
                        ],
                      ),
                      if (details.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          details,
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }

  String? _firstBackupKey(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> online,
  ) {
    if (local.isNotEmpty) return 'local:${local.first['path']}';
    if (online.isNotEmpty) return 'online:${online.first['fileId']}';
    return null;
  }

  Future<bool> _confirmDeleteBackup(BuildContext ctx, String message) async {
    final yes = await showDialog<bool>(
      context: ctx,
      builder: (c) => AlertDialog(
        title: const Text('Delete backup?'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(c).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return yes == true;
  }

  Future<void> _downloadOnlineBackup(String fid, String name) async {
    setState(() => isWorking = true);
    _setTask('Downloading backup from Google Drive...');
    try {
      final outFile = await _getLocalFile(name);
      final file = await downloadFromDrive(fid, outFile.path);
      if (file != null) {
        setState(() => lastZipPath = file.path);
      }
      if (!mounted) return;
      Toasts.notice(
        file != null ? 'Downloaded to this PC' : 'Download failed',
        kind: ToastKind.error,
      );
    } finally {
      _clearTask();
      if (mounted) setState(() => isWorking = false);
    }
  }

  // Shows a dialog listing both local and online backups (Google Drive).
  // Latest is selected by default. Allows downloading/applying a selected
  // backup and deleting individual backups via the bin icon.
  Future<void> _showManageBackups() async {
    // Show loading dialog
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Text('Loading backups...'),
          ],
        ),
      ),
    );

    // Gather local backups
    var localBackups = <Map<String, dynamic>>[];
    try {
      final folder = AppPaths.dataDir;
      if (await folder.exists()) {
        final files = folder.listSync().whereType<File>().where((f) {
          final ext = p.extension(f.path).toLowerCase();
          return ext == '.zip' || ext == '.7z';
        }).toList();
        files.sort(
          (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
        );
        for (final f in files) {
          String? backupId;
          String? versions;
          try {
            final ext = p.extension(f.path).toLowerCase();
            if (ext == '.zip') {
              final bytes = await f.readAsBytes();
              final arch = ZipDecoder().decodeBytes(bytes);
              ArchiveFile? meta;
              try {
                meta = arch.firstWhere(
                  (file) => file.name == 'waddonsync_backup_meta.json',
                );
              } catch (_) {
                meta = null;
              }
              if (meta != null) {
                final metaJson =
                    jsonDecode(utf8.decode(meta.content))
                        as Map<String, dynamic>;
                backupId = metaJson['backupId'] as String?;
                versions = _describeMetaFlavors(metaJson);
              }
            } else if (ext == '.7z') {
              // 7z: try to extract meta file using 7z command line
              final tempDir = await Directory.systemTemp.createTemp(
                'waddonsync-meta-extract-',
              );
              final cs = CompressionService(_appendLog);
              final exe = await cs.find7zipExecutable();
              if (exe != null) {
                await Process.run(exe, [
                  'e',
                  f.path,
                  'waddonsync_backup_meta.json',
                  '-o${tempDir.path}',
                  '-y',
                ]);
                final metaFile = File(
                  '${tempDir.path}/waddonsync_backup_meta.json',
                );
                if (await metaFile.exists()) {
                  final metaJson =
                      jsonDecode(await metaFile.readAsString())
                          as Map<String, dynamic>;
                  backupId = metaJson['backupId'] as String?;
                  versions = _describeMetaFlavors(metaJson);
                }
                await tempDir.delete(recursive: true);
              }
            }
          } catch (_) {}
          localBackups.add({
            'type': 'local',
            'path': f.path,
            'name': p.basename(f.path),
            'size': f.lengthSync(),
            'modified': f.statSync().modified.toIso8601String(),
            'backupId': backupId,
            'versions': versions,
          });
        }
      }
    } catch (e) {
      await _appendLog('Failed to list local backups: $e');
    }

    // Gather online backups
    var onlineBackups = <Map<String, dynamic>>[];
    _driveService ??= GoogleDriveService(_appendLog);
    final initialized = await _driveService!.initialize();
    if (initialized) {
      try {
        onlineBackups = await _driveService!.listBackups();
        for (final b in onlineBackups) {
          b['type'] = 'online';
        }
      } catch (e) {
        await _appendLog('Failed to list online backups: $e');
      }
    }

    // Close loading dialog
    if (!mounted) return;
    Navigator.of(context).pop();

    // Combined list
    final allBackups = [...localBackups, ...onlineBackups];

    if (allBackups.isEmpty) {
      Toasts.notice('No backups found');
      return;
    }

    String? selectedId;
    if (allBackups.isNotEmpty) {
      final first = allBackups.first;
      selectedId = first['type'] == 'local'
          ? 'local:${first['path']}'
          : 'online:${first['fileId']}';
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setState2) => AlertDialog(
          title: const Text('Manage Backups'),
          content: SizedBox(
            width: 760,
            height: MediaQuery.of(ctx2).size.height * 0.65,
            child: ListView(
              children: [
                _sectionHeader(
                  ctx2,
                  Icons.computer,
                  'On this PC',
                  localBackups.length,
                  TextButton.icon(
                    icon: const Icon(Icons.folder_open, size: 18),
                    label: const Text('Open folder'),
                    onPressed: _openLocalBackupFolder,
                  ),
                ),
                if (localBackups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('No backups on this PC yet.'),
                  ),
                for (var i = 0; i < localBackups.length; i++)
                  Builder(
                    builder: (_) {
                      final b = localBackups[i];
                      final path = b['path'] as String;
                      final name = b['name'] as String;
                      final id = 'local:$path';
                      return _backupTile(
                        ctx: ctx2,
                        selected: selectedId == id,
                        onSelect: () => setState2(() => selectedId = id),
                        fileName: name,
                        when: _backupDate(name, b['modified'] as String?),
                        sizeBytes: b['size'] as int,
                        versions: b['versions'] as String?,
                        isLatest: i == 0,
                        actions: [
                          IconButton(
                            icon: const Icon(Icons.cloud_upload_outlined),
                            tooltip: 'Upload to Google Drive',
                            onPressed: () async {
                              Navigator.of(ctx2).pop();
                              final file = File(path);
                              if (!await file.exists()) {
                                if (!mounted) return;
                                Toasts.notice(
                                  'File not found',
                                  kind: ToastKind.error,
                                );
                                return;
                              }
                              if (!mounted) return;
                              await uploadFileAndRegister(
                                file,
                                versionsLabel: b['versions'] as String?,
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Delete from this PC',
                            onPressed: () async {
                              final confirm = await _confirmDeleteBackup(
                                ctx2,
                                'Delete this backup from your PC? This cannot be undone.',
                              );
                              if (!confirm) return;
                              try {
                                await File(path).delete();
                                setState2(() {
                                  localBackups.remove(b);
                                  if (selectedId == id) {
                                    selectedId = _firstBackupKey(
                                      localBackups,
                                      onlineBackups,
                                    );
                                  }
                                });
                                if (!mounted) return;
                                Toasts.notice('Backup deleted');
                              } catch (e) {
                                if (!mounted) return;
                                Toasts.notice(
                                  'Failed to delete: $e',
                                  kind: ToastKind.error,
                                );
                              }
                            },
                          ),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 20),
                _sectionHeader(
                  ctx2,
                  Icons.cloud_outlined,
                  'Google Drive',
                  onlineBackups.length,
                  TextButton.icon(
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Open in Drive'),
                    onPressed: _openDriveFolder,
                  ),
                ),
                if (onlineBackups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('No backups on Google Drive yet.'),
                  ),
                for (var i = 0; i < onlineBackups.length; i++)
                  Builder(
                    builder: (_) {
                      final b = onlineBackups[i];
                      final fid = b['fileId'] as String?;
                      final name = b['name'] as String? ?? '';
                      final id = 'online:$fid';
                      return _backupTile(
                        ctx: ctx2,
                        selected: selectedId == id,
                        onSelect: () => setState2(() => selectedId = id),
                        fileName: name,
                        when: _backupDate(
                          name,
                          (b['modifiedTime'] ?? b['createdTime']) as String?,
                        ),
                        sizeBytes:
                            int.tryParse(b['size']?.toString() ?? '0') ?? 0,
                        versions: b['versions'] as String?,
                        isLatest: i == 0,
                        actions: [
                          IconButton(
                            icon: const Icon(Icons.cloud_download_outlined),
                            tooltip: 'Download to this PC',
                            onPressed: fid == null
                                ? null
                                : () async {
                                    Navigator.of(ctx2).pop();
                                    await _downloadOnlineBackup(fid, name);
                                  },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Delete from Google Drive',
                            onPressed: fid == null
                                ? null
                                : () async {
                                    final confirm = await _confirmDeleteBackup(
                                      ctx2,
                                      'Delete this backup from Google Drive? This cannot be undone.',
                                    );
                                    if (!confirm) return;
                                    final ok = await _driveService!
                                        .deleteBackup(fid);
                                    if (ok) {
                                      setState2(() {
                                        onlineBackups.remove(b);
                                        if (selectedId == id) {
                                          selectedId = _firstBackupKey(
                                            localBackups,
                                            onlineBackups,
                                          );
                                        }
                                      });
                                    }
                                    if (!mounted) return;
                                    Toasts.notice(
                                      ok
                                          ? 'Backup deleted'
                                          : 'Failed to delete backup',
                                      kind: ToastKind.error,
                                    );
                                  },
                          ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx2).pop(),
              child: const Text('Close'),
            ),
            TextButton(
              onPressed: selectedId == null
                  ? null
                  : () async {
                      // Determine if selected is local or online
                      if (selectedId!.startsWith('local:')) {
                        final path = selectedId!.substring('local:'.length);
                        final file = File(path);
                        if (!await file.exists()) {
                          if (!mounted) return;
                          Toasts.notice('Selected backup no longer exists');
                          return;
                        }

                        setState(() => lastZipPath = file.path);

                        // Ask to apply
                        if (!mounted) return;
                        final apply = await _showApplyOptionsDialog(
                          title: 'Apply local backup',
                          message:
                              'Apply "${p.basename(path)}" to your World of Warcraft folders?',
                        );

                        if (!ctx2.mounted) return;
                        Navigator.of(ctx2).pop();

                        if (apply == true) {
                          // Show applying progress
                          if (!mounted) return;
                          showDialog(
                            context: context,
                            barrierDismissible: false,
                            builder: (ctx) => const AlertDialog(
                              content: Row(
                                children: [
                                  CircularProgressIndicator(),
                                  SizedBox(width: 20),
                                  Text('Applying backup...'),
                                ],
                              ),
                            ),
                          );

                          final err = await _applyBackupFile(
                            file,
                            applySavedVarsFilter: applySavedVars,
                            applyConfigFilter: applyConfig,
                            applyBindingsFilter: applyBindings,
                            applyInterfaceFilter: applyInterface,
                            applyInterfaceAddonsOnlyFilter:
                                applyInterfaceAddonsOnly,
                            cleanMode: cleanApply,
                            flavorFolders:
                                _applyFlavorFolders ?? selectedFlavorFolders,
                          );

                          // Close loading
                          if (!mounted) return;
                          Navigator.of(context).pop();

                          if (err == null) {
                            if (!mounted) return;
                            Toasts.notice('Apply completed');
                          } else {
                            if (!mounted) return;
                            Toasts.notice(
                              'Apply failed: $err',
                              kind: ToastKind.error,
                            );
                          }
                        }
                      } else if (selectedId!.startsWith('online:')) {
                        // Show loading
                        showDialog(
                          context: context,
                          barrierDismissible: false,
                          builder: (ctx) => const AlertDialog(
                            content: Row(
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(width: 20),
                                Text('Downloading backup...'),
                              ],
                            ),
                          ),
                        );

                        final fileId = selectedId!.substring('online:'.length);
                        final bIndex = onlineBackups.indexWhere(
                          (e) => e['fileId'] == fileId,
                        );
                        if (bIndex < 0) {
                          Navigator.of(context).pop(); // Close loading
                          return;
                        }
                        final b = onlineBackups[bIndex];
                        final name = b['name'] as String? ?? 'backup.zip';
                        final outFile = await _getLocalFile(name);
                        final file = await downloadFromDrive(
                          fileId,
                          outFile.path,
                        );

                        // Close loading dialog
                        if (!mounted) return;
                        Navigator.of(context).pop();
                        if (file == null) {
                          if (!mounted) return;
                          Toasts.notice(
                            'Failed to download selected backup',
                            kind: ToastKind.error,
                          );
                          return;
                        }

                        setState(() => lastZipPath = file.path);

                        // Ask to apply like existing flow
                        if (!mounted) return;
                        final apply = await _showApplyOptionsDialog(
                          title: 'Backup downloaded',
                          message:
                              'Downloaded "$name" to your local backups.\n\nDo you want to apply this backup to your World of Warcraft folders now?',
                        );

                        if (!ctx2.mounted) return;
                        Navigator.of(ctx2).pop();

                        if (apply == true) {
                          // Show applying progress
                          if (!mounted) return;
                          showDialog(
                            context: context,
                            barrierDismissible: false,
                            builder: (ctx) => const AlertDialog(
                              content: Row(
                                children: [
                                  CircularProgressIndicator(),
                                  SizedBox(width: 20),
                                  Text('Applying backup...'),
                                ],
                              ),
                            ),
                          );

                          final err = await _applyBackupFile(
                            file,
                            applySavedVarsFilter: applySavedVars,
                            applyConfigFilter: applyConfig,
                            applyBindingsFilter: applyBindings,
                            applyInterfaceFilter: applyInterface,
                            applyInterfaceAddonsOnlyFilter:
                                applyInterfaceAddonsOnly,
                            cleanMode: cleanApply,
                            flavorFolders:
                                _applyFlavorFolders ?? selectedFlavorFolders,
                          );

                          // Close loading
                          if (!mounted) return;
                          Navigator.of(context).pop();

                          if (err == null) {
                            if (!mounted) return;
                            Toasts.notice('Apply completed');
                          } else {
                            if (!mounted) return;
                            Toasts.notice(
                              'Apply failed: $err',
                              kind: ToastKind.error,
                            );
                          }
                        } else {
                          if (!mounted) return;
                          Toasts.notice('Downloaded to: ${file.path}');
                        }
                      }
                    },
              child: const Text('Apply Selected'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyLatestLocal() async {
    if (isWorking) return;
    setState(() => isWorking = true);
    _setTask('Finding your latest backup...');
    final candidates = <Map<String, dynamic>>[];
    try {
      final folder = AppPaths.dataDir;
      if (await folder.exists()) {
        for (final f in folder.listSync().whereType<File>()) {
          final ext = p.extension(f.path).toLowerCase();
          if (ext != '.zip' && ext != '.7z') continue;
          candidates.add({
            'type': 'local',
            'path': f.path,
            'name': p.basename(f.path),
            'modified': f.statSync().modified,
          });
        }
      }
      _driveService ??= GoogleDriveService(_appendLog);
      if (await _driveService!.initialize()) {
        for (final b in await _driveService!.listBackups()) {
          final when = DateTime.tryParse(
            '${b['modifiedTime'] ?? b['createdTime'] ?? ''}',
          );
          if (when == null) continue;
          candidates.add({
            'type': 'online',
            'fileId': b['fileId'],
            'name': b['name'],
            'modified': when,
          });
        }
      }
    } catch (e) {
      await _appendLog('Failed to list backups: $e');
    } finally {
      _clearTask();
      if (mounted) setState(() => isWorking = false);
    }
    if (!mounted) return;
    if (candidates.isEmpty) {
      Toasts.notice(
        'No backup found on this PC or on Google Drive.',
        kind: ToastKind.warning,
      );
      return;
    }
    candidates.sort(
      (a, b) =>
          (b['modified'] as DateTime).compareTo(a['modified'] as DateTime),
    );
    final latest = candidates.first;
    final isLocal = latest['type'] == 'local';
    final name = latest['name'] as String;
    final when = _backupDate(
      name,
      (latest['modified'] as DateTime).toIso8601String(),
    );

    final go = await _showApplyOptionsDialog(
      title: 'Restore the latest backup',
      message:
          '${when != null ? _friendlyDate(when) : name}\n'
          'From ${isLocal ? 'this PC' : 'Google Drive'}',
    );
    if (go != true || !mounted) return;
    await _restoreBlocking(
      name: name,
      localPath: isLocal ? latest['path'] as String : null,
      fileId: isLocal ? null : latest['fileId'] as String,
    );
  }

  /// Download (when from Drive) and restore, behind the blocking dialog.
  Future<void> _restoreBlocking({
    required String name,
    String? localPath,
    String? fileId,
  }) async {
    final fromDrive = localPath == null;
    await runBlockingTask<void>(
      context,
      title: 'Restoring',
      steps: [
        if (fromDrive) 'Download from Google Drive',
        'Restore the files into WoW',
      ],
      body: (task) async {
        File? file;
        var step = 0;
        if (fromDrive) {
          task.step(step++, detail: name);
          final out = await _getLocalFile(name);
          file = await downloadFromDrive(fileId!, out.path);
          if (file == null || !await file.exists()) {
            throw TaskFailure(
              'The backup could not be downloaded from Google Drive. '
              'Check your connection, then press Retry.',
            );
          }
          if (mounted) setState(() => lastZipPath = file!.path);
        } else {
          file = File(localPath);
          if (!await file.exists()) {
            throw TaskFailure('The backup file is no longer on this PC.');
          }
        }
        task.step(step, detail: 'Extracting and copying files...');
        final err = await _applyBackupFile(
          file,
          applySavedVarsFilter: applySavedVars,
          applyConfigFilter: applyConfig,
          applyBindingsFilter: applyBindings,
          applyInterfaceFilter: applyInterface,
          applyInterfaceAddonsOnlyFilter: applyInterfaceAddonsOnly,
          cleanMode: cleanApply,
          flavorFolders: _applyFlavorFolders ?? selectedFlavorFolders,
        );
        if (err != null)
          throw TaskFailure('The restore did not finish.', details: err);
        final restored = detectedFlavors
            .where(
              (f) => (_applyFlavorFolders ?? selectedFlavorFolders).contains(
                f.folder,
              ),
            )
            .map((f) => f.label)
            .join(', ');
        task.succeed(
          'Backup restored.',
          lines: [
            if (restored.isNotEmpty) restored,
            'Restart WoW (or /reload) if it is running.',
          ],
        );
      },
    );
  }

  // Restore options dialog shared by every apply flow. Persists the choices
  // into the apply* fields and returns true when the user confirms.
  Future<bool> _showApplyOptionsDialog({
    required String title,
    required String message,
  }) async {
    bool tempApplySavedVars = applySavedVars;
    bool tempApplyConfig = applyConfig;
    bool tempApplyBindings = applyBindings;
    bool tempApplyInterface = applyInterface;
    bool tempApplyInterfaceAddonsOnly = applyInterfaceAddonsOnly;
    bool tempCleanApply = cleanApply;
    final tempFlavors = {...(_applyFlavorFolders ?? selectedFlavorFolders)};

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setState2) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(message),
                const SizedBox(height: 16),
                const Text(
                  'Game versions to restore:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                if (detectedFlavors.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No game versions detected in the WoW folder.'),
                  ),
                for (final flavor in detectedFlavors)
                  CheckboxListTile(
                    title: Text(flavor.label),
                    subtitle: Text(flavor.path),
                    value: tempFlavors.contains(flavor.folder),
                    onChanged: (v) => setState2(() {
                      if (v ?? false) {
                        tempFlavors.add(flavor.folder);
                      } else {
                        tempFlavors.remove(flavor.folder);
                      }
                    }),
                  ),
                const Divider(),
                const Text(
                  'Select what to apply:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                CheckboxListTile(
                  title: const Text('SavedVariables'),
                  subtitle: const Text('Addon settings and data'),
                  value: tempApplySavedVars,
                  onChanged: (v) =>
                      setState2(() => tempApplySavedVars = v ?? false),
                ),
                CheckboxListTile(
                  title: const Text('Config.wtf'),
                  subtitle: const Text('Game settings'),
                  value: tempApplyConfig,
                  onChanged: (v) =>
                      setState2(() => tempApplyConfig = v ?? false),
                ),
                CheckboxListTile(
                  title: const Text('Keybindings'),
                  subtitle: const Text(
                    'Usually overwritten by Blizzard server sync on login',
                  ),
                  value: tempApplyBindings,
                  onChanged: (v) =>
                      setState2(() => tempApplyBindings = v ?? false),
                ),
                CheckboxListTile(
                  title: const Text('Interface'),
                  subtitle: const Text('Addon files'),
                  value: tempApplyInterface,
                  onChanged: (v) =>
                      setState2(() => tempApplyInterface = v ?? false),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 24.0),
                  child: CheckboxListTile(
                    title: const Text('AddOns only'),
                    subtitle: const Text(
                      'Skip other Interface folders (e.g. Icons)',
                    ),
                    value: tempApplyInterfaceAddonsOnly,
                    onChanged: tempApplyInterface
                        ? (v) => setState2(
                            () => tempApplyInterfaceAddonsOnly = v ?? false,
                          )
                        : null,
                  ),
                ),
                const Divider(),
                CheckboxListTile(
                  title: const Text('Clean apply'),
                  subtitle: const Text('Delete existing files before applying'),
                  value: tempCleanApply,
                  onChanged: (v) =>
                      setState2(() => tempCleanApply = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: tempFlavors.isEmpty
                  ? null
                  : () {
                      setState(() {
                        applySavedVars = tempApplySavedVars;
                        applyConfig = tempApplyConfig;
                        applyBindings = tempApplyBindings;
                        applyInterface = tempApplyInterface;
                        applyInterfaceAddonsOnly = tempApplyInterfaceAddonsOnly;
                        cleanApply = tempCleanApply;
                        _applyFlavorFolders = tempFlavors;
                      });
                      Navigator.of(ctx).pop(true);
                    },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    return result == true;
  }

  // Returns null on success, otherwise an error message
  Future<String?> _applyBackupFile(
    File archiveFile, {
    bool applySavedVarsFilter = true,
    bool applyConfigFilter = false,
    bool applyBindingsFilter = true,
    bool applyInterfaceFilter = true,
    bool applyInterfaceAddonsOnlyFilter = true,
    bool cleanMode = true,
    required Set<String> flavorFolders,
  }) async {
    Directory? extractDir;
    try {
      extractDir = await Directory.systemTemp.createTemp('waddonsync_extract_');
      await _appendLog('Extracting backup to ${extractDir.path}');

      final extractedOk = await _extractArchive(archiveFile, extractDir.path);
      if (!extractedOk) {
        await _appendLog('Extraction failed');
        return 'Failed to extract archive (unsupported format or 7z not found).';
      }

      final archiveFlavors = detectArchiveFlavors(extractDir.path);
      if (archiveFlavors.isEmpty) {
        await _appendLog('Backup contains no files to restore');
        return 'Backup contains no files to restore.';
      }
      await _appendLog(
        'Backup contains: ${archiveFlavors.keys.map(flavorLabel).join(', ')}',
      );

      // Legacy backups (no version prefix) were always taken from retail, or
      // from the root itself for non-standard single-install layouts.
      final legacyTarget = detectedFlavors.any((f) => f.folder.isEmpty)
          ? ''
          : retailFolder;

      final targets = detectedFlavors.where(
        (f) => flavorFolders.contains(f.folder),
      );
      var appliedAny = false;
      for (final target in targets) {
        final source =
            archiveFlavors[target.folder] ??
            (target.folder == legacyTarget ? archiveFlavors[''] : null);
        if (source == null) {
          await _appendLog('Backup has no data for ${target.label}, skipping');
          continue;
        }
        await _appendLog('Restoring ${target.label} -> ${target.path}');
        final err = await _applyFlavor(
          source,
          target,
          applySavedVarsFilter: applySavedVarsFilter,
          applyConfigFilter: applyConfigFilter,
          applyBindingsFilter: applyBindingsFilter,
          applyInterfaceFilter: applyInterfaceFilter,
          applyInterfaceAddonsOnlyFilter: applyInterfaceAddonsOnlyFilter,
          cleanMode: cleanMode,
        );
        if (err != null) return '${target.label}: $err';
        appliedAny = true;
      }

      if (!appliedAny) {
        final available = archiveFlavors.keys
            .map((k) => flavorLabel(k.isEmpty ? retailFolder : k))
            .join(', ');
        return 'Backup has no data for the selected game versions '
            '(backup contains: $available).';
      }

      await _appendLog('Apply completed');
      return null;
    } catch (e, st) {
      await _appendLog('Apply backup failed: $e\n$st');
      return 'Unexpected error: $e';
    } finally {
      try {
        if (extractDir != null && await extractDir.exists()) {
          await extractDir.delete(recursive: true);
        }
      } catch (_) {
        // best effort
      }
    }
  }

  // Applies one extracted flavor folder (containing WTF/ and/or Interface/)
  // onto an installed flavor. Returns null on success, otherwise an error.
  Future<String?> _applyFlavor(
    Directory source,
    WowFlavor target, {
    required bool applySavedVarsFilter,
    required bool applyConfigFilter,
    required bool applyBindingsFilter,
    required bool applyInterfaceFilter,
    required bool applyInterfaceAddonsOnlyFilter,
    required bool cleanMode,
  }) async {
    final wtfSource = Directory(p.join(source.path, 'WTF'));
    final ifaceSource = Directory(p.join(source.path, 'Interface'));
    final wtfDestPath = target.wtfPath;
    final ifaceDestPath = target.interfacePath;

    final bool wtfHasFiles =
        wtfSource.existsSync() &&
        wtfSource
            .listSync(recursive: true, followLinks: false)
            .any((e) => e is File);
    final bool ifaceHasFiles =
        ifaceSource.existsSync() &&
        ifaceSource
            .listSync(recursive: true, followLinks: false)
            .any((e) => e is File);

    // Clean mode: delete selected categories before applying
    if (cleanMode) {
      await _appendLog('Clean mode enabled - removing old files...');

      // Only clear what this restore will replace: SavedVariables folders
      // (when the backup has them and the filter is on). Config.wtf and
      // binding files are simply overwritten below, and anything else in WTF
      // (other accounts' files, Config.wtf when not restored) is left alone.
      if (wtfHasFiles && applySavedVarsFilter) {
        final backupHasSavedVars = wtfSource
            .listSync(recursive: true, followLinks: false)
            .any(
              (e) =>
                  e is File &&
                  p
                      .split(p.relative(e.path, from: wtfSource.path))
                      .any((s) => s.toLowerCase() == 'savedvariables'),
            );
        final wtfDest = Directory(wtfDestPath);
        if (backupHasSavedVars && wtfDest.existsSync()) {
          await _appendLog('Cleaning SavedVariables folders...');
          try {
            final svDirs = wtfDest
                .listSync(recursive: true, followLinks: false)
                .whereType<Directory>()
                .where(
                  (d) => p.basename(d.path).toLowerCase() == 'savedvariables',
                )
                .toList();
            for (final d in svDirs) {
              if (d.existsSync()) await d.delete(recursive: true);
            }
            await _appendLog(
              'Cleaned ${svDirs.length} SavedVariables folder(s)',
            );
          } catch (e, st) {
            await _appendLog('Failed cleaning SavedVariables: $e\n$st');
            return 'Failed to clean SavedVariables: $e';
          }
        }
      }

      if (ifaceHasFiles && applyInterfaceFilter) {
        final cleanDest = applyInterfaceAddonsOnlyFilter
            ? Directory(p.join(ifaceDestPath, 'AddOns'))
            : Directory(ifaceDestPath);
        final label = applyInterfaceAddonsOnlyFilter
            ? 'Interface/AddOns'
            : 'Interface';
        if (cleanDest.existsSync()) {
          await _appendLog('Cleaning $label directory...');
          try {
            await cleanDest.delete(recursive: true);
            await cleanDest.create(recursive: true);
            await _appendLog('$label directory cleaned');
          } catch (e, st) {
            await _appendLog('Failed cleaning $label: $e\n$st');
            return 'Failed to clean $label directory: $e';
          }
        }
      }
    }

    if (wtfHasFiles) {
      await _appendLog('Applying WTF...');
      try {
        final filesToApply = <File>[];

        for (final entity in wtfSource.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;

          final rel = p.relative(entity.path, from: wtfSource.path);
          final parts = p.split(rel).map((s) => s.toLowerCase()).toList();
          final baseName = p.basename(entity.path).toLowerCase();

          bool shouldInclude;
          if (baseName == 'config.wtf') {
            shouldInclude = applyConfigFilter;
          } else if (baseName.contains('binding') ||
              baseName == 'bindings-cache.wtf') {
            shouldInclude = applyBindingsFilter;
          } else if (parts.contains('savedvariables')) {
            shouldInclude = applySavedVarsFilter;
          } else {
            // Other WTF files (include if any WTF filter is on)
            shouldInclude =
                applySavedVarsFilter ||
                applyConfigFilter ||
                applyBindingsFilter;
          }

          if (shouldInclude) filesToApply.add(entity);
        }

        if (filesToApply.isEmpty) {
          await _appendLog('No WTF files selected to apply');
        } else {
          for (final file in filesToApply) {
            final rel = p.relative(file.path, from: wtfSource.path);
            final dest = File(p.join(wtfDestPath, rel));
            await dest.parent.create(recursive: true);
            await file.copy(dest.path);
          }
          await _appendLog('Applied ${filesToApply.length} WTF file(s)');
        }
      } catch (e, st) {
        await _appendLog('Failed copying WTF: $e\n$st');
        return 'Failed to copy WTF files: $e';
      }
    }

    if (ifaceHasFiles && applyInterfaceFilter) {
      if (applyInterfaceAddonsOnlyFilter) {
        await _appendLog('Applying Interface/AddOns only...');
        final addonsSource = Directory(p.join(ifaceSource.path, 'AddOns'));
        if (addonsSource.existsSync()) {
          try {
            await _copyDirectoryContents(
              addonsSource,
              Directory(p.join(ifaceDestPath, 'AddOns')),
            );
          } catch (e, st) {
            await _appendLog('Failed copying Interface/AddOns: $e\n$st');
            return 'Failed to copy Interface/AddOns files: $e';
          }
        } else {
          await _appendLog('No AddOns folder found in backup Interface');
        }
      } else {
        await _appendLog('Applying Interface...');
        try {
          await _copyDirectoryContents(ifaceSource, Directory(ifaceDestPath));
        } catch (e, st) {
          await _appendLog('Failed copying Interface: $e\n$st');
          return 'Failed to copy Interface files: $e';
        }
      }
    } else if (ifaceHasFiles && !applyInterfaceFilter) {
      await _appendLog('Skipping Interface (filter disabled)');
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = Palette.of(context);
    final canBackUp = hasWowFolder && selectedFlavors.isNotEmpty && !isWorking;
    final updateDot = _updater.available != null;

    Widget check(
      String label,
      bool value,
      ValueChanged<bool> onChanged, {
      String? info,
      bool enabled = true,
      double indent = 0,
    }) {
      return Padding(
        padding: EdgeInsets.only(left: indent),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: enabled ? () => onChanged(!value) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Checkbox(
                  value: value,
                  onChanged: enabled ? (v) => onChanged(v ?? false) : null,
                ),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(color: enabled ? c.text : c.textDisabled),
                  ),
                ),
                if (info != null) ...[const SizedBox(width: 6), InfoTip(info)],
              ],
            ),
          ),
        ),
      );
    }

    void setOption(VoidCallback f) {
      setState(f);
      _saveSettings();
    }

    final folderButtons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: isWorking ? null : () => _attemptAutoDetect(force: true),
          icon: const Icon(Icons.travel_explore, size: 18),
          label: const Text('Find on all drives'),
        ),
        OutlinedButton.icon(
          onPressed: isWorking ? null : pickWowRootFolder,
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: const Text('Add a WoW folder'),
        ),
      ],
    );

    Widget versions({bool expand = false, Widget? trailing}) => Section(
      title: 'Game versions',
      icon: Icons.shield_outlined,
      expand: expand,
      trailing: trailing,
      info:
          'WaddonSync looks for World of Warcraft on every drive. Versions can '
          'sit on different drives (Retail on D:, Classic on C:). If one is '
          'missing, add its "World of Warcraft" folder.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!hasWowFolder || detectedFlavors.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                hasWowFolder
                    ? 'No game version found in these folders. Add the '
                          '"World of Warcraft" folder that holds _retail_, _classic_...'
                    : 'No World of Warcraft folder yet. Press "Find on all drives" '
                          'or add it by hand.',
                style: TextStyle(color: c.textSecondary),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final flavor in detectedFlavors)
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setOption(() {
                      final next = {...selectedFlavorFolders};
                      if (!next.remove(flavor.folder)) next.add(flavor.folder);
                      _selectedFlavorFolders = next;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Checkbox(
                            value: selectedFlavorFolders.contains(
                              flavor.folder,
                            ),
                            onChanged: (v) => setOption(() {
                              final next = {...selectedFlavorFolders};
                              if (v ?? false) {
                                next.add(flavor.folder);
                              } else {
                                next.remove(flavor.folder);
                              }
                              _selectedFlavorFolders = next;
                            }),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  flavor.label,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: c.text,
                                  ),
                                ),
                                Text(
                                  flavor.path,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (flavor.duplicates.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: InfoTip(
                                'Also found in ${flavor.duplicates.join(', ')}. '
                                'WaddonSync uses the copy above (the one you play: '
                                'it has a WTF folder).',
                              ),
                            ),
                          IconButton(
                            tooltip: 'Open the ${flavor.label} folder',
                            icon: const Icon(Icons.folder_open, size: 20),
                            onPressed: () => Process.run('explorer', [
                              p.normalize(flavor.path),
                            ]),
                          ),
                        ],
                      ),
                    ),
                  ),
                const Divider(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'WoW folders:',
                      style: TextStyle(fontSize: 12, color: c.textSecondary),
                    ),
                    for (final root in wowRoots)
                      InputChip(
                        label: Text(root, style: const TextStyle(fontSize: 12)),
                        backgroundColor: c.control,
                        side: BorderSide(color: c.controlBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                        onPressed: () =>
                            Process.run('explorer', [p.normalize(root)]),
                        deleteIcon: const Icon(Icons.close, size: 14),
                        deleteButtonTooltipMessage: 'Remove this folder',
                        onDeleted: isWorking
                            ? null
                            : () => setOption(() => _removeWowRoot(root)),
                      ),
                  ],
                ),
              ],
            ),
          const SizedBox(height: 12),
          folderButtons,
        ],
      ),
    );

    Widget options({bool expand = false}) => Section(
      title: 'What to back up',
      expand: expand,
      icon: Icons.backpack_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          check(
            'SavedVariables (addon settings)',
            includeSavedVars,
            (v) => setOption(() => includeSavedVars = v),
            info:
                'Recommended: every addon\'s settings and data, per account and character.',
          ),
          check(
            'Config.wtf (game settings)',
            includeConfig,
            (v) => setOption(() => includeConfig = v),
            info: 'Graphics, sound and interface options of the game itself.',
          ),
          check(
            'Keybindings',
            includeBindings,
            (v) => setOption(() => includeBindings = v),
            info:
                'bindings-cache.wtf. Blizzard already syncs bindings to its '
                'servers unless synchronizeBindings is off.',
          ),
          check(
            'Interface (addons themselves)',
            includeInterface,
            (v) => setOption(() => includeInterface = v),
          ),
          check(
            'AddOns folder only',
            interfaceAddonsOnly,
            (v) => setOption(() => interfaceAddonsOnly = v),
            info: 'Skip other Interface folders (for example Icons).',
            enabled: includeInterface,
            indent: 28,
          ),
          check(
            'Leave out Cache and WDB folders',
            excludeCaches,
            (v) => setOption(() => excludeCaches = v),
            info: 'The game rebuilds them by itself.',
          ),
        ],
      ),
    );

    // Compact, so the header row it sits in keeps the same height as the
    // other section headers.
    const tight = BoxConstraints.tightFor(width: 34, height: 28);
    final toolbar = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          constraints: tight,
          padding: EdgeInsets.zero,
          tooltip: 'Open my Google Drive saves',
          icon: const Icon(Icons.cloud_outlined),
          onPressed: _openDriveFolder,
        ),
        IconButton(
          constraints: tight,
          padding: EdgeInsets.zero,
          tooltip: updateDot ? 'Settings · update available' : 'Settings',
          icon: Badge(
            isLabelVisible: updateDot,
            backgroundColor: c.accent,
            smallSize: 8,
            child: const Icon(Icons.settings_outlined),
          ),
          onPressed: _showSettings,
        ),
      ],
    );

    final actionButtons = [
      FilledButton.icon(
        onPressed: canBackUp ? handleUploadAndRegister : null,
        icon: const Icon(Icons.cloud_upload_outlined, size: 18),
        label: const Text('Back up to Google Drive'),
      ),
      OutlinedButton.icon(
        onPressed: canBackUp ? handleCreateZip : null,
        icon: const Icon(Icons.save_outlined, size: 18),
        label: const Text('Back up on this PC'),
      ),
      OutlinedButton.icon(
        onPressed: !isWorking && hasWowFolder ? _applyLatestLocal : null,
        icon: const Icon(Icons.settings_backup_restore, size: 18),
        label: const Text('Restore the latest backup'),
      ),
      OutlinedButton.icon(
        onPressed: !isWorking ? _showManageBackups : null,
        icon: const Icon(Icons.inventory_2_outlined, size: 18),
        label: const Text('Manage backups'),
      ),
    ];

    final taskStatus = _taskLabel.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 14),
              Text(_taskLabel, style: TextStyle(color: c.textSecondary)),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: LinearProgressIndicator(
                  value: _taskProgress,
                  minHeight: 8,
                ),
              ),
            ],
          );

    // Stretched (tall window): full-width buttons on top, the penguin
    // standing at the bottom of the card. Otherwise a compact stack.
    Widget actions({bool expand = false, Widget? trailing}) => Section(
      title: 'Back up and restore',
      icon: Icons.sync,
      expand: expand,
      trailing: trailing,
      child: expand
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final b in actionButtons) ...[
                  b,
                  const SizedBox(height: 8),
                ],
                ?taskStatus,
                const SizedBox(height: 12),
                // The penguin grows into whatever room the card has left.
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, room) => Align(
                      alignment: Alignment.bottomCenter,
                      child: Mascot(
                        line: _mascotLine,
                        busy: isWorking || _updater.installing,
                        onTap: _mascotTap,
                        // Leave the bubble at least half the card's width.
                        size: [
                          room.maxHeight - 8,
                          room.maxWidth * 0.4,
                          200.0,
                        ].reduce((a, b) => a < b ? a : b).clamp(84.0, 200.0),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Mascot(
                  line: _mascotLine,
                  busy: isWorking || _updater.installing,
                  onTap: _mascotTap,
                ),
                const SizedBox(height: 14),
                Wrap(spacing: 8, runSpacing: 8, children: actionButtons),
                ?taskStatus,
              ],
            ),
    );

    const gap = 16.0;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          final pad = EdgeInsets.fromLTRB(
            gap,
            box.maxWidth < 700 ? 8 : gap,
            gap,
            gap,
          );
          // Short and wide: three columns that fill the window's height.
          if (box.maxWidth >= 1100 &&
              box.maxHeight < 700 &&
              box.maxHeight >= 480) {
            return Padding(
              padding: pad,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 5, child: versions(expand: true)),
                  const SizedBox(width: gap),
                  Expanded(flex: 4, child: options(expand: true)),
                  const SizedBox(width: gap),
                  Expanded(
                    flex: 4,
                    child: actions(expand: true, trailing: toolbar),
                  ),
                ],
              ),
            );
          }
          // Versions on top, options and actions below. Tall enough: the
          // bottom cards reach the window's bottom edge. Too short: natural
          // sizes and the page scrolls.
          if (box.maxWidth >= 720) {
            final fill = box.maxHeight >= 730;
            final bottom = Row(
              crossAxisAlignment: fill
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.start,
              children: [
                Expanded(child: options(expand: fill)),
                const SizedBox(width: gap),
                Expanded(child: actions(expand: fill)),
              ],
            );
            final top = versions(trailing: toolbar);
            if (fill) {
              return Padding(
                padding: pad,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    top,
                    const SizedBox(height: gap),
                    Expanded(child: bottom),
                  ],
                ),
              );
            }
            return SingleChildScrollView(
              padding: pad,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  top,
                  const SizedBox(height: gap),
                  bottom,
                ],
              ),
            );
          }
          // Narrow: one column.
          return SingleChildScrollView(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                versions(trailing: toolbar),
                const SizedBox(height: gap),
                actions(),
                const SizedBox(height: gap),
                options(),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A Google Drive save slot: [fileId] null means "new save".
class _SaveSlot {
  final String? fileId;
  const _SaveSlot(this.fileId);
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
