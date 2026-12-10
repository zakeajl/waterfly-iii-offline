import 'package:intl/intl.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.enums.swagger.dart'
    as enums;
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

enum SankeyNodeType { revenue, asset, expense, category, budget }

class SankeyNode {
  const SankeyNode({required this.id, required this.name, required this.type});

  final int id;
  final String name;
  final SankeyNodeType type;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'type': type.name,
  };
}

class SankeyLink {
  const SankeyLink({
    required this.source,
    required this.target,
    required this.value,
    required this.currency,
  });

  final int source;
  final int target;
  final double value;
  final String currency;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'source': source,
    'target': target,
    'value': value,
    'currency': currency,
  };
}

class SankeyDiagram {
  const SankeyDiagram({
    required this.nodes,
    required this.links,
    required this.startDate,
    required this.endDate,
    required this.generatedAt,
    required this.currency,
  });

  final List<SankeyNode> nodes;
  final List<SankeyLink> links;
  final String startDate;
  final String endDate;
  final DateTime generatedAt;
  final String currency;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'nodes': nodes.map((SankeyNode node) => node.toJson()).toList(),
    'links': links.map((SankeyLink link) => link.toJson()).toList(),
    'metadata': <String, dynamic>{
      'startDate': startDate,
      'endDate': endDate,
      'generatedAt': generatedAt.toUtc().toIso8601String(),
      'currency': currency,
    },
  };
}

/// Processing options kept in parity with barreeeiroo/Firefly-III-Sankey.
class SankeyOptions {
  const SankeyOptions({
    required this.startDate,
    required this.endDate,
    this.withAccounts = false,
    this.withAssets = false,
    this.includeCategories = true,
    this.includeBudgets = true,
    this.includeAccounts = const <String>[],
    this.excludeAccounts = const <String>[],
    this.includeIncomeCategories = const <String>[],
    this.excludeIncomeCategories = const <String>[],
    this.includeExpenseCategories = const <String>[],
    this.excludeExpenseCategories = const <String>[],
    this.includeBudgetNames = const <String>[],
    this.excludeBudgets = const <String>[],
    this.includeTags = const <String>[],
    this.excludeTags = const <String>[],
    this.minAmountTransaction,
    this.minAmountAccount,
    this.minAccountGroupingAmount,
    this.minCategoryGroupingAmount,
  });

  final DateTime startDate;
  final DateTime endDate;
  final bool withAccounts;
  final bool withAssets;
  final bool includeCategories;
  final bool includeBudgets;
  final List<String> includeAccounts;
  final List<String> excludeAccounts;
  final List<String> includeIncomeCategories;
  final List<String> excludeIncomeCategories;
  final List<String> includeExpenseCategories;
  final List<String> excludeExpenseCategories;
  final List<String> includeBudgetNames;
  final List<String> excludeBudgets;
  final List<String> includeTags;
  final List<String> excludeTags;
  final double? minAmountTransaction;
  final double? minAmountAccount;
  final double? minAccountGroupingAmount;
  final double? minCategoryGroupingAmount;

  void validate() {
    if (endDate.isBefore(startDate)) {
      throw ArgumentError('The end date must not be before the start date.');
    }
    if (includeAccounts.isNotEmpty && excludeAccounts.isNotEmpty) {
      throw ArgumentError(
        'Choose either included or excluded accounts, not both.',
      );
    }
    if (includeIncomeCategories.isNotEmpty &&
        excludeIncomeCategories.isNotEmpty) {
      throw ArgumentError(
        'Choose either included or excluded income categories, not both.',
      );
    }
    if (includeExpenseCategories.isNotEmpty &&
        excludeExpenseCategories.isNotEmpty) {
      throw ArgumentError(
        'Choose either included or excluded expense categories, not both.',
      );
    }
    if (includeBudgetNames.isNotEmpty && excludeBudgets.isNotEmpty) {
      throw ArgumentError(
        'Choose either included or excluded budgets, not both.',
      );
    }
    if (includeTags.isNotEmpty && excludeTags.isNotEmpty) {
      throw ArgumentError(
        'Include tags and exclude tags cannot be used together.',
      );
    }
    if (minAmountAccount != null && !withAccounts) {
      throw ArgumentError(
        'Minimum account amount requires individual accounts.',
      );
    }
    if (minAccountGroupingAmount != null && !withAccounts) {
      throw ArgumentError('Account grouping requires individual accounts.');
    }
  }

