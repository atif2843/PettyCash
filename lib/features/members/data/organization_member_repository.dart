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

  Future<OrganizationMemberCreationResult> createMember({
    required String firstName,
    required String lastName,
    required String username,
    required String email,
    required List<String> roles,
  }) async {
    final response = await _client.functions.invoke(
      functionName,
      body: {
        'action': 'invite',
        'organizationId': organizationId,
        'firstName': firstName.trim(),
        'lastName': lastName.trim(),
        'username': username.trim(),
        'email': email.trim(),
        'roles': roles,
      },
    );
    final data = response.data;
    if (response.status < 200 || response.status >= 300) {
      final message = data is Map ? data['error']?.toString() : null;
      throw Exception(message ?? 'The invitation could not be completed.');
    }
    if (data is! Map || data['success'] != true) {
      throw Exception('The account could not be created.');
    }
    final accountCreated = data['accountCreated'] == true;
    final temporaryPassword = data['temporaryPassword']?.toString();
    if (accountCreated &&
        (temporaryPassword == null || temporaryPassword.isEmpty)) {
      throw Exception(
        'The account was created, but its one-time password was not returned. Contact support before retrying.',
      );
    }
    return OrganizationMemberCreationResult(
      accountCreated: accountCreated,
      temporaryPassword: temporaryPassword,
    );
  }

  Future<void> updateMember({
    required String memberId,
    required String firstName,
    required String lastName,
    required String username,
    required String email,
    required List<String> roles,
    required bool isActive,
  }) async {
    await _invoke({
      'action': 'update',
      'organizationId': organizationId,
      'memberId': memberId,
      'firstName': firstName.trim(),
      'lastName': lastName.trim(),
      'username': username.trim(),
      'email': email.trim(),
      'roles': roles,
      'isActive': isActive,
    });
  }

  Future<String> resetPassword({required String memberId}) async {
    final response = await _client.functions.invoke(
      functionName,
      body: {
        'action': 'resetPassword',
        'organizationId': organizationId,
        'memberId': memberId,
      },
    );
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      throw Exception(
        data is Map
            ? data['error']?.toString() ??
                  'The one-time password could not be generated.'
            : 'The one-time password could not be generated.',
      );
    }
    final data = response.data;
    final password = data is Map ? data['temporaryPassword']?.toString() : null;
    if (password == null || password.isEmpty) {
      throw Exception('The one-time password was not returned.');
    }
    return password;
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

class OrganizationMemberCreationResult {
  const OrganizationMemberCreationResult({
    required this.accountCreated,
    required this.temporaryPassword,
  });

  final bool accountCreated;
  final String? temporaryPassword;
}

class OrganizationMember {
  const OrganizationMember({
    required this.userId,
    required this.fullName,
    required this.firstName,
    required this.lastName,
    required this.username,
    required this.email,
    required this.roles,
    required this.isActive,
    required this.createdAt,
  });

  final String userId;
  final String fullName;
  final String firstName;
  final String lastName;
  final String username;
  final String email;
  final List<String> roles;
  final bool isActive;
  final DateTime? createdAt;

  factory OrganizationMember.fromMap(Map<String, dynamic> map) {
    final fullName = (map['fullName'] ?? 'User').toString();
    final nameParts = fullName.trim().split(RegExp(r'\s+'));
    return OrganizationMember(
      userId: (map['userId'] ?? '').toString(),
      fullName: fullName,
      firstName: (map['firstName'] ?? nameParts.firstOrNull ?? '').toString(),
      lastName:
          (map['lastName'] ??
                  (nameParts.length > 1 ? nameParts.skip(1).join(' ') : ''))
              .toString(),
      username: (map['username'] ?? '').toString(),
      email: (map['email'] ?? '').toString(),
      roles: (map['roles'] as List? ?? const [])
          .map((role) => role.toString())
          .toList(),
      isActive: map['isActive'] == true,
      createdAt: DateTime.tryParse((map['createdAt'] ?? '').toString()),
    );
  }
}
