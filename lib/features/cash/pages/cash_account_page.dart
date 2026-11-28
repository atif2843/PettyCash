import 'package:flutter/material.dart';

import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';
import '../../../core/sync/cashly_sync_service.dart';

import '../../auth/auth_service.dart';
import '../data/cash_repository.dart';

class CashAccountsPage extends StatefulWidget {
  const CashAccountsPage({
    super.key,
    required this.organizationId,
    required this.userId,
    required this.organization,
  });

  final String organizationId;
  final String userId;
  final OrganizationAccess organization;

  @override
  State<CashAccountsPage> createState() => _CashAccountsPageState();
}

class _CashAccountsPageState extends State<CashAccountsPage> {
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
    _future = _loadAccounts();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.cashAccounts,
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

  Future<List<Map<String, dynamic>>> _loadAccounts() async {
    final accounts = await _repository.fetchCashAccounts(includeInactive: true);
    final rows = <Map<String, dynamic>>[];

    for (final account in accounts) {
      final accountId = (account['id'] ?? '').toString();
      if (accountId.isEmpty) continue;

      final balance = await _repository.fetchAccountBalance(accountId);
      rows.add({...account, 'balance_minor': balance});
    }

    return rows;
  }

  Future<void> _refresh() async {
    final future = _loadAccounts();
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[CashAccounts] refresh failed: $error\n$stackTrace');
    }
  }

  bool get _canManageAccounts => widget.organization.canManageCashAccounts;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: ink,
        elevation: 0,
        title: const Text(
          'Cash accounts',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      floatingActionButton: _canManageAccounts
          ? FloatingActionButton(
              onPressed: _showCreateSheet,
              backgroundColor: ink,
              child: const Icon(Icons.add, color: Colors.white),
            )
          : null,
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
                  title: 'Accounts unavailable',
                  message: _friendlyError(snapshot.error),
                  actionLabel: 'Retry',
                  onAction: _refresh,
                ),
              );
            }

            final accounts = snapshot.data ?? const <Map<String, dynamic>>[];
            if (accounts.isEmpty) {
              return RefreshableMessage(
                onRefresh: _refresh,
                child: _MessageState(
                  icon: Icons.account_balance_wallet_outlined,
                  title: 'No cash accounts found',
                  message: _canManageAccounts
                      ? 'Create a cash account to start managing allocations.'
                      : 'No company cash accounts are available yet. Contact an administrator.',
                ),
              );
            }

            return RefreshIndicator(
              color: ink,
              onRefresh: _refresh,
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
                itemCount: accounts.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final account = accounts[index];
                  return _CashAccountCard(
                    account: account,
                    onTap: () {
                      Navigator.of(context)
                          .push(
                            MaterialPageRoute(
                              builder: (_) => CashAccountDetailPage(
                                account: account,
                                repository: _repository,
                                canManageAccounts: _canManageAccounts,
                              ),
                            ),
                          )
                          .then((changed) {
                            if (changed == true && mounted) _refresh();
                          });
                    },
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _showCreateSheet() async {
    final members = await _repository.fetchOrganizationMembers();
    if (!mounted) return;
    final nameController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String? custodianId;
    var saving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(context).viewInsets.bottom + 22,
          ),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Create cash account',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: nameController,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Account name',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter an account name.'
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: custodianId,
                  decoration: const InputDecoration(
                    labelText: 'Custodian (optional)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('No custodian'),
                    ),
                    ...members.map(
                      (member) => DropdownMenuItem<String?>(
                        value: member['id'].toString(),
                        child: Text(
                          (member['full_name'] ?? 'Member').toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setSheetState(() => custodianId = value),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: saving
                        ? null
                        : () async {
                            if (!formKey.currentState!.validate()) return;
                            setSheetState(() => saving = true);
                            try {
                              await _repository.createCashAccount(
                                name: nameController.text.trim(),
                                custodianId: custodianId,
                              );
                              if (sheetContext.mounted) {
                                Navigator.pop(sheetContext, true);
                              }
                            } catch (error) {
                              if (sheetContext.mounted) {
                                setSheetState(() => saving = false);
                                ScaffoldMessenger.of(sheetContext).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Could not create cash account: $error',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: ink,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Create account'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    nameController.dispose();
    if (saved == true) await _refresh();
  }

  static String _friendlyError(Object? error) {
    final value = error?.toString() ?? 'Unknown error';
    if (value.contains('permission') || value.contains('row-level')) {
      return 'You do not have permission to view cash accounts.';
    }
    return value.replaceFirst('Exception: ', '');
  }
}

class _CashAccountCard extends StatelessWidget {
  const _CashAccountCard({required this.account, required this.onTap});

  final Map<String, dynamic> account;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final balanceMinor = _toInt(account['balance_minor']);
    final isActive = account['is_active'] == true;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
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
                      account['name']?.toString() ?? 'Cash account',
                      style: const TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 16,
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
                      color: isActive
                          ? const Color(0xFFEAF7EF)
                          : const Color(0xFFF1F1F1),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isActive ? 'Active' : 'Inactive',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: isActive
                            ? const Color(0xFF237A4B)
                            : const Color(0xFF666666),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _ValueBlock(
                      label: 'Currency',
                      value: (account['currency_code'] ?? 'SAR').toString(),
                    ),
                  ),
                  Expanded(
                    child: _ValueBlock(
                      label: 'Balance',
                      value: CashRepository.formatMoney(
                        balanceMinor,
                        currency: (account['currency_code'] ?? 'SAR')
                            .toString(),
                      ),
                    ),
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

class CashAccountDetailPage extends StatefulWidget {
  const CashAccountDetailPage({
    super.key,
    required this.account,
    required this.repository,
    required this.canManageAccounts,
  });

  final Map<String, dynamic> account;
  final CashRepository repository;
  final bool canManageAccounts;

  @override
  State<CashAccountDetailPage> createState() => _CashAccountDetailPageState();
}

class _CashAccountDetailPageState extends State<CashAccountDetailPage> {
  static const Color ink = Color(0xFF111111);

  late Future<_CashAccountDetailData> _future;
  late final CashlySyncSubscription _syncSubscription;
  late Map<String, dynamic> _account;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _account = Map<String, dynamic>.from(widget.account);
    _future = _load();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.repository.organizationId,
      category: CashlySyncCategory.cashAccounts,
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

  Future<_CashAccountDetailData> _load() async {
    final generation = ++_loadGeneration;
    final accountId = _account['id'].toString();
    final results = await Future.wait([
      widget.repository.fetchAccountTransactions(accountId),
      widget.repository.fetchCashAccount(accountId),
      widget.repository.fetchAccountBalance(accountId),
    ]);
    final account = Map<String, dynamic>.from(results[1] as Map)
      ..['balance_minor'] = results[2];
    if (generation == _loadGeneration) _account = account;
    return _CashAccountDetailData(
      account: account,
      transactions: (results[0] as List<Map<String, dynamic>>),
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
      debugPrint('[CashAccountDetail] refresh failed: $error\n$stackTrace');
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountId = _account['id'].toString();
    final balanceMinor = _toInt(_account['balance_minor']);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: ink,
        elevation: 0,
        title: Text(
          _account['name']?.toString() ?? 'Cash account',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: widget.canManageAccounts
            ? [
                IconButton(
                  tooltip: 'Edit account',
                  onPressed: _editAccount,
                  icon: const Icon(Icons.edit_outlined),
                ),
                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'toggle') _toggleActive();
                    if (value == 'delete') _deleteAccount();
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'toggle',
                      child: Text(
                        _account['is_active'] == true
                            ? 'Deactivate account'
                            : 'Reactivate account',
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      enabled: _account['is_active'] != true,
                      child: const Text('Delete account'),
                    ),
                  ],
                ),
              ]
            : null,
      ),
      body: ResponsiveContent(
        child: FutureBuilder<_CashAccountDetailData>(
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
                  icon: Icons.cloud_off_outlined,
                  title: 'Transactions unavailable',
                  message: snapshot.error.toString(),
                  actionLabel: 'Retry',
                  onAction: _refresh,
                ),
              );
            }

            final data = snapshot.data!;
            final account = data.account;
            final transactions = data.transactions;

            return RefreshIndicator(
              color: ink,
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
                children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFEAEAEA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          account['name']?.toString() ?? 'Cash account',
                          style: const TextStyle(
                            color: ink,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _SummaryRow(
                          label: 'Available balance',
                          value: CashRepository.formatMoney(
                            balanceMinor,
                            currency: (account['currency_code'] ?? 'SAR')
                                .toString(),
                          ),
                        ),
                        _SummaryRow(
                          label: 'Status',
                          value: account['is_active'] == true
                              ? 'Active'
                              : 'Inactive',
                        ),
                        _SummaryRow(
                          label: 'Account ID',
                          value: accountId.substring(0, 8),
                        ),
                      ],
                    ),
                  ),
                  if (widget.canManageAccounts) ...[
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: account['is_active'] == true
                            ? _addFunds
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                        label: const Text('Add funds'),
                        style: FilledButton.styleFrom(
                          backgroundColor: ink,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Opening balance is available only before the first ledger transaction. Use replenishment for subsequent funding.',
                      style: const TextStyle(
                        color: Color(0xFF777777),
                        fontSize: 11,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  const Text(
                    'Recent transactions',
                    style: TextStyle(
                      color: ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (transactions.isEmpty)
                    const _MessageState(
                      icon: Icons.receipt_long_outlined,
                      title: 'No transactions yet',
                      message:
                          'Opening balance and replenishment entries will appear here.',
                    )
                  else
                    ListView.separated(
                      physics: const NeverScrollableScrollPhysics(),
                      shrinkWrap: true,
                      itemCount: transactions.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final transaction = transactions[index];
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: const Color(0xFFEAEAEA)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      (transaction['transaction_type'] ??
                                              'transaction')
                                          .toString()
                                          .replaceAll('_', ' '),
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: ink,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      transaction['reference']?.toString() ??
                                          transaction['description']
                                              ?.toString() ??
                                          'Cash ledger entry',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF666666),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                '${transaction['direction'] == 'out' ? '−' : '+'}${CashRepository.formatMoney(_toInt(transaction['amount_minor']), currency: (_account['currency_code'] ?? 'SAR').toString())}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: transaction['direction'] == 'out'
                                      ? const Color(0xFF9B2E2E)
                                      : const Color(0xFF176B43),
                                ),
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

  Future<void> _addFunds() async {
    final amountController = TextEditingController();
    final referenceController = TextEditingController();
    final descriptionController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final existingTransactions = await widget.repository
        .fetchAccountTransactions(_account['id'].toString());
    if (!mounted) return;
    final opening = existingTransactions.isEmpty;
    var saving = false;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(context).viewInsets.bottom + 22,
          ),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  opening ? 'Record opening balance' : 'Replenish cash account',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Amount (${_account['currency_code'] ?? 'SAR'})',
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) => _parseMinor(value ?? '') <= 0
                      ? 'Enter a valid amount greater than zero.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: referenceController,
                  decoration: const InputDecoration(
                    labelText: 'Reference',
                    hintText: 'e.g. Initial cash funding / Transfer reference',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Reference is required.'
                      : value.trim().length > 200
                      ? 'Maximum 200 characters.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: descriptionController,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: saving
                        ? null
                        : () async {
                            if (!formKey.currentState!.validate()) return;
                            setSheetState(() => saving = true);
                            try {
                              await widget.repository.recordAccountTransaction(
                                accountId: _account['id'].toString(),
                                transactionType: opening
                                    ? 'opening_balance'
                                    : 'replenishment',
                                amountMinor: _parseMinor(amountController.text),
                                reference: referenceController.text.trim(),
                                description:
                                    descriptionController.text.trim().isEmpty
                                    ? null
                                    : descriptionController.text.trim(),
                              );
                              if (sheetContext.mounted) {
                                Navigator.pop(sheetContext, true);
                              }
                            } catch (error) {
                              if (sheetContext.mounted) {
                                setSheetState(() => saving = false);
                                ScaffoldMessenger.of(sheetContext).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Could not add funds: $error',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: ink,
                      foregroundColor: Colors.white,
                    ),
                    child: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Confirm funding'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    amountController.dispose();
    referenceController.dispose();
    descriptionController.dispose();
    if (saved == true && mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _editAccount() async {
    final members = await widget.repository.fetchOrganizationMembers();
    if (!mounted) return;
    final nameController = TextEditingController(
      text: (_account['name'] ?? '').toString(),
    );
    String? custodianId = _account['custodian_id']?.toString();
    if (custodianId != null &&
        !members.any((member) => member['id'].toString() == custodianId)) {
      custodianId = null;
    }
    final formKey = GlobalKey<FormState>();
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(context).viewInsets.bottom + 22,
          ),
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Edit cash account',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: nameController,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Account name',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter an account name.'
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: custodianId,
                  decoration: const InputDecoration(
                    labelText: 'Custodian (optional)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('No custodian'),
                    ),
                    ...members.map(
                      (member) => DropdownMenuItem<String?>(
                        value: member['id'].toString(),
                        child: Text(
                          (member['full_name'] ?? 'Member').toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setSheetState(() => custodianId = value),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () async {
                      if (!formKey.currentState!.validate()) return;
                      try {
                        await widget.repository.updateCashAccount(
                          accountId: _account['id'].toString(),
                          name: nameController.text.trim(),
                          custodianId: custodianId,
                          isActive: _account['is_active'] == true,
                        );
                        if (sheetContext.mounted) {
                          Navigator.pop(sheetContext, true);
                        }
                      } catch (error) {
                        if (sheetContext.mounted) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            SnackBar(
                              content: Text('Could not update account: $error'),
                            ),
                          );
                        }
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: ink,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Save changes'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    nameController.dispose();
    if (saved == true && mounted) Navigator.pop(context, true);
  }

  Future<void> _toggleActive() async {
    final currentlyActive = _account['is_active'] == true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          currentlyActive ? 'Deactivate account?' : 'Reactivate account?',
        ),
        content: Text(
          currentlyActive
              ? 'An account with only its opening-balance entry may be deactivated. Accounts with other transactions, disbursements, or returns must remain active.'
              : 'This account will become available for new disbursements and funding.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.repository.updateCashAccount(
        accountId: _account['id'].toString(),
        name: _account['name'].toString(),
        custodianId: _account['custodian_id']?.toString(),
        isActive: !currentlyActive,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error, stackTrace) {
      debugPrint(
        '[CashAccountDetail] status update failed: $error\n$stackTrace',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _accountActionError(
                error,
                fallback: 'Could not update account status. Please try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete cash account?'),
        content: const Text(
          'Accounts with activity beyond the opening-balance entry cannot be deactivated or deleted. Accounts with only an opening balance may be deactivated first and then deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF9B2E2E),
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.repository.deleteCashAccount(_account['id'].toString());
      if (mounted) Navigator.pop(context, true);
    } catch (error, stackTrace) {
      debugPrint('[CashAccountDetail] delete failed: $error\n$stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _accountActionError(
                error,
                fallback: 'Could not delete cash account. Please try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  static String _accountActionError(Object error, {required String fallback}) {
    final message = error.toString().toLowerCase();
    if (message.contains('financial history') ||
        message.contains('beyond its opening balance')) {
      return 'This account has activity beyond its opening balance. It must remain active and cannot be deleted. Reactivate it if it is already inactive.';
    }
    if (message.contains('23503') || message.contains('foreign key')) {
      return 'This account still has linked financial records and cannot be deleted. Review its transaction history.';
    }
    return fallback;
  }

  static int _parseMinor(String value) {
    final normalized = value.trim().replaceAll(',', '');
    final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(normalized);
    if (match == null) return 0;
    final whole = int.tryParse(match.group(1)!) ?? 0;
    final fraction = (match.group(2) ?? '').padRight(2, '0');
    return whole * 100 + (int.tryParse(fraction) ?? 0);
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}

class _CashAccountDetailData {
  const _CashAccountDetailData({
    required this.account,
    required this.transactions,
  });

  final Map<String, dynamic> account;
  final List<Map<String, dynamic>> transactions;
}

class _ValueBlock extends StatelessWidget {
  const _ValueBlock({required this.label, required this.value});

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
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF666666), fontSize: 12),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              color: Color(0xFF111111),
              fontSize: 12,
              fontWeight: FontWeight.w800,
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
