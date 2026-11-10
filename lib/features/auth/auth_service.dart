import 'package:supabase_flutter/supabase_flutter.dart';

class OrganizationAccess {
  final String organizationId;
  final String organizationName;
  final Set<String> roles;

  const OrganizationAccess({
    required this.organizationId,
    required this.organizationName,
    required this.roles,
  });

  Set<String> get normalizedRoles =>
      roles.map((role) => role.trim().toLowerCase()).toSet();

  bool get isAdmin => normalizedRoles.contains('admin');
  bool get isApprover => normalizedRoles.contains('approver');
  bool get isCashier => normalizedRoles.contains('cashier');
  bool get isEmployee => normalizedRoles.contains('employee');

  bool get canCreateRequests => !isAdmin;
  bool get canCreateExpenses => !isAdmin;
  bool get canReviewRequests => isAdmin || isApprover;
  bool get canReviewExpenses => isAdmin || isApprover;
  bool get canViewCashAccounts => isAdmin || isCashier;
  bool get canManageCashAccounts => isAdmin;
  bool get canDisburseCash => isAdmin || isCashier;
  bool get canViewCashReconciliation => isAdmin || isCashier || isApprover;
  bool get canViewOwnCashWallet =>
      isEmployee || isAdmin || isApprover || isCashier;
}

class AuthContext {
  final User user;
  final String fullName;
  final List<OrganizationAccess> organizations;

  const AuthContext({
    required this.user,
    required this.fullName,
    required this.organizations,
  });
}

class AuthService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<void> signIn({required String email, required String password}) async {
    await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<AuthContext> loadUserAccess(User user) async {
    // Fetch profile
    final profile = await _client
        .from('profiles')
        .select('full_name, is_active')
        .eq('id', user.id)
        .maybeSingle();

    if (profile == null) {
      throw Exception('User profile not found.');
    }

    if (profile['is_active'] == false) {
      throw Exception('Your account has been deactivated.');
    }

    final fullName = profile['full_name'] as String? ?? 'User';

    // Fetch active memberships
    final memberships = await _client
        .from('organization_members')
        .select('organization_id')
        .eq('user_id', user.id)
        .eq('is_active', true);

    if (memberships.isEmpty) {
      throw Exception(
        'No active organization assigned to your account. '
        'Please contact your administrator.',
      );
    }

    final organizationIds = memberships
        .map((row) => row['organization_id'] as String)
        .toSet()
        .toList();

    // Fetch organization roles
    final roleRows = await _client
        .from('organization_member_roles')
        .select('organization_id, role')
        .eq('user_id', user.id);

    final rolesMap = <String, Set<String>>{};

    for (final row in roleRows) {
      final organizationId = row['organization_id'] as String;
      final role = row['role'].toString().trim().toLowerCase();
      if (role.isEmpty) continue;
      rolesMap.putIfAbsent(organizationId, () => <String>{}).add(role);
    }

    // Fetch organization details
    final organizationRows = await _client
        .from('organizations')
        .select('id, name')
        .inFilter('id', organizationIds);

    final organizationMap = <String, String>{};

    for (final row in organizationRows) {
      organizationMap[row['id'] as String] =
          row['name'] as String? ?? 'Organization';
    }

    // Build organization access list
    final organizations = organizationIds.map((id) {
      return OrganizationAccess(
        organizationId: id,
        organizationName: organizationMap[id] ?? 'Organization',
        roles: rolesMap[id] ?? <String>{},
      );
    }).toList();

    return AuthContext(
      user: user,
      fullName: fullName,
      organizations: organizations,
    );
  }

  Future<void> signOut() async {
    await _client.auth.signOut();
  }
}
