import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:chopper/chopper.dart'
    show
        Chain,
        HttpMethod,
        Interceptor,
        Request,
        Response,
        StripStringExtension,
        applyHeaders;
import 'package:cronet_http/cronet_http.dart';
import 'package:cupertino_http/cupertino_http.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:waterflyiii/offline_cache_client.dart';
import 'package:waterflyiii/offline_transaction_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:version/version.dart';
import 'package:waterflyiii/generated/l10n/app_localizations.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:waterflyiii/stock.dart';
import 'package:waterflyiii/timezonehandler.dart';

final Logger log = Logger("Auth");
final Version minApiVersion = Version(6, 3, 2);
final RegExp _httpHeaderNamePattern = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

String _stripWrappingQuotes(String value) {
  if (value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'")))) {
    return value.substring(1, value.length - 1);
  }
  return value;
}

Map<String, String> parseCustomHeaders(String rawInput) {
  final Map<String, String> headers = <String, String>{};

  final List<String> lines = rawInput.replaceAll('\r', '').strip().split('\n');
  for (int i = 0; i < lines.length; i++) {
    final String line = lines[i].strip();
    if (line.isEmpty) {
      continue;
    }

    final int separator = line.indexOf(':');
    if (separator <= 0 || separator == line.length - 1) {
      throw AuthErrorCustomHeaders(i + 1);
    }

    final String name = line.substring(0, separator).strip();
    String value = line.substring(separator + 1).strip();
    value = _stripWrappingQuotes(value).strip();
    if (name.isEmpty ||
        !_httpHeaderNamePattern.hasMatch(name) ||
        value.isEmpty) {
      throw AuthErrorCustomHeaders(i + 1);
    }

    headers[name] = value;
  }

  return headers;
}

String encodeCustomHeaders(Map<String, String> headers) {
  if (headers.isEmpty) {
    return "";
  }
  return headers.entries
      .map((MapEntry<String, String> entry) {
        return "${entry.key}: ${entry.value}";
      })
      .join('\n');
}

class APITZReply {
  APITZReply(this.data);
  APITZReplyData data;

  factory APITZReply.fromJson(dynamic json) {
    return APITZReply(APITZReplyData.fromJson(json['data']));
  }
}

class APITZReplyData {
  APITZReplyData(this.title, this.value, this.editable);
  String title;
  String value;
  bool editable;

  factory APITZReplyData.fromJson(dynamic json) {
    return APITZReplyData(
      json['title'] as String,
      json['value'] as String,
      json['editable'] as bool,
    );
  }
}

// :TODO: translate strings. cause returns just an identifier for the translation.
class AuthError implements Exception {
  const AuthError(this.cause);

  final String cause;
}

class AuthErrorHost extends AuthError {
  const AuthErrorHost(this.host) : super("Invalid host");

  final String host;
}

class AuthErrorApiKey extends AuthError {
  const AuthErrorApiKey() : super("Invalid API key");
}

class AuthErrorCustomHeaders extends AuthError {
  const AuthErrorCustomHeaders(this.lineNumber)
    : super("Invalid custom headers");

  final int lineNumber;
}

class AuthErrorVersionInvalid extends AuthError {
  const AuthErrorVersionInvalid() : super("Invalid Firefly API version");
}

class AuthErrorVersionTooLow extends AuthError {
  const AuthErrorVersionTooLow(this.requiredVersion)
    : super("Firefly API version too low");

  final Version requiredVersion;
}

class AuthErrorStatusCode extends AuthError {
  const AuthErrorStatusCode(this.code) : super("Unexpected HTTP status code");

  final int code;
}

class AuthErrorNoInstance extends AuthError {
  const AuthErrorNoInstance(this.host)
    : super("Not a valid Firefly III instance");

  final String host;
}

class AuthCredentials {
  const AuthCredentials({this.host, this.apiKey, this.customHeadersRaw});

  final String? host;
  final String? apiKey;
  final String? customHeadersRaw;
}

