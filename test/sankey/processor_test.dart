import 'package:flutter_test/flutter_test.dart';
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.enums.swagger.dart'
    as enums;
import 'package:waterflyiii/generated/swagger_fireflyiii_api/firefly_iii.swagger.dart';
import 'package:waterflyiii/sankey/processor.dart';

TransactionRead _transaction({
  required String id,
  required enums.TransactionTypeProperty type,
  required String amount,
  required String description,
  required DateTime date,
  String? sourceName,
  String? destinationName,
  String? categoryName,
  String? budgetName,
  List<String>? tags,
}) {
  return TransactionRead(
    type: 'transactions',
    id: id,
    attributes: Transaction(
      transactions: <TransactionSplit>[
        TransactionSplit(
          type: type,
          date: date,
          amount: amount,
          description: description,
          sourceName: sourceName,
          destinationName: destinationName,
          categoryName: categoryName,
          budgetName: budgetName,
          currencyCode: 'EUR',
          tags: tags,
        ),
      ],
    ),
    links: const ObjectLink(),
  );
}

void main() {
  group('SankeyProcessor', () {
    final DateTime start = DateTime(2026, 12, 1);
    final DateTime end = DateTime(2026, 12, 31);

    test('builds income and expense flows from the Firefly splits', () {
      final List<TransactionRead> history = <TransactionRead>[
        _transaction(
          id: '1',
          type: enums.TransactionTypeProperty.deposit,
          amount: '250.00',
          description: 'Salary',
          date: DateTime(2026, 12, 2),
          sourceName: 'Employer',
          destinationName: 'Main account',
          categoryName: 'Salary',
        ),
        _transaction(
          id: '2',
          type: enums.TransactionTypeProperty.withdrawal,
          amount: '80.00',
          description: 'Rent',
          date: DateTime(2026, 12, 3),
          sourceName: 'Main account',
          destinationName: 'Landlord',
          categoryName: 'Housing',
          budgetName: 'Home',
        ),
      ];

      final SankeyDiagram diagram = SankeyProcessor(
        SankeyOptions(startDate: start, endDate: end),
      ).processTransactions(history);

      expect(diagram.links, hasLength(3));
      expect(diagram.currency, 'EUR');

      final Map<String, SankeyNode> nodes = <String, SankeyNode>{
        for (final SankeyNode node in diagram.nodes) node.name: node,
      };
      expect(
        diagram.links.any(
          (SankeyLink link) =>
              nodes.values
                      .firstWhere((SankeyNode node) => node.id == link.source)
                      .name ==
                  'Salary (+)' &&
              nodes.values
                      .firstWhere((SankeyNode node) => node.id == link.target)
                      .name ==
                  'All Funds' &&
              link.value == 250,
        ),
        isTrue,
      );
      expect(nodes.containsKey('Home'), isTrue);
      expect(nodes.containsKey('Housing'), isTrue);
    });

    test(
      'supports account nodes and excludes transfers unless assets enabled',
      () {
        final List<TransactionRead> history = <TransactionRead>[
          _transaction(
            id: '1',
            type: enums.TransactionTypeProperty.deposit,
            amount: '120',
            description: 'Pay',
            date: DateTime(2026, 12, 2),
            sourceName: 'Employer',
            destinationName: 'Current account',
            categoryName: 'Income',
          ),
          _transaction(
            id: '2',
            type: enums.TransactionTypeProperty.transfer,
            amount: '40',
            description: 'Savings transfer',
            date: DateTime(2026, 12, 3),
            sourceName: 'Current account',
            destinationName: 'Savings',
          ),
        ];

        final SankeyDiagram withoutAssets = SankeyProcessor(
          SankeyOptions(startDate: start, endDate: end, withAccounts: true),
        ).processTransactions(history);
        expect(withoutAssets.links, hasLength(2));
        expect(
          withoutAssets.nodes.any((SankeyNode node) => node.name == 'Employer'),
          isTrue,
        );

        final SankeyDiagram withAssets = SankeyProcessor(
          SankeyOptions(
            startDate: start,
            endDate: end,
            withAccounts: true,
            withAssets: true,
          ),
        ).processTransactions(history);
        expect(withAssets.links, hasLength(3));
        expect(
          withAssets.nodes.any(
            (SankeyNode node) => node.name == 'Current account (+)',
          ),
          isTrue,
        );
        expect(
          withAssets.nodes.any((SankeyNode node) => node.name == 'Savings (-)'),
          isTrue,
        );
      },
    );

    test('applies date, transaction amount and tag filters', () {
      final List<TransactionRead> history = <TransactionRead>[
        _transaction(
          id: '1',
          type: enums.TransactionTypeProperty.deposit,
          amount: '90',
          description: 'Small payment',
          date: DateTime(2026, 12, 2),
          sourceName: 'Employer',
          categoryName: 'Income',
          tags: <String>['ignore'],
        ),
        _transaction(
          id: '2',
          type: enums.TransactionTypeProperty.deposit,
          amount: '200',
          description: 'Bonus',
          date: DateTime(2026, 12, 5),
          sourceName: 'Employer',
          categoryName: 'Income',
          tags: <String>['include'],
        ),
        _transaction(
          id: '3',
          type: enums.TransactionTypeProperty.deposit,
          amount: '500',
          description: 'Out of range',
          date: DateTime(2027, 1, 1),
          sourceName: 'Employer',
          categoryName: 'Income',
          tags: <String>['include'],
        ),
      ];

      final SankeyDiagram diagram = SankeyProcessor(
        SankeyOptions(
          startDate: start,
          endDate: end,
          minAmountTransaction: 100,
          includeTags: const <String>['include'],
        ),
      ).processTransactions(history);

      expect(diagram.links, hasLength(1));
      expect(diagram.links.single.value, 200);
    });

    test('rejects mutually exclusive include and exclude tag filters', () {
      expect(
        () => SankeyProcessor(
          SankeyOptions(
            startDate: start,
            endDate: end,
            includeTags: const <String>['required'],
            excludeTags: const <String>['ignored'],
          ),
        ),
        throwsArgumentError,
      );
    });
  });
}
