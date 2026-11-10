import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

class ExpenseRepository {
  ExpenseRepository({required this.organizationId, required this.userId})
    : _client = Supabase.instance.client;

  static const bucketName = 'receipts';
  static const maxFileBytes = 10 * 1024 * 1024;

  final String organizationId;
  final String userId;
  final SupabaseClient _client;

  Future<Map<String, dynamic>?> fetchOrganizationCurrency() async {
    return await _client
        .from('organizations')
        .select('currency_code')
        .eq('id', organizationId)
        .maybeSingle();
  }

  Future<List<Map<String, dynamic>>> fetchOrganizationReports() async {
    final response = await _client.rpc(
      'get_expense_review_queue',
      params: {'p_organization_id': organizationId},
    );
    final reports = (response as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    if (reports.isEmpty) return reports;

    final ids = reports.map((report) => report['id'].toString()).toList();
    final lineRows = await _client
        .from('expense_lines')
        .select(
          'id, expense_report_id, category, parent_company, vat_amount_minor, '
          'description, amount_minor, expense_date, merchant',
        )
        .eq('organization_id', organizationId)
        .inFilter('expense_report_id', ids)
        .order('expense_date', ascending: false);

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final row in (lineRows as List)) {
      final line = Map<String, dynamic>.from(row as Map);
      grouped
          .putIfAbsent(line['expense_report_id'].toString(), () => [])
          .add(line);
    }
    for (final report in reports) {
      report['lines'] =
          grouped[report['id'].toString()] ?? <Map<String, dynamic>>[];
    }
    await _attachAllocationSummaries(reports);
    return reports;
  }

  Future<List<Map<String, dynamic>>> fetchMyReports() async {
    final rows = await _client
        .from('expense_reports')
        .select(
          'id, allocation_id, status, total_minor, submitted_at, created_at, '
          'reviewed_at, review_comments',
        )
        .eq('organization_id', organizationId)
        .eq('submitted_by', userId)
        .order('created_at', ascending: false);

    final reports = (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    if (reports.isEmpty) {
      return reports;
    }

    final ids = reports.map((r) => r['id'].toString()).toList();
    final lineRows = await _client
        .from('expense_lines')
        .select(
          'id, expense_report_id, category, parent_company, vat_amount_minor, '
          'description, amount_minor, expense_date, merchant',
        )
        .eq('organization_id', organizationId)
        .inFilter('expense_report_id', ids)
        .order('expense_date', ascending: false);

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final row in (lineRows as List)) {
      final line = Map<String, dynamic>.from(row as Map);
      grouped
          .putIfAbsent(line['expense_report_id'].toString(), () => [])
          .add(line);
    }
    for (final report in reports) {
      report['lines'] =
          grouped[report['id'].toString()] ?? <Map<String, dynamic>>[];
    }
    await _attachAllocationSummaries(reports, employeeId: userId);
    return reports;
  }

  Future<void> _attachAllocationSummaries(
    List<Map<String, dynamic>> reports, {
    String? employeeId,
  }) async {
    final response = await _client.rpc(
      'get_expense_allocation_summaries',
      params: {
        'p_organization_id': organizationId,
        'p_employee_id': ?employeeId,
      },
    );
    final data = Map<String, dynamic>.from(response as Map);
    final allocations = data['allocations'] as List? ?? const [];
    final byId = <String, Map<String, dynamic>>{};
    for (final raw in allocations) {
      final allocation = Map<String, dynamic>.from(raw as Map);
      final allocationId = allocation['allocation_id']?.toString();
      if (allocationId != null) byId[allocationId] = allocation;
    }
    for (final report in reports) {
      final allocation = byId[report['allocation_id'].toString()];
      report['allocation_name'] =
          allocation?['allocation_name'] ?? 'Cash allocation';
      report['remaining_minor'] = allocation?['remaining_minor'] ?? 0;
    }
  }

