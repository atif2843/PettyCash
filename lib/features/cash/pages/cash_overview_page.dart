import 'package:flutter/material.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../../auth/auth_service.dart';
import '../data/cash_repository.dart';
import 'cash_account_page.dart';
import 'disbursement_queue_page.dart';
import 'my_wallet_page.dart';
import 'reconciliation_page.dart';

class CashOverviewPage extends StatefulWidget {
  const CashOverviewPage({
    super.key,
    required this.organizationId,
    required this.userId,
    required this.organization,
  });

  final String organizationId;
  final String userId;
  final OrganizationAccess organization;

  @override
  State<CashOverviewPage> createState() => _CashOverviewPageState();
}

class _CashOverviewPageState extends State<CashOverviewPage> {
  static const Color ink = Color(0xFF111111);
  static const Color muted = Color(0xFF666666);

  late final CashRepository _repository;
  late Future<_CashOverviewData> _future;
  late final CashlySyncSubscription _syncSubscription;

  @override
  void initState() {
    super.initState();
    _repository = CashRepository(
      organizationId: widget.organizationId,
      userId: widget.userId,
    );
    _future = _load();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.cashOverview,
      onRefresh: _onDataChanged,
    );
  }

  @override
  void dispose() {
    _syncSubscription.dispose();
    super.dispose();
  }

  Future<void> _onDataChanged() async {
    if (mounted) await _refresh();
  }

  Future<_CashOverviewData> _load() async {
    final wallet = widget.organization.canViewCashAccounts
        ? await _repository.fetchOrganizationCashOverview()
        : await _repository.fetchMyWallet();
    final totals = Map<String, dynamic>.from(
      (wallet['totals'] as Map?) ?? const <String, dynamic>{},
    );
    final accounts = widget.organization.canViewCashAccounts
        ? await _repository.fetchActiveAccounts()
        : const <Map<String, dynamic>>[];
    final balances = <String, int>{};

    for (final account in accounts) {
      final accountId = (account['id'] ?? '').toString();
      if (accountId.isEmpty) continue;
      balances[accountId] = await _repository.fetchAccountBalance(accountId);
    }

    return _CashOverviewData(
      currencyCode: (wallet['currency_code'] ?? 'SAR').toString(),
      currentlyHeld: _toInt(totals['currently_held_minor']),
      disbursed: _toInt(totals['disbursed_minor']),
      reportedExpenses: _toInt(totals['reported_expenses_minor']),
      notYetIssued: _toInt(totals['not_yet_issued_minor']),
      accounts: accounts
          .map(
            (account) => _AccountSummary(
              id: (account['id'] ?? '').toString(),
              name: (account['name'] ?? 'Cash account').toString(),
              balanceMinor: balances[(account['id'] ?? '').toString()] ?? 0,
              currencyCode: (account['currency_code'] ?? 'SAR').toString(),
            ),
          )
          .toList(),
    );
  }

  int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<void> _refresh() async {
    final future = _load();
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[CashOverview] refresh failed: $error\n$stackTrace');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      body: ResponsiveContent(
        child: SafeArea(
          child: FutureBuilder<_CashOverviewData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(
                  child: CircularProgressIndicator(color: ink),
                );
              }

              if (snapshot.hasError) {
                return RefreshableMessage(
                  onRefresh: _refresh,
                  child: _MessageState(
                    icon: Icons.lock_outline_rounded,
                    title: 'Cash access unavailable',
                    message: _friendlyError(snapshot.error),
                    actionLabel: 'Retry',
                    onAction: _refresh,
                  ),
                );
              }

              final data = snapshot.data!;

              return RefreshIndicator(
                color: ink,
                onRefresh: _refresh,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cash overview',
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        widget.organization.canViewCashAccounts
                            ? 'Track organization cash and active cash accounts'
                            : 'Track your wallet and active cash accounts',
                        style: TextStyle(
                          fontSize: 13,
                          color: Color(0xFF888888),
                        ),
                      ),
                      const SizedBox(height: 18),
                      _SummaryGrid(
                        currencyCode: data.currencyCode,
                        currentlyHeld: data.currentlyHeld,
                        disbursed: data.disbursed,
                        reportedExpenses: data.reportedExpenses,
                        notYetIssued: data.notYetIssued,
                      ),
                      const SizedBox(height: 18),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFEAEAEA)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Wallet snapshot',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: ink,
                              ),
                            ),
                            const SizedBox(height: 14),
                            _MetricRow(
                              label: 'Currently held',
                              amount: CashRepository.formatMoney(
                                data.currentlyHeld,
                                currency: data.currencyCode,
                              ),
                            ),
                            _MetricRow(
                              label: 'Disbursed',
                              amount: CashRepository.formatMoney(
                                data.disbursed,
                                currency: data.currencyCode,
                              ),
                            ),
                            _MetricRow(
                              label: 'Reported expenses',
                              amount: CashRepository.formatMoney(
                                data.reportedExpenses,
                                currency: data.currencyCode,
                              ),
                            ),
                            _MetricRow(
                              label: 'Available for issuance',
                              amount: CashRepository.formatMoney(
                                data.notYetIssued,
                                currency: data.currencyCode,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Operations',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...() {
                        final actions = <Widget>[];
                        if (widget.organization.canViewCashAccounts) {
                          actions.add(
                            _QuickActionButton(
                              icon: Icons.account_balance_wallet_outlined,
                              label: 'Accounts',
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => CashAccountsPage(
                                      organizationId: widget.organizationId,
                                      userId: widget.userId,
                                      organization: widget.organization,
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        }
                        if (widget.organization.canViewOwnCashWallet) {
                          actions.add(
                            _QuickActionButton(
                              icon: Icons.account_balance_wallet_rounded,
                              label: 'My wallet',
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => MyWalletPage(
                                      organizationId: widget.organizationId,
                                      userId: widget.userId,
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        }
                        if (widget.organization.canDisburseCash) {
                          actions.add(
                            _QuickActionButton(
                              icon: Icons.payments_outlined,
                              label: 'Disbursements',
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => DisbursementQueuePage(
                                      organizationId: widget.organizationId,
                                      userId: widget.userId,
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        }
                        if (widget.organization.canViewCashReconciliation) {
                          actions.add(
                            _QuickActionButton(
                              icon: Icons.sync_alt_rounded,
                              label: 'Reconciliation',
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ReconciliationPage(
                                      organizationId: widget.organizationId,
                                      userId: widget.userId,
                                      includeAll: true,
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        }
                        if (actions.isEmpty) {
                          return <Widget>[
                            const _MessageState(
                              icon: Icons.lock_outline_rounded,
                              title: 'Cash access unavailable',
                              message:
                                  'Your current role does not have access to this section.',
                            ),
                          ];
                        }
                        return <Widget>[
                          GridView.count(
                            crossAxisCount:
                                MediaQuery.sizeOf(context).width >= 1280
                                ? 4
                                : 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            childAspectRatio: 1.72,
                            children: actions,
                          ),
                        ];
                      }(),
                      if (widget.organization.canViewCashAccounts) ...[
                        const SizedBox(height: 18),
                        const Text(
                          'Active cash accounts',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (data.accounts.isEmpty)
                          const _MessageState(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'No active accounts',
                            message:
                                'Active cash accounts will appear here when available.',
                          )
                        else
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: data.accounts.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final account = data.accounts[index];
                              return Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: const Color(0xFFEAEAEA),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF2F2F2),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: const Icon(
                                        Icons.account_balance_wallet_outlined,
                                        color: ink,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            account.name,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800,
                                              color: ink,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'Available balance',
                                            style: TextStyle(
                                              color: muted,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      CashRepository.formatMoney(
                                        account.balanceMinor,
                                        currency: account.currencyCode,
                                      ),
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: ink,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  static String _friendlyError(Object? error) {
    final value = error?.toString() ?? 'Unknown error';
    if (value.contains('permission') || value.contains('row-level')) {
      return 'You do not have permission to view cash details in this organization.';
    }
    return value.replaceFirst('Exception: ', '');
  }
}

class _SummaryGrid extends StatelessWidget {
  const _SummaryGrid({
    required this.currencyCode,
    required this.currentlyHeld,
    required this.disbursed,
    required this.reportedExpenses,
    required this.notYetIssued,
  });

  final String currencyCode;
  final int currentlyHeld;
  final int disbursed;
  final int reportedExpenses;
  final int notYetIssued;

  @override
  Widget build(BuildContext context) {
    final cards = [
      _SummaryCard(
        label: 'Held',
        value: CashRepository.formatMoney(
          currentlyHeld,
          currency: currencyCode,
        ),
      ),
      _SummaryCard(
        label: 'Disbursed',
        value: CashRepository.formatMoney(disbursed, currency: currencyCode),
      ),
      _SummaryCard(
        label: 'Expenses',
        value: CashRepository.formatMoney(
          reportedExpenses,
          currency: currencyCode,
        ),
      ),
      _SummaryCard(
        label: 'Available',
        value: CashRepository.formatMoney(notYetIssued, currency: currencyCode),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: cards.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: constraints.maxWidth >= 900 ? 4 : 2,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.56,
          ),
          itemBuilder: (context, index) => cards[index],
        );
      },
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF666666),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111111),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.amount});

  final String label;
  final String amount;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: Color(0xFF666666)),
            ),
          ),
          Text(
            amount,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111111),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({
    this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData? icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(25),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 42, color: const Color(0xFF666666)),
              const SizedBox(height: 16),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF111111),
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF666666), fontSize: 13),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF111111),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CashOverviewData {
  const _CashOverviewData({
    required this.currencyCode,
    required this.currentlyHeld,
    required this.disbursed,
    required this.reportedExpenses,
    required this.notYetIssued,
    required this.accounts,
  });

  final String currencyCode;
  final int currentlyHeld;
  final int disbursed;
  final int reportedExpenses;
  final int notYetIssued;
  final List<_AccountSummary> accounts;
}

class _AccountSummary {
  const _AccountSummary({
    required this.id,
    required this.name,
    required this.balanceMinor,
    required this.currencyCode,
  });

  final String id;
  final String name;
  final int balanceMinor;
  final String currencyCode;
}

class _QuickActionButton extends StatelessWidget {
  const _QuickActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFEAEAEA)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFF2F2F2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: const Color(0xFF111111), size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFF111111),
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: Color(0xFF666666),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
