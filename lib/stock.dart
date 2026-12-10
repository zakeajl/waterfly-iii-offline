import 'dart:async';
import 'dart:convert';

import 'package:chopper/chopper.dart' show Response;
import 'package:collection/collection.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stock/stock.dart';
import 'package:waterflyiii/extensions.dart';
import 'package:waterflyiii/offline_cache_client.dart';
import 'package:waterflyiii/offline_transaction_store.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.enums.swagger.dart'
    as enums
    show TransactionTypeFilter;
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

class _OfflineSearch {
  _OfflineSearch();

  DateTime? dateAfter;
  DateTime? dateBefore;
  String? accountId;
  String? currency;
  String? category;
  String? budget;
  String? bill;
  bool noCategory = false;
  bool noBudget = false;
  bool noBill = false;
  final List<String> tags = <String>[];
  String freeText = '';

  static _OfflineSearch parse(String input) {
    final _OfflineSearch result = _OfflineSearch();
    final StringBuffer remaining = StringBuffer();
    int offset = 0;
    final RegExp expression = RegExp(
      r'([a-z_]+):(?:"([^"]*)"|(\S+))',
      caseSensitive: false,
    );
    for (final RegExpMatch match in expression.allMatches(input)) {
      remaining.write(input.substring(offset, match.start));
      offset = match.end;
      final String key = match.group(1)!.toLowerCase();
      final String value = (match.group(2) ?? match.group(3) ?? '').trim();
      switch (key) {
        case 'date_after':
          result.dateAfter = DateTime.tryParse(value);
          break;
        case 'date_before':
          if (value.toLowerCase() == 'today') {
            final DateTime today = DateTime.now();
            result.dateBefore = DateTime(today.year, today.month, today.day);
          } else {
            result.dateBefore = DateTime.tryParse(value);
          }
          break;
        case 'account_id':
          result.accountId = value;
          break;
        case 'currency_is':
          result.currency = value.toUpperCase();
          break;
        case 'category_is':
          result.category = value;
          break;
        case 'has_no_category':
          result.noCategory = value.toLowerCase() == 'true';
          break;
        case 'budget_is':
          result.budget = value;
          break;
        case 'has_no_budget':
          result.noBudget = value.toLowerCase() == 'true';
          break;
        case 'bill_is':
          result.bill = value;
          break;
        case 'has_no_bill':
          result.noBill = value.toLowerCase() == 'true';
          break;
        case 'tag_is':
          result.tags.add(value);
          break;
        default:
          remaining.write(match.group(0));
      }
      remaining.write(' ');
    }
    remaining.write(input.substring(offset));
    result.freeText = remaining.toString().trim().toLowerCase();
    return result;
  }

  bool matches(List<TransactionSplit> splits) {
    if (splits.isEmpty) return false;
    final DateTime date = DateTime(
      splits.first.date.year,
      splits.first.date.month,
      splits.first.date.day,
    );
    if (dateAfter != null && date.isBefore(dateAfter!)) return false;
    if (dateBefore != null && date.isAfter(dateBefore!)) return false;

    if (accountId != null &&
        !splits.any(
          (TransactionSplit split) =>
              split.sourceId == accountId || split.destinationId == accountId,
        )) {
      return false;
    }
    if (currency != null &&
        !splits.any(
          (TransactionSplit split) =>
              split.currencyCode?.toUpperCase() == currency,
        )) {
      return false;
    }
    if (category != null &&
        !splits.any(
          (TransactionSplit split) => split.categoryName == category,
        )) {
      return false;
    }
    if (noCategory &&
        !splits.any(
          (TransactionSplit split) =>
              split.categoryName == null || split.categoryName!.isEmpty,
        )) {
      return false;
    }
    if (budget != null &&
        !splits.any((TransactionSplit split) => split.budgetName == budget)) {
      return false;
    }
    if (noBudget &&
        !splits.any(
          (TransactionSplit split) =>
              split.budgetName == null || split.budgetName!.isEmpty,
        )) {
      return false;
    }
    if (bill != null &&
        !splits.any((TransactionSplit split) => split.billName == bill)) {
      return false;
    }
    if (noBill &&
        !splits.any(
          (TransactionSplit split) =>
              split.billName == null || split.billName!.isEmpty,
        )) {
      return false;
    }
    if (tags.isNotEmpty) {
      final Set<String> transactionTags = splits
          .expand((TransactionSplit split) => split.tags ?? const <String>[])
          .toSet();
      if (!transactionTags.containsAll(tags)) return false;
    }
    if (freeText.isNotEmpty) {
      final String searchable = splits
          .map(
            (TransactionSplit split) => <String>[
              split.description,
              split.sourceName ?? '',
              split.destinationName ?? '',
              split.categoryName ?? '',
              split.budgetName ?? '',
              split.billName ?? '',
              split.notes ?? '',
              split.tags?.join(' ') ?? '',
            ].join(' '),
          )
          .join(' ')
          .toLowerCase();
      if (!searchable.contains(freeText)) return false;
    }
    return true;
  }
}