  String get startText => DateFormat('yyyy-MM-dd', 'en_US').format(startDate);
  String get endText => DateFormat('yyyy-MM-dd', 'en_US').format(endDate);
}

class SankeyProcessor {
  SankeyProcessor(this.options) {
    options.validate();
  }

  final SankeyOptions options;
  final List<SankeyNode> _nodes = <SankeyNode>[];
  final Map<String, int> _nodeMap = <String, int>{};
  final Map<(int, int, String), double> _flows = <(int, int, String), double>{};

  Set<String> _duplicateAccountNames = <String>{};
  Set<String> _duplicateCategoryNames = <String>{};
  Set<String> _accountConflicts = <String>{};
  Set<String> _categoryConflicts = <String>{};
  Set<String> _budgetConflicts = <String>{};

  SankeyDiagram processTransactions(List<TransactionRead> transactions) {
    _nodes.clear();
    _nodeMap.clear();
    _flows.clear();
    _identifyDuplicateNames(transactions);

    for (final TransactionRead transaction in transactions) {
      for (final TransactionSplit split
          in transaction.attributes.transactions) {
        if (_shouldExclude(split)) continue;
        final double amount = _amount(split);
        if (options.minAmountTransaction != null &&
            amount < options.minAmountTransaction!) {
          continue;
        }

        switch (split.type) {
          case enums.TransactionTypeProperty.withdrawal:
            _processWithdrawal(split);
            break;
          case enums.TransactionTypeProperty.deposit:
            _processDeposit(split);
            break;
          case enums.TransactionTypeProperty.transfer:
            if (options.withAssets) _processTransfer(split);
            break;
          default:
            // Opening balances, reconciliations and unknown types are omitted,
            // matching the upstream Sankey processor.
            break;
        }
      }
    }

    List<SankeyNode> nodes = List<SankeyNode>.of(_nodes);
    List<SankeyLink> links = _buildLinks();
    if (options.minAccountGroupingAmount != null ||
        options.minCategoryGroupingAmount != null) {
      final ({List<SankeyNode> nodes, List<SankeyLink> links}) grouped =
          _groupSmallNodes(
            nodes,
            links,
            options.minAccountGroupingAmount,
            options.minCategoryGroupingAmount,
          );
      nodes = grouped.nodes;
      links = grouped.links;
    }
    if (options.minAmountAccount != null && options.withAccounts) {
      final ({List<SankeyNode> nodes, List<SankeyLink> links}) filtered =
          _filterAccountsByAmount(nodes, links, options.minAmountAccount!);
      nodes = filtered.nodes;
      links = filtered.links;
    }

    return SankeyDiagram(
      nodes: nodes,
      links: links,
      startDate: options.startText,
      endDate: options.endText,
      generatedAt: DateTime.now(),
      currency: _mostCommonCurrency(transactions),
    );
  }

  double _amount(TransactionSplit split) =>
      (double.tryParse(split.amount) ?? 0).abs();

  String _currency(TransactionSplit split) =>
      split.currencyCode?.trim().isNotEmpty == true
      ? split.currencyCode!.trim()
      : 'USD';

  String _accountSource(TransactionSplit split) =>
      split.sourceName?.trim().isNotEmpty == true
      ? split.sourceName!.trim()
      : '[NO SOURCE ACCOUNT]';

  String _accountDestination(TransactionSplit split) =>
      split.destinationName?.trim().isNotEmpty == true
      ? split.destinationName!.trim()
      : '[NO DESTINATION ACCOUNT]';

  String _category(TransactionSplit split) =>
      split.categoryName?.trim().isNotEmpty == true
      ? split.categoryName!.trim()
      : '[NO CATEGORY]';

  String _budget(TransactionSplit split) =>
      split.budgetName?.trim().isNotEmpty == true
      ? split.budgetName!.trim()
      : '[NO BUDGET]';

