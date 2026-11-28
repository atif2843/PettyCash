import 'package:flutter/material.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../data/cash_repository.dart';

class MyWalletPage extends StatefulWidget {
  const MyWalletPage({
    super.key,
    required this.organizationId,
    required this.userId,
  });

  final String organizationId;
  final String userId;

  @override
  State<MyWalletPage> createState() => _MyWalletPageState();
}

class _MyWalletPageState extends State<MyWalletPage> {
  static const Color ink = Color(0xFF111111);

  late final CashRepository _repository;
  late Future<_WalletSummary> _future;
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
      category: CashlySyncCategory.wallet,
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

  Future<_WalletSummary> _load() async {
    final wallet = await _repository.fetchMyWallet();
    final totals = Map<String, dynamic>.from(
      (wallet['totals'] as Map?) ?? const <String, dynamic>{},
    );
    final queue = await _repository.fetchDisbursementQueue();
    final myQueue = queue
        .where(
          (request) => request['requester_id']?.toString() == widget.userId,
        )
        .toList();

    return _WalletSummary(
      currencyCode: (wallet['currency_code'] ?? 'SAR').toString(),
      currentlyHeld: _toInt(totals['currently_held_minor']),
      disbursed: _toInt(totals['disbursed_minor']),
      reportedExpenses: _toInt(totals['reported_expenses_minor']),
      notYetIssued: _toInt(totals['not_yet_issued_minor']),
      activeRequests: myQueue,
    );
  }

  Future<void> _refresh() async {
    final future = _load();
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[MyWallet] refresh failed: $error\n$stackTrace');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: ink,
        elevation: 0,
        title: const Text(
          'My wallet',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ResponsiveContent(
        child: FutureBuilder<_WalletSummary>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator(color: ink));
            }

            if (snapshot.hasError) {
              return RefreshableMessage(
                onRefresh: _refresh,
                child: _MessageState(
                  icon: Icons.lock_outline_rounded,
                  title: 'Wallet unavailable',
                  message: _friendlyError(snapshot.error),
                  actionLabel: 'Retry',
                  onAction: _refresh,
                ),
              );
            }

            final wallet = snapshot.data!;

            return RefreshIndicator(
              color: ink,
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                children: [
                  _SummaryGrid(
                    currencyCode: wallet.currencyCode,
                    currentlyHeld: wallet.currentlyHeld,
                    disbursed: wallet.disbursed,
                    reportedExpenses: wallet.reportedExpenses,
                    notYetIssued: wallet.notYetIssued,
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'My active cash requests',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (wallet.activeRequests.isEmpty)
                    const _MessageState(
                      icon: Icons.account_balance_wallet_outlined,
                      title: 'No active wallet items',
                      message:
                          'Approved or partially disbursed cash requests will appear here.',
                    )
                  else
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: wallet.activeRequests.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final request = wallet.activeRequests[index];
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFFEAEAEA)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      request['request_number']?.toString() ??
                                          'Cash request',
                                      style: const TextStyle(
                                        color: ink,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    request['status']?.toString() ?? 'active',
                                    style: const TextStyle(
                                      color: Color(0xFF666666),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                request['purpose']?.toString() ??
                                    'Cash activity',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF666666),
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _Metric(
                                      label: 'Approved',
                                      value: CashRepository.formatMoney(
                                        _toInt(request['approved_minor']),
                                        currency: wallet.currencyCode,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: _Metric(
                                      label: 'Remaining',
                                      value: CashRepository.formatMoney(
                                        _toInt(request['remaining_minor']),
                                        currency: wallet.currencyCode,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  static String _friendlyError(Object? error) {
    final value = error?.toString() ?? 'Unknown error';
    if (value.contains('permission') || value.contains('row-level')) {
      return 'You do not have permission to view your wallet.';
    }
    return value.replaceFirst('Exception: ', '');
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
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

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Color(0xFF666666), fontSize: 11),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF111111),
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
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
        padding: const EdgeInsets.all(24),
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

class _WalletSummary {
  const _WalletSummary({
    required this.currencyCode,
    required this.currentlyHeld,
    required this.disbursed,
    required this.reportedExpenses,
    required this.notYetIssued,
    required this.activeRequests,
  });

  final String currencyCode;
  final int currentlyHeld;
  final int disbursed;
  final int reportedExpenses;
  final int notYetIssued;
  final List<Map<String, dynamic>> activeRequests;
}
