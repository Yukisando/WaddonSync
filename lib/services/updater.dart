import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'app_paths.dart';

/// A version like 1.2.0 (build numbers and "v" ignored).
class AppVersion implements Comparable<AppVersion> {
  final int major, minor, patch;
  const AppVersion(this.major, this.minor, this.patch);

  static AppVersion? parse(String? s) {
    if (s == null) return null;
    final m = RegExp(r'v?(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(s.trim());
    if (m == null) return null;
    return AppVersion(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.tryParse(m.group(3) ?? '0') ?? 0,
    );
  }

  @override
  int compareTo(AppVersion other) => major != other.major
      ? major.compareTo(other.major)
      : minor != other.minor
      ? minor.compareTo(other.minor)
      : patch.compareTo(other.patch);

  bool operator >(AppVersion o) => compareTo(o) > 0;
  bool operator <(AppVersion o) => compareTo(o) < 0;
  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;
  @override
  int get hashCode => Object.hash(major, minor, patch);
  @override
  String toString() => '$major.$minor.$patch';
}

class Release {
  final AppVersion version;
  final String tag, url;
  final String? sha256;
  final int size;
  const Release(this.version, this.tag, this.url, this.sha256, this.size);
}

/// Updates from the latest GitHub release, like the windows-app skeleton:
/// checked at start, every day and when Settings opens. The release carries
/// WaddonSync-Setup.exe (per-user Inno Setup installer); its SHA-256 is
/// checked against the digest GitHub publishes, then it runs silently over
/// this install and starts the new version.
class Updater extends ChangeNotifier {
  static const repo = 'Yukisando/WaddonSync';
  static const assetName = 'WaddonSync-Setup.exe';

  static AppVersion current = const AppVersion(0, 0, 0);

  static Future<void> init() async {
    final info = await PackageInfo.fromPlatform();
    current = AppVersion.parse(info.version) ?? current;
  }

  static String releaseUrl(AppVersion v) =>
      'https://github.com/$repo/releases/tag/v$v';

  final Function(String) log;
  Updater(this.log);

  Release? available;
  bool checking = false, installing = false, upToDate = false;
  int percent = 0;
  String? error;
  AppVersion? _announced;
  Timer? _timer;

  /// Called when a new release is found for the first time this run.
  void Function(Release r)? onNewRelease;

  void start() {
    Future<void>.delayed(const Duration(seconds: 5), () async {
      await cleanUp();
      await check(quiet: true);
    });
    _timer = Timer.periodic(
      const Duration(hours: 24),
      (_) => check(quiet: true),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static final http.Client _http = http.Client();
  static Map<String, String> get _headers => {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'WaddonSync/$current',
  };

  /// The latest release, or null if it has no installer. Throws on network errors.
  static Future<Release?> latest() async {
    final res = await _http
        .get(
          Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('GitHub answered ${res.statusCode}');
    }
    final root = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = root['tag_name'] as String?;
    final v = AppVersion.parse(tag);
    if (v == null) return null;
    for (final a in (root['assets'] as List? ?? const [])) {
      if (a is! Map) continue;
      if ('${a['name']}'.toLowerCase() != assetName.toLowerCase()) continue;
      final digest = a['digest'] as String?;
      final sha = digest != null && digest.toLowerCase().startsWith('sha256:')
          ? digest.substring(7).toLowerCase()
          : null;
      return Release(
        v,
        tag!,
        a['browser_download_url'] as String,
        sha,
        (a['size'] as num?)?.toInt() ?? 0,
      );
    }
    return null;
  }

  Future<void> check({bool quiet = false}) async {
    if (checking || installing) return;
    checking = true;
    error = null;
    notifyListeners();
    try {
      final r = await latest();
      available = r != null && r.version > current ? r : null;
      upToDate = available == null;
      if (available case final a? when _announced != a.version) {
        _announced = a.version;
        await log('Update available: ${a.version}');
        onNewRelease?.call(a);
      }
    } catch (e) {
      await log('Update check failed: $e');
      if (!quiet) error = 'Could not reach GitHub. Check your connection.';
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  /// Downloads, checks and runs the installer, then quits (the installer
  /// starts the new version). Returns an error message, or never returns.
  Future<String?> install() async {
    final r = available;
    if (r == null || installing) return null;
    if (!kReleaseMode) {
      return 'This is a development build: install releases from GitHub.';
    }
    installing = true;
    percent = 0;
    error = null;
    notifyListeners();
    final dir = AppPaths.tempDir;
    final file = File(p.join(dir.path, assetName));
    try {
      await dir.create(recursive: true);
      if (await file.exists()) await file.delete();
      final req = http.Request('GET', Uri.parse(r.url))
        ..headers.addAll(_headers);
      final res = await _http.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw HttpException('Download answered ${res.statusCode}');
      }
      final total = res.contentLength ?? r.size;
      final sink = file.openWrite();
      var done = 0;
      final hashSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(hashSink);
      await for (final chunk in res.stream) {
        sink.add(chunk);
        hasher.add(chunk);
        done += chunk.length;
        if (total > 0) {
          final pc = (done * 100 ~/ total).clamp(0, 100);
          if (pc != percent) {
            percent = pc;
            notifyListeners();
          }
        }
      }
      await sink.close();
      hasher.close();
      if (r.sha256 != null && hashSink.value.toString() != r.sha256) {
        await file.delete();
        return _fail(
          'The download was damaged (checksum mismatch). Try again.',
        );
      }
      await log('Installing update ${r.version} from ${file.path}');
      // Silent per-user install over this one; the installer reopens the app.
      await Process.start(file.path, const [
        '/VERYSILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/CLOSEAPPLICATIONS',
      ], mode: ProcessStartMode.detached);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      exit(0);
    } catch (e) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      await log('Update failed: $e');
      return _fail('Update failed: $e');
    }
  }

  String _fail(String msg) {
    installing = false;
    error = msg;
    notifyListeners();
    return msg;
  }

  /// Leftover installer from the last update.
  static Future<void> cleanUp() async {
    try {
      final f = File(p.join(AppPaths.tempDir.path, assetName));
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<void> openUrl(String url) async {
    try {
      await launchUrl(Uri.parse(url));
    } catch (_) {}
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