class FireflyAccountProfile {
  const FireflyAccountProfile({
    required this.id,
    required this.name,
    this.host,
  });

  final String id;
  final String name;
  final String? host;

  bool get configured => host?.isNotEmpty ?? false;
}

http.Client get httpClient => OfflineCacheClient(
  Platform.isAndroid
      ? CronetClient.fromCronetEngine(
          CronetEngine.build(cacheMode: .memory, cacheMaxSize: 2 * 1024 * 1024),
          closeEngine: false,
        )
      : Platform.isIOS
      ? CupertinoClient.fromSessionConfiguration(
          URLSessionConfiguration.ephemeralSessionConfiguration()
            ..cache = URLCache.withCapacity(memoryCapacity: 2 * 1024 * 1024),
        )
      : http.Client(),
);

class _APIRequestReadOnlyState {
  _APIRequestReadOnlyState(this.enabled);

  bool enabled;
}

class APIRequestInterceptor implements Interceptor {
  APIRequestInterceptor(this.headerFunc, {bool readOnly = false})
    : _readOnlyState = _APIRequestReadOnlyState(readOnly);

  final Function() headerFunc;
  final _APIRequestReadOnlyState _readOnlyState;

  @override
  FutureOr<Response<BodyType>> intercept<BodyType>(Chain<BodyType> chain) {
    if ((_readOnlyState.enabled || OfflineCacheClient.didUseCache) &&
        chain.request.method.toUpperCase() != "GET") {
      throw StateError(
        "This is an offline read-only session. Reconnect to Firefly III to modify data.",
      );
    }
    log.finest(() => "API query ${chain.request.method} ${chain.request.url}");
    if (chain.request.body != null) {
      log.finest(() => "Query Body: ${chain.request.body}");
    }
    final Request request = applyHeaders(
      chain.request,
      headerFunc(),
      override: true,
    );
    request.followRedirects = true;
    request.maxRedirects = 5;
    return chain.proceed(request);
  }
}

String _createOfflineScope(
  String host,
  String apiKey, {
  String accountId = 'account_1',
}) {
  return sha256.convert(utf8.encode('$accountId\n$host\n$apiKey')).toString();
}

class AuthUser {
  late Uri _host;
  late String _apiKey;
  late FireflyIii _api;
  late Map<String, String> _customHeaders;
  late APIRequestInterceptor _apiInterceptor;

  //late FireflyIiiV2 _apiV2;

  Uri get host => _host;
  FireflyIii get api => _api;

  //FireflyIiiV2 get apiV2 => _apiV2;

  final Logger log = Logger("Auth.AuthUser");

  AuthUser._create(
    Uri host,
    String apiKey,
    Map<String, String>? customHeaders, {
    bool readOnly = false,
  }) {
    log.config("AuthUser->_create($host)");
    _host = host.replace(pathSegments: <String>[...host.pathSegments, "api"]);
    _apiKey = apiKey;
    _customHeaders = customHeaders ?? const <String, String>{};

    _apiInterceptor = APIRequestInterceptor(headers, readOnly: readOnly);
    _api = FireflyIii.create(
      baseUrl: _host,
      httpClient: httpClient,
      interceptors: <Interceptor>[_apiInterceptor],
    );

    /*_apiV2 = FireflyIiiV2.create(
      baseUrl: _host,
      httpClient: httpClient,
      interceptors: <Interceptor>[APIRequestInterceptor(headers)],
    );*/
  }

  void enforceReadOnly() {
    _apiInterceptor._readOnlyState.enabled = true;
  }

  Map<String, String> headers() {
    return <String, String>{
      HttpHeaders.authorizationHeader: "Bearer $_apiKey",
      HttpHeaders.acceptHeader: "application/json",
      ..._customHeaders,
    };
  }

