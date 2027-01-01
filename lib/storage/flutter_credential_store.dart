import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'credential_store.dart';
import 'file_credential_store.dart';
import "../services/app_log.dart";

/// The only credential adapter which depends on Flutter platform channels.
class FlutterCredentialStore implements CredentialStore {
  /// macOS 上 ad-hoc 签名的应用无法访问系统钥匙串（SecItem 一律返回
  /// errSecMissingEntitlement），改用本地加密文件存储；其他平台仍用
  /// flutter_secure_storage。
  factory FlutterCredentialStore({String? directory}) {
    if (!kIsWeb && Platform.isMacOS) {
      if (directory == null || directory.isEmpty) {
        throw ArgumentError(
          'macOS 凭据存储需要资料目录：FlutterCredentialStore(directory: ...)',
        );
      }
      AppLog.instance.trace(
        "lib/storage/flutter_credential_store.dart::FlutterCredentialStore.macosFile",
      );
      return FlutterCredentialStore._(
        fileStore: FileCredentialStore(directory: directory),
      );
    }
    AppLog.instance.trace(
      "lib/storage/flutter_credential_store.dart::FlutterCredentialStore.new",
    );
    return FlutterCredentialStore._();
  }

  FlutterCredentialStore._({FileCredentialStore? fileStore})
    : _storage =
          fileStore == null
          ? const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: false),
            )
          : null,
      _fileStore = fileStore {
    AppLog.instance.trace(
      "lib/storage/flutter_credential_store.dart::FlutterCredentialStore._",
    );
  }

  final FlutterSecureStorage? _storage;
  final FileCredentialStore? _fileStore;

  @override
  Future<String?> read(String key) {
    AppLog.instance.trace(
      "lib/storage/flutter_credential_store.dart::FlutterCredentialStore.read",
    );
    final fileStore = _fileStore;
    if (fileStore != null) return fileStore.read(key);
    return _storage!.read(key: key);
  }

  @override
  Future<void> write(String key, String value) {
    AppLog.instance.trace(
      "lib/storage/flutter_credential_store.dart::FlutterCredentialStore.write",
    );
    final fileStore = _fileStore;
    if (fileStore != null) return fileStore.write(key, value);
    return _storage!.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) {
    AppLog.instance.trace(
      "lib/storage/flutter_credential_store.dart::FlutterCredentialStore.delete",
    );
    final fileStore = _fileStore;
    if (fileStore != null) return fileStore.delete(key);
    return _storage!.delete(key: key);
  }
}
