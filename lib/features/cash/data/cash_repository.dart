import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

class CashRepository {
  CashRepository({required this.organizationId, required this.userId})
    : _client = Supabase.instance.client;

  final String organizationId;
  final String userId;
  final SupabaseClient _client;

  Future<Map<String, dynamic>> fetchMyWallet() async {
    final response = await _client.rpc(
      'get_employee_cash_wallet',
      params: {'p_organization_id': organizationId, 'p_employee_id': userId},
    );
    return Map<String, dynamic>.from(response as Map);
  }

  Future<Map<String, dynamic>> fetchOrganizationCashOverview() async {
    final response = await _client.rpc(
      'get_organization_cash_overview',
      params: {'p_organization_id': organizationId},
    );
    return Map<String, dynamic>.from(response as Map);
  }

  Future<List<Map<String, dynamic>>> fetchCashAccounts({
    bool includeInactive = false,
  }) async {
    var query = _client
        .from('cash_accounts')
        .select('id, name, is_active, currency_code, custodian_id, created_at')
        .eq('organization_id', organizationId);

    if (!includeInactive) {
      query = query.eq('is_active', true);
    }

    final rows = await query.order('name');
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> fetchAccountTransactions(
    String accountId,
  ) async {
    final rows = await _client
        .from('cash_transactions')
        .select(
          'id, transaction_type, direction, amount_minor, reference, description, created_at',
        )
        .eq('organization_id', organizationId)
        .eq('cash_account_id', accountId)
        .order('created_at', ascending: false)
        .limit(25);

    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> fetchCashAccount(String accountId) async {
    final row = await _client
        .from('cash_accounts')
        .select('id, name, is_active, currency_code, custodian_id, created_at')
        .eq('organization_id', organizationId)
        .eq('id', accountId)
        .single();
    return Map<String, dynamic>.from(row);
  }

  Future<Map<String, dynamic>> createCashAccount({
    required String name,
    String? custodianId,
    String currencyCode = 'SAR',
  }) async {
    final response = await _client.rpc(
      'create_cash_account',
      params: {
        'p_organization_id': organizationId,
        'p_name': name,
        'p_custodian_id': custodianId,
      },
    );
    if (response is Map) return Map<String, dynamic>.from(response);
    return {'result': response.toString()};
  }

  Future<List<Map<String, dynamic>>> fetchOrganizationMembers() async {
    final memberships = await _client
        .from('organization_members')
        .select('user_id')
        .eq('organization_id', organizationId)
        .eq('is_active', true)
        .order('created_at');
    final ids = (memberships as List)
        .map((row) => (row as Map)['user_id'].toString())
        .toSet()
        .toList();
    if (ids.isEmpty) return const <Map<String, dynamic>>[];
    final profiles = await _client
        .from('profiles')
        .select('id, full_name')
        .inFilter('id', ids)
        .order('full_name');
    return (profiles as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> updateCashAccount({
    required String accountId,
    required String name,
    String? custodianId,
    required bool isActive,
  }) async {
    await _client.rpc(
      'update_cash_account',
      params: {
        'p_cash_account_id': accountId,
        'p_name': name,
        'p_custodian_id': custodianId,
        'p_is_active': isActive,
      },
    );
  }

  Future<void> deleteCashAccount(String accountId) async {
    await _client.rpc(
      'delete_cash_account',
      params: {'p_cash_account_id': accountId},
    );
  }

  Future<Map<String, dynamic>> recordAccountTransaction({
    required String accountId,
    required String transactionType,
    required int amountMinor,
    String? reference,
    String? description,
  }) async {
    final response = await _client.rpc(
      'record_cash_account_transaction',
      params: {
        'p_cash_account_id': accountId,
        'p_transaction_type': transactionType,
        'p_amount_minor': amountMinor,
        'p_reference': reference,
        'p_description': description,
      },
    );
    if (response is Map) return Map<String, dynamic>.from(response);
    return {'result': response.toString()};
  }

  Future<List<Map<String, dynamic>>> fetchActiveAccounts() async {
    final rows = await _client
        .from('cash_accounts')
        .select('id, name, is_active, currency_code, custodian_id')
        .eq('organization_id', organizationId)
        .eq('is_active', true)
        .order('name');

    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<int> fetchAccountBalance(String accountId) async {
    final response = await _client.rpc(
      'get_cash_account_balance',
      params: {'p_cash_account_id': accountId},
    );
    if (response is num) return response.toInt();
    if (response is int) return response;
    return int.tryParse(response.toString()) ?? 0;
  }

  Future<List<Map<String, dynamic>>> fetchDisbursementQueue() async {
    final rows = await _client
        .from('petty_cash_requests')
        .select(
          'id, request_number, requester_id, purpose, amount_minor, status, '
          'created_at',
        )
        .eq('organization_id', organizationId)
        .inFilter('status', ['approved', 'partially_disbursed'])
        .order('created_at', ascending: false);

    final requests = (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    if (requests.isEmpty) return const <Map<String, dynamic>>[];

    final requesterIds = requests
        .map((request) => request['requester_id'].toString())
        .toSet()
        .toList();
    final profiles = requesterIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _client
              .from('profiles')
              .select('id, full_name')
              .inFilter('id', requesterIds);

    final lookup = <String, String>{
      for (final profile in profiles as List)
        profile['id'].toString(): (profile['full_name'] ?? 'Employee')
            .toString(),
    };

    final queue = <Map<String, dynamic>>[];
    for (final request in requests) {
      final requestId = request['id'].toString();
      final allocations = await _client
          .from('cash_allocations')
          .select('id, approved_amount_minor, released_amount_minor, status')
          .eq('organization_id', organizationId)
          .eq('request_id', requestId)
          .order('created_at', ascending: false);

      final allocationList = (allocations as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

      final approvedMinor = allocationList.fold<int>(
        0,
        (sum, item) => sum + _toInt(item['approved_amount_minor']),
      );
      final disbursedMinor = await _sumFromTable(
        'cash_disbursements',
        'amount_minor',
        where: {'request_id': requestId},
      );
      final remainingMinor = (approvedMinor - disbursedMinor).clamp(
        0,
        approvedMinor,
      );

      queue.add({
        'id': request['id'],
        'request_number': request['request_number'],
        'requester_id': request['requester_id'],
        'requester_name':
            lookup[request['requester_id'].toString()] ?? 'Employee',
        'purpose': request['purpose'],
        'status': request['status'],
        'approved_minor': approvedMinor,
        'disbursed_minor': disbursedMinor,
        'remaining_minor': remainingMinor,
        'amount_minor': _toInt(request['amount_minor']),
        'created_at': request['created_at'],
      });
    }

    return queue;
  }

  Future<List<Map<String, dynamic>>> fetchReconciliationItems({
    bool includeAll = false,
  }) async {
    var query = _client
        .from('cash_allocations')
        .select(
          'id, request_id, employee_id, approved_amount_minor, released_amount_minor, '
          'status, created_at',
        )
        .eq('organization_id', organizationId);

    if (!includeAll) {
      query = query.eq('employee_id', userId);
    }

    final rows = await query.order('created_at', ascending: false);
    final allocations = (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    if (allocations.isEmpty) return const <Map<String, dynamic>>[];

    final employeeIds = allocations
        .map((item) => item['employee_id'].toString())
        .toSet()
        .toList();
    final profiles = employeeIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _client
              .from('profiles')
              .select('id, full_name')
              .inFilter('id', employeeIds);

    final profileLookup = <String, String>{
      for (final profile in profiles as List)
        profile['id'].toString(): (profile['full_name'] ?? 'Employee')
            .toString(),
    };

    final items = <Map<String, dynamic>>[];
    for (final allocation in allocations) {
      final allocationId = allocation['id'].toString();
      final requestId = allocation['request_id'].toString();
      final request = await _client
          .from('petty_cash_requests')
          .select('request_number, purpose, status')
          .eq('id', requestId)
          .maybeSingle();

      final disbursedMinor = await _sumFromTable(
        'cash_disbursements',
        'amount_minor',
        where: {'allocation_id': allocationId},
      );
      final reportedExpenseMinor = await _sumFromTable(
        'expense_reports',
        'total_minor',
        where: {'allocation_id': allocationId},
      );
      final returnedMinor = await _sumFromTable(
        'cash_returns',
        'amount_minor',
        where: {'allocation_id': allocationId},
      );

      final approvedMinor = _toInt(allocation['approved_amount_minor']);
      final remainingMinor =
          (approvedMinor -
                  disbursedMinor -
                  reportedExpenseMinor +
                  returnedMinor)
              .clamp(0, approvedMinor);

      items.add({
        'id': allocationId,
        'request_id': requestId,
        'request_number': request?['request_number'] ?? 'N/A',
        'purpose': request?['purpose'] ?? 'Cash allocation',
        'status': request?['status'] ?? allocation['status'],
        'employee_id': allocation['employee_id'],
        'employee_name':
            profileLookup[allocation['employee_id'].toString()] ?? 'Employee',
        'approved_minor': approvedMinor,
        'disbursed_minor': disbursedMinor,
        'reported_expenses_minor': reportedExpenseMinor,
        'returned_minor': returnedMinor,
        'remaining_minor': remainingMinor,
        'created_at': allocation['created_at'],
      });
    }

    return items;
  }

  Future<Map<String, dynamic>> recordDisbursement({
    required String requestId,
    required String cashAccountId,
    required String receivedBy,
    required int amountMinor,
    required String? reference,
  }) async {
    final response = await _client.rpc(
      'record_cash_disbursement',
      params: {
        'p_request_id': requestId,
        'p_cash_account_id': cashAccountId,
        'p_received_by': receivedBy,
        'p_amount_minor': amountMinor,
        'p_idempotency_key': _newIdempotencyKey(),
        'p_reference': reference,
      },
    );

    if (response is Map) {
      return Map<String, dynamic>.from(response);
    }

    return {'result': response.toString()};
  }

  Future<int> _sumFromTable(
    String tableName,
    String valueField, {
    required Map<String, dynamic> where,
  }) async {
    var query = _client
        .from(tableName)
        .select(valueField)
        .eq('organization_id', organizationId);

    for (final entry in where.entries) {
      query = query.eq(entry.key, entry.value);
    }

    final rows = await query;
    return (rows as List).fold<int>(
      0,
      (sum, value) => sum + _toInt((value as Map)[valueField]),
    );
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static String _newIdempotencyKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static String formatMoney(int minor, {String currency = 'SAR'}) {
    final absMinor = minor.abs();
    final whole = (absMinor ~/ 100).toString();
    final fraction = (absMinor % 100).toString().padLeft(2, '0');
    return '${minor < 0 ? '-' : ''}$currency ${_groupDigits(whole)}.$fraction';
  }

  static String _groupDigits(String value) {
    final buffer = StringBuffer();
    for (var i = 0; i < value.length; i++) {
      final index = value.length - i;
      if (i > 0 && index % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(value[i]);
    }
    return buffer.toString();
  }
}
