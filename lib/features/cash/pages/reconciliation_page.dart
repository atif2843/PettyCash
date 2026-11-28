import 'package:flutter/material.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../data/cash_repository.dart';

class ReconciliationPage extends StatefulWidget {
  const ReconciliationPage({
    super.key,
    required this.organizationId,
    required this.userId,
    required this.includeAll,
  });

  final String organizationId;
  final String userId;
  final bool includeAll;

  @override
  State<ReconciliationPage> createState() => _ReconciliationPageState();
}

class _ReconciliationPageState extends State<ReconciliationPage> {
  static const Color ink = Color(0xFF111111);

  late final CashRepository _repository;
  late Future<List<Map<String, dynamic>>> _future;
  late final CashlySyncSubscription _syncSubscription;

  @override
  void initState() {
    super.initState();
    _repository = CashRepository(
      organizationId: widget.organizationId,
      userId: widget.userId,
    );
    _future = _repository.fetchReconciliationItems(
      includeAll: widget.includeAll,
    );
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.reconciliation,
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

  Future<void> _refresh() async {
    final future = _repository.fetchReconciliationItems(
      includeAll: widget.includeAll,
    );
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[Reconciliation] refresh failed: $error\n$stackTrace');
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
          'Reconciliation',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ResponsiveContent(
        child: FutureBuilder<List<Map<String, dynamic>>>(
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
                  title: 'Reconciliation unavailable',
                  message: _friendlyError(snapshot.error),
                  actionLabel: 'Retry',
                  onAction: _refresh,
                ),
              );
            }

            final items = snapshot.data ?? const <Map<String, dynamic>>[];

            if (items.isEmpty) {
              return RefreshableMessage(
                onRefresh: _refresh,
                child: const _MessageState(
                  icon: Icons.receipt_long_outlined,
                  title: 'No reconciliation items',
                  message:
                      'Open allocations and outstanding returns will appear here.',
                ),
              );
            }

            return RefreshIndicator(
              color: ink,
              onRefresh: _refresh,
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                itemCount: items.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return _ReconciliationCard(item: item);
                },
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
      return 'You do not have permission to view reconciliation data.';
    }
    return value.replaceFirst('Exception: ', '');
  }
}

class _ReconciliationCard extends StatelessWidget {
  const _ReconciliationCard({required this.item});

  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final status = item['status']?.toString() ?? 'active';
    final reported = CashRepository.formatMoney(
      _toInt(item['reported_expenses_minor']),
      currency: 'SAR',
    );
    final disbursed = CashRepository.formatMoney(
      _toInt(item['disbursed_minor']),
      currency: 'SAR',
    );
    final returned = CashRepository.formatMoney(
      _toInt(item['returned_minor']),
      currency: 'SAR',
    );
    final remaining = CashRepository.formatMoney(
      _toInt(item['remaining_minor']),
      currency: 'SAR',
    );

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            builder: (sheetContext) => _ReconciliationDetailsSheet(item: item),
          );
        },
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFEAEAEA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item['request_number']?.toString() ?? 'Allocation',
                      style: const TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F1F1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      status.replaceAll('_', ' '),
                      style: const TextStyle(
                        color: Color(0xFF333333),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                item['employee_name']?.toString() ?? 'Employee',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF111111),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                item['purpose']?.toString() ?? 'Cash allocation',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: Color(0xFF666666)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _Metric(label: 'Disbursed', value: disbursed),
                  ),
                  Expanded(
                    child: _Metric(label: 'Expenses', value: reported),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _Metric(label: 'Returned', value: returned),
                  ),
                  Expanded(
                    child: _Metric(label: 'Remaining', value: remaining),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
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
          style: const TextStyle(
            fontSize: 11,
            color: Color(0xFF666666),
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13,
            color: Color(0xFF111111),
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _ReconciliationDetailsSheet extends StatelessWidget {
  const _ReconciliationDetailsSheet({required this.item});

  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final approved = CashRepository.formatMoney(
      _toInt(item['approved_minor']),
      currency: 'SAR',
    );
    final disbursed = CashRepository.formatMoney(
      _toInt(item['disbursed_minor']),
      currency: 'SAR',
    );
    final expenses = CashRepository.formatMoney(
      _toInt(item['reported_expenses_minor']),
      currency: 'SAR',
    );
    final returned = CashRepository.formatMoney(
      _toInt(item['returned_minor']),
      currency: 'SAR',
    );
    final remaining = CashRepository.formatMoney(
      _toInt(item['remaining_minor']),
      currency: 'SAR',
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item['request_number']?.toString() ?? 'Allocation',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF111111),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _BreakdownRow(
              label: 'Assigned employee',
              value: item['employee_name']?.toString() ?? 'Employee',
            ),
            _BreakdownRow(label: 'Approved amount', value: approved),
            _BreakdownRow(label: 'Disbursed amount', value: disbursed),
            _BreakdownRow(label: 'Reported expenses', value: expenses),
            _BreakdownRow(label: 'Returned cash', value: returned),
            _BreakdownRow(label: 'Outstanding balance', value: remaining),
            const Divider(height: 28),
            const Text(
              'Use the secure backend reconciliation RPCs to handle the final closeout and return approval.',
              style: TextStyle(fontSize: 12, color: Color(0xFF666666)),
            ),
          ],
        ),
      ),
    );
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Color(0xFF666666)),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF111111),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  const _MessageState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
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
            Icon(icon, size: 42, color: const Color(0xFF666666)),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Color(0xFF111111),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Color(0xFF666666)),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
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