class TransStockRead {
  final List<TransactionRead> data;
  final Meta$Pagination? pagination;

  TransStockRead(this.data, this.pagination);
}

class TransStockList {
  final List<String> identifiers;
  final Meta$Pagination? pagination;

  TransStockList(this.identifiers, this.pagination);
}

class TransStock with ChangeNotifier {
  final FireflyIii api;
  final OfflineTransactionStore offlineStore;
  final String offlineScope;
  bool offlineOnly;

  late Stock<String, TransactionRead> _singleStock;

  late Stock<String, TransStockList> _getStock;
  late Stock<String, TransStockList> _getAccountStock;
  late Stock<String, TransStockList> _getSearchStock;

  final CachedSourceOfTruth<String, TransactionRead> _singleSoT =
      CachedSourceOfTruth<String, TransactionRead>();
  final CachedSourceOfTruth<String, TransStockList> _listSoT =
      CachedSourceOfTruth<String, TransStockList>();

  TransStock(
    this.api, {
    required this.offlineStore,
    required this.offlineScope,
    this.offlineOnly = false,
  }) {
    _singleStock = Stock<String, TransactionRead>(
      fetcher: Fetcher.ofFuture<String, TransactionRead>((String id) async {
        if (offlineOnly) {
          return _offlineTransactionById(
            id,
            StateError('Offline session uses the local transaction archive'),
          );
        }
        try {
          final Response<TransactionSingle> response = await api
              .v1TransactionsIdGet(id: id);
          if (!response.isSuccessful || response.body == null) {
            throw StateError('Unable to load transaction $id');
          }
          if (OfflineCacheClient.didUseCache) {
            return await _offlineTransactionById(
              id,
              StateError('Offline session uses the local transaction archive'),
            );
          }
          return response.body!.data;
        } catch (error) {
          return _offlineTransactionById(id, error);
        }
      }),
      sourceOfTruth: _singleSoT,
    );
    _getStock = Stock<String, TransStockList>(
      fetcher: Fetcher.ofFuture<String, TransStockList>((String id) async {
        final _getOptions query = .fromJson(jsonDecode(id));
        if (offlineOnly) {
          return _onOfflineGetValue(
            query,
            StateError('Offline session uses the local transaction archive'),
          );
        }
        try {
          final Response<TransactionArray> response = await api
              .v1TransactionsGet(
                xTraceId: query.xTraceId,
                page: query.page,
                limit: query.limit,
                start: query.start,
                end: query.end,
                type: query.type,
              );
          if (OfflineCacheClient.didUseCache) {
            return await _onOfflineGetValue(
              query,
              StateError('Offline session uses the local transaction archive'),
            );
          }
          return await _onAPIValue(response);
        } catch (error) {
          return _onOfflineGetValue(query, error);
        }
      }),
      sourceOfTruth: _listSoT,
    );
    _getAccountStock = Stock<String, TransStockList>(
      fetcher: Fetcher.ofFuture<String, TransStockList>((String id) async {
        final _getOptions query = .fromJson(jsonDecode(id));
        if (offlineOnly) {
          return _onOfflineGetValue(
            query,
            StateError('Offline session uses the local transaction archive'),
            accountId: query.id,
          );
        }
        try {
          final Response<TransactionArray> response = await api
              .v1AccountsIdTransactionsGet(
                xTraceId: query.xTraceId,
                id: query.id,
                page: query.page,
                limit: query.limit,
                start: query.start,
                end: query.end,
                type: query.type,
              );
          if (OfflineCacheClient.didUseCache) {
            return await _onOfflineGetValue(
              query,
              StateError('Offline session uses the local transaction archive'),
              accountId: query.id,
            );
          }
          return await _onAPIValue(response);
        } catch (error) {
          return _onOfflineGetValue(query, error, accountId: query.id);
        }
      }),
      sourceOfTruth: _listSoT,
    );
    _getSearchStock = Stock<String, TransStockList>(
      fetcher: Fetcher.ofFuture<String, TransStockList>((String id) async {
        final _getOptions query = .fromJson(jsonDecode(id));
        if (offlineOnly) {
          return _onOfflineGetValue(
            query,
            StateError('Offline session uses the local transaction archive'),
            searchQuery: query.query,
          );
        }
        try {
          final Response<TransactionArray> response = await api
              .v1SearchTransactionsGet(
                xTraceId: query.xTraceId,
                query: query.query,
                page: query.page,
                limit: query.limit,
              );
          if (OfflineCacheClient.didUseCache) {
            return await _onOfflineGetValue(
              query,
              StateError('Offline session uses the local transaction archive'),
              searchQuery: query.query,
            );
          }
          return await _onAPIValue(response);
        } catch (error) {
          return _onOfflineGetValue(query, error, searchQuery: query.query);
        }
      }),
      sourceOfTruth: _listSoT,
    );
  }

