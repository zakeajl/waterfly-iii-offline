import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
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
      DateFormat('yyyy-MM-dd', 'en_US').format(value);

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

  Future<void> _pickDate({required bool start}) async {
    final DateTime? selected = await showDatePicker(
      context: context,
      initialDate: start ? _startDate : _endDate,
      firstDate: DateTime(1970, 1, 1),
      lastDate: DateTime(2100, 12, 31),
    );
    if (selected == null) return;
    setState(() {
      if (start) {
        _startDate = selected;
        if (_endDate.isBefore(_startDate)) _endDate = selected;
      } else {
        _endDate = selected;
        if (_endDate.isBefore(_startDate)) _startDate = selected;
      }
      _diagram = null;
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
    });
  }

  Future<void> _generate({bool openWeb = false}) async {
    if (_loading) return;
    final FireflyService firefly = context.read<FireflyService>();
    final String? scope = firefly.offlineScope;
    if (scope == null) {
      setState(
        () => _error = 'No authenticated Firefly III account is loaded.',
      );
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<TransactionRead> transactions = await firefly
          .offlineTransactionStore
          .loadAllTransactions(scope: scope);
      if (transactions.isEmpty) {
        setState(() {
          _diagram = null;
          _loadedTransactionCount = 0;
          _error =
              'No local transaction history is available yet. Connect to Firefly III and download the full history in Settings.';
        });
        return;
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
      });
      if (openWeb && mounted) {
        await _openSankeyMatic(diagram);
      }
    } on FormatException catch (error) {
      setState(() => _error = error.message.toString());
    } on ArgumentError catch (error) {
      setState(() => _error = error.message?.toString() ?? error.toString());
    } catch (error) {
      setState(() => _error = error.toString());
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
    final String content = _formatSankeyMatic(diagram);
    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Open SankeyMATIC'),
        content: const Text(
          'The diagram data will be copied to your clipboard. '
          'SankeyMATIC will open in your browser; paste the data there '
          'to view and customize the diagram. No financial data is sent '
          'automatically.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Copy and open'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    await Clipboard.setData(ClipboardData(text: content));
    await launchUrl(
      Uri.parse('https://sankeymatic.com/build/'),
      mode: LaunchMode.externalApplication,
    );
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
          if (format == 'sankeymatic')
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(dialogContext);
                final bool? proceed = await showDialog<bool>(
                  context: context,
                  builder: (BuildContext confirmContext) => AlertDialog(
                    title: const Text('Open SankeyMATIC?'),
                    content: const Text(
                      'The diagram is copied to your clipboard and the external '
                      'SankeyMATIC website will open. Nothing is sent until you '
                      'paste the diagram there.',
                    ),
                    actions: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.pop(confirmContext, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(confirmContext, true),
                        child: const Text('Open website'),
                      ),
                    ],
                  ),
                );
                if (proceed != true) return;
                await Clipboard.setData(ClipboardData(text: content));
                await launchUrl(
                  Uri.parse('https://sankeymatic.com/build/'),
                  mode: LaunchMode.externalApplication,
                );
              },
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open SankeyMATIC'),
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
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _pickDate(start: true),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              const Icon(Icons.calendar_today, size: 18),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _date(_startDate),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(Icons.arrow_forward, size: 18),
                      ),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _pickDate(start: false),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              const Icon(Icons.event, size: 18),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _date(_endDate),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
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
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _loading ? null : () => _generate(),
                      icon: _loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_graph),
                      label: Text(_loading ? 'Generating locally…' : 'Generate locally'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _loading
                          ? null
                          : () => _generate(openWeb: true),
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('Generate and customize on SankeyMATIC'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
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
                    title: const Text('SankeyMATIC text'),
                    subtitle: const Text(
                      'Copy the diagram and paste it in SankeyMATIC.',
                    ),
                    trailing: IconButton(
                      tooltip: 'Copy and open SankeyMATIC',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => _showExport('sankeymatic'),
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
