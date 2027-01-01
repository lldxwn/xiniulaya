import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt_lib;
import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';

import '../services/app_log.dart';
import 'credential_store.dart';

/// macOS 备用凭据存储。
///
/// 无证书签名（ad-hoc）的应用没有 application-identifier，macOS 钥匙串
/// 会以 errSecMissingEntitlement(-34018) 拒绝一切 SecItem 操作，且无法
/// 通过补权利或去除隔离属性解决。因此在 macOS 上改用本地加密文件：
/// 每条凭据以 AES-256-GCM 独立加密，密钥随机生成后保存在同目录的密钥
/// 文件中（权限 600），与系统钥匙串无任何依赖。
class FileCredentialStore implements CredentialStore {
  FileCredentialStore({required String directory})
    : _file = File(p.join(directory, 'credentials.enc')),
      _keyFile = File(p.join(directory, 'credentials.key')) {
    AppLog.instance.trace(
      "lib/storage/file_credential_store.dart::FileCredentialStore.new",
    );
  }

  /// 条目密文 nonce（GCM 推荐 96 位）长度。
  static const _nonceBytes = 12;
  static const _keyBytes = 32;

  final File _file;
  final File _keyFile;
  final _lock = Lock();
  Map<String, String>? _entries;

  /// 仅限当前用户读写，避免同机其他用户读取密钥或密文。
  Future<void> _restrictPermissions(File file) async {
    try {
      await Process.run('chmod', <String>['600', file.path]);
    } catch (_) {
      // 非 POSIX 环境或 chmod 失败时忽略；macOS 上恒可用。
    }
  }

  /// 读取（必要时生成）主密钥。密钥文件损坏时无法解密既有条目，
  /// 只能重新生成并从空表开始，已有密文将全部失效。
  Future<Uint8List> _loadKey() async {
    try {
      if (await _keyFile.exists()) {
        final material = base64Decode(await _keyFile.readAsString());
        if (material.length == _keyBytes) return material;
      }
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'storage',
        '读取凭据密钥失败，将重新生成',
        error: error,
        stackTrace: stack,
      );
    }
    final random = Random.secure();
    final key = Uint8List(_keyBytes);
    for (var i = 0; i < _keyBytes; i++) {
      key[i] = random.nextInt(256);
    }
    await _keyFile.writeAsString(base64Encode(key), flush: true);
    await _restrictPermissions(_keyFile);
    return key;
  }

  Future<Map<String, String>> _loadEntries() async {
    if (_entries != null) return _entries!;
    try {
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString()) as Map;
        if (decoded['v'] == 1) {
          _entries = (decoded['entries'] as Map).cast<String, String>();
          return _entries!;
        }
      }
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'storage',
        '凭据存储文件损坏，将从空表开始',
        error: error,
        stackTrace: stack,
      );
    }
    _entries = <String, String>{};
    return _entries!;
  }

  Future<void> _saveEntries(Map<String, String> entries) async {
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({'v': 1, 'entries': entries}),
      flush: true,
    );
    await tmp.rename(_file.path);
    await _restrictPermissions(_file);
  }

  String _encryptEntry(Uint8List key, String plain) {
    final nonce = encrypt_lib.IV.fromSecureRandom(_nonceBytes);
    final cipher = encrypt_lib.Encrypter(
      encrypt_lib.AES(encrypt_lib.Key(key), mode: encrypt_lib.AESMode.gcm),
    );
    final sealed = cipher.encrypt(plain, iv: nonce);
    return base64Encode(nonce.bytes + sealed.bytes);
  }

  String? _decryptEntry(Uint8List key, String blob) {
    final bytes = base64Decode(blob);
    if (bytes.length <= _nonceBytes) return null;
    final nonce = encrypt_lib.IV(bytes.sublist(0, _nonceBytes));
    final cipher = encrypt_lib.Encrypter(
      encrypt_lib.AES(encrypt_lib.Key(key), mode: encrypt_lib.AESMode.gcm),
    );
    try {
      return cipher.decrypt(
        encrypt_lib.Encrypted(bytes.sublist(_nonceBytes)),
        iv: nonce,
      );
    } on ArgumentError {
      return null;
    } catch (_) {
      // 密文损坏或密钥不匹配时按缺失处理。
      return null;
    }
  }

  @override
  Future<String?> read(String key) {
    return _lock.synchronized(() async {
      final entries = await _loadEntries();
      final blob = entries[key];
      if (blob == null) return null;
      final plain = _decryptEntry(await _loadKey(), blob);
      if (plain == null) {
        // 无法解密的条目等同缺失，顺手清掉避免反复失败。
        entries.remove(key);
        await _saveEntries(entries);
        return null;
      }
      return plain;
    });
  }

  @override
  Future<void> write(String key, String value) {
    return _lock.synchronized(() async {
      final entries = await _loadEntries();
      entries[key] = _encryptEntry(await _loadKey(), value);
      await _saveEntries(entries);
    });
  }

  @override
  Future<void> delete(String key) {
    return _lock.synchronized(() async {
      final entries = await _loadEntries();
      if (!entries.containsKey(key)) return;
      entries.remove(key);
      await _saveEntries(entries);
    });
  }
}
