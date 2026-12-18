import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'app_paths.dart';

/// A small key/value store encrypted with Windows DPAPI (current user), kept
/// in one file. Same format as flutter_secure_storage's Windows file (a JSON
/// map, whole file protected with CryptProtectData, no entropy), which it
/// replaces: that plugin needed the Visual Studio ATL headers to build.
class SecureStore {
  final File file;
  SecureStore({File? file}) : file = file ?? AppPaths.tokenFile;

  Future<Map<String, String>> _readAll() async {
    if (!await file.exists()) return {};
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return {};
    final plain = _Dpapi.unprotect(bytes);
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map) return {};
    return decoded.map((k, v) => MapEntry('$k', '$v'));
  }

  Future<void> _writeAll(Map<String, String> values) async {
    if (values.isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    final sealed = _Dpapi.protect(utf8.encode(jsonEncode(values)));
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(sealed, flush: true);
    await tmp.rename(file.path);
  }

  Future<String?> read({required String key}) async => (await _readAll())[key];

  Future<void> write({required String key, required String value}) async {
    final all = await _readAll();
    all[key] = value;
    await _writeAll(all);
  }

  /// Writes several keys in one go (one encrypt + one file write).
  Future<void> writeAll(Map<String, String> values) async {
    final all = await _readAll();
    all.addAll(values);
    await _writeAll(all);
  }

  Future<void> delete({required String key}) async {
    final all = await _readAll();
    if (all.remove(key) != null) await _writeAll(all);
  }

  Future<void> clear() => _writeAll({});
}

final class _Blob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Utf16>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _CryptDart =
    int Function(
      Pointer<_Blob>,
      Pointer<Utf16>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );
typedef _UnprotectNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Pointer<Utf16>>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _UnprotectDart =
    int Function(
      Pointer<_Blob>,
      Pointer<Pointer<Utf16>>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );

class _Dpapi {
  static final _crypt32 = DynamicLibrary.open('crypt32.dll');
  static final _kernel32 = DynamicLibrary.open('kernel32.dll');
  static final _protect = _crypt32.lookupFunction<_CryptNative, _CryptDart>(
    'CryptProtectData',
  );
  static final _unprotect = _crypt32
      .lookupFunction<_UnprotectNative, _UnprotectDart>('CryptUnprotectData');
  static final _localFree = _kernel32
      .lookupFunction<Pointer Function(Pointer), Pointer Function(Pointer)>(
        'LocalFree',
      );

  static const _uiForbidden = 0x1; // CRYPTPROTECT_UI_FORBIDDEN

  static Uint8List protect(List<int> data) => _run(data, true);
  static Uint8List unprotect(List<int> data) => _run(data, false);

  static Uint8List _run(List<int> data, bool encrypt) {
    final input = calloc<_Blob>();
    final output = calloc<_Blob>();
    final buf = calloc<Uint8>(data.isEmpty ? 1 : data.length);
    try {
      buf.asTypedList(data.length).setAll(0, data);
      input.ref
        ..cbData = data.length
        ..pbData = buf;
      final ok = encrypt
          ? _protect(
              input,
              nullptr,
              nullptr,
              nullptr,
              nullptr,
              _uiForbidden,
              output,
            )
          : _unprotect(
              input,
              nullptr,
              nullptr,
              nullptr,
              nullptr,
              _uiForbidden,
              output,
            );
      if (ok == 0) {
        throw FileSystemException(
          encrypt
              ? 'Could not encrypt the sign-in'
              : 'Could not decrypt the sign-in',
        );
      }
      final result = Uint8List.fromList(
        output.ref.pbData.asTypedList(output.ref.cbData),
      );
      _localFree(output.ref.pbData);
      return result;
    } finally {
      calloc.free(buf);
      calloc.free(input);
      calloc.free(output);
    }
  }
}
