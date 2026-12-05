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
  String? _generatedFlowText;

  String? _error;
  String? _status;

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
    _startDateInput = TextEditingController(text: _date(_startDate));
    _endDateInput = TextEditingController(text: _date(_endDate));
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

  // Date editing is deliberately launched in a bounded dialog, not inline.
  // Keep the main Sankey layout free of inline editable form fields.
  Widget _dateInput(String label, TextEditingController controller) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _editDate(label, controller),
        child: Container(
          constraints: const BoxConstraints(minHeight: 76),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: colors.outline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 5),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      controller.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(Icons.calendar_month, color: colors.primary, size: 20),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editDate(
    String label,
    TextEditingController controller,
  ) async {
    final DateTime current = identical(controller, _startDateInput)
        ? _startDate
        : _endDate;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000, 1, 1),
      lastDate: DateTime(2100, 12, 31),
      initialEntryMode: DatePickerEntryMode.calendar,
      helpText: label,
      fieldLabelText: label,
      cancelText: 'Cancel',
      confirmText: 'Select',
    );
    if (picked == null || !mounted) return;
    setState(() {
      controller.text = _date(picked);
      if (identical(controller, _startDateInput)) {
        _startDate = picked;
      } else {
        _endDate = picked;
      }
      _generatedFlowText = null;
      _status = null;
      _error = null;
    });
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
    final String? scope = firefly.offlineScope;

    Future<List<TransactionRead>> loadOfflineArchive() async {
      if (scope == null) return <TransactionRead>[];
      return firefly.offlineTransactionStore.loadAllTransactions(scope: scope);
    }

    if (firefly.isOfflineSession || !firefly.hasApi) {
      final List<TransactionRead> archived = await loadOfflineArchive();
      if (archived.isNotEmpty) return archived;
      throw StateError(
        'No complete offline transaction archive is available. '
        'Reconnect to Firefly III and finish the full-history sync in Settings.',
      );
    }

    // Match the upstream generator: fetch only transactions for the selected
    // date range when online. The encrypted full-history snapshot is fallback
    // storage for network outages, not the primary online source.
    try {
      const int pageSize = 100;
      final List<TransactionRead> downloaded = <TransactionRead>[];
      int page = 1;
      while (true) {
        final response = await firefly.api.v1TransactionsGet(
          page: page,
          limit: pageSize,
          start: DateFormat('yyyy-MM-dd').format(_startDate),
          end: DateFormat('yyyy-MM-dd').format(_endDate),
          type: .all,
        );
        if (!response.isSuccessful || response.body == null) {
          throw StateError(
            'Firefly III could not load transactions (HTTP ${response.statusCode}).',
          );
        }
        final List<TransactionRead> batch = response.body!.data;
        downloaded.addAll(batch);
        if (mounted) {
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
      return downloaded;
    } catch (error) {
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
          if (mounted) {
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
      if (!mounted) return;
      setState(() {
        _status = opened
            ? 'SankeyMATIC opened with your filtered diagram.'
            : 'Diagram prepared. Opening was cancelled.';
      });
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message.toString();
          _status = null;
        });
      }
    } on ArgumentError catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message?.toString() ?? error.toString();
          _status = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _status = null;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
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
    if (kind == 'incomeCategories' ||
        kind == 'expenseCategories' ||
        kind == 'tags') {
      final List<TransactionRead> transactions =
          await _loadTransactionsForGeneration(firefly);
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
    if (firefly.isOfflineSession || !firefly.hasApi) {
      final String? scope = firefly.offlineScope;
      if (scope == null) {
        throw StateError('No offline account is available for this session.');
      }
      final List<TransactionRead> transactions = await firefly
          .offlineTransactionStore
          .loadAllTransactions(scope: scope);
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
      List<String> batch;
      switch (kind) {
        case 'accounts':
          final response = await firefly.api.v1AccountsGet(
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
          final response = await firefly.api.v1CategoriesGet(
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
          final response = await firefly.api.v1BudgetsGet(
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
      names.addAll(batch);
      if (batch.length < pageSize) break;
      page++;
      if (page > 1000) break;
    }
    return names.toList()..sort();
  }

  Future<void> _chooseExclusions({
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
    setState(() {
      _loadingFilters = true;
      _status =
          'Loading $label from ${firefly.isOfflineSession ? 'saved transactions' : 'Firefly III'}…';
      _error = null;
    });
    try {
      final List<String> sorted = await _loadExclusionNames(firefly, kind);
      if (sorted.isEmpty) {
        throw StateError('No $label are available for the selected data.');
      }
      if (!mounted) return;
      String search = '';
      final Set<String> selected = _list(controller).toSet();
      final Set<String>? result = await showDialog<Set<String>>(
        context: context,
        builder: (BuildContext dialogContext) => StatefulBuilder(
          builder: (BuildContext dialogContext, StateSetter setDialogState) {
            final List<String> visible = sorted
                .where(
                  (String value) =>
                      value.toLowerCase().contains(search.toLowerCase()),
                )
                .toList(growable: false);
            return AlertDialog(
              title: Text('Select $label'),
              content: SizedBox(
                width: 360,
                height: 440,
                child: Column(
                  children: <Widget>[
                    TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (String value) =>
                          setDialogState(() => search = value),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text('${selected.length} selected'),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (BuildContext context, int index) {
                          final String value = visible[index];
                          return CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: selected.contains(value),
                            title: Text(value),
                            controlAffinity: ListTileControlAffinity.leading,
                            onChanged: (bool? checked) {
                              setDialogState(() {
                                if (checked == true) {
                                  selected.add(value);
                                } else {
                                  selected.remove(value);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => setDialogState(() => selected.clear()),
                  child: const Text('Clear'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, selected),
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        ),
      );
      if (result != null && mounted) {
        final List<String> values = result.toList()..sort();
        controller.text = values.join(', ');
        setState(() {
          _status = null;
          _generatedFlowText = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _status = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingFilters = false;
          if (_error == null) _status = null;
        });
      }
    }
  }

  Widget _filterSelector({
    required String label,
    required String kind,
    required bool includeMode,
    required ValueChanged<bool> onModeChanged,
    required TextEditingController includeController,
    required TextEditingController excludeController,
  }) {
    final TextEditingController activeController = includeMode
        ? includeController
        : excludeController;
    final List<String> selected = _list(activeController);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${selected.length} selected',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: ChoiceChip(
                    label: const Text('Include'),
                    selected: includeMode,
                    onSelected: (bool value) {
                      if (value) onModeChanged(true);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const Text('Exclude'),
                    selected: !includeMode,
                    onSelected: (bool value) {
                      if (value) onModeChanged(false);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _loadingFilters || _loading
                  ? null
                  : () => _chooseExclusions(
                      label: label,
                      kind: kind,
                      controller: activeController,
                    ),
              icon: const Icon(Icons.checklist),
              label: Text(
                selected.isEmpty ? 'Choose $label' : 'Edit selection',
              ),
            ),
            if (selected.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: selected
                    .map((String value) {
                      return InputChip(
                        label: Text(value),
                        onDeleted: () {
                          final List<String> updated = List<String>.of(selected)
                            ..remove(value);
                          setState(() {
                            activeController.text = updated.join(', ');
                            _generatedFlowText = null;
                          });
                        },
                      );
                    })
                    .toList(growable: false),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _optionField(
    String label,
    TextEditingController controller, {
    String hint = 'Comma-separated values',
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget _amountField(String label, TextEditingController controller) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          hintText: '0',
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Future<void> _showOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext sheetContext, StateSetter setSheetState) {
            Widget filterControl({
              required String label,
              required String kind,
              required bool includeMode,
              required ValueChanged<bool> onModeChanged,
              required TextEditingController includeController,
              required TextEditingController excludeController,
            }) {
              final TextEditingController active = includeMode
                  ? includeController
                  : excludeController;
              final int selectedCount = _list(active).length;
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              label,
                              style: Theme.of(sheetContext)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Text('$selectedCount selected'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<bool>(
                        segments: const <ButtonSegment<bool>>[
                          ButtonSegment<bool>(
                            value: true,
                            label: Text('Include'),
                          ),
                          ButtonSegment<bool>(
                            value: false,
                            label: Text('Exclude'),
                          ),
                        ],
                        selected: <bool>{includeMode},
                        onSelectionChanged: (Set<bool> value) {
                          onModeChanged(value.first);
                          setSheetState(() {});
                        },
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _loadingFilters || _loading
                            ? null
                            : () async {
                                await _chooseExclusions(
                                  label: label,
                                  kind: kind,
                                  controller: active,
                                );
                                if (mounted) setSheetState(() {});
                              },
                        icon: const Icon(Icons.checklist),
                        label: Text(
                          selectedCount == 0
                              ? 'Choose $label'
                              : 'Edit selection',
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            return SizedBox(
              height: MediaQuery.of(sheetContext).size.height * 0.84,
              child: Column(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Diagram options and filters',
                            style: Theme.of(sheetContext).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      children: <Widget>[
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Show individual accounts'),
                          value: _withAccounts,
                          onChanged: (bool value) {
                            setState(() => _withAccounts = value);
                            setSheetState(() {});
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Show asset accounts and transfers'),
                          subtitle: const Text(
                            'Transfers represent money in motion, not balances.',
                          ),
                          value: _withAssets,
                          onChanged: (bool value) {
                            setState(() => _withAssets = value);
                            setSheetState(() {});
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Include categories'),
                          value: _includeCategories,
                          onChanged: (bool value) {
                            setState(() => _includeCategories = value);
                            setSheetState(() {});
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Include budgets'),
                          value: _includeBudgets,
                          onChanged: (bool value) {
                            setState(() => _includeBudgets = value);
                            setSheetState(() {});
                          },
                        ),
                        const Divider(height: 24),
                        filterControl(
                          label: 'Accounts',
                          kind: 'accounts',
                          includeMode: _accountsIncludeMode,
                          onModeChanged: (bool value) => setState(() {
                            _accountsIncludeMode = value;
                            _generatedFlowText = null;
                          }),
                          includeController: _includeAccounts,
                          excludeController: _excludeAccounts,
                        ),
                        filterControl(
                          label: 'Income categories',
                          kind: 'incomeCategories',
                          includeMode: _incomeCategoriesIncludeMode,
                          onModeChanged: (bool value) => setState(() {
                            _incomeCategoriesIncludeMode = value;
                            _generatedFlowText = null;
                          }),
                          includeController: _includeIncomeCategories,
                          excludeController: _excludeIncomeCategories,
                        ),
                        filterControl(
                          label: 'Expense categories',
                          kind: 'expenseCategories',
                          includeMode: _expenseCategoriesIncludeMode,
                          onModeChanged: (bool value) => setState(() {
                            _expenseCategoriesIncludeMode = value;
                            _generatedFlowText = null;
                          }),
                          includeController: _includeExpenseCategories,
                          excludeController: _excludeExpenseCategories,
                        ),
                        filterControl(
                          label: 'Budgets',
                          kind: 'budgets',
                          includeMode: _budgetsIncludeMode,
                          onModeChanged: (bool value) => setState(() {
                            _budgetsIncludeMode = value;
                            _generatedFlowText = null;
                          }),
                          includeController: _includeBudgetNames,
                          excludeController: _excludeBudgets,
                        ),
                        filterControl(
                          label: 'Tags',
                          kind: 'tags',
                          includeMode: _tagsIncludeMode,
                          onModeChanged: (bool value) => setState(() {
                            _tagsIncludeMode = value;
                            _generatedFlowText = null;
                          }),
                          includeController: _includeTags,
                          excludeController: _excludeTags,
                        ),
                        const Divider(height: 24),
                        Text(
                          'Advanced settings',
                          style: Theme.of(sheetContext).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        _amountField('Minimum transaction amount', _minTransaction),
                        _amountField(
                          'Minimum account total (needs accounts)',
                          _minAccount,
                        ),
                        _amountField(
                          'Group accounts below amount (needs accounts)',
                          _groupAccounts,
                        ),
                        _amountField(
                          'Group categories below amount',
                          _groupCategories,
                        ),
                        _optionField(
                          'SankeyMATIC base URL',
                          _sankeyMaticUrl,
                          hint: 'https://sankeymatic.com',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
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
                      'REDESIGN 1.3.6',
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
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                child: ListTile(
                  leading: Icon(Icons.tune, color: colors.primary),
                  title: const Text(
                    'Filters and diagram settings',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Accounts, categories, budgets, tags and thresholds',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showOptions,
                ),
              ),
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
                        _error == null ? Icons.info_outline : Icons.error_outline,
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
                            onPressed: _generatedFlowText == null ||
                                    _generatedFlowText!.isEmpty
                                ? null
                                : () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: _generatedFlowText!),
                                    );
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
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
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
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
