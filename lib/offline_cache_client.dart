import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Encrypted, persistent cache for successful authenticated GET API responses.
///
/// Mutating requests are always sent to the network and are never replayed.
/// Cached responses are used only when the network request fails.
class OfflineCacheClient extends http.BaseClient {
  OfflineCacheClient(this._inner);

  final http.Client _inner;
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );
  static const String _keyName = 'offline_cache_encryption_key_v1';
  static const int _maxEntryBytes = 5 * 1024 * 1024;
  static const int _maxCacheBytes = 50 * 1024 * 1024;

  /// True after any request in the current sign-in flow was served from cache.
  static bool didUseCache = false;

  static void Function()? onOfflineCacheHit;

  static void resetCacheUsage() {
    didUseCache = false;
  }

  static void _markCacheUsed() {
    if (didUseCache) return;
    didUseCache = true;
    onOfflineCacheHit?.call();
  }

  static final AesGcm _cipher = AesGcm.with256bits();
  static Future<SecretKey>? _secretKeyFuture;
  static Future<Directory>? _directoryFuture;

  static Future<SecretKey> _secretKey() {
    return _secretKeyFuture ??= _loadSecretKey();
  }

  static Future<SecretKey> _loadSecretKey() async {
    String? encoded = await _secureStorage.read(key: _keyName);
    if (encoded == null) {
      final SecretKey generatedKey = await _cipher.newSecretKey();
      final List<int> bytes = await generatedKey.extractBytes();
      encoded = base64UrlEncode(bytes);
      await _secureStorage.write(key: _keyName, value: encoded);
    }
    return SecretKey(base64Url.decode(encoded));
  }

  static Future<Directory> _directory() {
    return _directoryFuture ??= _loadDirectory();
  }

  static Future<Directory> _loadDirectory() async {
    final Directory root = await getApplicationSupportDirectory();
    final Directory directory = Directory('${root.path}/offline_api_cache');
    await directory.create(recursive: true);
    return directory;
  }

  static Future<void> clearCache() async {
    _secretKeyFuture = null;
    _directoryFuture = null;
    try {
      final Directory directory = await _directory();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
      await _secureStorage.delete(key: _keyName);
    } catch (_) {
      // Best effort; sign-out must still complete.
    }
  }

  String? _cacheId(http.BaseRequest request) {
    if (request.method.toUpperCase() != 'GET') return null;
    final Map<String, String> headers = <String, String>{};
    request.headers.forEach((String key, String value) {
      headers[key.toLowerCase()] = value;
    });
    final String? authorization = headers['authorization'];
    if (authorization == null || authorization.isEmpty) return null;

    final List<String> varyHeaders = headers.keys.toList()..sort();
    final String vary = varyHeaders
        .map((String key) => '$key:${headers[key]}')
        .join('\n');
    return sha256.convert(utf8.encode('${request.url}\n$vary')).toString();
  }

  Future<http.StreamedResponse?> _readCache(
    String id,
    http.BaseRequest request,
  ) async {
    try {
      final Directory directory = await _directory();
      final File file = File('${directory.path}/$id.cache');
      if (!await file.exists()) return null;
      final Map<String, dynamic> envelope =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final List<int> nonce = base64Decode(envelope['nonce'] as String);
      final List<int> mac = base64Decode(envelope['mac'] as String);
      final List<int> cipherText = base64Decode(
        envelope['ciphertext'] as String,
      );
      final List<int> clearText = await _cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: await _secretKey(),
      );
      final Map<String, dynamic> data =
          jsonDecode(utf8.decode(clearText)) as Map<String, dynamic>;
      final List<int> body = base64Decode(data['body'] as String);
      final Map<String, String> headers =
          (data['headers'] as Map<String, dynamic>).map(
            (dynamic key, dynamic value) =>
                MapEntry<String, String>(key as String, value as String),
          );
      // Touch the file so old entries can be evicted first.
      await file.setLastModified(DateTime.now());
      return http.StreamedResponse(
        Stream<List<int>>.value(body),
        data['statusCode'] as int,
        request: request,
        headers: headers,
        contentLength: body.length,
        reasonPhrase: data['reasonPhrase'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String id, http.Response response) async {
    if (response.statusCode != 200 ||
        response.bodyBytes.length > _maxEntryBytes ||
        !(response.headers['content-type']?.contains('json') ?? false) ||
        (response.headers['cache-control']?.contains('no-store') ?? false)) {
      return;
    }

    try {
      final Map<String, Object?> data = <String, Object?>{
        'statusCode': response.statusCode,
        'reasonPhrase': response.reasonPhrase,
        'headers': response.headers,
        'body': base64Encode(response.bodyBytes),
      };
      final List<int> nonce = _cipher.newNonce();
      final SecretBox encrypted = await _cipher.encrypt(
        utf8.encode(jsonEncode(data)),
        secretKey: await _secretKey(),
        nonce: nonce,
      );
      final Map<String, String> envelope = <String, String>{
        'nonce': base64Encode(encrypted.nonce),
        'mac': base64Encode(encrypted.mac.bytes),
        'ciphertext': base64Encode(encrypted.cipherText),
      };
      final Directory directory = await _directory();
      final File file = File('${directory.path}/$id.cache');
      final File temporary = File('${file.path}.tmp');
      await temporary.writeAsString(jsonEncode(envelope), flush: true);
      await temporary.rename(file.path);
      await _evictOldEntries(directory, file);
    } catch (_) {
      // Caching is best-effort; it must never break a successful API request.
    }
  }

  Future<void> _evictOldEntries(Directory directory, File newest) async {
    final List<FileSystemEntity> files = await directory
        .list()
        .where((FileSystemEntity entity) => entity.path.endsWith('.cache'))
        .toList();
    final List<File> cacheFiles = files.whereType<File>().toList();
    final List<FileStat> stats = await Future.wait(
      cacheFiles.map((File file) => file.stat()),
    );
    final List<int> order = List<int>.generate(cacheFiles.length, (int i) => i)
      ..sort((int a, int b) => stats[a].modified.compareTo(stats[b].modified));
    int total = 0;
    for (final FileStat stat in stats) {
      total += stat.size;
    }
    for (final int index in order) {
      if (total <= _maxCacheBytes) break;
      final File file = cacheFiles[index];
      if (file.path == newest.path) continue;
      total -= stats[index].size;
      await file.delete();
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final String? id = _cacheId(request);
    try {
      final http.StreamedResponse network = await _inner.send(request);
      if (id == null) return network;
      final http.Response buffered = await http.Response.fromStream(network);
      if (buffered.statusCode >= 500) {
        final http.StreamedResponse? cached = await _readCache(id, request);
        if (cached != null) {
          _markCacheUsed();
          return cached;
        }
      }
      if (buffered.statusCode == 200 &&
          (buffered.headers['content-type']?.contains('json') ?? false)) {
        await _writeCache(id, buffered);
      }
      return http.StreamedResponse(
        Stream<List<int>>.value(buffered.bodyBytes),
        buffered.statusCode,
        request: buffered.request,
        headers: buffered.headers,
        contentLength: buffered.contentLength,
        reasonPhrase: buffered.reasonPhrase,
      );
    } catch (_) {
      if (id != null) {
        final http.StreamedResponse? cached = await _readCache(id, request);
        if (cached != null) {
          _markCacheUsed();
          return cached;
        }
      }
      rethrow;
    }
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
