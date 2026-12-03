import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lzstring/lzstring.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:waterflyiii/auth.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.enums.swagger.dart' as enums;

import 'processor.dart';

class SankeyPage extends StatefulWidget {
  const SankeyPage({super.key});

  @override
  State<SankeyPage> createState() => _SankeyPageState();
}

class _SankeyPageState extends State<SankeyPage> {
  late DateTime _startDate;
  late DateTime _endDate;

  bool _withAccounts = false;
  bool _withAssets = false;
  bool _includeCategories = true;
  bool _includeBudgets = true;
  bool _loading = false;
  bool _loadingFilters = false;
  String? _generatedFlowText;

  String? _error;
  String? _status;

  final TextEditingController _excludeAccounts = TextEditingController();
  final TextEditingController _excludeIncomeCategories = TextEditingController();
  final TextEditingController _excludeExpenseCategories = TextEditingController();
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
  }

  @override
  void dispose() {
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

  Future<void> _pickDateRange() async {
    final DateTimeRange? selected = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
      firstDate: DateTime(1970, 1, 1),
      lastDate: DateTime(2100, 12, 31),
      helpText: 'Select transaction period',
      saveText: 'Apply',
      initialEntryMode: DatePickerEntryMode.calendar,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _startDate = DateTime(
        selected.start.year, selected.start.month, selected.start.day,
      );
      _endDate = DateTime(
        selected.end.year, selected.end.month, selected.end.day,
      );
      _status = null;
      _error = null;
      _generatedFlowText = null;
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
      _status = null;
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
        excludeAccounts: _list(_excludeAccounts),
        excludeIncomeCategories: _list(_excludeIncomeCategories),
        excludeExpenseCategories: _list(_excludeExpenseCategories),
        excludeBudgets: _list(_excludeBudgets),
        includeTags: _list(_includeTags),
        excludeTags: _list(_excludeTags),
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
    if (kind == 'incomeCategories' || kind == 'expenseCategories') {
      final List<TransactionRead> transactions =
          await _loadTransactionsForGeneration(firefly);
      final enums.TransactionTypeProperty wantedType =
          kind == 'incomeCategories'
              ? enums.TransactionTypeProperty.deposit
              : enums.TransactionTypeProperty.withdrawal;
      final Set<String> categories = <String>{};
      for (final TransactionRead transaction in transactions) {
        for (final TransactionSplit split
            in transaction.attributes.transactions) {
          if (split.type != wantedType) continue;
          final String name = split.categoryName?.trim() ?? '';
          if (name.isNotEmpty) categories.add(name);
        }
      }
      return categories.toList()..sort();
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
            page: page, limit: pageSize,
          );
          if (!response.isSuccessful || response.body == null) {
            throw StateError('Firefly III could not load accounts (HTTP ${response.statusCode}).');
          }
          batch = response.body!.data
              .map((item) => item.attributes.name.trim())
              .where((name) => name.isNotEmpty)
              .toList();
          break;
        case 'categories':
          final response = await firefly.api.v1CategoriesGet(
            page: page, limit: pageSize,
          );
          if (!response.isSuccessful || response.body == null) {
            throw StateError('Firefly III could not load categories (HTTP ${response.statusCode}).');
          }
          batch = response.body!.data
              .map((item) => item.attributes.name.trim())
              .where((name) => name.isNotEmpty)
              .toList();
          break;
        case 'budgets':
          final response = await firefly.api.v1BudgetsGet(
            page: page, limit: pageSize,
          );
          if (!response.isSuccessful || response.body == null) {
            throw StateError('Firefly III could not load budgets (HTTP ${response.statusCode}).');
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
    setState(() {
      _loadingFilters = true;
      _status = 'Loading $label from Firefly III…';
      _error = null;
    });
    try {
      final List<String> sorted = await _loadExclusionNames(
        context.read<FireflyService>(), kind,
      );
      if (sorted.isEmpty) {
        throw StateError('Firefly III returned no $label.');
      }
      if (!mounted) return;
      String search = '';
      final Set<String> selected = _list(controller).toSet();
      final Set<String>? result = await showDialog<Set<String>>(
        context: context,
        builder: (BuildContext dialogContext) => StatefulBuilder(
          builder: (BuildContext dialogContext, StateSetter setDialogState) {
            final List<String> visible = sorted.where(
              (String value) => value.toLowerCase().contains(search.toLowerCase()),
            ).toList(growable: false);
            return AlertDialog(
              title: Text('Exclude $label'),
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
                      onChanged: (String value) => setDialogState(() => search = value),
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

  Widget _exclusionField(
    String label,
    String kind,
    TextEditingController controller,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: controller,
            decoration: InputDecoration(
              labelText: 'Exclude $label',
              hintText: 'Comma-separated names',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _loadingFilters || _loading
                  ? null
                  : () => _chooseExclusions(
                      label: label,
                      kind: kind,
                      controller: controller,
                    ),
              icon: const Icon(Icons.checklist),
              label: Text(
                context.read<FireflyService>().isOfflineSession
                    ? 'Choose from saved transactions'
                    : 'Choose from Firefly III',
              ),
            ),
          ),
        ],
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          // Keep the web-generation action at the top of the page.
          Card(
            color: Colors.transparent,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: _loading || _loadingFilters
                        ? null
                        : _generateAndOpenSankeyMatic,
                    icon: _loading || _loadingFilters
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.open_in_browser),
                    label: Text(
                      _loadingFilters
                          ? 'Loading filters…'
                          : _loading
                          ? 'Preparing diagram…'
                          : 'Generate in SankeyMATIC',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Applies all filters below. Only generated flow names and amounts are included in the SankeyMATIC URL (compressed, not encrypted). The same flows appear below as selectable text for copying into an offline app.',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          if (_generatedFlowText != null)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        'Generated flows',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _generatedFlowText!),
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Flows copied to clipboard.'),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    _generatedFlowText!,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          if (_status != null || _error != null)
            Card(
              color: Colors.transparent,
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      _error == null ? Icons.info_outline : Icons.error_outline,
                      color: _error == null
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _error ?? _status ?? '',
                        style: TextStyle(
                          color: _error == null
                              ? Theme.of(context).colorScheme.onSurface
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Card(
            color: Colors.transparent,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Period',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      ActionChip(
                        label: const Text('This month'),
                        onPressed: () => _setPeriod('month'),
                      ),
                      ActionChip(
                        label: const Text('This quarter'),
                        onPressed: () => _setPeriod('quarter'),
                      ),
                      ActionChip(
                        label: const Text('This year'),
                        onPressed: () => _setPeriod('year'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _pickDateRange,
                      icon: const Icon(Icons.date_range),
                      label: Text(
                        '${_date(_startDate)}  –  ${_date(_endDate)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Show individual income/expense accounts',
                    ),
                    value: _withAccounts,
                    onChanged: (bool value) => setState(() {
                      _withAccounts = value;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show asset accounts and transfers'),
                    subtitle: const Text(
                      'Transfers represent money in motion, not balances.',
                    ),
                    value: _withAssets,
                    onChanged: (bool value) => setState(() {
                      _withAssets = value;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include categories'),
                    value: _includeCategories,
                    onChanged: (bool value) => setState(() {
                      _includeCategories = value;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include budgets'),
                    value: _includeBudgets,
                    onChanged: (bool value) => setState(() {
                      _includeBudgets = value;
                    }),
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Filters and thresholds'),
                    children: <Widget>[
                      _exclusionField('accounts', 'accounts', _excludeAccounts),
                      _exclusionField(
                        'income categories',
                        'incomeCategories',
                        _excludeIncomeCategories,
                      ),
                      _exclusionField(
                        'expense categories',
                        'expenseCategories',
                        _excludeExpenseCategories,
                      ),
                      _exclusionField('budgets', 'budgets', _excludeBudgets),
                      _optionField('Include tags', _includeTags),
                      _optionField('Exclude tags', _excludeTags),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          'Use either Include tags or Exclude tags, not both.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      _amountField(
                        'Minimum transaction amount',
                        _minTransaction,
                      ),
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
                      const SizedBox(height: 4),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('SankeyMATIC destination'),
                    children: <Widget>[
                      _optionField(
                        'SankeyMATIC base URL',
                        _sankeyMaticUrl,
                        hint: 'https://sankeymatic.com',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
