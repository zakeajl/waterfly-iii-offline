import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lzstring/lzstring.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:waterflyiii/auth.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.enums.swagger.dart'
    as enums;

import 'processor.dart';

class SankeyPage extends StatefulWidget {
  const SankeyPage({super.key});

  @override
  State<SankeyPage> createState() => _SankeyPageState();
}

class _SankeyPageState extends State<SankeyPage> {
  late DateTime _startDate;
  late DateTime _endDate;
  late final TextEditingController _startDateInput;
  late final TextEditingController _endDateInput;

  bool _accountsIncludeMode = false;
  bool _incomeCategoriesIncludeMode = false;
  bool _expenseCategoriesIncludeMode = false;
  bool _budgetsIncludeMode = false;
  bool _tagsIncludeMode = true;

  bool _withAccounts = false;
  bool _withAssets = false;
  bool _includeCategories = true;
  bool _includeBudgets = true;
  bool _loading = false;
  bool _loadingFilters = false;
  bool _showOptionsInline = false;
  String? _editingDateField;
  late DateTime _calendarMonth;
  String? _expandedFilterKind;
  List<String> _availableFilterNames = <String>[];
  Set<String> _selectedFilterNames = <String>{};
  String? _generatedFlowText;

  String? _error;
  String? _status;
  int _sessionGeneration = -1;
  String? _accountId;

  final TextEditingController _includeAccounts = TextEditingController();
  final TextEditingController _includeIncomeCategories =
      TextEditingController();
  final TextEditingController _includeExpenseCategories =
      TextEditingController();
  final TextEditingController _includeBudgetNames = TextEditingController();
  final TextEditingController _excludeAccounts = TextEditingController();
  final TextEditingController _excludeIncomeCategories =
      TextEditingController();
  final TextEditingController _excludeExpenseCategories =
      TextEditingController();
  final TextEditingController _excludeBudgets = TextEditingController();
  final TextEditingController _includeTags = TextEditingController();
  final TextEditingController _excludeTags = TextEditingController();
  final TextEditingController _minTransaction = TextEditingController();
  final TextEditingController _minAccount = TextEditingController();
  final TextEditingController _groupAccounts = TextEditingController();
  final TextEditingController _groupCategories = TextEditingController();
  final TextEditingController _sankeyMaticUrl = TextEditingController(
    text: 'https://sankeymatic.com',
  );

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _startDate = DateTime(now.year, now.month);
    _endDate = DateTime(now.year, now.month + 1, 0);
    _calendarMonth = DateTime(now.year, now.month);
    _startDateInput = TextEditingController(text: _date(_startDate));
    _endDateInput = TextEditingController(text: _date(_endDate));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final FireflyService firefly = context.watch<FireflyService>();
    final int generation = firefly.sessionGeneration;
    final String accountId = firefly.currentAccountId;

    if (_sessionGeneration == -1) {
      _sessionGeneration = generation;
      _accountId = accountId;
      return;
    }

