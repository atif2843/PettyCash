import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/cash_request.dart';

class PickedRequestFile {
  final String name;
  final String extension;
  final String mimeType;
  final int sizeBytes;
  final Uint8List bytes;

  const PickedRequestFile({
    required this.name,
    required this.extension,
    required this.mimeType,
    required this.sizeBytes,
    required this.bytes,
  });
}

class CashRequestRepository {
  CashRequestRepository({
    required this.organizationId,
    required this.requesterId,
    this.requesterName = '',
    SupabaseClient? client,
  }) : _client = client ?? Supabase.instance.client;

  static const String bucketName = 'receipts';
  static const int maxFileBytes = 10 * 1024 * 1024;

  final String organizationId;
  final String requesterId;
  final String requesterName;
  final SupabaseClient _client;

  /// Reviewers can read requests across the organization; employees only
  /// receive their own requests. Supabase RLS remains the security boundary.
  bool canReviewRequests = false;

  Future<List<CashRequest>> fetchMyRequests() async {
    var query = _client
        .from('petty_cash_requests')
        .select(
          'id, organization_id, request_number, requester_id, purpose, '
          'category, amount_minor, currency_code, needed_by, status, '
          'current_approval_level, submitted_at, created_at, updated_at',
        )
        .eq('organization_id', organizationId);

    // Admins/approvers need the organization's queue, not their own requests.
    if (!canReviewRequests) {
      query = query.eq('requester_id', requesterId);
    }

    final rows = await query.order('created_at', ascending: false);
    final rawRows = (rows as List)
        .map((row) => Map<String, dynamic>.from(row))
        .toList();

    final returnedRequestIds = rawRows
        .where((row) => row['status'] == 'returned_for_correction')
        .map((row) => row['id'].toString())
        .toList();
    if (returnedRequestIds.isNotEmpty) {
      final approvals = await _client
          .from('request_approvals')
          .select('request_id, comments')
          .eq('organization_id', organizationId)
          .eq('decision', 'returned_for_correction')
          .inFilter('request_id', returnedRequestIds)
          .order('decided_at', ascending: false);
      final commentsByRequest = <String, String?>{};
      for (final raw in approvals as List) {
        final approval = Map<String, dynamic>.from(raw as Map);
        commentsByRequest.putIfAbsent(
          approval['request_id'].toString(),
          () => approval['comments']?.toString(),
        );
      }
      for (final row in rawRows) {
        if (row['status'] == 'returned_for_correction') {
          row['return_comment'] = commentsByRequest[row['id'].toString()];
        }
      }
    }

    if (canReviewRequests && rawRows.isNotEmpty) {
      final names = await _fetchRequesterNames();
      for (final row in rawRows) {
        row['requester_name'] = names[row['id'].toString()] ?? 'Employee';
      }
    } else if (requesterName.trim().isNotEmpty) {
      for (final row in rawRows) {
        row['requester_name'] = requesterName.trim();
      }
    }

    return rawRows.map(CashRequest.fromMap).toList();
  }

  Future<Map<String, String>> _fetchRequesterNames({
    List<String>? requestIds,
  }) async {
    final params = <String, dynamic>{'p_organization_id': organizationId};
    if (requestIds != null) params['p_request_ids'] = requestIds;

    final rows = await _client.rpc(
      'get_cash_request_submitter_names',
      params: params,
    );
    return {
      for (final row in rows as List)
        (row['request_id']).toString(): (row['requester_name'] ?? 'Employee')
            .toString(),
    };
  }

  Future<String> decideRequest({
    required String requestId,
    required String decision,
    String? comments,
  }) async {
    final result = await _client.rpc(
      'decide_cash_request',
      params: {
        'p_request_id': requestId,
        'p_decision': decision,
        'p_comments': comments,
      },
    );
    return result.toString();
  }

