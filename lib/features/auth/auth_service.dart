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
  final String username;
  final List<OrganizationAccess> organizations;

  const AuthContext({
    required this.user,
    required this.fullName,
    required this.username,
    required this.organizations,
  });
}

class AuthService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<void> signIn({
    required String identifier,
    required String password,
  }) async {
    final trimmedIdentifier = identifier.trim();
    if (trimmedIdentifier.contains('@')) {
      await _client.auth.signInWithPassword(
        email: trimmedIdentifier,
        password: password,
      );
      return;
    }

    final response = await _client.functions.invoke(
      'username-login',
      body: {'username': trimmedIdentifier, 'password': password},
    );
    if (response.status < 200 || response.status >= 300) {
      final data = response.data;
      throw Exception(
        data is Map
            ? data['error']?.toString() ?? 'Invalid username or password.'
            : 'Invalid username or password.',
      );
    }
    final data = response.data;
    final refreshToken = data is Map ? data['refreshToken']?.toString() : null;
    if (refreshToken == null || refreshToken.isEmpty) {
      throw Exception('Unable to complete sign-in.');
    }
    await _client.auth.setSession(refreshToken);
  }

  Future<AuthContext> loadUserAccess(User user) async {
    // Fetch profile
    final profile = await _client
        .from('profiles')
        .select('full_name, first_name, last_name, username, is_active')
        .eq('id', user.id)
        .maybeSingle();

    if (profile == null) {
      throw Exception('User profile not found.');
    }

    if (profile['is_active'] == false) {
      throw Exception('Your account has been deactivated.');
    }

    final profileName = [
      profile['first_name']?.toString().trim() ?? '',
      profile['last_name']?.toString().trim() ?? '',
    ].where((part) => part.isNotEmpty).join(' ');
    final fullName = profileName.isNotEmpty
        ? profileName
        : profile['full_name'] as String? ?? 'User';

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
      username: profile['username']?.toString() ?? '',
      organizations: organizations,
    );
  }

  Future<void> signOut() async {
    await _client.auth.signOut();
  }
}