  Future<List<Map<String, dynamic>>> fetchAvailableAllocations({
    String? editingAllocationId,
    int editingReportTotalMinor = 0,
  }) async {
    final rows = await _client
        .from('cash_allocations')
        .select('id, status, created_at')
        .eq('organization_id', organizationId)
        .eq('employee_id', userId)
        .eq('status', 'active')
        .order('created_at', ascending: false);

    final wallet = await _client.rpc(
      'get_employee_cash_wallet',
      params: {'p_organization_id': organizationId, 'p_employee_id': userId},
    );
    final walletData = Map<String, dynamic>.from(wallet as Map);
    final walletAllocations = walletData['allocations'] as List? ?? const [];
    final balancesByAllocationId = <String, Map<String, dynamic>>{};
    for (final raw in walletAllocations) {
      final balance = Map<String, dynamic>.from(raw as Map);
      balancesByAllocationId[balance['allocation_id'].toString()] = balance;
    }

    final result = <Map<String, dynamic>>[];
    for (final raw in (rows as List)) {
      final row = Map<String, dynamic>.from(raw as Map);
      final allocationId = row['id'].toString();
      final balance = balancesByAllocationId[allocationId];
      if (balance == null) continue;

      final disbursed = _toInt(balance['disbursed_minor']);
      if (disbursed <= 0) continue;

      final isBeingEdited = allocationId == editingAllocationId;
      final reported = _toInt(balance['reported_expenses_minor']);
      final returned = _toInt(balance['returned_minor']);
      final remaining =
          disbursed -
          returned -
          reported +
          (isBeingEdited ? editingReportTotalMinor : 0);
      if (remaining <= 0 && !isBeingEdited) continue;

      row['disbursed_minor'] = disbursed;
      row['remaining_minor'] = remaining > 0 ? remaining : 0;
      row['request_number'] = balance['request_number'];
      row['purpose'] = balance['purpose'];
      row['allocation_name'] = balance['allocation_name'];
      result.add(row);
    }
    return result;
  }

  Future<Map<String, dynamic>> fetchReport(String reportId) async {
    final report = await _client
        .from('expense_reports')
        .select(
          'id, allocation_id, status, total_minor, submitted_at, created_at, review_comments',
        )
        .eq('organization_id', organizationId)
        .eq('submitted_by', userId)
        .eq('id', reportId)
        .single();
    final lines = await _client
        .from('expense_lines')
        .select(
          'id, category, parent_company, vat_amount_minor, description, '
          'amount_minor, expense_date, merchant',
        )
        .eq('organization_id', organizationId)
        .eq('expense_report_id', reportId)
        .order('created_at', ascending: true);
    final mapped = Map<String, dynamic>.from(report);
    mapped['lines'] = (lines as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    return mapped;
  }

  Future<bool> reportHasAttachments(String reportId) async {
    final rows = await _client
        .from('expense_lines')
        .select('id, attachments(id)')
        .eq('organization_id', organizationId)
        .eq('expense_report_id', reportId);
    return (rows as List).any(
      (row) => ((row as Map)['attachments'] as List? ?? const []).isNotEmpty,
    );
  }

  Future<String> saveReport({
    required String allocationId,
    required String? reportId,
    required List<Map<String, dynamic>> lines,
    required bool submit,
  }) async {
    final result = await _client.rpc(
      'save_expense_report',
      params: {
        'p_allocation_id': allocationId,
        'p_report_id': reportId,
        'p_lines': lines
            .map(
              (line) => {
                'category': line['category'],
                'parent_company': line['parent_company'],
                'description': line['description'],
                'amount_minor': line['amount_minor'],
                'vat_amount_minor': line['vat_amount_minor'],
                'expense_date': line['expense_date'],
                'merchant': line['merchant'],
              },
            )
            .toList(),
        'p_submit': submit,
      },
    );
    return result.toString();
  }

  Future<void> uploadReceipt({
    required String expenseLineId,
    required String name,
    required String extension,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty || bytes.length > maxFileBytes) {
      throw Exception('Receipt must be smaller than 10 MB.');
    }
    const allowed = {
      'application/pdf',
      'image/jpeg',
      'image/png',
      'image/webp',
    };
    if (!allowed.contains(mimeType)) {
      throw Exception('Unsupported receipt type.');
    }

    final storagePath = '$organizationId/$userId/${_uuid()}.$extension';
    await _client.storage
        .from(bucketName)
        .uploadBinary(
          storagePath,
          bytes,
          fileOptions: FileOptions(contentType: mimeType, upsert: false),
        );
    await _client.from('attachments').insert({
      'organization_id': organizationId,
      'uploaded_by': userId,
      'expense_line_id': expenseLineId,
      'storage_path': storagePath,
      'original_filename': name,
      'mime_type': mimeType,
      'size_bytes': bytes.length,
    });
  }

  Future<List<Map<String, dynamic>>> fetchLineAttachments(String lineId) async {
    final rows = await _client
        .from('attachments')
        .select('id, storage_path, original_filename, mime_type, size_bytes')
        .eq('organization_id', organizationId)
        .eq('expense_line_id', lineId)
        .order('created_at');
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<String> signedReceiptUrl(String path) =>
      _client.storage.from(bucketName).createSignedUrl(path, 300);

  static int _toInt(dynamic value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;

  static String _uuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