  Future<CashRequest> fetchRequest(String requestId) async {
    const columns =
        'id, organization_id, request_number, requester_id, purpose, '
        'category, amount_minor, currency_code, needed_by, status, '
        'current_approval_level, submitted_at, created_at, updated_at';

    final row = canReviewRequests
        ? await _client
              .from('petty_cash_requests')
              .select(columns)
              .eq('organization_id', organizationId)
              .eq('id', requestId)
              .single()
        : await _client
              .from('petty_cash_requests')
              .select(columns)
              .eq('organization_id', organizationId)
              .eq('requester_id', requesterId)
              .eq('id', requestId)
              .single();

    final requestMap = Map<String, dynamic>.from(row);
    if (canReviewRequests) {
      final names = await _fetchRequesterNames(requestIds: [requestId]);
      requestMap['requester_name'] = names[requestId] ?? 'Employee';
    } else if (requesterName.trim().isNotEmpty) {
      requestMap['requester_name'] = requesterName.trim();
    }
    return CashRequest.fromMap(requestMap);
  }

  Future<List<Map<String, dynamic>>> fetchApprovals(String requestId) async {
    final rows = await _client
        .from('request_approvals')
        .select(
          'id, approval_round, approval_level, decision, comments, '
          'decided_at, decided_by',
        )
        .eq('organization_id', organizationId)
        .eq('request_id', requestId)
        .order('decided_at', ascending: true);

    return (rows as List).map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<List<Map<String, dynamic>>> fetchAttachments(String requestId) async {
    final rows = await _client
        .from('attachments')
        .select(
          'id, storage_path, original_filename, mime_type, size_bytes, created_at',
        )
        .eq('organization_id', organizationId)
        .eq('request_id', requestId)
        .order('created_at', ascending: true);

    return (rows as List).map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<String> createAttachmentUrl(String storagePath) async {
    return _client.storage.from(bucketName).createSignedUrl(storagePath, 300);
  }

  /// Uses the existing server-side RPC. It creates a request when requestId
  /// is null and updates only drafts/returned requests when an ID is supplied.
  Future<String> saveRequest({
    required String purpose,
    required int amountMinor,
    required String? category,
    required DateTime? neededBy,
    required bool submit,
    String? requestId,
  }) async {
    final result = await _client.rpc(
      'save_cash_request',
      params: {
        'p_organization_id': organizationId,
        'p_purpose': purpose.trim(),
        'p_amount_minor': amountMinor,
        'p_request_id': requestId,
        'p_category': category,
        'p_department_id': null,
        'p_needed_by': neededBy == null ? null : _dateOnly(neededBy),
        'p_submit': submit,
      },
    );
    return result.toString();
  }

  Future<void> uploadRequestAttachment({
    required String requestId,
    required PickedRequestFile file,
  }) async {
    if (file.sizeBytes < 1 || file.sizeBytes > maxFileBytes) {
      throw Exception('The attachment must be smaller than 10 MB.');
    }

    const allowedMimeTypes = {
      'application/pdf',
      'image/jpeg',
      'image/png',
      'image/webp',
    };
    if (!allowedMimeTypes.contains(file.mimeType)) {
      throw Exception('Only PDF, JPG, PNG, and WEBP files are supported.');
    }

    final storagePath =
        '$organizationId/$requesterId/${_newUuid()}.${file.extension}';

    await _client.storage
        .from(bucketName)
        .uploadBinary(
          storagePath,
          file.bytes,
          fileOptions: FileOptions(contentType: file.mimeType, upsert: false),
        );

    // The row is created only after the object upload succeeds. RLS verifies
    // ownership, active membership, path shape, file size and MIME type.
    await _client.from('attachments').insert({
      'organization_id': organizationId,
      'uploaded_by': requesterId,
      'request_id': requestId,
      'storage_path': storagePath,
      'original_filename': file.name,
      'mime_type': file.mimeType,
      'size_bytes': file.sizeBytes,
    });
  }

  static String _dateOnly(DateTime value) {
    final local = DateTime(value.year, value.month, value.day);
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  static String _newUuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }
}
