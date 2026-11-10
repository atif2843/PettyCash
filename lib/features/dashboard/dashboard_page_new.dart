import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/auth_service.dart';
import '../auth/organization_selection_page.dart';
import '../requests/pages/requests_page.dart';

class DashboardPage extends StatefulWidget {
  final AuthContext authContext;
  final OrganizationAccess organization;

  const DashboardPage({
    super.key,
    required this.authContext,
    required this.organization,
  });

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  static const Color black = Color(0xFF111111);
  static const Color grey = Color(0xFF888888);
  static const Color background = Color(0xFFF7F7F7);

  int _selectedIndex = 0;

  String get firstName {
    final name = widget.authContext.fullName.trim();
    return name.isEmpty ? 'User' : name.split(' ').first;
  }

  String get initials {
    final parts = widget.authContext.fullName
        .trim()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();

    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts.first[0].toUpperCase();

    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  String get greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  List<Widget> get pages => [
    _HomeTab(
      authContext: widget.authContext,
      organization: widget.organization,
      onNavigate: (index) {
        setState(() => _selectedIndex = index);
      },
    ),
    RequestsPage(
      organizationId: widget.organization.organizationId,
      requesterId: widget.authContext.user.id,
      canCreateRequests: !widget.organization.isAdmin,
      requesterName: widget.authContext.fullName,
    ),
    const _PlaceholderTab(
      icon: Icons.receipt_long_outlined,
      title: 'Expenses',
      subtitle: 'Track and manage your expenses.',
    ),
    const _PlaceholderTab(
      icon: Icons.bar_chart_rounded,
      title: 'Reports',
      subtitle: 'View financial summaries and reports.',
    ),
    _ProfileTab(
      authContext: widget.authContext,
      organization: widget.organization,
      initials: initials,
      onLogout: _confirmLogout,
    ),
  ];

  Future<void> _confirmLogout() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Logout'),
        content: const Text('Are you sure you want to logout from Cashly?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel', style: TextStyle(color: grey)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: black),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Logout'),
          ),
        ],
      ),
    );

    if (result == true) {
      await AuthService().signOut();
    }
  }

  void _showNotifications() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 35),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Notifications',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: black,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 30),
              const Icon(
                Icons.notifications_none_rounded,
                size: 48,
                color: Color(0xFFBBBBBB),
              ),
              const SizedBox(height: 15),
              const Text(
                'You are all caught up!',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 7),
              const Text(
                'New notifications will appear here.',
                style: TextStyle(color: grey, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showProfileMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 25),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: const Color(0xFFF0F0F0),
                    child: Text(
                      initials,
                      style: const TextStyle(
                        color: black,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.authContext.fullName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          widget.authContext.user.email ?? '',
                          style: const TextStyle(color: grey, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const Divider(color: Color(0xFFEEEEEE)),
              _MenuTile(
                icon: Icons.person_outline,
                title: 'My Profile',
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _selectedIndex = 4);
                },
              ),
              if (widget.authContext.organizations.length > 1)
                _MenuTile(
                  icon: Icons.business_outlined,
                  title: 'Switch Organization',
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OrganizationSelectionPage(
                          authContext: widget.authContext,
                        ),
                      ),
                    );
                  },
                ),
              _MenuTile(
                icon: Icons.settings_outlined,
                title: 'Settings',
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _selectedIndex = 4);
                },
              ),
              const Divider(color: Color(0xFFEEEEEE)),
              _MenuTile(
                icon: Icons.logout_rounded,
                title: 'Logout',
                color: Colors.red,
                onTap: () {
                  Navigator.pop(context);
                  _confirmLogout();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const tabTitles = ['Home', 'Requests', 'Expenses', 'Reports', 'Profile'];

    return Scaffold(
      backgroundColor: background,

      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // TOP HEADER
            Container(
              color: background,
              padding: const EdgeInsets.fromLTRB(22, 12, 18, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _selectedIndex == 0 ? greeting : 'Cashly workspace',
                          style: const TextStyle(
                            color: grey,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _selectedIndex == 0
                              ? '$firstName 👋'
                              : tabTitles[_selectedIndex],
                          style: const TextStyle(
                            color: black,
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Notification button
                  _HeaderButton(
                    icon: Icons.notifications_none_rounded,
                    hasNotification: true,
                    onTap: _showNotifications,
                  ),

                  const SizedBox(width: 12),

                  // Profile avatar
                  GestureDetector(
                    onTap: _showProfileMenu,
                    child: CircleAvatar(
                      radius: 21,
                      backgroundColor: black,
                      child: Text(
                        initials,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // PAGE CONTENT
            Expanded(
              child: IndexedStack(index: _selectedIndex, children: pages),
            ),
          ],
        ),
      ),

      // CUSTOM BOTTOM NAVIGATION
      bottomNavigationBar: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 8),
        child: SafeArea(
          top: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _NavItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: 'Home',
                isSelected: _selectedIndex == 0,
                onTap: () => setState(() => _selectedIndex = 0),
              ),
              _NavItem(
                icon: Icons.assignment_outlined,
                selectedIcon: Icons.assignment_rounded,
                label: 'Requests',
                isSelected: _selectedIndex == 1,
                onTap: () => setState(() => _selectedIndex = 1),
              ),
              _NavItem(
                icon: Icons.receipt_long_outlined,
                selectedIcon: Icons.receipt_long_rounded,
                label: 'Expenses',
                isSelected: _selectedIndex == 2,
                onTap: () => setState(() => _selectedIndex = 2),
              ),
              _NavItem(
                icon: Icons.bar_chart_outlined,
                selectedIcon: Icons.bar_chart_rounded,
                label: 'Reports',
                isSelected: _selectedIndex == 3,
                onTap: () => setState(() => _selectedIndex = 3),
              ),
              _NavItem(
                icon: Icons.person_outline_rounded,
                selectedIcon: Icons.person_rounded,
                label: 'Profile',
                isSelected: _selectedIndex == 4,
                onTap: () => setState(() => _selectedIndex = 4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================================================
// CUSTOM ANIMATED NAVIGATION ITEM
// ==================================================

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        height: 46,
        padding: EdgeInsets.symmetric(horizontal: isSelected ? 15 : 12),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF111111) : Colors.transparent,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isSelected ? selectedIcon : icon,
              size: 20,
              color: isSelected ? Colors.white : const Color(0xFF929292),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              child: isSelected
                  ? Row(
                      children: [
                        const SizedBox(width: 7),
                        Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================================================
// HOME TAB - LIVE SUPABASE DASHBOARD
// ==================================================

class _HomeTab extends StatefulWidget {
  final AuthContext authContext;
  final OrganizationAccess organization;
  final ValueChanged<int> onNavigate;

  const _HomeTab({
    required this.authContext,
    required this.organization,
    required this.onNavigate,
  });

  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  static const Color black = Color(0xFF111111);

  late Future<_DashboardData> _dashboardFuture;

  bool get _isAdmin =>
      widget.organization.roles.any((role) => role.toLowerCase() == 'admin');

  bool get _canReview => widget.organization.roles.any(
    (role) => role.toLowerCase() == 'admin' || role.toLowerCase() == 'approver',
  );

  @override
  void initState() {
    super.initState();
    _dashboardFuture = _loadDashboard();
  }

  Future<void> _refresh() async {
    final future = _loadDashboard();
    setState(() {
      _dashboardFuture = future;
    });
    await future;
  }

  int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<_DashboardData> _loadDashboard() async {
    final client = Supabase.instance.client;
    final organizationId = widget.organization.organizationId;
    final userId = widget.authContext.user.id;

    // The wallet RPC returns integer halalas. It never exposes another
    // employee's wallet because this request asks for the signed-in user.
    final walletResponse = await client.rpc(
      'get_employee_cash_wallet',
      params: {'p_organization_id': organizationId, 'p_employee_id': userId},
    );
    final wallet = Map<String, dynamic>.from(walletResponse as Map);
    final totals = Map<String, dynamic>.from(
      (wallet['totals'] as Map?) ?? const <String, dynamic>{},
    );

    final requestResponse = await client
        .from('petty_cash_requests')
        .select('id, request_number, purpose, amount_minor, status, created_at')
        .eq('organization_id', organizationId)
        .eq('requester_id', userId)
        .order('created_at', ascending: false);

    final requests = (requestResponse as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    final expenseResponse = await client
        .from('expense_reports')
        .select('id, status, total_minor, created_at')
        .eq('organization_id', organizationId)
        .eq('submitted_by', userId)
        .order('created_at', ascending: false);

    final expenses = (expenseResponse as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    var pendingApprovals = 0;
    if (_canReview) {
      final pendingRequestsResponse = await client
          .from('petty_cash_requests')
          .select('id')
          .eq('organization_id', organizationId)
          .eq('status', 'pending_approval');

      final pendingExpenseResponse = await client
          .from('expense_reports')
          .select('id')
          .eq('organization_id', organizationId)
          .eq('status', 'submitted');

      pendingApprovals =
          (pendingRequestsResponse as List).length +
          (pendingExpenseResponse as List).length;
    }

    var companyCashMinor = 0;
    if (_isAdmin) {
      final accountResponse = await client
          .from('cash_accounts')
          .select('id')
          .eq('organization_id', organizationId)
          .eq('is_active', true);

      for (final account in accountResponse as List) {
        final accountId = (account as Map)['id'] as String;
        final balance = await client.rpc(
          'get_cash_account_balance',
          params: {'p_cash_account_id': accountId},
        );
        companyCashMinor += _toInt(balance);
      }
    }

    return _DashboardData(
      totals: totals,
      requests: requests,
      expenses: expenses,
      pendingApprovals: pendingApprovals,
      companyCashMinor: companyCashMinor,
      isAdmin: _isAdmin,
      currencyCode: (wallet['currency_code'] ?? 'SAR').toString(),
    );
  }

  String _money(dynamic minor, {String currency = 'SAR'}) {
    final amount = _toInt(minor);
    final whole = (amount.abs() ~/ 100).toString();
    final grouped = whole.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    final fraction = (amount.abs() % 100).toString().padLeft(2, '0');
    return '${amount < 0 ? '-' : ''}$currency $grouped.$fraction';
  }

  String _shortMoney(dynamic minor) {
    final amount = _toInt(minor).abs() ~/ 100;
    final grouped = amount.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return '${_toInt(minor) < 0 ? '-' : ''}$grouped SAR';
  }

  String _prettyStatus(String value) {
    return value
        .replaceAll('_', ' ')
        .split(' ')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'approved':
      case 'disbursed':
      case 'closed':
        return const Color(0xFF237A4B);
      case 'rejected':
      case 'disputed':
        return const Color(0xFFB42318);
      case 'returned_for_correction':
      case 'pending_approval':
      case 'submitted':
      case 'partially_disbursed':
        return const Color(0xFF9A6700);
      default:
        return const Color(0xFF777777);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_DashboardData>(
      future: _dashboardFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: black));
        }

        if (snapshot.hasError) {
          return _DashboardLoadError(
            message: snapshot.error.toString(),
            onRetry: _refresh,
          );
        }

        final data = snapshot.data!;
        final totals = data.totals;
        final currentlyHeld = _toInt(totals['currently_held_minor']);
        final disbursed = _toInt(totals['disbursed_minor']);
        final expensesMinor = _toInt(totals['reported_expenses_minor']);
        final notYetIssued = _toInt(totals['not_yet_issued_minor']);
        final pendingRequests = data.requests
            .where((row) => row['status'] == 'pending_approval')
            .length;

        return RefreshIndicator(
          color: black,
          onRefresh: _refresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // MAIN BALANCE
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(23),
                  decoration: BoxDecoration(
                    color: black,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.account_balance_wallet_outlined,
                            color: Colors.white70,
                            size: 19,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              data.isAdmin
                                  ? 'COMPANY CASH BALANCE'
                                  : 'MY CASH ON HAND',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'Live balance',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 23),
                      Text(
                        _money(
                          data.isAdmin ? data.companyCashMinor : currentlyHeld,
                          currency: data.currencyCode,
                        ),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 31,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.9,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.organization.organizationName,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Container(height: 1, color: Colors.white24),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: _BalanceItem(
                              label: data.isAdmin
                                  ? 'Employee cash issued'
                                  : 'Total received',
                              amount: _money(
                                disbursed,
                                currency: data.currencyCode,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _BalanceItem(
                              label: 'Recorded expenses',
                              amount: _money(
                                expensesMinor,
                                currency: data.currencyCode,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 26),
                const _SectionHeader(title: 'Quick actions'),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _QuickAction(
                        icon: Icons.add_rounded,
                        title: 'New request',
                        subtitle: 'Request cash',
                        onTap: () => widget.onNavigate(1),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _QuickAction(
                        icon: Icons.receipt_long_outlined,
                        title: 'Add expense',
                        subtitle: 'Record spending',
                        onTap: () => widget.onNavigate(2),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 26),
                const _SectionHeader(title: 'Overview'),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        icon: Icons.assignment_outlined,
                        title: 'My requests',
                        value: data.requests.length.toString(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatCard(
                        icon: Icons.hourglass_empty_rounded,
                        title: 'Pending requests',
                        value: pendingRequests.toString(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        icon: Icons.receipt_long_outlined,
                        title: 'Expense reports',
                        value: data.expenses.length.toString(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatCard(
                        icon: Icons.verified_outlined,
                        title: data.isAdmin || _canReview
                            ? 'To review'
                            : 'Not yet issued',
                        value: data.isAdmin || _canReview
                            ? data.pendingApprovals.toString()
                            : _shortMoney(notYetIssued),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 26),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const _SectionHeader(title: 'Recent requests'),
                    TextButton(
                      onPressed: () => widget.onNavigate(1),
                      child: const Text(
                        'View all',
                        style: TextStyle(
                          color: black,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (data.requests.isEmpty)
                  const _EmptyState(
                    icon: Icons.assignment_outlined,
                    title: 'No requests yet',
                    subtitle:
                        'Your cash requests will appear here once submitted.',
                  )
                else
                  ...data.requests.take(5).map((request) {
                    final status = (request['status'] ?? 'draft').toString();
                    return _RecentRequestTile(
                      requestNumber:
                          (request['request_number'] ?? 'Cash request')
                              .toString(),
                      purpose: (request['purpose'] ?? 'Petty cash request')
                          .toString(),
                      amount: _money(
                        request['amount_minor'],
                        currency: data.currencyCode,
                      ),
                      status: _prettyStatus(status),
                      statusColor: _statusColor(status),
                    );
                  }),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const _SectionHeader(title: 'Recent expenses'),
                    TextButton(
                      onPressed: () => widget.onNavigate(2),
                      child: const Text(
                        'View all',
                        style: TextStyle(
                          color: black,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (data.expenses.isEmpty)
                  const _EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'No expenses yet',
                    subtitle: 'Expense reports and receipts will appear here.',
                  )
                else
                  ...data.expenses.take(3).map((expense) {
                    final status = (expense['status'] ?? 'draft').toString();
                    return _RecentRequestTile(
                      requestNumber: 'Expense report',
                      purpose: 'Submitted expense report',
                      amount: _money(
                        expense['total_minor'],
                        currency: data.currencyCode,
                      ),
                      status: _prettyStatus(status),
                      statusColor: _statusColor(status),
                      icon: Icons.receipt_long_outlined,
                    );
                  }),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DashboardData {
  final Map<String, dynamic> totals;
  final List<Map<String, dynamic>> requests;
  final List<Map<String, dynamic>> expenses;
  final int pendingApprovals;
  final int companyCashMinor;
  final bool isAdmin;
  final String currencyCode;

  const _DashboardData({
    required this.totals,
    required this.requests,
    required this.expenses,
    required this.pendingApprovals,
    required this.companyCashMinor,
    required this.isAdmin,
    required this.currencyCode,
  });
}

class _DashboardLoadError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _DashboardLoadError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_outlined,
              size: 38,
              color: Color(0xFF888888),
            ),
            const SizedBox(height: 12),
            const Text(
              'Unable to load dashboard',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'Check your connection and try again.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF888888), fontSize: 12),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFAAAAAA), fontSize: 10),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RecentRequestTile extends StatelessWidget {
  final String requestNumber;
  final String purpose;
  final String amount;
  final String status;
  final Color statusColor;
  final IconData icon;

  const _RecentRequestTile({
    required this.requestNumber,
    required this.purpose,
    required this.amount,
    required this.status,
    required this.statusColor,
    this.icon = Icons.assignment_outlined,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFF3F3F3),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: const Color(0xFF333333), size: 19),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  requestNumber,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  purpose,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF888888),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  status,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            amount,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

// ==================================================
// PLACEHOLDER TABS
// ==================================================

class _PlaceholderTab extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _PlaceholderTab({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111111),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: const TextStyle(color: Color(0xFF888888), fontSize: 14),
          ),
          const SizedBox(height: 25),
          _EmptyState(
            icon: icon,
            title: 'Nothing here yet',
            subtitle: 'Your information will appear here.',
          ),
        ],
      ),
    );
  }
}

// ==================================================
// PROFILE TAB
// ==================================================

class _ProfileTab extends StatelessWidget {
  final AuthContext authContext;
  final OrganizationAccess organization;
  final String initials;
  final VoidCallback onLogout;

  const _ProfileTab({
    required this.authContext,
    required this.organization,
    required this.initials,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'My account',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111111),
            ),
          ),

          const SizedBox(height: 22),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFFEAEAEA)),
            ),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 37,
                  backgroundColor: const Color(0xFFF0F0F0),
                  child: Text(
                    initials,
                    style: const TextStyle(
                      color: Color(0xFF111111),
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  authContext.fullName,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  authContext.user.email ?? '',
                  style: const TextStyle(
                    color: Color(0xFF888888),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 15),
                Wrap(
                  spacing: 6,
                  children: organization.roles.map((role) {
                    return Chip(
                      label: Text(
                        role.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      backgroundColor: const Color(0xFFF1F1F1),
                      side: BorderSide.none,
                    );
                  }).toList(),
                ),
              ],
            ),
          ),

          const SizedBox(height: 25),

          const Text(
            'Account information',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),

          const SizedBox(height: 12),

          _ProfileInfoTile(
            icon: Icons.person_outline,
            title: 'Full name',
            value: authContext.fullName,
          ),

          _ProfileInfoTile(
            icon: Icons.email_outlined,
            title: 'Email address',
            value: authContext.user.email ?? '',
          ),

          _ProfileInfoTile(
            icon: Icons.business_outlined,
            title: 'Organization',
            value: organization.organizationName,
          ),

          _ProfileInfoTile(
            icon: Icons.verified_user_outlined,
            title: 'Assigned roles',
            value: organization.roles.join(', '),
          ),

          const SizedBox(height: 22),

          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton.icon(
              onPressed: onLogout,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Logout'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
                side: const BorderSide(color: Color(0xFFEEEEEE)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================================================
// REUSABLE UI COMPONENTS
// ==================================================

class _HeaderButton extends StatelessWidget {
  final IconData icon;
  final bool hasNotification;
  final VoidCallback onTap;

  const _HeaderButton({
    required this.icon,
    required this.hasNotification,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFEEEEEE)),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, color: const Color(0xFF222222), size: 22),
            if (hasNotification)
              Positioned(
                top: 8,
                right: 9,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w800,
        color: Color(0xFF111111),
        letterSpacing: -0.3,
      ),
    );
  }
}

class _BalanceItem extends StatelessWidget {
  final String label;
  final String amount;

  const _BalanceItem({required this.label, required this.amount});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 11),
        ),
        const SizedBox(height: 6),
        Text(
          amount,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
      ],
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuickAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFEAEAEA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F1F1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: const Color(0xFF111111)),
              ),
              const SizedBox(height: 17),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 11, color: Color(0xFF888888)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;

  const _StatCard({
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 21, color: const Color(0xFF666666)),
          const SizedBox(height: 16),
          Text(
            value,
            style: const TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: Color(0xFF111111),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: const TextStyle(color: Color(0xFF888888), fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 34, color: const Color(0xFFBBBBBB)),
          const SizedBox(height: 13),
          Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF222222),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              height: 1.5,
              color: Color(0xFF888888),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileInfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;

  const _ProfileInfoTile({
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFF444444), size: 21),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Color(0xFF888888),
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  value.isEmpty ? 'Not available' : value,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF222222),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  final VoidCallback onTap;

  const _MenuTile({
    required this.icon,
    required this.title,
    this.color = const Color(0xFF222222),
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(
        title,
        style: TextStyle(
          color: color,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      onTap: onTap,
    );
  }
}