  bool _shouldExclude(TransactionSplit split) {
    final String source = split.sourceName ?? '';
    final String destination = split.destinationName ?? '';
    final String category = split.categoryName ?? '';
    final String budget = split.budgetName ?? '';
    final List<String> tags = split.tags ?? const <String>[];

    if (options.excludeAccounts.contains(source) ||
        options.excludeAccounts.contains(destination)) {
      return true;
    }
    if (options.includeAccounts.isNotEmpty &&
        !options.includeAccounts.contains(source) &&
        !options.includeAccounts.contains(destination)) {
      return true;
    }
    if (split.type == enums.TransactionTypeProperty.deposit) {
      if (options.excludeIncomeCategories.contains(category)) return true;
      if (options.includeIncomeCategories.isNotEmpty &&
          !options.includeIncomeCategories.contains(category)) {
        return true;
      }
    }
    if (split.type == enums.TransactionTypeProperty.withdrawal) {
      if (options.excludeExpenseCategories.contains(category)) return true;
      if (options.includeExpenseCategories.isNotEmpty &&
          !options.includeExpenseCategories.contains(category)) {
        return true;
      }
    }
    if (options.excludeBudgets.contains(budget)) return true;
    if (options.includeBudgetNames.isNotEmpty &&
        !options.includeBudgetNames.contains(budget)) {
      return true;
    }
    if (options.includeTags.isNotEmpty &&
        !tags.any(options.includeTags.contains)) {
      return true;
    }
    if (options.excludeTags.isNotEmpty &&
        tags.any(options.excludeTags.contains)) {
      return true;
    }
    final DateTime date = split.date;
    final DateTime day = DateTime(date.year, date.month, date.day);
    final DateTime start = DateTime(
      options.startDate.year,
      options.startDate.month,
      options.startDate.day,
    );
    final DateTime end = DateTime(
      options.endDate.year,
      options.endDate.month,
      options.endDate.day,
    );
    return day.isBefore(start) || day.isAfter(end);
  }

  void _identifyDuplicateNames(List<TransactionRead> transactions) {
    final Set<String> revenueAccounts = <String>{};
    final Set<String> expenseAccounts = <String>{};
    final Set<String> revenueCategories = <String>{};
    final Set<String> expenseCategories = <String>{};
    final Set<String> budgets = <String>{};

    for (final TransactionRead transaction in transactions) {
      for (final TransactionSplit split
          in transaction.attributes.transactions) {
        if (_shouldExclude(split)) continue;
        if (options.minAmountTransaction != null &&
            _amount(split) < options.minAmountTransaction!) {
          continue;
        }
        if (split.type == enums.TransactionTypeProperty.transfer) continue;

        if (split.type == enums.TransactionTypeProperty.deposit) {
          revenueAccounts.add(_accountSource(split));
          if (split.categoryName?.isNotEmpty ?? false) {
            revenueCategories.add(split.categoryName!);
          }
        } else if (split.type == enums.TransactionTypeProperty.withdrawal) {
          expenseAccounts.add(_accountDestination(split));
          if (split.categoryName?.isNotEmpty ?? false) {
            expenseCategories.add(split.categoryName!);
          }
          if (split.budgetName?.isNotEmpty ?? false) {
            budgets.add(split.budgetName!);
          }
        }
      }
    }

    _duplicateAccountNames = revenueAccounts.intersection(expenseAccounts);
    _duplicateCategoryNames = revenueCategories.intersection(expenseCategories);
    final Set<String> allAccounts = <String>{
      ...revenueAccounts,
      ...expenseAccounts,
    };
    final Set<String> allCategories = <String>{
      ...revenueCategories,
      ...expenseCategories,
    };
    _accountConflicts = allAccounts
        .where(
          (String name) =>
              budgets.contains(name) || allCategories.contains(name),
        )
        .toSet();
    _categoryConflicts = allCategories
        .where(
          (String name) => allAccounts.contains(name) || budgets.contains(name),
        )
        .toSet();
    _budgetConflicts = budgets
        .where(
          (String name) =>
              allAccounts.contains(name) || allCategories.contains(name),
        )
        .toSet();
  }

  int _node(String name, SankeyNodeType type) {
    final String key = '${type.name}:$name';
    final int? existing = _nodeMap[key];
    if (existing != null) return existing;
    final int id = _nodes.length;
    _nodes.add(SankeyNode(id: id, name: name, type: type));
    _nodeMap[key] = id;
    return id;
  }

  void _addFlow(int source, int target, double amount, String currency) {
    final (int, int, String) key = (source, target, currency);
    _flows[key] = (_flows[key] ?? 0) + amount;
  }