    if (_sessionGeneration != generation || _accountId != accountId) {
      _sessionGeneration = generation;
      _accountId = accountId;
      _resetForAccountChange();
    }
  }

  void _resetForAccountChange() {
    _accountsIncludeMode = false;
    _incomeCategoriesIncludeMode = false;
    _expenseCategoriesIncludeMode = false;
    _budgetsIncludeMode = false;
    _tagsIncludeMode = true;
    _withAccounts = false;
    _withAssets = false;
    _includeCategories = true;
    _includeBudgets = true;
    _loading = false;
    _loadingFilters = false;
    _showOptionsInline = false;
    _editingDateField = null;
    _expandedFilterKind = null;
    _availableFilterNames = <String>[];
    _selectedFilterNames = <String>{};
    _generatedFlowText = null;
    _error = null;
    _status = null;
    for (final TextEditingController controller in <TextEditingController>[
      _includeAccounts,
      _includeIncomeCategories,
      _includeExpenseCategories,
      _includeBudgetNames,
      _excludeAccounts,
      _excludeIncomeCategories,
      _excludeExpenseCategories,
      _excludeBudgets,
      _includeTags,
      _excludeTags,
      _minTransaction,
      _minAccount,
      _groupAccounts,
      _groupCategories,
    ]) {
      controller.clear();
    }
  }

  @override
  void dispose() {
    _startDateInput.dispose();
    _endDateInput.dispose();
    _includeAccounts.dispose();
    _includeIncomeCategories.dispose();
    _includeExpenseCategories.dispose();
    _includeBudgetNames.dispose();
    _excludeAccounts.dispose();
    _excludeIncomeCategories.dispose();
    _excludeExpenseCategories.dispose();
    _excludeBudgets.dispose();
    _includeTags.dispose();
    _excludeTags.dispose();
    _minTransaction.dispose();
    _minAccount.dispose();
    _groupAccounts.dispose();
    _groupCategories.dispose();
    _sankeyMaticUrl.dispose();
    super.dispose();
  }

  String _date(DateTime value) =>
      DateFormat('dd/MM/yyyy', 'en_US').format(value);

  List<String> _list(TextEditingController controller) => controller.text
      .split(',')
      .map((String value) => value.trim())
      .where((String value) => value.isNotEmpty)
      .toList();

  double? _number(TextEditingController controller) {
    final String value = controller.text.trim();
    if (value.isEmpty) return null;
    final double? parsed = double.tryParse(value.replaceAll(',', '.'));
    if (parsed == null || parsed < 0) {
      throw FormatException('Invalid positive number: $value');
    }
    return parsed == 0 ? null : parsed;
  }

  DateTime _parseDateInput(TextEditingController controller, String label) {
    try {
      return DateFormat('dd/MM/yyyy').parseStrict(controller.text.trim());
    } on FormatException {
      throw FormatException(
        '$label must use DD/MM/YYYY (for example, 03/12/2026).',
      );
    }
  }

  void _readDateRange() {
    final DateTime start = _parseDateInput(_startDateInput, 'Start date');
    final DateTime end = _parseDateInput(_endDateInput, 'End date');
    if (end.isBefore(start)) {
      throw const FormatException('End date must be on or after start date.');
    }
    _startDate = start;
    _endDate = end;
  }

  // The date control opens a compact, in-page calendar built from buttons.
  Widget _dateInput(String label, TextEditingController controller) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final DateTime current = identical(controller, _startDateInput)
        ? _startDate
        : _endDate;
    return OutlinedButton(
      onPressed: () {
        setState(() {
          if (_editingDateField == label) {
            _editingDateField = null;
          } else {
            _editingDateField = label;
            _calendarMonth = DateTime(current.year, current.month);
          }
        });
      },
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        minimumSize: const Size(0, 76),
        side: BorderSide(color: colors.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label, style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 5),
                Text(
                  controller.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.calendar_month, color: colors.primary, size: 22),
        ],
      ),
    );
  }

  // Compact calendar made from ordinary Flutter buttons. It avoids the
  // stock CalendarDatePicker surface that appeared as a blank block on device.
  Widget _inlineDatePicker() {
    final String? field = _editingDateField;
    if (field == null) return const SizedBox.shrink();

    final bool isStart = field == 'Start date';
    final DateTime selectedDate = isStart ? _startDate : _endDate;
    final DateTime month = _calendarMonth;
    final ColorScheme colors = Theme.of(context).colorScheme;
    final int firstWeekday = DateTime(month.year, month.month, 1).weekday - 1;
    final int daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final int cellCount = ((firstWeekday + daysInMonth + 6) ~/ 7) * 7;
    final bool canGoPrevious = month.year > 2000 || month.month > 1;
    final bool canGoNext = month.year < 2100 || month.month < 12;
    const List<String> weekdays = <String>['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                IconButton(
                  tooltip: 'Previous month',
                  onPressed: canGoPrevious
                      ? () => setState(() {
                          _calendarMonth = DateTime(
                            month.year,
                            month.month - 1,
                          );
                        })
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      DateFormat('MMMM yyyy', 'en_US').format(month),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  onPressed: canGoNext
                      ? () => setState(() {
                          _calendarMonth = DateTime(
                            month.year,
                            month.month + 1,
                          );
                        })
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Row(
              children: weekdays
                  .map(
                    (String day) => Expanded(
                      child: Center(
                        child: Text(
                          day,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: (cellCount ~/ 7) * 40.0,
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisExtent: 40,
                ),
                itemCount: cellCount,
                itemBuilder: (BuildContext context, int index) {
                  final int day = index - firstWeekday + 1;
                  if (day < 1 || day > daysInMonth) {
                    return const SizedBox.shrink();
                  }
                  final DateTime date = DateTime(month.year, month.month, day);
                  final bool isSelected =
                      date.year == selectedDate.year &&
                      date.month == selectedDate.month &&
                      date.day == selectedDate.day;
                  return Padding(
                    padding: const EdgeInsets.all(2),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 0),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: const CircleBorder(),
                        backgroundColor: isSelected
                            ? colors.primaryContainer
                            : null,
                        foregroundColor: isSelected
                            ? colors.onPrimaryContainer
                            : null,
                      ),
                      onPressed: () {
                        setState(() {
                          if (isStart) {
                            _startDate = date;
                            _startDateInput.text = _date(date);
                            if (_endDate.isBefore(date)) {
                              _endDate = date;
                              _endDateInput.text = _date(date);
                            }
                          } else {
                            _endDate = date;
                            _endDateInput.text = _date(date);
                            if (date.isBefore(_startDate)) {
                              _startDate = date;
                              _startDateInput.text = _date(date);
                            }
                          }
                          _editingDateField = null;
                          _generatedFlowText = null;
                          _status = null;
                          _error = null;
                        });
                      },
                      child: Text('$day'),
                    ),
                  );
                },
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _editingDateField = null),
                child: const Text('Close calendar'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _setPeriod(String period) {
    final DateTime now = DateTime.now();
    setState(() {
      switch (period) {
        case 'month':
          _startDate = DateTime(now.year, now.month);
          _endDate = DateTime(now.year, now.month + 1, 0);
          break;
        case 'year':
          _startDate = DateTime(now.year);
          _endDate = DateTime(now.year, 12, 31);
          break;
        case 'quarter':
          final int quarter = ((now.month - 1) ~/ 3);
          final int month = quarter * 3 + 1;
          _startDate = DateTime(now.year, month);
          _endDate = DateTime(now.year, month + 3, 0);
          break;
      }
      _startDateInput.text = _date(_startDate);
      _endDateInput.text = _date(_endDate);
      _status = null;
      _error = null;
      _generatedFlowText = null;
    });
  }

  Future<List<TransactionRead>> _loadTransactionsForGeneration(
    FireflyService firefly,
  ) async {
    final String accountId = firefly.currentAccountId;
    final int sessionGeneration = firefly.sessionGeneration;
    final String? scope = firefly.offlineScope;
    final bool offlineOnly = firefly.isOfflineSession || !firefly.hasApi;
    final FireflyIii? api = firefly.hasApi ? firefly.api : null;

    void ensureSameAccount() {
      if (firefly.currentAccountId != accountId ||
          firefly.sessionGeneration != sessionGeneration) {
        throw StateError('The active Firefly III account changed.');
      }
    }

    Future<List<TransactionRead>> loadOfflineArchive() async {
      ensureSameAccount();
      if (scope == null) return <TransactionRead>[];
      final List<TransactionRead> archived = await firefly
          .offlineTransactionStore
          .loadAllTransactions(scope: scope);
      ensureSameAccount();
      return archived;
    }

    if (offlineOnly) {
      final List<TransactionRead> archived = await loadOfflineArchive();
      if (archived.isNotEmpty) return archived;
      throw StateError(
        'No complete offline transaction archive is available. '
        'Reconnect to Firefly III and finish the full-history sync in Settings.',
      );
    }

    // Keep using the API handle and archive scope captured for this profile.
    // Never ask FireflyService for its current API again inside this operation.
    try {
      const int pageSize = 100;
      final List<TransactionRead> downloaded = <TransactionRead>[];
      int page = 1;
      while (true) {
        ensureSameAccount();
        final response = await api!.v1TransactionsGet(
          page: page,
          limit: pageSize,
          start: DateFormat('yyyy-MM-dd').format(_startDate),
          end: DateFormat('yyyy-MM-dd').format(_endDate),
          type: .all,
        );
        ensureSameAccount();
        if (!response.isSuccessful || response.body == null) {
          throw StateError(
            'Firefly III could not load transactions (HTTP ${response.statusCode}).',
          );
        }
        final List<TransactionRead> batch = response.body!.data;
        downloaded.addAll(batch);
        if (mounted &&
            firefly.currentAccountId == accountId &&
            firefly.sessionGeneration == sessionGeneration) {
          setState(() {
            _status = 'Loading transactions: ${downloaded.length}…';
          });
        }
        final int? totalPages = response.body!.meta.pagination?.totalPages;
        if (batch.isEmpty ||
            (totalPages != null && page >= totalPages) ||
            (totalPages == null && batch.length < pageSize)) {
          break;
        }
        page++;
        if (page > 10000) {
          throw StateError('Transaction pagination exceeded the safety limit.');
        }
      }
      ensureSameAccount();
      return downloaded;
    } catch (error) {
      ensureSameAccount();
      final String description = error.toString().toLowerCase();
      final bool networkUnavailable =
          firefly.isOfflineSession ||
          description.contains('socketexception') ||
          description.contains('handshakeexception') ||
          description.contains('clientexception') ||
          description.contains('connection refused') ||
          description.contains('connection reset') ||
          description.contains('failed host lookup') ||
          description.contains('network is unreachable') ||
          description.contains('timed out');
      if (networkUnavailable) {
        final List<TransactionRead> archived = await loadOfflineArchive();
        if (archived.isNotEmpty) {
          if (mounted &&
              firefly.currentAccountId == accountId &&
              firefly.sessionGeneration == sessionGeneration) {
            setState(() {
              _status =
                  'Firefly III is unavailable. Using the last encrypted offline snapshot.';
            });
          }
          return archived;
        }
      }
      rethrow;
    }
  }

  Future<void> _generateAndOpenSankeyMatic() async {
    if (_loading) return;
    final FireflyService firefly = context.read<FireflyService>();
    final String accountId = firefly.currentAccountId;
    final int sessionGeneration = firefly.sessionGeneration;
    bool sameSession() =>
        mounted &&
        firefly.currentAccountId == accountId &&
        firefly.sessionGeneration == sessionGeneration;
    try {
      _readDateRange();
    } on FormatException catch (error) {
      setState(() {
        _error = error.message.toString();
        _status = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _generatedFlowText = null;
      _status = 'Loading transactions for the selected period…';
    });

    try {
      final List<TransactionRead> transactions =
          await _loadTransactionsForGeneration(firefly);
      if (!sameSession()) return;
      if (transactions.isEmpty) {
        throw StateError(
          'There are no transactions in the selected date range.',
        );
      }

      final SankeyOptions options = SankeyOptions(
        startDate: _startDate,
        endDate: _endDate,
        withAccounts: _withAccounts,
        withAssets: _withAssets,
        includeCategories: _includeCategories,
        includeBudgets: _includeBudgets,
        includeAccounts: _accountsIncludeMode
            ? _list(_includeAccounts)
            : const <String>[],
        excludeAccounts: _accountsIncludeMode
            ? const <String>[]
            : _list(_excludeAccounts),
        includeIncomeCategories: _incomeCategoriesIncludeMode
            ? _list(_includeIncomeCategories)
            : const <String>[],
        excludeIncomeCategories: _incomeCategoriesIncludeMode
            ? const <String>[]
            : _list(_excludeIncomeCategories),
        includeExpenseCategories: _expenseCategoriesIncludeMode
            ? _list(_includeExpenseCategories)
            : const <String>[],
        excludeExpenseCategories: _expenseCategoriesIncludeMode
            ? const <String>[]
            : _list(_excludeExpenseCategories),
        includeBudgetNames: _budgetsIncludeMode
            ? _list(_includeBudgetNames)
            : const <String>[],
        excludeBudgets: _budgetsIncludeMode
            ? const <String>[]
            : _list(_excludeBudgets),
        includeTags: _tagsIncludeMode ? _list(_includeTags) : const <String>[],
        excludeTags: _tagsIncludeMode ? const <String>[] : _list(_excludeTags),
        minAmountTransaction: _number(_minTransaction),
        minAmountAccount: _number(_minAccount),
        minAccountGroupingAmount: _number(_groupAccounts),
        minCategoryGroupingAmount: _number(_groupCategories),
      );

      final SankeyDiagram diagram = SankeyProcessor(
        options,
      ).processTransactions(transactions);
      if (diagram.links.isEmpty) {
        throw StateError(
          'No flows were found. Check the selected period and filters.',
        );
      }
      if (!mounted) return;
      setState(() {
        _generatedFlowText = _formatFlowText(diagram);
        _status =
            'Prepared ${diagram.links.length} flows from ${transactions.length} transactions. Opening SankeyMATIC…';
      });

      final bool opened = await _openSankeyMatic(diagram);
      if (!sameSession()) return;
      setState(() {
        _status = opened
            ? 'SankeyMATIC opened with your filtered diagram.'
            : 'Diagram prepared. Opening was cancelled.';
      });
    } on FormatException catch (error) {
      if (sameSession()) {
        setState(() {
          _error = error.message.toString();
          _status = null;
        });
      }
    } on ArgumentError catch (error) {
      if (sameSession()) {
        setState(() {
          _error = error.message?.toString() ?? error.toString();
          _status = null;
        });
      }
    } catch (error) {
      if (sameSession()) {
        setState(() {
          _error = error.toString();
          _status = null;
        });
      }
    } finally {
      if (sameSession()) setState(() => _loading = false);
    }
  }

  String _formatFlowText(SankeyDiagram diagram) {
    final Map<int, SankeyNode> nodes = <int, SankeyNode>{
      for (final SankeyNode node in diagram.nodes) node.id: node,
    };
    final StringBuffer out = StringBuffer();
    for (final SankeyLink link in diagram.links) {
      final SankeyNode? source = nodes[link.source];
      final SankeyNode? target = nodes[link.target];
      if (source == null || target == null) continue;
      out.writeln(
        '${source.name} [${link.value.toStringAsFixed(2)}] ${target.name}',
      );
    }
    return out.toString().trim();
  }

  Future<bool> _openSankeyMatic(SankeyDiagram diagram) async {
    final String flowText = _formatFlowText(diagram);
    if (flowText.isEmpty) {
      throw StateError('There are no flows to send to SankeyMATIC.');
    }
    // SankeyMATIC parses these settings from the compressed input.
    final String diagramText =
        '$flowText\n\n// === Settings ===\nsize w 1500\nsize h 1500';
    final String? compressed = LZString.compressToEncodedURIComponentSync(
      diagramText,
    );
    if (compressed == null || compressed.isEmpty) {
      throw StateError('Could not compress the Sankey diagram.');
    }
    final String configuredBaseUrl = _sankeyMaticUrl.text.trim().isEmpty
        ? 'https://sankeymatic.com'
        : _sankeyMaticUrl.text.trim();
    final Uri? baseUri = Uri.tryParse(configuredBaseUrl);
    if (baseUri == null ||
        (baseUri.scheme != 'https' && baseUri.scheme != 'http') ||
        baseUri.host.isEmpty) {
      throw const FormatException(
        'Enter a valid SankeyMATIC URL, such as https://sankeymatic.com.',
      );
    }
    String basePath = baseUri.path;
    while (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }
    final Uri sankeyMaticUri = baseUri.replace(
      path: '$basePath/build/',
      queryParameters: <String, String>{'i': compressed},
      fragment: '',
    );
    final bool opened = await launchUrl(
      sankeyMaticUri,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open SankeyMATIC.')),
      );
    }
    return opened;
  }

  Future<List<String>> _loadExclusionNames(
    FireflyService firefly,
    String kind,
  ) async {
    final String accountId = firefly.currentAccountId;
    final int sessionGeneration = firefly.sessionGeneration;
    final String? offlineScope = firefly.offlineScope;
    final bool offlineOnly = firefly.isOfflineSession || !firefly.hasApi;
    final FireflyIii? api = firefly.hasApi ? firefly.api : null;

    void ensureSameAccount() {
      if (firefly.currentAccountId != accountId ||
          firefly.sessionGeneration != sessionGeneration) {
        throw StateError('The active Firefly III account changed.');
      }
    }

    if (kind == 'incomeCategories' ||
        kind == 'expenseCategories' ||
        kind == 'tags') {
      final List<TransactionRead> transactions =
          await _loadTransactionsForGeneration(firefly);
      ensureSameAccount();
      final Set<String> values = <String>{};
      for (final TransactionRead transaction in transactions) {
        for (final TransactionSplit split
            in transaction.attributes.transactions) {
          if (kind == 'tags') {
            for (final String tag in split.tags ?? const <String>[]) {
              if (tag.trim().isNotEmpty) values.add(tag.trim());
            }
          } else {
            final bool income =
                split.type == enums.TransactionTypeProperty.deposit;
            final bool expense =
                split.type == enums.TransactionTypeProperty.withdrawal;
            if ((kind == 'incomeCategories' && income) ||
                (kind == 'expenseCategories' && expense)) {
              final String name = split.categoryName?.trim() ?? '';
              if (name.isNotEmpty) values.add(name);
            }
          }
        }
      }
      return values.toList()..sort();
    }
    // In offline read-only mode the Firefly API is not reachable. Build the
    // available exclusion choices from the complete encrypted transaction
    // snapshot instead. This is the same source used by offline Sankey
    // generation, so the selector remains useful without a network connection.
    if (offlineOnly) {
      final String? scope = offlineScope;
      if (scope == null) {
        throw StateError('No offline account is available for this session.');
      }
      final List<TransactionRead> transactions = await firefly
          .offlineTransactionStore
          .loadAllTransactions(scope: scope);
      ensureSameAccount();
      if (transactions.isEmpty) {
        throw StateError(
          'No saved transaction history is available. Reconnect to Firefly III '
          'and complete the full-history sync first.',
        );
      }

      final Set<String> names = <String>{};
      for (final TransactionRead transaction in transactions) {
        for (final TransactionSplit split
            in transaction.attributes.transactions) {
          switch (kind) {
            case 'accounts':
              final String source = split.sourceName?.trim() ?? '';
              final String destination = split.destinationName?.trim() ?? '';
              if (source.isNotEmpty) names.add(source);
              if (destination.isNotEmpty) names.add(destination);
              break;
            case 'categories':
              final String category = split.categoryName?.trim() ?? '';
              if (category.isNotEmpty) names.add(category);
              break;
            case 'budgets':
              final String budget = split.budgetName?.trim() ?? '';
              if (budget.isNotEmpty) names.add(budget);
              break;
            default:
              throw ArgumentError('Unknown exclusion type: $kind');
          }
        }
      }
      return names.toList()..sort();
    }

    const int pageSize = 100;
    final Set<String> names = <String>{};
    int page = 1;
    while (true) {
      ensureSameAccount();
      List<String> batch;
      switch (kind) {
        case 'accounts':
          final response = await api!.v1AccountsGet(
            page: page,
            limit: pageSize,
          );
          if (!response.isSuccessful || response.body == null) {
            throw StateError(
              'Firefly III could not load accounts (HTTP ${response.statusCode}).',
            );
          }
          batch = response.body!.data
              .map((item) => item.attributes.name.trim())
              .where((name) => name.isNotEmpty)
              .toList();
          break;
        case 'categories':
          final response = await api!.v1CategoriesGet(
            page: page,
            limit: pageSize,
          );
          if (!response.isSuccessful || response.body == null) {
            throw StateError(
              'Firefly III could not load categories (HTTP ${response.statusCode}).',
            );
          }
          batch = response.body!.data
              .map((item) => item.attributes.name.trim())
              .where((name) => name.isNotEmpty)
              .toList();
          break;
        case 'budgets':
          final response = await api!.v1BudgetsGet(
            page: page,
            limit: pageSize,
          );
          if (!response.isSuccessful || response.body == null) {
            throw StateError(
              'Firefly III could not load budgets (HTTP ${response.statusCode}).',
            );
          }
          batch = response.body!.data
              .map((item) => item.attributes.name.trim())
              .where((name) => name.isNotEmpty)
              .toList();
          break;
        default:
          throw ArgumentError('Unknown exclusion type: $kind');
      }
      ensureSameAccount();
      names.addAll(batch);
      if (batch.length < pageSize) break;
      page++;
      if (page > 1000) break;
    }
    return names.toList()..sort();
  }

  Future<void> _loadFilterOptions({
    required String label,
    required String kind,
    required TextEditingController controller,
  }) async {
    if (_loadingFilters || _loading) return;

    if (kind == 'incomeCategories' ||
        kind == 'expenseCategories' ||
        kind == 'tags') {
      try {
        _readDateRange();
      } on FormatException catch (error) {
        setState(() {
          _error = error.message.toString();
          _status = null;
        });
        return;
      }
    }

    final FireflyService firefly = context.read<FireflyService>();
    final String accountId = firefly.currentAccountId;
    final int sessionGeneration = firefly.sessionGeneration;
    bool sameSession() =>
        mounted &&
        firefly.currentAccountId == accountId &&
        firefly.sessionGeneration == sessionGeneration;
    setState(() {
      _loadingFilters = true;
      _status =
          'Loading $label from ${firefly.isOfflineSession ? 'saved transactions' : 'Firefly III'}…';
      _error = null;
      _expandedFilterKind = null;
    });

    try {
      final List<String> sorted = await _loadExclusionNames(firefly, kind);
      if (!sameSession()) return;
      if (sorted.isEmpty) {
        throw StateError('No $label are available for the selected data.');
      }
      if (!mounted) return;
      setState(() {
        _expandedFilterKind = kind;
        _availableFilterNames = sorted;
        _selectedFilterNames = _list(controller).toSet();
        _status = null;
      });
    } catch (error) {
      if (sameSession()) {
        setState(() {
          _error = error.toString();
          _status = null;
        });
      }
    } finally {
      if (sameSession()) {
        setState(() {
          _loadingFilters = false;
          if (_error == null) _status = null;
        });
      }
    }
  }

  Widget _filterChoiceButton(
    String label,
    String kind,
    TextEditingController controller,
  ) {
    final bool expanded = _expandedFilterKind == kind;
    final int selectedCount = _list(controller).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          OutlinedButton.icon(
            onPressed: _loadingFilters
                ? null
                : () {
                    if (expanded) {
                      setState(() => _expandedFilterKind = null);
                    } else {
                      _loadFilterOptions(
                        label: label,
                        kind: kind,
                        controller: controller,
                      );
                    }
                  },
            icon: _loadingFilters && !expanded
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(expanded ? Icons.expand_less : Icons.list_alt),
            label: Text('$label ($selectedCount selected)'),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
          ),
          if (expanded) _filterChoicesPanel(label, controller),
        ],
      ),
    );
  }

  Widget _filterChoicesPanel(String label, TextEditingController controller) {
    return Card(
      margin: const EdgeInsets.only(top: 4),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(label, style: Theme.of(context).textTheme.titleSmall),
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${_selectedFilterNames.length} selected',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _selectedFilterNames.clear()),
                  child: const Text('Clear'),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _selectedFilterNames
                      ..clear()
                      ..addAll(_availableFilterNames);
                  }),
                  child: const Text('All'),
                ),
              ],
            ),
            SizedBox(
              height: 220,
              child: ListView.builder(
                itemCount: _availableFilterNames.length,
                itemBuilder: (BuildContext context, int index) {
                  final String value = _availableFilterNames[index];
                  return CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _selectedFilterNames.contains(value),
                    title: Text(value),
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (bool? checked) {
                      setState(() {
                        if (checked == true) {
                          _selectedFilterNames.add(value);
                        } else {
                          _selectedFilterNames.remove(value);
                        }
                      });
                    },
                  );
                },
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () {
                  final List<String> values = _selectedFilterNames.toList()
                    ..sort();
                  controller.text = values.join(', ');
                  setState(() {
                    _expandedFilterKind = null;
                    _generatedFlowText = null;
                    _status = null;
                    _error = null;
                  });
                },
                child: const Text('Apply selection'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showOptions() {
    setState(() => _showOptionsInline = !_showOptionsInline);
  }

  Widget _optionsPanel() {
    final TextEditingController accounts = _accountsIncludeMode
        ? _includeAccounts
        : _excludeAccounts;
    final TextEditingController income = _incomeCategoriesIncludeMode
        ? _includeIncomeCategories
        : _excludeIncomeCategories;
    final TextEditingController expenses = _expenseCategoriesIncludeMode
        ? _includeExpenseCategories
        : _excludeExpenseCategories;
    final TextEditingController budgets = _budgetsIncludeMode
        ? _includeBudgetNames
        : _excludeBudgets;
    final TextEditingController tags = _tagsIncludeMode
        ? _includeTags
        : _excludeTags;

    Widget modeSelector(String label, bool value, ValueChanged<bool> changed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          SegmentedButton<bool>(
            segments: const <ButtonSegment<bool>>[
              ButtonSegment<bool>(value: true, label: Text('Include')),
              ButtonSegment<bool>(value: false, label: Text('Exclude')),
            ],
            selected: <bool>{value},
            onSelectionChanged: (Set<bool> selection) {
              setState(() {
                changed(selection.first);
                _expandedFilterKind = null;
                _generatedFlowText = null;
              });
            },
          ),
        ],
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Diagram options and filters',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: _showOptions,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show individual accounts'),
              value: _withAccounts,
              onChanged: (bool value) => setState(() => _withAccounts = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Show asset accounts and transfers'),
              value: _withAssets,
              onChanged: (bool value) => setState(() => _withAssets = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Include categories'),
              value: _includeCategories,
              onChanged: (bool value) =>
                  setState(() => _includeCategories = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Include budgets'),
              value: _includeBudgets,
              onChanged: (bool value) =>
                  setState(() => _includeBudgets = value),
            ),
            const Divider(height: 24),
            modeSelector(
              'Accounts',
              _accountsIncludeMode,
              (bool value) => _accountsIncludeMode = value,
            ),
            _filterChoiceButton('Choose accounts', 'accounts', accounts),
            modeSelector(
              'Income categories',
              _incomeCategoriesIncludeMode,
              (bool value) => _incomeCategoriesIncludeMode = value,
            ),
            _filterChoiceButton(
              'Choose income categories',
              'incomeCategories',
              income,
            ),
            modeSelector(
              'Expense categories',
              _expenseCategoriesIncludeMode,
              (bool value) => _expenseCategoriesIncludeMode = value,
            ),
            _filterChoiceButton(
              'Choose expense categories',
              'expenseCategories',
              expenses,
            ),
            modeSelector(
              'Budgets',
              _budgetsIncludeMode,
              (bool value) => _budgetsIncludeMode = value,
            ),
            _filterChoiceButton('Choose budgets', 'budgets', budgets),
            modeSelector(
              'Tags',
              _tagsIncludeMode,
              (bool value) => _tagsIncludeMode = value,
            ),
            _filterChoiceButton('Choose tags', 'tags', tags),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final Brightness iconBrightness =
        Theme.of(context).brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        systemNavigationBarColor: Theme.of(context).scaffoldBackgroundColor,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: iconBrightness,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Sankey',
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Choose a period and generate your money flows.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'REDESIGN 1.3.9',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onPrimaryContainer,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(Icons.calendar_month, color: colors.primary),
                          const SizedBox(width: 8),
                          Text(
                            'Period',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _dateInput('Start date', _startDateInput),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _dateInput('End date', _endDateInput),
                          ),
                        ],
                      ),
                      if (_editingDateField != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _inlineDatePicker(),
                      ],
                      const SizedBox(height: 14),
                      Text(
                        'Quick ranges',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          OutlinedButton(
                            onPressed: () => _setPeriod('month'),
                            child: const Text('This month'),
                          ),
                          OutlinedButton(
                            onPressed: () => _setPeriod('quarter'),
                            child: const Text('This quarter'),
                          ),
                          OutlinedButton(
                            onPressed: () => _setPeriod('year'),
                            child: const Text('This year'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _showOptions,
                icon: Icon(_showOptionsInline ? Icons.expand_less : Icons.tune),
                label: Text(
                  _showOptionsInline
                      ? 'Hide filters and diagram settings'
                      : 'Filters and diagram settings',
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(58),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
              ),
              if (_showOptionsInline) ...<Widget>[
                const SizedBox(height: 10),
                _optionsPanel(),
              ],
              const SizedBox(height: 12),
              if (_status != null || _error != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _error == null
                        ? colors.secondaryContainer
                        : colors.errorContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        _error == null
                            ? Icons.info_outline
                            : Icons.error_outline,
                        color: _error == null
                            ? colors.onSecondaryContainer
                            : colors.onErrorContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _error ?? _status ?? '',
                          style: TextStyle(
                            color: _error == null
                                ? colors.onSecondaryContainer
                                : colors.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              'Sankey flow text',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy flow text',
                            onPressed:
                                _generatedFlowText == null ||
                                    _generatedFlowText!.isEmpty
                                ? null
                                : () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: _generatedFlowText!),
                                    );
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text('Flow text copied.'),
                                        ),
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.copy),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_generatedFlowText == null)
                        Text(
                          'Your generated flow lines will appear here. You can select and copy them or send them to SankeyMATIC.',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        )
                      else
                        Container(
                          constraints: const BoxConstraints(maxHeight: 280),
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: colors.outlineVariant),
                          ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              _generatedFlowText!,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: _loading || _loadingFilters
                  ? null
                  : _generateAndOpenSankeyMatic,
              icon: _loading || _loadingFilters
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.open_in_new),
              label: Text(
                _loadingFilters
                    ? 'Loading filters…'
                    : _loading
                    ? 'Preparing diagram…'
                    : 'Generate diagram in SankeyMATIC',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
