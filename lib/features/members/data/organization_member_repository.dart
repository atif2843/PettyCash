import 'package:supabase_flutter/supabase_flutter.dart';

class OrganizationMemberRepository {
  OrganizationMemberRepository({required this.organizationId})
    : _client = Supabase.instance.client;

  static const functionName = 'manage-organization-members';

  final String organizationId;
  final SupabaseClient _client;

  Future<List<OrganizationMember>> fetchMembers() async {
    final response = await _client.functions.invoke(
      functionName,
      body: {'action': 'list', 'organizationId': organizationId},
    );
    final body = Map<String, dynamic>.from(response.data as Map);
    final members = body['members'] as List? ?? const [];
    return members
        .map(
          (member) => OrganizationMember.fromMap(
            Map<String, dynamic>.from(member as Map),
          ),
        )
        .toList();
  }

  Future<bool> inviteMember({
    required String fullName,
    required String email,
    required List<String> roles,
  }) async {
    final response = await _client.functions.invoke(
      functionName,
      body: {
        'action': 'invite',
        'organizationId': organizationId,
        'fullName': fullName.trim(),
        'email': email.trim(),
        'roles': roles,
      },
    );
    final data = response.data;
    if (response.status < 200 || response.status >= 300) {
      final message = data is Map ? data['error']?.toString() : null;
      throw Exception(message ?? 'The invitation could not be completed.');
    }
    return data is Map && data['invited'] == true;
  }

  Future<void> updateMember({
    required String memberId,
    required String fullName,
    required String email,
    required List<String> roles,
    required bool isActive,
  }) async {
    await _invoke({
      'action': 'update',
      'organizationId': organizationId,
      'memberId': memberId,
      'fullName': fullName.trim(),
      'email': email.trim(),
      'roles': roles,
      'isActive': isActive,
    });
  }

  Future<void> _invoke(Map<String, dynamic> body) async {
    final response = await _client.functions.invoke(functionName, body: body);
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      final message = data is Map
          ? data['error']?.toString()
          : data?.toString();
      throw Exception(
        message == null || message.isEmpty
            ? 'The member update could not be completed.'
            : message,
      );
    }
  }
}

class OrganizationMember {
  const OrganizationMember({
    required this.userId,
    required this.fullName,
    required this.email,
    required this.roles,
    required this.isActive,
    required this.createdAt,
  });

  final String userId;
  final String fullName;
  final String email;
  final List<String> roles;
  final bool isActive;
  final DateTime? createdAt;

  factory OrganizationMember.fromMap(Map<String, dynamic> map) {
    return OrganizationMember(
      userId: (map['userId'] ?? '').toString(),
      fullName: (map['fullName'] ?? 'User').toString(),
      email: (map['email'] ?? '').toString(),
      roles: (map['roles'] as List? ?? const [])
          .map((role) => role.toString())
          .toList(),
      isActive: map['isActive'] == true,
      createdAt: DateTime.tryParse((map['createdAt'] ?? '').toString()),
    );
  }
}
