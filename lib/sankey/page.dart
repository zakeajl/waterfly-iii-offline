import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:lzstring/lzstring.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:waterflyiii/auth.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';

import 'chart.dart';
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

  SankeyDiagram? _diagram;
  String? _error;
  int _loadedTransactionCount = 0;
  String? _status;

  final TextEditingController _excludeAccounts = TextEditingController();
  final TextEditingController _excludeCategories = TextEditingController();
  final TextEditingController _excludeBudgets = TextEditingController();
  final TextEditingController _includeTags = TextEditingController();
  final TextEditingController _excludeTags = TextEditingController();
  final TextEditingController _minTransaction = TextEditingController();
  final TextEditingController _minAccount = TextEditingController();
  final TextEditingController _groupAccounts = TextEditingController();
  final TextEditingController _groupCategories = TextEditingController();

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
    _excludeCategories.dispose();
    _excludeBudgets.dispose();
    _includeTags.dispose();
    _excludeTags.dispose();
    _minTransaction.dispose();
    _minAccount.dispose();
    _groupAccounts.dispose();
    _groupCategories.dispose();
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
    return parsed;
  }

  Future<void> _pickDateRange() async {
    final DateTimeRange? selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1970, 1, 1),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
      helpText: 'Select Sankey period',
      saveText: 'Apply',
    );
    if (selected == null || !mounted) return;
    setState(() {
      _startDate = selected.start;
      _endDate = selected.end;
      _diagram = null;
      _status = null;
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
      _diagram = null;
      _status = null;
    });
  }

  Future<List<TransactionRead>> _loadTransactionsForGeneration(
    FireflyService firefly,
  ) async {
    final String? scope = firefly.offlineScope;
    if (scope != null) {
      final List<TransactionRead> archived = await firefly
          .offlineTransactionStore
          .loadAllTransactions(scope: scope);
      if (archived.isNotEmpty) return archived;
    }

    if (firefly.isOfflineSession || !firefly.hasApi) {
      throw StateError(
        'No complete offline transaction archive is available. '
        'Reconnect to Firefly III and finish the full-history sync in Settings.',
      );
    }

    // The background archive sync may still be running on first launch.
    // Fetch the selected period directly while the session is online.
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
  }

  Future<void> _generate({bool openWeb = false}) async {
    if (_loading) return;
    final FireflyService firefly = context.read<FireflyService>();
    setState(() {
      _loading = true;
      _error = null;
      _status = 'Preparing transaction data…';
      _diagram = null;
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
        excludeCategories: _list(_excludeCategories),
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
      if (!mounted) return;
      setState(() {
        _diagram = diagram;
        _loadedTransactionCount = transactions.length;
        _status = diagram.links.isEmpty
            ? 'No flows found for this period and these filters.'
            : 'Generated ${diagram.links.length} flows from ${transactions.length} transactions.';
      });
      if (openWeb && mounted) {
        await _openSankeyMatic(diagram);
      }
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

  String _formatSankeyMatic(SankeyDiagram diagram) {
    final Map<int, SankeyNode> nodes = <int, SankeyNode>{
      for (final SankeyNode node in diagram.nodes) node.id: node,
    };
    final StringBuffer out = StringBuffer()
      ..writeln('// Firefly III Sankey Diagram')
      ..writeln('// Period: ${diagram.startDate} to ${diagram.endDate}')
      ..writeln('// Currency: ${diagram.currency}')
      ..writeln();

    for (final SankeyLink link in diagram.links) {
      final SankeyNode? source = nodes[link.source];
      final SankeyNode? target = nodes[link.target];
      if (source == null || target == null) continue;
      out.writeln(
        '${source.name} [${link.value.toStringAsFixed(2)}] ${target.name}',
      );
    }
    return out.toString();
  }

  String _formatReadable(SankeyDiagram diagram) {
    final Map<int, SankeyNode> nodes = <int, SankeyNode>{
      for (final SankeyNode node in diagram.nodes) node.id: node,
    };
    final StringBuffer out = StringBuffer()
      ..writeln('Firefly III Sankey Diagram')
      ..writeln('Period: ${diagram.startDate} to ${diagram.endDate}')
      ..writeln('Currency: ${diagram.currency}')
      ..writeln('Transactions scanned: $_loadedTransactionCount')
      ..writeln()
      ..writeln('Nodes (${diagram.nodes.length}):');
    for (final SankeyNode node in diagram.nodes) {
      out.writeln('  [${node.id}] ${node.name} (${node.type.name})');
    }
    out
      ..writeln()
      ..writeln('Flows (${diagram.links.length}):');
    for (final SankeyLink link in diagram.links) {
      out.writeln(
        '  ${nodes[link.source]?.name} -> ${nodes[link.target]?.name}: '
        '${link.value.toStringAsFixed(2)} ${link.currency}',
      );
    }
    return out.toString();
  }

  Future<void> _openSankeyMatic(SankeyDiagram diagram) async {
    final String diagramText = _formatSankeyMatic(diagram)
        .split('\n')
        .where(
          (String line) =>
              line.trim().isNotEmpty && !line.trim().startsWith('//'),
        )
        .join('\n');
    if (diagramText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('There are no flows to send.')),
      );
      return;
    }

    final String? compressed = LZString.compressToEncodedURIComponentSync(
      diagramText,
    );
    if (compressed == null || compressed.isEmpty) {
      throw StateError('Could not compress the Sankey diagram.');
    }
    final Uri sankeyMaticUri = Uri.https(
      'sankeymatic.com',
      '/build/',
      <String, String>{'i': compressed},
    );

    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Send diagram to SankeyMATIC?'),
        content: const Text(
          'To open the editable diagram directly, its flows, names and amounts '
          'for the selected period will be sent to SankeyMATIC in the link. '
          'The data is compressed, not encrypted, and the URL may remain in '
          'browser history or service logs. Only the generated diagram is '
          'sent, not your full transaction archive or private notes.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Send and open'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;

    final bool opened = await launchUrl(
      sankeyMaticUri,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open SankeyMATIC.')),
      );
    }
  }

  Future<void> _showExport(String format) async {
    final SankeyDiagram? diagram = _diagram;
    if (diagram == null) return;
    final String content = switch (format) {
      'json' => JsonEncoder.withIndent('  ').convert(diagram.toJson()),
      'readable' => _formatReadable(diagram),
      _ => _formatSankeyMatic(diagram),
    };

    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text('Export $format'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: SelectableText(
              content,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton.tonalIcon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: content));
              if (dialogContext.mounted) {
                Navigator.pop(dialogContext);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Diagram text copied')),
                );
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy'),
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
    final SankeyDiagram? diagram = _diagram;
    final FireflyService firefly = context.watch<FireflyService>();

    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          // Keep generation controls at the very top of the page so they
          // cannot be pushed below or obscured by the chart viewport.
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: _loading ? null : () => _generate(),
                    icon: _loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_graph),
                    label: Text(
                      _loading ? 'Generating locally…' : 'Generate locally',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _loading
                        ? null
                        : () => _generate(openWeb: true),
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text(
                      'Generate and customize on SankeyMATIC',
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_status != null || _error != null)
            Card(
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
                      _diagram = null;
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
                      _diagram = null;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include categories'),
                    value: _includeCategories,
                    onChanged: (bool value) => setState(() {
                      _includeCategories = value;
                      _diagram = null;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Include budgets'),
                    value: _includeBudgets,
                    onChanged: (bool value) => setState(() {
                      _includeBudgets = value;
                      _diagram = null;
                    }),
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Filters and thresholds'),
                    children: <Widget>[
                      _optionField('Exclude accounts', _excludeAccounts),
                      _optionField('Exclude categories', _excludeCategories),
                      _optionField('Exclude budgets', _excludeBudgets),
                      _optionField('Include tags', _includeTags),
                      _optionField('Exclude tags', _excludeTags),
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
                ],
              ),
            ),
          ),
          if (diagram != null) ...<Widget>[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runSpacing: 8,
                  children: <Widget>[
                    Text(
                      '${diagram.nodes.length} nodes · ${diagram.links.length} flows',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '$_loadedTransactionCount transactions scanned',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Text(
                      'Main currency: ${diagram.currency}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: SizedBox(
                  height: 560,
                  child: SankeyChart(diagram: diagram),
                ),
              ),
            ),
            Card(
              child: Column(
                children: <Widget>[
                  ListTile(
                    title: const Text('Open in SankeyMATIC'),
                    subtitle: const Text(
                      'Send the generated flows and open the editable diagram.',
                    ),
                    trailing: IconButton(
                      tooltip: 'Send and open SankeyMATIC',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () {
                        final SankeyDiagram? current = _diagram;
                        if (current != null) _openSankeyMatic(current);
                      },
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('Readable text'),
                    trailing: IconButton(
                      tooltip: 'Export readable text',
                      icon: const Icon(Icons.copy),
                      onPressed: () => _showExport('readable'),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    title: const Text('JSON'),
                    trailing: IconButton(
                      tooltip: 'Export JSON',
                      icon: const Icon(Icons.data_object),
                      onPressed: () => _showExport('json'),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (firefly.isOfflineSession)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Text(
                'Generated entirely from the encrypted local transaction archive. '
                'No Firefly III connection is needed.',
              ),
            ),
        ],
      ),
    );
  }
}