  String _categoryName(TransactionSplit split, {required bool income}) {
    final String name = _category(split);
    final String marker = _categoryConflicts.contains(name) ? '(C) ' : '';
    if (_duplicateCategoryNames.contains(name) || name == '[NO CATEGORY]') {
      return '$marker$name ${income ? '(+)' : '(-)'}';
    }
    return '$marker$name';
  }

  String _budgetName(TransactionSplit split) {
    final String name = _budget(split);
    return '${_budgetConflicts.contains(name) ? '(B) ' : ''}$name';
  }

  String _revenueAccountName(TransactionSplit split) {
    final String name = _accountSource(split);
    final String marker = _accountConflicts.contains(name) ? '(A) ' : '';
    return '${marker}$name${_duplicateAccountNames.contains(name) ? ' (+)' : ''}';
  }

  String _expenseAccountName(TransactionSplit split) {
    final String name = _accountDestination(split);
    final String marker = _accountConflicts.contains(name) ? '(A) ' : '';
    return '${marker}$name${_duplicateAccountNames.contains(name) ? ' (-)' : ''}';
  }

  void _processWithdrawal(TransactionSplit split) {
    final double amount = _amount(split);
    final int source = options.withAssets
        ? _node('${_accountSource(split)} (-)', SankeyNodeType.asset)
        : _node('All Funds', SankeyNodeType.asset);

    final bool hasBudget = options.includeBudgets;
    final bool hasCategory = options.includeCategories;
    final bool showAccount = options.withAccounts;

    final int finalDestination;
    if (showAccount) {
      finalDestination = _node(
        _expenseAccountName(split),
        SankeyNodeType.expense,
      );
    } else if (hasCategory) {
      finalDestination = _node(
        _categoryName(split, income: false),
        SankeyNodeType.category,
      );
    } else if (hasBudget) {
      finalDestination = _node(_budgetName(split), SankeyNodeType.budget);
    } else {
      finalDestination = _node(
        _expenseAccountName(split),
        SankeyNodeType.expense,
      );
    }

    if (hasBudget && hasCategory && showAccount) {
      final int budget = _node(_budgetName(split), SankeyNodeType.budget);
      final int category = _node(
        _categoryName(split, income: false),
        SankeyNodeType.category,
      );
      _addFlow(source, budget, amount, _currency(split));
      _addFlow(budget, category, amount, _currency(split));
      _addFlow(category, finalDestination, amount, _currency(split));
    } else if (hasBudget && hasCategory) {
      final int budget = _node(_budgetName(split), SankeyNodeType.budget);
      _addFlow(source, budget, amount, _currency(split));
      _addFlow(budget, finalDestination, amount, _currency(split));
    } else if (hasBudget && showAccount) {
      final int budget = _node(_budgetName(split), SankeyNodeType.budget);
      _addFlow(source, budget, amount, _currency(split));
      _addFlow(budget, finalDestination, amount, _currency(split));
    } else if (hasCategory && showAccount) {
      final int category = _node(
        _categoryName(split, income: false),
        SankeyNodeType.category,
      );
      _addFlow(source, category, amount, _currency(split));
      _addFlow(category, finalDestination, amount, _currency(split));
    } else {
      _addFlow(source, finalDestination, amount, _currency(split));
    }
  }

  void _processDeposit(TransactionSplit split) {
    final double amount = _amount(split);
    final int destination = options.withAssets
        ? _node('${_accountDestination(split)} (+)', SankeyNodeType.asset)
        : _node('All Funds', SankeyNodeType.asset);
    final bool hasCategory = options.includeCategories;
    final bool showAccount = options.withAccounts;

    if (showAccount && hasCategory) {
      final int revenue = _node(
        _revenueAccountName(split),
        SankeyNodeType.revenue,
      );
      final int category = _node(
        _categoryName(split, income: true),
        SankeyNodeType.category,
      );
      _addFlow(revenue, category, amount, _currency(split));
      _addFlow(category, destination, amount, _currency(split));
    } else if (showAccount) {
      final int revenue = _node(
        _revenueAccountName(split),
        SankeyNodeType.revenue,
      );
      _addFlow(revenue, destination, amount, _currency(split));
    } else if (hasCategory) {
      final int category = _node(
        _categoryName(split, income: true),
        SankeyNodeType.category,
      );
      _addFlow(category, destination, amount, _currency(split));
    } else {
      final int revenue = _node(
        _revenueAccountName(split),
        SankeyNodeType.revenue,
      );
      _addFlow(revenue, destination, amount, _currency(split));
    }
  }