  void enableOfflineOnly() {
    offlineOnly = true;
  }

  Future<TransactionRead> _offlineTransactionById(
    String id,
    Object originalError,
  ) async {
    final List<TransactionRead> archived = await offlineStore
        .loadAllTransactions(scope: offlineScope);
    for (final TransactionRead transaction in archived) {
      if (transaction.id == id) return transaction;
    }
    throw originalError;
  }

  Future<TransStockList> _onOfflineGetValue(
    _getOptions query,
    Object originalError, {
    String? accountId,
    String? searchQuery,
  }) async {
    final List<TransactionRead> archived = await offlineStore
        .loadAllTransactions(scope: offlineScope);
    if (archived.isEmpty) {
      throw originalError;
    }

    final _OfflineSearch? search =
        searchQuery == null || searchQuery.trim().isEmpty
        ? null
        : _OfflineSearch.parse(searchQuery);
    final List<TransactionRead> filtered = archived
        .where((TransactionRead transaction) {
          final List<TransactionSplit> splits =
              transaction.attributes.transactions;
          if (splits.isEmpty) return false;
          if (accountId != null &&
              !splits.any(
                (TransactionSplit split) =>
                    split.sourceId == accountId ||
                    split.destinationId == accountId,
              )) {
            return false;
          }
          if (search != null && !search.matches(splits)) return false;

          final String date = DateFormat(
            'yyyy-MM-dd',
            'en_US',
          ).format(splits.first.date);
          if (query.start != null && date.compareTo(query.start!) < 0) {
            return false;
          }
          if (query.end != null && date.compareTo(query.end!) > 0) {
            return false;
          }
          final String? typeFilter = query.type?.value;
          if (typeFilter == null ||
              typeFilter == 'all' ||
              typeFilter == 'default') {
            return true;
          }
          final Set<String> acceptedTypes = switch (typeFilter) {
            'withdrawal' ||
            'withdrawals' ||
            'expense' => <String>{'withdrawal'},
            'deposit' || 'deposits' || 'income' => <String>{'deposit'},
            'transfer' || 'transfers' => <String>{'transfer'},
            'opening_balance' => <String>{'opening balance'},
            'reconciliation' => <String>{'reconciliation'},
            'special' ||
            'specials' => <String>{'opening balance', 'reconciliation'},
            _ => <String>{typeFilter},
          };
          return splits.any(
            (TransactionSplit split) =>
                acceptedTypes.contains(split.type.value),
          );
        })
        .toList(growable: false);

    final int page = query.page ?? 1;
    final int limit = query.limit ?? 50;
    final int startIndex = (page - 1) * limit;
    final int endIndex = (startIndex + limit).clamp(0, filtered.length).toInt();
    final List<TransactionRead> pageItems = startIndex >= filtered.length
        ? <TransactionRead>[]
        : filtered.sublist(startIndex, endIndex);

    for (final TransactionRead transaction in pageItems) {
      await _singleSoT.write(transaction.id, transaction);
    }

    final Meta$Pagination pagination = Meta$Pagination(
      total: filtered.length,
      count: pageItems.length,
      perPage: limit,
      currentPage: page,
      totalPages: filtered.isEmpty ? 1 : (filtered.length / limit).ceil(),
    );
    return TransStockList(
      pageItems.map((TransactionRead transaction) => transaction.id).toList(),
      pagination,
    );
  }

