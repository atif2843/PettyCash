import 'package:flutter/material.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../data/cash_repository.dart';

class DisbursementQueuePage extends StatefulWidget {
  const DisbursementQueuePage({
    super.key,
    required this.organizationId,
    required this.userId,
  });

  final String organizationId;
  final String userId;

  @override
  State<DisbursementQueuePage> createState() => _DisbursementQueuePageState();
}

class _DisbursementQueuePageState extends State<DisbursementQueuePage> {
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
    _future = _repository.fetchDisbursementQueue();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.disbursementQueue,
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
    final future = _repository.fetchDisbursementQueue();
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[DisbursementQueue] refresh failed: $error\n$stackTrace');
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
          'Disbursement queue',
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
                  title: 'Queue unavailable',
                  message: _friendlyError(snapshot.error),
                  actionLabel: 'Retry',
                  onAction: _refresh,
                ),
              );
            }

            final requests = snapshot.data ?? const <Map<String, dynamic>>[];

            if (requests.isEmpty) {
              return RefreshableMessage(
                onRefresh: _refresh,
                child: const _MessageState(
                  icon: Icons.check_circle_outline_rounded,
                  title: 'No pending disbursements',
                  message:
                      'Approved or partially disbursed requests will appear here.',
                ),
              );
            }

            return RefreshIndicator(
              color: ink,
              onRefresh: _refresh,
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                itemCount: requests.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final request = requests[index];
                  return _DisbursementCard(
                    request: request,
                    repository: _repository,
                    onSubmitted: _refresh,
                  );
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
      return 'You do not have permission to view disbursement requests.';
    }
    return value.replaceFirst('Exception: ', '');
  }
}

class _DisbursementCard extends StatelessWidget {
  const _DisbursementCard({
    required this.request,
    required this.repository,
    required this.onSubmitted,
  });

  final Map<String, dynamic> request;
  final CashRepository repository;
  final Future<void> Function() onSubmitted;

  @override
  Widget build(BuildContext context) {
    final amount = CashRepository.formatMoney(
      _toInt(request['approved_minor']),
      currency: 'SAR',
    );
    final remaining = CashRepository.formatMoney(
      _toInt(request['remaining_minor']),
      currency: 'SAR',
    );

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () async {
          final changed = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (context) => _DisbursementFormPage(
                request: request,
                repository: repository,
              ),
            ),
          );
          if (changed == true) {
            await onSubmitted();
          }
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
                      request['request_number']?.toString() ?? 'Request',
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
                      (request['status'] ?? 'approved').toString().replaceAll(
                        '_',
                        ' ',
                      ),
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
                request['requester_name']?.toString() ?? 'Employee',
                style: const TextStyle(
                  color: Color(0xFF111111),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                request['purpose']?.toString() ?? 'Cash request',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: Color(0xFF666666)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _AmountStat(label: 'Approved', value: amount),
                  ),
                  Expanded(
                    child: _AmountStat(label: 'Remaining', value: remaining),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  _toInt(request['remaining_minor']) > 0
                      ? 'Ready for payment'
                      : 'Fully disbursed',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _toInt(request['remaining_minor']) > 0
                        ? const Color(0xFF237A4B)
                        : const Color(0xFF777777),
                  ),
                ),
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

class _AmountStat extends StatelessWidget {
  const _AmountStat({required this.label, required this.value});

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
            color: Color(0xFF666666),
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFF111111),
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _DisbursementFormPage extends StatefulWidget {
  const _DisbursementFormPage({
    required this.request,
    required this.repository,
  });

  final Map<String, dynamic> request;
  final CashRepository repository;

  @override
  State<_DisbursementFormPage> createState() => _DisbursementFormPageState();
}

class _DisbursementFormPageState extends State<_DisbursementFormPage> {
  static const Color ink = Color(0xFF111111);

  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _referenceController = TextEditingController();
  bool _submitting = false;
  List<Map<String, dynamic>> _accounts = const [];
  String? _selectedAccountId;

  @override
  void initState() {
    super.initState();
    _amountController.text = _numberToString(
      _toInt(widget.request['remaining_minor']),
    );
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    try {
      final accounts = await widget.repository.fetchActiveAccounts();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _selectedAccountId = accounts.isEmpty
            ? null
            : accounts.first['id'].toString();
      });
    } catch (_) {
      setState(() => _accounts = const []);
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAccountId == null || _selectedAccountId!.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an active cash account.')),
      );
      return;
    }

    setState(() => _submitting = true);

    try {
      final amountMinor = _parseAmount(_amountController.text);
      final requestId = widget.request['id'].toString();
      final receivedBy = (widget.request['requester_id'] ?? '').toString();
      final response = await widget.repository.recordDisbursement(
        requestId: requestId,
        cashAccountId: _selectedAccountId!,
        receivedBy: receivedBy,
        amountMinor: amountMinor,
        reference: _referenceController.text.trim().isEmpty
            ? null
            : _referenceController.text.trim(),
      );

      if (!mounted) return;
      if (response.containsKey('error')) {
        throw Exception(response['error'].toString());
      }

      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Disbursement recorded successfully.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_friendlyError(error))));
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  String _friendlyError(Object? error) {
    final value = error?.toString() ?? 'Unable to record disbursement.';
    return value.replaceFirst('Exception: ', '');
  }

  static String _numberToString(int minor) {
    final value = minor.abs() / 100;
    return value.toStringAsFixed(2);
  }

  static int _parseAmount(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) return 0;
    final parsed = double.tryParse(normalized) ?? 0;
    return (parsed * 100).round();
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final requestAmount = _toInt(widget.request['approved_minor']);
    final remaining = _toInt(widget.request['remaining_minor']);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: ink,
        elevation: 0,
        title: const Text(
          'New disbursement',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: ResponsiveContent(
        maxWidth: 900,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFEAEAEA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.request['request_number']?.toString() ??
                              'Request',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.request['purpose']?.toString() ?? 'Purpose',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF666666),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Approved: ${CashRepository.formatMoney(requestAmount, currency: 'SAR')}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF444444),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                'Remaining: ${CashRepository.formatMoney(remaining, currency: 'SAR')}',
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF237A4B),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Cash account',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF666666),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: _selectedAccountId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                    ),
                    items: _accounts
                        .map(
                          (account) => DropdownMenuItem<String>(
                            value: account['id'].toString(),
                            child: Text(account['name'].toString()),
                          ),
                        )
                        .toList(),
                    onChanged: (value) =>
                        setState(() => _selectedAccountId = value),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Amount',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF666666),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      prefixText: 'SAR ',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                    ),
                    validator: (value) {
                      final amount = _parseAmount(value ?? '');
                      if (amount <= 0) {
                        return 'Enter an amount greater than zero.';
                      }
                      if (amount > remaining) {
                        return 'Amount exceeds remaining approved cash.';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Reference (optional)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF666666),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _referenceController,
                    maxLength: 180,
                    decoration: InputDecoration(
                      hintText: 'e.g. Payroll advance',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(15),
                        borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: FilledButton(
                      onPressed: _submitting ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: ink,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Record disbursement',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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