  void _processTransfer(TransactionSplit split) {
    final int source = _node(
      '${_accountSource(split)} (+)',
      SankeyNodeType.asset,
    );
    final int destination = _node(
      '${_accountDestination(split)} (-)',
      SankeyNodeType.asset,
    );
    _addFlow(source, destination, _amount(split), _currency(split));
  }

  List<SankeyLink> _buildLinks() {
    final List<SankeyLink> links = _flows.entries.map((entry) {
      final (int source, int target, String currency) = entry.key;
      return SankeyLink(
        source: source,
        target: target,
        value: (entry.value * 100).roundToDouble() / 100,
        currency: currency,
      );
    }).toList();
    links.sort((SankeyLink a, SankeyLink b) => b.value.compareTo(a.value));
    return links;
  }

  String _mostCommonCurrency(List<TransactionRead> transactions) {
    final Map<String, int> counts = <String, int>{};
    final DateTime start = DateTime(
      options.startDate.year,
      options.startDate.month,
      options.startDate.day,
    );
    final DateTime end = DateTime(
      options.endDate.year,
      options.endDate.month,
      options.endDate.day,
    );
    for (final TransactionRead transaction in transactions) {
      for (final TransactionSplit split
          in transaction.attributes.transactions) {
        final DateTime date = DateTime(
          split.date.year,
          split.date.month,
          split.date.day,
        );
        if (date.isBefore(start) || date.isAfter(end)) continue;
        final String currency = _currency(split);
        counts[currency] = (counts[currency] ?? 0) + 1;
      }
    }
    String mostCommon = 'USD';
    int maxCount = 0;
    counts.forEach((String currency, int count) {
      if (count > maxCount) {
        mostCommon = currency;
        maxCount = count;
      }
    });
    return mostCommon;
  }

  ({List<SankeyNode> nodes, List<SankeyLink> links}) _groupSmallNodes(
    List<SankeyNode> nodes,
    List<SankeyLink> links,
    double? minAccountAmount,
    double? minCategoryAmount,
  ) {
    final Map<int, double> totals = <int, double>{};
    for (final SankeyLink link in links) {
      final SankeyNode source = nodes[link.source];
      final SankeyNode target = nodes[link.target];
      if (source.type == SankeyNodeType.revenue) {
        totals[link.source] = (totals[link.source] ?? 0) + link.value;
      }
      if (target.type == SankeyNodeType.expense) {
        totals[link.target] = (totals[link.target] ?? 0) + link.value;
      }
      if (source.type == SankeyNodeType.category) {
        totals[link.source] = (totals[link.source] ?? 0) + link.value;
      }
      if (target.type == SankeyNodeType.category) {
        totals[link.target] = (totals[link.target] ?? 0) + link.value;
      }
    }

    final Set<int> grouped = <int>{};
    totals.forEach((int id, double total) {
      final SankeyNode node = nodes[id];
      if (minAccountAmount != null &&
          (node.type == SankeyNodeType.revenue ||
              node.type == SankeyNodeType.expense) &&
          total < minAccountAmount) {
        grouped.add(id);
      }
      if (minCategoryAmount != null &&
          node.type == SankeyNodeType.category &&
          total < minCategoryAmount) {
        grouped.add(id);
      }
    });
    if (grouped.isEmpty) return (nodes: nodes, links: links);

    final Map<int, int> mapping = <int, int>{};
    final List<SankeyNode> nextNodes = <SankeyNode>[];
    final Map<String, int> otherIds = <String, int>{};

    int addOther(String key, String name, SankeyNodeType type) {
      return otherIds.putIfAbsent(key, () {
        final int id = nextNodes.length;
        nextNodes.add(SankeyNode(id: id, name: name, type: type));
        return id;
      });
    }

    for (final SankeyNode node in nodes) {
      if (!grouped.contains(node.id)) {
        final int id = nextNodes.length;
        nextNodes.add(SankeyNode(id: id, name: node.name, type: node.type));
        mapping[node.id] = id;
      } else {
        switch (node.type) {
          case SankeyNodeType.revenue:
            mapping[node.id] = addOther(
              'revenue',
              '[OTHER ACCOUNTS] (+)',
              SankeyNodeType.revenue,
            );
            break;
          case SankeyNodeType.expense:
            mapping[node.id] = addOther(
              'expense',
              '[OTHER ACCOUNTS] (-)',
              SankeyNodeType.expense,
            );
            break;
          case SankeyNodeType.category:
            final bool income = node.name.contains(' (+)');
            mapping[node.id] = addOther(
              income ? 'categoryIncome' : 'categoryExpense',
              income ? '[OTHER CATEGORIES] (+)' : '[OTHER CATEGORIES] (-)',
              SankeyNodeType.category,
            );
          default:
            mapping[node.id] = node.id;
        }
      }
    }

    final Map<(int, int, String), double> aggregation =
        <(int, int, String), double>{};
    for (final SankeyLink link in links) {
      final int? source = mapping[link.source];
      final int? target = mapping[link.target];
      if (source == null || target == null) continue;
      final (int, int, String) key = (source, target, link.currency);
      aggregation[key] = (aggregation[key] ?? 0) + link.value;
    }

    final List<SankeyLink> nextLinks = aggregation.entries.map((entry) {
      final (int source, int target, String currency) = entry.key;
      return SankeyLink(
        source: source,
        target: target,
        value: (entry.value * 100).roundToDouble() / 100,
        currency: currency,
      );
    }).toList();
    nextLinks.sort((SankeyLink a, SankeyLink b) => b.value.compareTo(a.value));

    final Set<int> used = nextLinks
        .expand((SankeyLink link) => <int>[link.source, link.target])
        .toSet();
    final List<SankeyNode> finalNodes = <SankeyNode>[];
    final Map<int, int> finalMap = <int, int>{};
    for (final SankeyNode node in nextNodes) {
      if (otherIds.values.contains(node.id) && !used.contains(node.id))
        continue;
      final int id = finalNodes.length;
      finalNodes.add(SankeyNode(id: id, name: node.name, type: node.type));
      finalMap[node.id] = id;
    }
    final List<SankeyLink> finalLinks = nextLinks
        .map(
          (SankeyLink link) => SankeyLink(
            source: finalMap[link.source]!,
            target: finalMap[link.target]!,
            value: link.value,
            currency: link.currency,
          ),
        )
        .toList();
    return (nodes: finalNodes, links: finalLinks);
  }