  FutureOr<TransStockList> _onAPIValue(Response<TransactionArray> response) {
    if (!response.isSuccessful || response.body == null) {
      if (response.error != null && response.error.toString().isNotEmpty) {
        throw Exception("_onAPIValue() call not successful: ${response.error}");
      } else {
        throw Exception("_onAPIValue() call not successful: empty body/error");
      }
    }
    for (TransactionRead element in response.body!.data) {
      _singleSoT.write(element.id, element);
    }
    return TransStockList(
      response.body!.data.map((TransactionRead e) => e.id).toList(),
      response.body!.meta.pagination,
    );
  }

  Future<TransStockRead> get({
    String? xTraceId,
    int? page,
    int? limit,
    String? start,
    String? end,
    enums.TransactionTypeFilter? type,
  }) {
    return _getStock
        .get(
          jsonEncode(
            _getOptions(
              xTraceId: xTraceId,
              page: page,
              limit: limit,
              start: start,
              end: end,
              type: type,
            ),
          ),
        )
        .then(_onGetValue);
  }

  Future<TransStockRead> getAccount({
    String? xTraceId,
    required String id,
    int? page,
    int? limit,
    String? start,
    String? end,
    enums.TransactionTypeFilter? type,
  }) {
    return _getAccountStock
        .get(
          jsonEncode(
            _getOptions(
              xTraceId: xTraceId,
              id: id,
              page: page,
              limit: limit,
              start: start,
              end: end,
              type: type,
            ),
          ),
        )
        .then(_onGetValue);
  }

  Future<TransStockRead> getSearch({
    String? xTraceId,
    required String? query,
    int? page,
    int? limit,
  }) {
    return _getSearchStock
        .get(
          jsonEncode(
            _getOptions(
              xTraceId: xTraceId,
              query: query,
              page: page,
              limit: limit,
            ),
          ),
        )
        .then(_onGetValue);
  }

  FutureOr<TransStockRead> _onGetValue(TransStockList list) async {
    final List<TransactionRead> result = <TransactionRead>[];
    for (String element in list.identifiers) {
      result.add(await _singleStock.get(element));
    }
    return TransStockRead(result, list.pagination);
  }

  void clear() {
    _getStock.clearAll();
    _getAccountStock.clearAll();
    _getSearchStock.clearAll();
    notifyListeners();
  }

  Future<void> setTransaction(TransactionRead transaction) async {
    final TransactionRead? oldTransaction = await _singleSoT
        .reader(transaction.id)
        .first;
    // if no old transaction (= new one) or date has changed, clear cache
    if (oldTransaction == null ||
        oldTransaction.attributes.transactions.first.date !=
            transaction.attributes.transactions.first.date) {
      clear();
    }

    return _singleSoT.write(transaction.id, transaction);
  }
}

