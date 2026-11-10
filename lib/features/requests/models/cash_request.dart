class CashRequest {
  final String id;
  final String organizationId;
  final String requestNumber;
  final String requesterId;
  final String requesterName;
  final String? returnComment;
  final String purpose;
  final String? category;
  final int amountMinor;
  final String currencyCode;
  final DateTime? neededBy;
  final String status;
  final int currentApprovalLevel;
  final DateTime? submittedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const CashRequest({
    required this.id,
    required this.organizationId,
    required this.requestNumber,
    required this.requesterId,
    this.requesterName = '',
    this.returnComment,
    required this.purpose,
    required this.category,
    required this.amountMinor,
    required this.currencyCode,
    required this.neededBy,
    required this.status,
    required this.currentApprovalLevel,
    required this.submittedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory CashRequest.fromMap(Map<String, dynamic> map) {
    DateTime? date(dynamic value) =>
        value == null ? null : DateTime.tryParse(value.toString());

    return CashRequest(
      id: map['id'].toString(),
      organizationId: map['organization_id'].toString(),
      requestNumber: (map['request_number'] ?? '').toString(),
      requesterId: map['requester_id'].toString(),
      requesterName: (map['requester_name'] ?? '').toString(),
      returnComment: map['return_comment']?.toString(),
      purpose: (map['purpose'] ?? '').toString(),
      category: map['category']?.toString(),
      amountMinor: _asInt(map['amount_minor']),
      currencyCode: (map['currency_code'] ?? 'SAR').toString(),
      neededBy: date(map['needed_by']),
      status: (map['status'] ?? 'draft').toString(),
      currentApprovalLevel: _asInt(map['current_approval_level']),
      submittedAt: date(map['submitted_at']),
      createdAt: date(map['created_at']) ?? DateTime.now(),
      updatedAt: date(map['updated_at']) ?? DateTime.now(),
    );
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  bool get canEdit => status == 'draft' || status == 'returned_for_correction';
}