  ({List<SankeyNode> nodes, List<SankeyLink> links}) _filterAccountsByAmount(
    List<SankeyNode> nodes,
    List<SankeyLink> links,
    double minimum,
  ) {
    final Map<int, double> totals = <int, double>{};
    for (final SankeyLink link in links) {
      final SankeyNode source = nodes[link.source];
      final SankeyNode target = nodes[link.target];
      if (source.type == SankeyNodeType.revenue) {
        totals[link.source] = (totals[link.source] ?? 0) + link.value;
      }
      if (target.type == SankeyNodeType.expense) {
        totals[link.target] = (totals[link.target] ?? 0) + link.value;
      }
    }
    final Set<int> remove = totals.entries
        .where((MapEntry<int, double> entry) => entry.value < minimum)
        .map((MapEntry<int, double> entry) => entry.key)
        .toSet();
    final List<SankeyLink> filteredLinks = links.where((SankeyLink link) {
      return !((nodes[link.source].type == SankeyNodeType.revenue &&
              remove.contains(link.source)) ||
          (nodes[link.target].type == SankeyNodeType.expense &&
              remove.contains(link.target)));
    }).toList();
    final Set<int> referenced = filteredLinks
        .expand((SankeyLink link) => <int>[link.source, link.target])
        .toSet();
    final List<SankeyNode> filteredNodes = <SankeyNode>[];
    final Map<int, int> mapping = <int, int>{};
    for (final SankeyNode node in nodes) {
      if (!referenced.contains(node.id)) continue;
      final int id = filteredNodes.length;
      filteredNodes.add(SankeyNode(id: id, name: node.name, type: node.type));
      mapping[node.id] = id;
    }
    final List<SankeyLink> remapped = filteredLinks
        .map(
          (SankeyLink link) => SankeyLink(
            source: mapping[link.source]!,
            target: mapping[link.target]!,
            value: link.value,
            currency: link.currency,
          ),
        )
        .toList();
    return (nodes: filteredNodes, links: remapped);
  }
}