  static Future<AuthUser> create(
    String host,
    String apiKey, {
    Map<String, String>? customHeaders,
  }) async {
    final Logger log = Logger("Auth.AuthUser");
    log.config("AuthUser->create($host)");

    // This call is on purpose not using the Swagger API
    final http.Client client = httpClient;
    late Uri uri;

    try {
      uri = Uri.parse(host);
    } on FormatException {
      throw AuthErrorHost(host);
    }

    final Uri aboutUri = uri.replace(
      pathSegments: <String>[...uri.pathSegments, "api", "v1", "about"],
    );

    try {
      final http.Request request = http.Request(HttpMethod.Get, aboutUri);
      request.headers[HttpHeaders.authorizationHeader] = "Bearer $apiKey";
      if (customHeaders?.isNotEmpty ?? false) {
        request.headers.addAll(customHeaders!);
      }
      // See #497, redirect is a bad way to check for (un)successful login.
      request.followRedirects = true;
      request.maxRedirects = 5;
      final http.StreamedResponse response = await client.send(request);

      if (response.statusCode == 401) {
        throw const AuthErrorApiKey();
      }
      if (response.statusCode != 200) {
        throw AuthErrorStatusCode(response.statusCode);
      }

      // If we get an html page with status 200, auth probably got redirected to a login page.
      if (response.headers[HttpHeaders.contentTypeHeader]?.startsWith(
            "text/html",
          ) ??
          true) {
        throw const AuthErrorApiKey();
      }

      final String stringData = await response.stream.bytesToString();
      try {
        SystemInfo.fromJson(json.decode(stringData));
      } on FormatException {
        throw AuthErrorNoInstance(host);
      }
    } finally {
      client.close();
    }

    return AuthUser._create(uri, apiKey, customHeaders);
  }
}

class FireflyService with ChangeNotifier {
  AuthUser? _currentUser;
  AuthUser? get user => _currentUser;
  bool _signedIn = false;
  bool get signedIn => _signedIn;
  String? _lastTriedHost;
  String? get lastTriedHost => _lastTriedHost;
  Object? _storageSignInException;
  Object? get storageSignInException => _storageSignInException;
  Version? _apiVersion;
  Version? get apiVersion => _apiVersion;

  TransStock? _transStock;
  TransStock? get transStock => _transStock;

  final OfflineTransactionStore offlineTransactionStore =
      OfflineTransactionStore();

  bool _isOfflineSession = false;
  bool get isOfflineSession => _isOfflineSession;
  String? _offlineScope;
  String? get offlineScope => _offlineScope;

  bool _syncingTransactions = false;
  bool get syncingTransactions => _syncingTransactions;

  double _transactionSyncProgress = 0;
  double get transactionSyncProgress => _transactionSyncProgress;

  int _syncedTransactionCount = 0;
  int get syncedTransactionCount => _syncedTransactionCount;

  bool _transactionSyncComplete = false;
  bool get transactionSyncComplete => _transactionSyncComplete;

  DateTime? _lastTransactionSync;
  DateTime? get lastTransactionSync => _lastTransactionSync;

  String? _transactionSyncError;
  String? get transactionSyncError => _transactionSyncError;

  String _currentAccountId = 'account_1';
  String get currentAccountId => _currentAccountId;
  int _sessionGeneration = 0;
  int get sessionGeneration => _sessionGeneration;

  static const List<String> accountIds = <String>['account_1', 'account_2'];
  static const String _activeAccountStorageKey = 'active_account_id_v1';

  String _accountStorageKey(String accountId, String field) =>
      '${accountId}_${field}_v1';

  Future<List<FireflyAccountProfile>> getAccountProfiles() async {
    final List<FireflyAccountProfile> profiles = <FireflyAccountProfile>[];
    for (int i = 0; i < accountIds.length; i++) {
      final String id = accountIds[i];
      final String? host = await storage.read(
        key: _accountStorageKey(id, 'api_host'),
      );
      final String? name = await storage.read(
        key: _accountStorageKey(id, 'name'),
      );
      profiles.add(
        FireflyAccountProfile(
          id: id,
          name: name ?? 'Cuenta ${i + 1}',
          host: host,
        ),
      );
    }
    return profiles;
  }