// ignore: camel_case_types
class _getOptions {
  final String? xTraceId; // get, getAccount, getSearch
  final int? page; // get, getAccount, getSearch
  final String? start; // get, getAccount
  final String? end; // get, getAccount
  final enums.TransactionTypeFilter? type; // get, getAccount
  final String? id; // getAccount
  final int? limit; // get, getAccount, getSearch
  final String? query; // getSearch

  _getOptions({
    this.xTraceId,
    this.page,
    this.start,
    this.end,
    this.type,
    this.id,
    this.limit,
    this.query,
  });

  _getOptions.fromJson(Map<String, dynamic> json)
    : xTraceId = json['xTraceId'],
      page = json['page'],
      start = json['start'],
      end = json['end'],
      type = enums.TransactionTypeFilter.values.firstWhereOrNull(
        (enums.TransactionTypeFilter e) => e.name == json['type'],
      ),
      id = json['id'],
      limit = json['limit'],
      query = json['query'];

  Map<String, dynamic> toJson() => <String, dynamic>{
    'xTraceId': xTraceId,
    'page': page,
    'start': start,
    'end': end,
    'type': type?.name,
    'id': id,
    'limit': limit,
    'query': query,
  };
}

class CatStock {
  final FireflyIii api;
  final CurrencyRead defaultCurrency;

  late Stock<DateTime, CategoryArray> _stock;
  final CachedSourceOfTruth<DateTime, CategoryArray> _sot =
      CachedSourceOfTruth<DateTime, CategoryArray>();

