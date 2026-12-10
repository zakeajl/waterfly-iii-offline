import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

/// Persistent encrypted copy of the complete transaction history.
///
/// Pages are staged in a separate directory and become the active snapshot
/// only after every page has been downloaded successfully. This prevents an
/// interrupted sync from replacing a previously complete offline snapshot.
class OfflineTransactionStore {
  static const String _encryptionKeyName =
      'offline_transactions_encryption_key_v1';
  static const String _syncStateKey = 'offline_transactions_sync_state_v1';

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );
  static final AesGcm _cipher = AesGcm.with256bits();

  final Map<String, Future<SecretKey>> _keyFutures =
      <String, Future<SecretKey>>{};
  final Map<String, Future<Directory>> _rootFutures =
      <String, Future<Directory>>{};
  List<TransactionRead>? _memoryCache;
  String? _memoryCacheScope;

  Future<Directory> _root(String scope) {
    return _rootFutures.putIfAbsent(scope, () => _loadRoot(scope));
  }

  Future<Directory> _loadRoot(String scope) async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory root = Directory(
      '${support.path}/offline_transactions/$scope',
    );
    await root.create(recursive: true);
    return root;
  }

  Future<SecretKey> _key(String scope) {
    return _keyFutures.putIfAbsent(scope, () => _loadKey(scope));
  }

  Future<SecretKey> _loadKey(String scope) async {
    final String keyName = '${_encryptionKeyName}_$scope';
    String? encoded = await _secureStorage.read(key: keyName);
    if (encoded == null) {
      final SecretKey generated = await _cipher.newSecretKey();
      encoded = base64UrlEncode(await generated.extractBytes());
      await _secureStorage.write(key: keyName, value: encoded);
    }
    return SecretKey(base64Url.decode(encoded));
  }

  Future<void> _writeEncrypted(
    File file,
    List<int> clearBytes,
    String scope,
  ) async {
    final SecretBox encrypted = await _cipher.encrypt(
      gzip.encode(clearBytes),
      secretKey: await _key(scope),
    );
    final Map<String, String> envelope = <String, String>{
      'nonce': base64Encode(encrypted.nonce),
      'mac': base64Encode(encrypted.mac.bytes),
      'ciphertext': base64Encode(encrypted.cipherText),
    };
    final File temporary = File('${file.path}.tmp');
    await temporary.parent.create(recursive: true);
    await temporary.writeAsString(jsonEncode(envelope), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await temporary.rename(file.path);
  }

  Future<List<int>> _readEncrypted(File file, String scope) async {
    final Map<String, dynamic> envelope =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final SecretBox box = SecretBox(
      base64Decode(envelope['ciphertext'] as String),
      nonce: base64Decode(envelope['nonce'] as String),
      mac: Mac(base64Decode(envelope['mac'] as String)),
    );
    final List<int> compressed = await _cipher.decrypt(
      box,
      secretKey: await _key(scope),
    );
    return gzip.decode(compressed);
  }

  /// Starts a new full sync without touching the currently usable snapshot.
  Future<void> beginSync({required String scope}) async {
    final Directory root = await _root(scope);
    final Directory staging = Directory('${root.path}/staging');
    if (await staging.exists()) {
      await staging.delete(recursive: true);
    }
    await staging.create(recursive: true);
    _memoryCache = null;
    _memoryCacheScope = null;
  }

  /// Saves one page to the staging snapshot.
  Future<void> savePage(
    int page,
    List<TransactionRead> transactions, {
    required String scope,
  }) async {
    final Directory root = await _root(scope);
    final Directory staging = Directory('${root.path}/staging');
    if (!await staging.exists()) {
      throw StateError('Offline transaction sync has not been started');
    }
    final String filename = 'page_${page.toString().padLeft(8, '0')}.enc';
    final File file = File('${staging.path}/$filename');
    final List<Map<String, dynamic>> json = transactions
        .map((TransactionRead transaction) => transaction.toJson())
        .toList(growable: false);
    await _writeEncrypted(file, utf8.encode(jsonEncode(json)), scope);
  }

  /// Atomically promotes the staged pages to the current offline snapshot.
  Future<void> completeSync({
    required String scope,
    required int pageCount,
    required int transactionCount,
  }) async {
    final Directory root = await _root(scope);
    final Directory staging = Directory('${root.path}/staging');
    final Directory current = Directory('${root.path}/current');
    final Directory backup = Directory('${root.path}/previous');

    if (!await staging.exists()) {
      throw StateError('No staged transaction snapshot to commit');
    }
    if (await backup.exists()) {
      await backup.delete(recursive: true);
    }
    if (await current.exists()) {
      await current.rename(backup.path);
    }
    try {
      await staging.rename(current.path);
      if (await backup.exists()) {
        await backup.delete(recursive: true);
      }
    } catch (_) {
      if (!await current.exists() && await backup.exists()) {
        await backup.rename(current.path);
      }
      rethrow;
    }

    final Map<String, dynamic> state = <String, dynamic>{
      'scope': scope,
      'pageCount': pageCount,
      'transactionCount': transactionCount,
      'lastSyncAt': DateTime.now().toUtc().toIso8601String(),
      'complete': true,
    };
    await _secureStorage.write(
      key: '${_syncStateKey}_$scope',
      value: jsonEncode(state),
    );
    _memoryCache = null;
    _memoryCacheScope = null;
  }

  Future<void> abortSync({required String scope}) async {
    final Directory root = await _root(scope);
    final Directory staging = Directory('${root.path}/staging');
    if (await staging.exists()) {
      await staging.delete(recursive: true);
    }
  }

  Future<Map<String, dynamic>?> readSyncState({required String scope}) async {
    final String? value = await _secureStorage.read(
      key: '${_syncStateKey}_$scope',
    );
    if (value == null) return null;
    try {
      return jsonDecode(value) as Map<String, dynamic>;
    } on FormatException {
      return null;
    }
  }

  /// Returns all archived transactions in API order.
  ///
  /// The decoded list is kept in memory for the lifetime of this store so
  /// paging the offline transaction list does not repeatedly decrypt files.
  Future<List<TransactionRead>> loadAllTransactions({
    required String scope,
  }) async {
    if (_memoryCache != null && _memoryCacheScope == scope) {
      return _memoryCache!;
    }

    final Map<String, dynamic>? state = await readSyncState(scope: scope);
    if (state == null || state['complete'] != true || state['scope'] != scope) {
      return <TransactionRead>[];
    }

    final Directory root = await _root(scope);
    final Directory current = Directory('${root.path}/current');
    if (!await current.exists()) return <TransactionRead>[];

    final List<File> pages = await current
        .list()
        .where((FileSystemEntity entity) => entity.path.endsWith('.enc'))
        .where((FileSystemEntity entity) => entity is File)
        .cast<File>()
        .toList();
    pages.sort((File a, File b) => a.path.compareTo(b.path));

    final List<TransactionRead> transactions = <TransactionRead>[];
    for (final File page in pages) {
      final List<int> clearBytes = await _readEncrypted(page, scope);
      final List<dynamic> decoded =
          jsonDecode(utf8.decode(clearBytes)) as List<dynamic>;
      transactions.addAll(
        decoded.map(
          (dynamic row) => TransactionRead.fromJson(
            Map<String, dynamic>.from(row as Map<dynamic, dynamic>),
          ),
        ),
      );
    }

    _memoryCache = transactions;
    _memoryCacheScope = scope;
    return transactions;
  }

  Future<void> clear({String? scope}) async {
    _memoryCache = null;
    _memoryCacheScope = null;
    if (scope == null) {
      try {
        final Directory support = await getApplicationSupportDirectory();
        final Directory root = Directory(
          '${support.path}/offline_transactions',
        );
        if (await root.exists()) await root.delete(recursive: true);
      } catch (_) {}
      _rootFutures.clear();
      _keyFutures.clear();
      final Map<String, String> storedSecrets = await _secureStorage.readAll();
      for (final String key in storedSecrets.keys) {
        if (key.startsWith('${_encryptionKeyName}_') ||
            key.startsWith('${_syncStateKey}_') ||
            key == _encryptionKeyName ||
            key == _syncStateKey) {
          await _secureStorage.delete(key: key);
        }
      }
      return;
    }
    _rootFutures.remove(scope);
    _keyFutures.remove(scope);
    try {
      final Directory root = await _root(scope);
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {
      // Sign-out must succeed even if local file cleanup fails.
    }
    await _secureStorage.delete(key: '${_encryptionKeyName}_$scope');
    await _secureStorage.delete(key: '${_syncStateKey}_$scope');
  }
}