  Future<void> renameAccount(String accountId, String name) async {
    if (!accountIds.contains(accountId)) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    await storage.write(
      key: _accountStorageKey(accountId, 'name'),
      value: name.trim().isEmpty
          ? 'Cuenta ${accountIds.indexOf(accountId) + 1}'
          : name.trim(),
    );
    notifyListeners();
  }

  bool get hasApi => (_currentUser?.api != null) ? true : false;
  FireflyIii get api {
    if (_currentUser?.api == null) {
      signOut();
      throw Exception("FireflyService.api: API unavailable");
    }
    return _currentUser!.api;
  }

  /*FireflyIiiV2 get apiV2 {
    if (_currentUser?.apiV2 == null) {
      signOut();
      throw Exception("FireflyService.apiV2: API unavailable");
    }
    return _currentUser!.apiV2;
  }*/

  late CurrencyRead defaultCurrency;
  late TimeZoneHandler tzHandler;

  final FlutterSecureStorage storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );

  final Logger log = Logger("Auth.FireflyService");

  FireflyService() {
    OfflineCacheClient.onOfflineCacheHit = _handleOfflineCacheHit;
    log.finest(() => "new FireflyService");
  }

  void _handleOfflineCacheHit() {
    if (!_signedIn || _isOfflineSession) return;
    _isOfflineSession = true;
    _transStock?.enableOfflineOnly();
    log.warning(
      'Network request fell back to cached data; app is now read-only',
    );
    notifyListeners();
  }

  Future<AuthCredentials> readStoredCredentials({
    String accountId = 'account_1',
  }) async {
    String? host = await storage.read(
      key: _accountStorageKey(accountId, 'api_host'),
    );
    String? apiKey = await storage.read(
      key: _accountStorageKey(accountId, 'api_key'),
    );
    String? headers = await storage.read(
      key: _accountStorageKey(accountId, 'api_headers'),
    );

    // One-time migration from the original single-account storage layout.
    if (accountId == 'account_1' && host == null && apiKey == null) {
      host = await storage.read(key: 'api_host');
      apiKey = await storage.read(key: 'api_key');
      headers = await storage.read(key: 'api_headers');
    }
    return AuthCredentials(
      host: host,
      apiKey: apiKey,
      customHeadersRaw: headers,
    );
  }

  Future<bool> signInFromStorage({String? accountId}) async {
    _storageSignInException = null;
    final String selectedAccountId =
        accountId ??
        await storage.read(key: _activeAccountStorageKey) ??
        'account_1';
    if (!accountIds.contains(selectedAccountId)) return false;
    _currentAccountId = selectedAccountId;
    final AuthCredentials storedCredentials = await readStoredCredentials(
      accountId: selectedAccountId,
    );
    final String? apiHost = storedCredentials.host;
    final String? apiKey = storedCredentials.apiKey;
    final String? customHeadersRaw = storedCredentials.customHeadersRaw;

    log.config(
      "storage: $apiHost, apiKey ${apiKey?.isEmpty ?? true ? "unset" : "set"}, "
      "customHeaders ${(customHeadersRaw?.isNotEmpty ?? false) ? "set" : "unset"}",
    );

    if (apiHost == null || apiKey == null) {
      return false;
    }

    try {
      await signIn(
        apiHost,
        apiKey,
        customHeadersRaw: customHeadersRaw,
        accountId: selectedAccountId,
      );
      return true;
    } catch (e) {
      if (_isNetworkUnavailable(e)) {
        try {
          final bool restored = await _restoreOfflineSession(
            apiHost,
            apiKey,
            customHeadersRaw: customHeadersRaw,
            accountId: selectedAccountId,
          );
          if (restored) {
            log.info("Restored the last session from local offline data");
            return true;
          }
        } catch (restoreError, stackTrace) {
          log.warning(
            "Unable to restore offline session",
            restoreError,
            stackTrace,
          );
        }
      }
      _storageSignInException = e;
      log.finest(() => "notify FireflyService->signInFromStorage");
      notifyListeners();
      return false;
    }
  }

  bool _isNetworkUnavailable(Object error) {
    if (error is SocketException ||
        error is HandshakeException ||
        error is HttpException ||
        error is TimeoutException ||
        error is http.ClientException) {
      return true;
    }
    if (error is AuthErrorStatusCode) {
      return error.code >= 500;
    }
    final String description = error.toString().toLowerCase();
    return description.contains("socketexception") ||
        description.contains("handshakeexception") ||
        description.contains("connection refused") ||
        description.contains("connection reset") ||
        description.contains("failed host lookup") ||
        description.contains("network is unreachable") ||
        description.contains("timed out");
  }

  Future<bool> _restoreOfflineSession(
    String host,
    String apiKey, {
    String? customHeadersRaw,
    String accountId = 'account_1',
  }) async {
    final String? encoded = await storage.read(
      key: _accountStorageKey(accountId, 'offline_session_metadata'),
    );
    if (encoded == null) return false;

    final Map<String, dynamic> metadata =
        jsonDecode(encoded) as Map<String, dynamic>;
    final String normalizedHost = host.strip().rightStrip('/');
    final String scope = _createOfflineScope(
      normalizedHost,
      apiKey.strip(),
      accountId: accountId,
    );
    if (metadata['host'] != normalizedHost || metadata['scope'] != scope) {
      return false;
    }

    final Map<String, String> customHeaders = parseCustomHeaders(
      customHeadersRaw ?? "",
    );
    final AuthUser localUser = AuthUser._create(
      Uri.parse(normalizedHost),
      apiKey.strip(),
      customHeaders,
      readOnly: true,
    );

    final dynamic currencyValue = metadata['defaultCurrency'];
    if (currencyValue is! Map) return false;
    final String? timezone = metadata['timezone'] as String?;
    final String? version = metadata['apiVersion'] as String?;
    if (timezone == null || version == null) return false;

    _sessionGeneration++;
    _syncingTransactions = false;
    _transactionSyncProgress = 0;
    _transactionSyncComplete = false;
    _syncedTransactionCount = 0;
    _lastTransactionSync = null;
    _transactionSyncError = null;
    _currentAccountId = accountId;
    await storage.write(key: _activeAccountStorageKey, value: accountId);
    _currentUser = localUser;
    defaultCurrency = CurrencyRead.fromJson(
      Map<String, dynamic>.from(currencyValue),
    );
    _apiVersion = Version.parse(version);
    tzHandler = TimeZoneHandler(timezone);
    _transStock = TransStock(
      localUser.api,
      offlineStore: offlineTransactionStore,
      offlineScope: scope,
      offlineOnly: true,
    );
    _signedIn = true;
    _isOfflineSession = true;
    _offlineScope = scope;
    _storageSignInException = null;

    final Map<String, dynamic>? syncState = await offlineTransactionStore
        .readSyncState(scope: scope);
    _transactionSyncComplete =
        syncState?['complete'] == true && syncState?['scope'] == scope;
    _syncedTransactionCount = _transactionSyncComplete
        ? (syncState?['transactionCount'] as int? ?? 0)
        : 0;
    _lastTransactionSync = _transactionSyncComplete
        ? DateTime.tryParse(syncState?['lastSyncAt'] as String? ?? '')
        : null;

    log.finest(() => "notify FireflyService->_restoreOfflineSession");
    notifyListeners();
    return true;
  }

  Future<void> syncFullHistory({bool force = false}) async {
    if (!_signedIn || _isOfflineSession || _syncingTransactions) return;

    final String syncScope = _offlineScope!;
    final int syncGeneration = _sessionGeneration;
    final FireflyIii syncApi = api;

    const int pageSize = 100;
    _syncingTransactions = true;
    _transactionSyncProgress = 0;
    _transactionSyncError = null;
    notifyListeners();

    try {
      final Map<String, dynamic>? existing = await offlineTransactionStore
          .readSyncState(scope: syncScope);
      if (syncGeneration != _sessionGeneration) return;
      final bool hasCompleteSnapshot =
          existing?['complete'] == true && existing?['scope'] == syncScope;
      _transactionSyncComplete = hasCompleteSnapshot;
      _syncedTransactionCount = hasCompleteSnapshot
          ? (existing?['transactionCount'] as int? ?? 0)
          : 0;
      _lastTransactionSync = hasCompleteSnapshot
          ? DateTime.tryParse(existing?['lastSyncAt'] as String? ?? '')
          : null;

      if (!force && hasCompleteSnapshot) {
        _transactionSyncProgress = 1;
        return;
      }

      await offlineTransactionStore.beginSync(scope: syncScope);
      int page = 1;
      int totalPages = 1;
      int count = 0;

      while (page <= totalPages) {
        if (syncGeneration != _sessionGeneration) {
          throw StateError('Account changed during offline history sync');
        }
        final Response<TransactionArray> response = await syncApi
            .v1TransactionsGet(page: page, limit: pageSize, type: .all);
        if (syncGeneration != _sessionGeneration) {
          throw StateError('Account changed during offline history sync');
        }
        if (!response.isSuccessful || response.body == null) {
          throw Exception(
            "Unable to download transaction page $page: ${response.error}",
          );
        }

        if (OfflineCacheClient.didUseCache) {
          throw StateError(
            'Full history sync stopped because Firefly III returned cached data.',
          );
        }
        final List<TransactionRead> transactions = response.body!.data;
        await offlineTransactionStore.savePage(
          page,
          transactions,
          scope: syncScope,
        );
        if (syncGeneration != _sessionGeneration) {
          throw StateError('Account changed during offline history sync');
        }
        count += transactions.length;

        final Meta$Pagination? pagination = response.body!.meta.pagination;
        if (pagination?.totalPages != null) {
          totalPages = pagination!.totalPages!;
        } else if (transactions.length < pageSize) {
          totalPages = page;
        } else {
          totalPages = page + 1;
        }
        if (transactions.isEmpty) totalPages = page;

        _syncedTransactionCount = count;
        _transactionSyncProgress = totalPages == 0
            ? 1
            : (page / totalPages).clamp(0.0, 1.0);
        notifyListeners();

        if (page >= totalPages) break;
        page++;
      }

      if (syncGeneration != _sessionGeneration) {
        throw StateError('Account changed during offline history sync');
      }
      await offlineTransactionStore.completeSync(
        scope: syncScope,
        pageCount: page,
        transactionCount: count,
      );
      if (syncGeneration != _sessionGeneration) return;
      _transactionSyncComplete = true;
      _lastTransactionSync = DateTime.now();
      _transactionSyncProgress = 1;
      _syncedTransactionCount = count;
      log.info("Offline transaction history saved: $count transactions");
    } catch (error, stackTrace) {
      if (syncGeneration == _sessionGeneration) {
        await offlineTransactionStore.abortSync(scope: syncScope);
        _transactionSyncError = error.toString();
        log.warning("Full transaction history sync failed", error, stackTrace);
      } else {
        log.info('Discarding sync result because the active account changed');
      }
    } finally {
      if (syncGeneration == _sessionGeneration) {
        _syncingTransactions = false;
        notifyListeners();
      }
    }
  }

  /// Creates an independent copy of a transaction on the other configured Firefly server.
  Future<TransactionRead> cloneTransactionToOtherAccount(
    TransactionStore transaction,
  ) async {
    final String targetAccountId = _currentAccountId == 'account_1'
        ? 'account_2'
        : 'account_1';
    final AuthCredentials credentials = await readStoredCredentials(
      accountId: targetAccountId,
    );
    if (credentials.host == null ||
        credentials.host!.isEmpty ||
        credentials.apiKey == null ||
        credentials.apiKey!.isEmpty) {
      throw StateError('La otra cuenta no está configurada.');
    }

    final AuthUser targetUser = await AuthUser.create(
      credentials.host!,
      credentials.apiKey!,
      customHeaders: parseCustomHeaders(credentials.customHeadersRaw ?? ''),
    );
    final Response<TransactionSingle> response = await targetUser.api
        .v1TransactionsPost(body: transaction);
    if (!response.isSuccessful || response.body == null) {
      String message = 'No se pudo crear la copia en la otra cuenta.';
      try {
        final ValidationErrorResponse validation = ValidationErrorResponse
            .fromJson(json.decode(response.error.toString()));
        message = validation.message ?? message;
      } catch (_) {}
      throw Exception(message);
    }
    return response.body!.data;
  }

  Future<void> switchAccount(String accountId) async {
    if (!accountIds.contains(accountId)) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    if (accountId == _currentAccountId) return;

    _sessionGeneration++;
    _currentAccountId = accountId;
    _currentUser = null;
    _signedIn = false;
    _isOfflineSession = false;
    _offlineScope = null;
    _transStock = null;
    _syncingTransactions = false;
    _transactionSyncProgress = 0;
    _transactionSyncComplete = false;
    _syncedTransactionCount = 0;
    _lastTransactionSync = null;
    _transactionSyncError = null;
    _storageSignInException = null;
    await storage.write(key: _activeAccountStorageKey, value: accountId);
    OfflineCacheClient.resetCacheUsage();
    notifyListeners();

    final bool restored = await signInFromStorage(accountId: accountId);
    if (!restored) {
      _currentAccountId = accountId;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    log.config("FireflyService->signOut()");
    _sessionGeneration++;
    _currentUser = null;
    _signedIn = false;
    _isOfflineSession = false;
    _offlineScope = null;
    _syncingTransactions = false;
    _transactionSyncComplete = false;
    _syncedTransactionCount = 0;
    _lastTransactionSync = null;
    _storageSignInException = null;
    for (final String accountId in accountIds) {
      for (final String field in <String>[
        'api_host',
        'api_key',
        'api_headers',
        'offline_session_metadata',
        'name',
      ]) {
        await storage.delete(key: _accountStorageKey(accountId, field));
      }
    }
    await storage.delete(key: _activeAccountStorageKey);
    await storage.delete(key: 'api_host');
    await storage.delete(key: 'api_key');
    await storage.delete(key: 'api_headers');
    await storage.delete(key: 'offline_session_metadata_v1');
    await offlineTransactionStore.clear();
    OfflineCacheClient.resetCacheUsage();
    await OfflineCacheClient.clearCache();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.clear();

    log.finest(() => "notify FireflyService->signOut");
    notifyListeners();
  }

  Future<bool> signIn(
    String host,
    String apiKey, {
    String? customHeadersRaw,
    String accountId = 'account_1',
  }) async {
    if (!accountIds.contains(accountId)) {
      throw ArgumentError.value(accountId, 'accountId');
    }
    log.config("FireflyService->signIn($host)");
    host = host.strip().rightStrip('/');
    apiKey = apiKey.strip();

    _lastTriedHost = host;
    OfflineCacheClient.resetCacheUsage();
    final String offlineScope = _createOfflineScope(
      host,
      apiKey,
      accountId: accountId,
    );
    final Map<String, String> customHeaders = parseCustomHeaders(
      customHeadersRaw ?? "",
    );

    final AuthUser nextUser = await AuthUser.create(
      host,
      apiKey,
      customHeaders: customHeaders,
    );
    final Response<CurrencySingle> currencyInfo = await nextUser.api
        .v1CurrenciesPrimaryGet();
    if (!currencyInfo.isSuccessful || currencyInfo.body == null) {
      throw AuthErrorStatusCode(currencyInfo.statusCode);
    }
    final CurrencyRead nextDefaultCurrency = currencyInfo.body!.data;

    final Response<SystemInfo> about = await nextUser.api.v1AboutGet();
    if (!about.isSuccessful || about.body == null) {
      throw AuthErrorStatusCode(about.statusCode);
    }
    late Version nextApiVersion;
    try {
      String apiVersionStr = about.body?.data?.apiVersion ?? "";
      if (apiVersionStr.startsWith("develop/")) {
        apiVersionStr = "9.9.9";
      }
      nextApiVersion = Version.parse(apiVersionStr);
    } on FormatException {
      throw const AuthErrorVersionInvalid();
    }
    log.info(() => "Firefly API version $nextApiVersion");
    if (nextApiVersion < minApiVersion) {
      throw AuthErrorVersionTooLow(minApiVersion);
    }

    // Manual API query as the Swagger type doesn't resolve in Flutter :(
    final http.Client client = httpClient;
    final Uri tzUri = nextUser.host.replace(
      pathSegments: <String>[
        ...nextUser.host.pathSegments,
        "v1",
        "configuration",
        ConfigValueFilter.appTimezone.value!,
      ],
    );
    late TimeZoneHandler nextTzHandler;
    late String serverTimezone;
    try {
      final http.Response response = await client.get(
        tzUri,
        headers: nextUser.headers(),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw AuthErrorStatusCode(response.statusCode);
      }
      final APITZReply reply = .fromJson(json.decode(response.body));
      serverTimezone = reply.data.value;
      nextTzHandler = TimeZoneHandler(serverTimezone);
    } finally {
      client.close();
    }

    _sessionGeneration++;
    _syncingTransactions = false;
    _transactionSyncProgress = 0;
    _transactionSyncComplete = false;
    _syncedTransactionCount = 0;
    _lastTransactionSync = null;
    _transactionSyncError = null;
    _currentAccountId = accountId;
    _currentUser = nextUser;
    defaultCurrency = nextDefaultCurrency;
    _apiVersion = nextApiVersion;
    tzHandler = nextTzHandler;
    final bool usedCachedResponses = OfflineCacheClient.didUseCache;
    if (usedCachedResponses) {
      nextUser.enforceReadOnly();
      log.warning(
        'Sign-in used cached API responses; entering offline read-only mode',
      );
    }
    _signedIn = true;
    _isOfflineSession = usedCachedResponses;
    _offlineScope = offlineScope;
    _transStock = TransStock(
      nextUser.api,
      offlineStore: offlineTransactionStore,
      offlineScope: offlineScope,
      offlineOnly: usedCachedResponses,
    );
    log.finest(() => "notify FireflyService->signIn");
    notifyListeners();

    await storage.write(
      key: _accountStorageKey(accountId, 'api_host'),
      value: host,
    );
    await storage.write(
      key: _accountStorageKey(accountId, 'api_key'),
      value: apiKey,
    );
    if (customHeaders.isNotEmpty) {
      await storage.write(
        key: _accountStorageKey(accountId, 'api_headers'),
        value: encodeCustomHeaders(customHeaders),
      );
    } else {
      await storage.delete(key: _accountStorageKey(accountId, 'api_headers'));
    }
    await storage.write(key: _activeAccountStorageKey, value: accountId);
    await storage.write(
      key: _accountStorageKey(accountId, 'offline_session_metadata'),
      value: jsonEncode(<String, dynamic>{
        'host': host,
        'scope': offlineScope,
        'apiVersion': nextApiVersion.toString(),
        'defaultCurrency': nextDefaultCurrency.toJson(),
        'timezone': serverTimezone,
      }),
    );

    unawaited(syncFullHistory());
    return true;
  }
}

void apiThrowErrorIfEmpty(Response<dynamic> response, BuildContext? context) {
  if (response.isSuccessful && response.body != null) {
    return;
  }
  log.severe("Invalid API response", response.error);
  if (context?.mounted ?? false) {
    throw Exception(
      S.of(context!).errorAPIInvalidResponse(response.error?.toString() ?? ""),
    );
  } else {
    throw Exception("[nocontext] Invalid API response: ${response.error}");
  }
}