  CatStock(this.api, this.defaultCurrency) {
    _stock = Stock<DateTime, CategoryArray>(
      fetcher: Fetcher.ofFuture<DateTime, CategoryArray>((DateTime t) async {
        final String startDate = DateFormat(
          'yyyy-MM-dd',
          'en_US',
        ).format(t.copyWith(day: 1));
        final String endDate = DateFormat('yyyy-MM-dd', 'en_US').format(t);

        final Response<InsightGroup> respIncomeCat = await api
            .v1InsightIncomeCategoryGet(start: startDate, end: endDate);
        if (!respIncomeCat.isSuccessful || respIncomeCat.body == null) {
          throw Exception(
            "[stock] Invalid v1InsightIncomeCategoryGet response: ${respIncomeCat.error}",
          );
        }
        final Response<InsightTotal> respIncomeNoCat = await api
            .v1InsightIncomeNoCategoryGet(start: startDate, end: endDate);
        if (!respIncomeNoCat.isSuccessful || respIncomeNoCat.body == null) {
          throw Exception(
            "[stock] Invalid v1InsightIncomeNoCategoryGet response: ${respIncomeNoCat.error}",
          );
        }
        final Response<InsightGroup> respExpenseCat = await api
            .v1InsightExpenseCategoryGet(start: startDate, end: endDate);
        if (!respExpenseCat.isSuccessful || respExpenseCat.body == null) {
          throw Exception(
            "[stock] Invalid v1InsightExpenseCategoryGet response: ${respExpenseCat.error}",
          );
        }
        final Response<InsightTotal> respExpenseNoCat = await api
            .v1InsightExpenseNoCategoryGet(start: startDate, end: endDate);
        if (!respExpenseNoCat.isSuccessful || respExpenseNoCat.body == null) {
          throw Exception(
            "[stock] Invalid v1InsightExpenseNoCategoryGet response: ${respExpenseNoCat.error}",
          );
        }

        final Map<String, CategoryRead> categories = <String, CategoryRead>{};
        for (InsightGroupEntry cat in respIncomeCat.body!) {
          if ((cat.id?.isEmpty ?? true) || (cat.name?.isEmpty ?? true)) {
            continue;
          }

          if (cat.currencyId != defaultCurrency.id) {
            continue;
          }
          if (!categories.containsKey(cat.id)) {
            categories[cat.id!] = CategoryRead(
              id: cat.id!,
              type: "categories",
              attributes: CategoryWithSum(
                name: cat.name!,
                spent: <ArrayEntryWithCurrencyAndSum>[],
                earned: <ArrayEntryWithCurrencyAndSum>[],
              ),
            );
          }
          categories[cat.id!]!.attributes.earned!.add(
            ArrayEntryWithCurrencyAndSum(
              currencyId: cat.currencyId,
              currencyCode: cat.currencyCode,
              currencyDecimalPlaces: defaultCurrency.attributes.decimalPlaces,
              currencySymbol: defaultCurrency.attributes.symbol,
              sum: cat.difference,
            ),
          );
        }
        for (InsightGroupEntry cat in respExpenseCat.body!) {
          if ((cat.id?.isEmpty ?? true) || (cat.name?.isEmpty ?? true)) {
            continue;
          }

          if (cat.currencyId != defaultCurrency.id) {
            continue;
          }
          if (!categories.containsKey(cat.id)) {
            categories[cat.id!] = CategoryRead(
              id: cat.id!,
              type: "categories",
              attributes: CategoryWithSum(
                name: cat.name!,
                spent: <ArrayEntryWithCurrencyAndSum>[],
                earned: <ArrayEntryWithCurrencyAndSum>[],
              ),
            );
          }
          categories[cat.id!]!.attributes.spent!.add(
            ArrayEntryWithCurrencyAndSum(
              currencyId: cat.currencyId,
              currencyCode: cat.currencyCode,
              currencyDecimalPlaces: defaultCurrency.attributes.decimalPlaces,
              currencySymbol: defaultCurrency.attributes.symbol,
              sum: cat.difference,
            ),
          );
        }
        for (InsightTotalEntry cat in respIncomeNoCat.body!) {
          if (cat.currencyId != defaultCurrency.id) {
            continue;
          }
          if (!categories.containsKey("-1")) {
            categories["-1"] = CategoryRead(
              id: "-1",
              type: "no-category",
              attributes: CategoryWithSum(
                name: "L10NNONE",
                spent: <ArrayEntryWithCurrencyAndSum>[],
                earned: <ArrayEntryWithCurrencyAndSum>[],
              ),
            );
          }
          categories["-1"]!.attributes.earned!.add(
            ArrayEntryWithCurrencyAndSum(
              currencyId: cat.currencyId,
              currencyCode: cat.currencyCode,
              currencyDecimalPlaces: defaultCurrency.attributes.decimalPlaces,
              currencySymbol: defaultCurrency.attributes.symbol,
              sum: cat.difference,
            ),
          );
        }
        for (InsightTotalEntry cat in respExpenseNoCat.body!) {
          if (cat.currencyId != defaultCurrency.id) {
            continue;
          }
          if (!categories.containsKey("-1")) {
            categories["-1"] = CategoryRead(
              id: "-1",
              type: "no-category",
              attributes: CategoryWithSum(
                name: "L10NNONE",
                spent: <ArrayEntryWithCurrencyAndSum>[],
                earned: <ArrayEntryWithCurrencyAndSum>[],
              ),
            );
          }
          categories["-1"]!.attributes.spent!.add(
            ArrayEntryWithCurrencyAndSum(
              currencyId: cat.currencyId,
              currencyCode: cat.currencyCode,
              currencyDecimalPlaces: defaultCurrency.attributes.decimalPlaces,
              currencySymbol: defaultCurrency.attributes.symbol,
              sum: cat.difference,
            ),
          );
        }

        categories.forEach((_, CategoryRead c) {
          final CategoryWithSum cs = c.attributes as CategoryWithSum;
          cs.sumEarned = c.attributes.earned!.fold<double>(
            0,
            (double p, ArrayEntryWithCurrencyAndSum e) =>
                p += double.parse(e.sum ?? "0"),
          );
          cs.sumSpent = c.attributes.spent!.fold<double>(
            0,
            (double p, ArrayEntryWithCurrencyAndSum e) =>
                p += double.parse(e.sum ?? "0"),
          );
        });

        return CategoryArray(
          data: categories.values.toList(growable: false),
          meta: const Meta(),
        );
      }),
      sourceOfTruth: _sot,
    );
  }

  Future<CategoryArray> get(DateTime t) => _stock.get(t);
  Future<void> reset() => _stock.clearAll();
}
