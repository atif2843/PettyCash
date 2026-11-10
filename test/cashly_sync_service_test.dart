import 'package:flutter_test/flutter_test.dart';
import 'package:pettycash/core/sync/cashly_sync_service.dart';

void main() {
  test('cash transaction changes refresh only dependent categories', () {
    final categories = CashlySyncService.categoriesForTables([
      'cash_transactions',
    ]);

    expect(
      categories,
      containsAll({
        CashlySyncCategory.dashboard,
        CashlySyncCategory.cashAccounts,
        CashlySyncCategory.cashOverview,
        CashlySyncCategory.wallet,
      }),
    );
    expect(categories, isNot(contains(CashlySyncCategory.expenses)));
    expect(categories, isNot(contains(CashlySyncCategory.requests)));
  });

  test('cash allocation changes refresh dependent financial screens', () {
    final categories = CashlySyncService.categoriesForTables([
      'cash_allocations',
    ]);

    expect(categories, contains(CashlySyncCategory.expenses));
    expect(categories, contains(CashlySyncCategory.disbursementQueue));
    expect(categories, contains(CashlySyncCategory.reconciliation));
    expect(categories, isNot(contains(CashlySyncCategory.requests)));
    expect(categories, isNot(contains(CashlySyncCategory.requestDetails)));
  });

  test('attachments refresh detail screens, not their parent lists', () {
    final categories = CashlySyncService.categoriesForTables(['attachments']);

    expect(
      categories,
      containsAll({
        CashlySyncCategory.requestDetails,
        CashlySyncCategory.expenseDetails,
      }),
    );
    expect(categories, isNot(contains(CashlySyncCategory.dashboard)));
    expect(categories, isNot(contains(CashlySyncCategory.requests)));
    expect(categories, isNot(contains(CashlySyncCategory.expenses)));
  });
}
