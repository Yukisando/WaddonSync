import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:waddonsync/services/compression_service.dart';
import 'package:waddonsync/services/secure_store.dart';
import 'package:waddonsync/services/updater.dart';
import 'package:waddonsync/services/wow_installation.dart';

void _touch(String path, [String content = 'x']) {
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('waddonsync_md_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('versions from two WoW folders (Forever on C:, Retail on D:)', () {
    final c = p.join(tmp.path, 'C', 'World of Warcraft');
    final d = p.join(tmp.path, 'D', 'World of Warcraft');
    _touch(p.join(c, '_forever_', 'WTF', 'Config.wtf'));
    _touch(p.join(d, '_retail_', 'WTF', 'Config.wtf'));
    final flavors = detectWowFlavorsInRoots([c, d]);
    expect(flavors.map((f) => f.folder), ['_retail_', '_forever_']);
    expect(flavors.first.path, p.join(d, '_retail_'));
    expect(flavors.last.path, p.join(c, '_forever_'));
    expect(flavors.first.root, d);
  });

  test('a version in two folders is kept once, the played copy wins', () {
    final c = p.join(tmp.path, 'C', 'World of Warcraft');
    final d = p.join(tmp.path, 'D', 'World of Warcraft');
    _touch(p.join(c, '_retail_', 'Wow.exe')); // installed, never played
    _touch(p.join(d, '_retail_', 'WTF', 'Config.wtf'));
    final flavors = detectWowFlavorsInRoots([c, d]);
    expect(flavors.single.path, p.join(d, '_retail_'));
    expect(flavors.single.duplicates, [p.join(c, '_retail_')]);
  });

  test('samePath ignores case and trailing separators', () {
    expect(samePath(r'C:\Games\WoW\', r'c:\games\wow'), isTrue);
    expect(samePath(r'C:\Games\WoW', r'D:\Games\WoW'), isFalse);
  });

  test('versions compare like releases', () {
    expect(AppVersion.parse('v1.2.0')! > AppVersion.parse('1.1.28')!, isTrue);
    expect(AppVersion.parse('1.2.0+10200'), AppVersion.parse('v1.2.0'));
    expect(AppVersion.parse('1.10.0')! > AppVersion.parse('1.9.9')!, isTrue);
  });

  test('secure store round-trips through DPAPI', () async {
    final store = SecureStore(file: File(p.join(tmp.path, 's.dat')));
    await store.writeAll({'a': '1', 'b': 'two'});
    expect(await store.read(key: 'b'), 'two');
    expect(
      File(p.join(tmp.path, 's.dat')).readAsStringSync(encoding: latin1),
      isNot(contains('two')),
    );
    await store.delete(key: 'a');
    expect(await store.read(key: 'a'), isNull);
    await store.clear();
    expect(File(p.join(tmp.path, 's.dat')).existsSync(), isFalse);
  });

  test('backup archive holds every flavor under its folder', () async {
    final c = p.join(tmp.path, 'C', 'World of Warcraft');
    final d = p.join(tmp.path, 'D', 'World of Warcraft');
    _touch(
      p.join(c, '_forever_', 'WTF', 'Account', 'X', 'SavedVariables', 'A.lua'),
    );
    _touch(
      p.join(d, '_retail_', 'WTF', 'Account', 'X', 'SavedVariables', 'B.lua'),
    );
    final flavors = detectWowFlavorsInRoots([c, d]);
    final stages = <String>{};
    final result = await buildBackupArchive(
      args: {
        'flavors': flavors.map((f) => f.toArgs()).toList(),
        'includeSavedVars': true,
        'includeConfig': false,
        'includeBindings': false,
        'includeInterface': false,
        'interfaceAddonsOnly': true,
        'excludeCaches': true,
        'meta': '{}',
      },
      outputPathNoExt: p.join(tmp.path, 'out'),
      log: (_) {},
      onProgress: (stage, f, d) => stages.add(stage),
    );
    expect(result.fileCount, 2);
    expect(result.skipped, isEmpty);
    expect(stages, containsAll(['copy', 'compress']));
    expect(await result.file.exists(), isTrue);
    if (p.extension(result.file.path) == '.zip') {
      final names = ZipDecoder()
          .decodeBytes(result.file.readAsBytesSync())
          .map((f) => f.name.replaceAll('\\', '/'))
          .toList();
      expect(names, contains('_retail_/WTF/Account/X/SavedVariables/B.lua'));
      expect(names, contains('_forever_/WTF/Account/X/SavedVariables/A.lua'));
    }
    expect((await fileMd5(result.file.path)).length, 32);
  });
}
