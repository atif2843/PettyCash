import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/sync/cashly_sync_service.dart';
import '../../core/widgets/cashly_connection_indicator.dart';
import '../../core/widgets/refreshable_message.dart';

import '../auth/auth_service.dart';
import '../auth/organization_selection_page.dart';
import '../cash/pages/cash_account_page.dart';
import '../cash/pages/cash_overview_page.dart';
import '../cash/pages/disbursement_queue_page.dart';
import '../cash/pages/my_wallet_page.dart';
import '../cash/pages/reconciliation_page.dart';
import '../expenses/pages/expense_report_details_page.dart';
import '../expenses/pages/expenses_page.dart';
import '../members/pages/organization_members_page.dart';
import '../notifications/data/notification_repository.dart';
import '../notifications/pages/notifications_page.dart';
import '../requests/data/cash_request_repository.dart';
import '../requests/pages/cash_request_details_page.dart';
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

class _DashboardPageState extends State<DashboardPage>
    with WidgetsBindingObserver {
  static const Color black = Color(0xFF111111);
  static const Color grey = Color(0xFF888888);
  static const Color background = Color(0xFFF7F7F7);

  int _selectedIndex = 0;
  late final NotificationRepository _notificationRepository =
      NotificationRepository(
        organizationId: widget.organization.organizationId,
        userId: widget.authContext.user.id,
      );
  RealtimeChannel? _notificationChannel;
  int _unreadNotificationCount = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshUnreadNotificationCount());
    _notificationChannel = Supabase.instance.client
        .channel(
          'mizan-notifications-${widget.organization.organizationId}-${widget.authContext.user.id}',
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: widget.authContext.user.id,
          ),
          callback: _onNotificationEvent,
        )
        .subscribe();
    unawaited(
      CashlySyncService.instance.start(
        organizationId: widget.organization.organizationId,
        userId: widget.authContext.user.id,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Reconcile after returning from background; Realtime may have been
      // temporarily disconnected while the app was suspended.
      CashlySyncService.instance.setAppActive(true);
      unawaited(
        CashlySyncService.instance.resume(
          organizationId: widget.organization.organizationId,
          userId: widget.authContext.user.id,
        ),
      );
    } else {
      CashlySyncService.instance.setAppActive(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final notificationChannel = _notificationChannel;
    if (notificationChannel != null) {
      unawaited(Supabase.instance.client.removeChannel(notificationChannel));
    }
    unawaited(CashlySyncService.instance.stop());
    super.dispose();
  }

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
      canCreateRequests: widget.organization.canCreateRequests,
      requesterName: widget.authContext.fullName,
      canReviewRequests: widget.organization.canReviewRequests,
    ),
    ExpensesPage(
      organizationId: widget.organization.organizationId,
      userId: widget.authContext.user.id,
      userName: widget.authContext.fullName,
      canCreateExpenses: widget.organization.canCreateExpenses,
      canReviewReports: widget.organization.canReviewExpenses,
    ),
    CashOverviewPage(
      organizationId: widget.organization.organizationId,
      userId: widget.authContext.user.id,
      organization: widget.organization,
    ),
    _ProfileTab(
      authContext: widget.authContext,
      organization: widget.organization,
      initials: initials,
      onLogout: _confirmLogout,
      onManageMembers: _openOrganizationMembers,
      onOpenNotifications: _showNotifications,
    ),
  ];

  Future<void> _refreshUnreadNotificationCount() async {
    try {
      final count = await _notificationRepository.fetchUnreadCount();
      if (mounted) setState(() => _unreadNotificationCount = count);
    } catch (error, stackTrace) {
      debugPrint(
        '[Notifications] Could not refresh unread count: $error\n$stackTrace',
      );
    }
  }

  void _onNotificationEvent(PostgresChangePayload payload) {
    unawaited(_refreshUnreadNotificationCount());
    if (payload.eventType != PostgresChangeEvent.insert ||
        payload.newRecord['organization_id']?.toString() !=
            widget.organization.organizationId ||
        !mounted) {
      return;
    }

    final title = (payload.newRecord['title'] ?? 'Mizan update').toString();
    final body = (payload.newRecord['body'] ?? '').toString();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (body.isNotEmpty) Text(body),
          ],
        ),
        action: SnackBarAction(
          label: 'View',
          onPressed: () => _showNotifications(),
        ),
      ),
    );
  }

  Future<void> _confirmLogout() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Logout'),
        content: const Text('Are you sure you want to logout from Mizan?'),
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

  Future<void> _showNotifications() async {
    final notification = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => NotificationsPage(
          organizationId: widget.organization.organizationId,
          userId: widget.authContext.user.id,
        ),
      ),
    );
    if (!mounted) return;
    await _refreshUnreadNotificationCount();
    final category = notification?['category']?.toString();
    if (category != null) {
      setState(() {
        _selectedIndex = switch (category) {
          'requests' => 1,
          'expenses' => 2,
          'cash' => 3,
          _ => _selectedIndex,
        };
      });
    }
  }

  Future<void> _openOrganizationMembers() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OrganizationMembersPage(
          organizationId: widget.organization.organizationId,
          organizationName: widget.organization.organizationName,
        ),
      ),
    );
  }

  void _openCashOperation(String operation) {
    final Widget page = switch (operation) {
      'accounts' => CashAccountsPage(
        organizationId: widget.organization.organizationId,
        userId: widget.authContext.user.id,
        organization: widget.organization,
      ),
      'wallet' => MyWalletPage(
        organizationId: widget.organization.organizationId,
        userId: widget.authContext.user.id,
      ),
      'disbursements' => DisbursementQueuePage(
        organizationId: widget.organization.organizationId,
        userId: widget.authContext.user.id,
      ),
      'reconciliation' => ReconciliationPage(
        organizationId: widget.organization.organizationId,
        userId: widget.authContext.user.id,
        includeAll: true,
      ),
      _ => throw ArgumentError.value(operation, 'operation'),
    };
    Navigator.pop(context);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Widget _buildNavigationDrawer() {
    Widget tabTile({
      required int index,
      required IconData icon,
      required String title,
    }) {
      return ListTile(
        leading: Icon(icon),
        title: Text(title),
        selected: _selectedIndex == index,
        onTap: () {
          Navigator.pop(context);
          setState(() => _selectedIndex = index);
        },
      );
    }

    Widget operationTile({
      required String operation,
      required IconData icon,
      required String title,
    }) {
      return ListTile(
        leading: Icon(icon),
        title: Text(title),
        onTap: () => _openCashOperation(operation),
      );
    }

    final hasCashOperations =
        widget.organization.canViewCashAccounts ||
        widget.organization.canViewOwnCashWallet ||
        widget.organization.canDisburseCash ||
        widget.organization.canViewCashReconciliation;
    final organizationName = widget.organization.organizationName.trim();
    final displayOrganizationName =
        organizationName.toLowerCase().replaceAll(RegExp(r'\s+'), '') ==
            'pettycash'
        ? 'Mizan'
        : organizationName;

    return Drawer(
      backgroundColor: Colors.white,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 160,
                    height: 40,
                    child: Image.asset(
                      'assets/icons/mizan_app_logo_1024.png',
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    displayOrganizationName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: grey,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  tabTile(index: 0, icon: Icons.home_outlined, title: 'Home'),
                  tabTile(
                    index: 1,
                    icon: Icons.assignment_outlined,
                    title: 'Requests',
                  ),
                  tabTile(
                    index: 2,
                    icon: Icons.receipt_long_outlined,
                    title: 'Expenses',
                  ),
                  tabTile(
                    index: 3,
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'Cash overview',
                  ),
                  tabTile(
                    index: 4,
                    icon: Icons.person_outline_rounded,
                    title: 'Profile',
                  ),
                  if (widget.organization.isAdmin) ...[
                    const Divider(indent: 16, endIndent: 16),
                    ListTile(
                      leading: const Icon(Icons.manage_accounts_outlined),
                      title: const Text('Manage users'),
                      onTap: () {
                        Navigator.pop(context);
                        _openOrganizationMembers();
                      },
                    ),
                  ],
                  if (hasCashOperations) ...[
                    const Divider(indent: 16, endIndent: 16),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
                      child: Text(
                        'CASH OPERATIONS',
                        style: TextStyle(
                          color: grey,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    if (widget.organization.canViewCashAccounts)
                      operationTile(
                        operation: 'accounts',
                        icon: Icons.account_balance_outlined,
                        title: 'Accounts',
                      ),
                    if (widget.organization.canViewOwnCashWallet)
                      operationTile(
                        operation: 'wallet',
                        icon: Icons.account_balance_wallet_outlined,
                        title: 'My wallet',
                      ),
                    if (widget.organization.canDisburseCash)
                      operationTile(
                        operation: 'disbursements',
                        icon: Icons.payments_outlined,
                        title: 'Disbursements',
                      ),
                    if (widget.organization.canViewCashReconciliation)
                      operationTile(
                        operation: 'reconciliation',
                        icon: Icons.sync_alt_rounded,
                        title: 'Reconciliation',
                      ),
                  ],
                  const Divider(indent: 16, endIndent: 16),
                  ListTile(
                    leading: const Icon(Icons.notifications_outlined),
                    title: const Text('Notifications'),
                    trailing: _unreadNotificationCount > 0
                        ? CircleAvatar(
                            radius: 11,
                            backgroundColor: black,
                            child: Text(
                              _unreadNotificationCount > 99
                                  ? '99+'
                                  : '$_unreadNotificationCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          )
                        : null,
                    onTap: () {
                      Navigator.pop(context);
                      _showNotifications();
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'Built by Atif Ansari (Corpnix)',
                style: TextStyle(color: grey, fontSize: 11),
              ),
            ),
          ],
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
    const tabTitles = ['Home', 'Requests', 'Expenses', 'Cash', 'Profile'];
    final isDesktop = MediaQuery.sizeOf(context).width >= 1024;

    return Scaffold(
      backgroundColor: background,
      drawer: isDesktop ? null : _buildNavigationDrawer(),

      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (isDesktop)
              _buildDesktopTopNavigation(tabTitles)
            else
              Container(
                color: background,
                padding: const EdgeInsets.fromLTRB(22, 12, 18, 16),
                child: Row(
                  children: [
                    Builder(
                      builder: (scaffoldContext) => _HeaderButton(
                        icon: Icons.menu_rounded,
                        hasNotification: false,
                        onTap: () => Scaffold.of(scaffoldContext).openDrawer(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selectedIndex == 0 ? greeting : 'Mizan workspace',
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
                          const SizedBox(height: 6),
                          const CashlyConnectionIndicator(),
                        ],
                      ),
                    ),

                    // Notification button
                    _HeaderButton(
                      icon: Icons.notifications_none_rounded,
                      hasNotification: _unreadNotificationCount > 0,
                      onTap: () => _showNotifications(),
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
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: IndexedStack(index: _selectedIndex, children: pages),
                ),
              ),
            ),
          ],
        ),
      ),

      // CUSTOM BOTTOM NAVIGATION
      bottomNavigationBar: isDesktop
          ? null
          : Container(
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
                      icon: Icons.account_balance_wallet_outlined,
                      selectedIcon: Icons.account_balance_wallet_rounded,
                      label: 'Cash',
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

  Widget _buildDesktopTopNavigation(List<String> tabTitles) {
    const icons = [
      Icons.home_outlined,
      Icons.assignment_outlined,
      Icons.receipt_long_outlined,
      Icons.account_balance_wallet_outlined,
      Icons.person_outline_rounded,
    ];

    return Container(
      height: 76,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE9EEEB))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            height: 40,
            child: Image.asset(
              'assets/icons/mizan_app_logo_1024.png',
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                tabTitles.length,
                (index) => _desktopNavItem(
                  index: index,
                  icon: icons[index],
                  title: tabTitles[index],
                ),
              ),
            ),
          ),
          if (widget.organization.isAdmin) ...[
            _HeaderButton(
              icon: Icons.manage_accounts_outlined,
              hasNotification: false,
              onTap: _openOrganizationMembers,
            ),
            const SizedBox(width: 8),
          ],
          _HeaderButton(
            icon: Icons.notifications_none_rounded,
            hasNotification: _unreadNotificationCount > 0,
            onTap: _showNotifications,
          ),
          const SizedBox(width: 12),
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
    );
  }

  Widget _desktopNavItem({
    required int index,
    required IconData icon,
    required String title,
  }) {
    final isSelected = _selectedIndex == index;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: isSelected ? const Color(0xFFEAF2EF) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _selectedIndex = index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: isSelected ? black : grey),
                const SizedBox(width: 7),
                Text(
                  title,
                  style: TextStyle(
                    color: isSelected ? black : grey,
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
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
  late final CashlySyncSubscription _syncSubscription;

  @override
  void initState() {
    super.initState();
    _dashboardFuture = _loadDashboard();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organization.organizationId,
      category: CashlySyncCategory.dashboard,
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

  Future<void> _refresh() async {
    final future = _loadDashboard();
    setState(() {
      _dashboardFuture = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[Dashboard] refresh failed: $error\n$stackTrace');
    }
  }

  int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<int> _countRequests({
    required SupabaseClient client,
    required String organizationId,
    String? requesterId,
    List<String>? statuses,
    bool disbursementQueue = false,
  }) async {
    var query = client
        .from('petty_cash_requests')
        .select('id')
        .eq('organization_id', organizationId);
    if (requesterId != null) query = query.eq('requester_id', requesterId);
    if (statuses != null) query = query.inFilter('status', statuses);
    if (disbursementQueue) {
      query = query.inFilter('status', ['approved', 'partially_disbursed']);
    }

    final response = await query.count();
    return response.count;
  }

  Future<int> _countExpenses({
    required SupabaseClient client,
    required String organizationId,
    String? submittedBy,
    String? status,
  }) async {
    var query = client
        .from('expense_reports')
        .select('id')
        .eq('organization_id', organizationId);
    if (submittedBy != null) query = query.eq('submitted_by', submittedBy);
    if (status != null) query = query.eq('status', status);

    final response = await query.count();
    return response.count;
  }

  Future<List<Map<String, dynamic>>> _fetchRecentRequests({
    required SupabaseClient client,
    required String organizationId,
    required String userId,
    required bool canReviewRequests,
    required bool isCashier,
  }) async {
    var query = client
        .from('petty_cash_requests')
        .select(
          'id, request_number, requester_id, purpose, amount_minor, status, created_at',
        )
        .eq('organization_id', organizationId);

    if (canReviewRequests) {
      // Reviewers see their organization queue.
    } else if (isCashier) {
      query = query.inFilter('status', ['approved', 'partially_disbursed']);
    } else {
      query = query.eq('requester_id', userId);
    }

    final rows = await query.order('created_at', ascending: false).limit(5);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _fetchRecentExpenses({
    required SupabaseClient client,
    required String organizationId,
    required String userId,
    required bool canReviewExpenses,
  }) async {
    if (canReviewExpenses) {
      final rows = await client.rpc(
        'get_expense_review_queue',
        params: {'p_organization_id': organizationId},
      );
      return (rows as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .take(3)
          .toList();
    }

    var query = client
        .from('expense_reports')
        .select('id, status, total_minor, created_at')
        .eq('organization_id', organizationId);
    query = query.eq('submitted_by', userId);

    final rows = await query.order('created_at', ascending: false).limit(3);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _fetchCompanyAccounts({
    required SupabaseClient client,
    required String organizationId,
  }) async {
    final rows = await client
        .from('cash_accounts')
        .select('id, is_active')
        .eq('organization_id', organizationId);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<int> _companyCashBalance({
    required SupabaseClient client,
    required List<Map<String, dynamic>> accounts,
  }) async {
    final balances = await Future.wait(
      accounts
          .where((account) => account['is_active'] == true)
          .map(
            (account) => client.rpc(
              'get_cash_account_balance',
              params: {'p_cash_account_id': account['id'].toString()},
            ),
          ),
    );
    return balances.fold<int>(0, (total, balance) => total + _toInt(balance));
  }

  Future<void> _openRequest(Map<String, dynamic> request) async {
    final repository = CashRequestRepository(
      organizationId: widget.organization.organizationId,
      requesterId: widget.organization.isCashier
          ? request['requester_id'].toString()
          : widget.authContext.user.id,
      requesterName:
          request['requester_id']?.toString() == widget.authContext.user.id
          ? widget.authContext.fullName
          : '',
    )..canReviewRequests = widget.organization.canReviewRequests;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CashRequestDetailsPage(
          repository: repository,
          requestId: request['id'].toString(),
          canCreateRequests: widget.organization.canCreateRequests,
          canReviewRequests: widget.organization.canReviewRequests,
        ),
      ),
    );
    if (mounted && changed == true) await _refresh();
  }

  Future<void> _openExpense(
    Map<String, dynamic> expense, {
    required String currencyCode,
  }) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ExpenseReportDetailsPage(
          organizationId: widget.organization.organizationId,
          reportId: expense['id'].toString(),
          currentUserId: widget.authContext.user.id,
          canReviewReports: widget.organization.canReviewExpenses,
          canReadSubmitterProfile: widget.organization.isAdmin,
          initialSubmitterName: expense['submitter_name']?.toString(),
          currencyCode: currencyCode,
        ),
      ),
    );
    if (mounted && changed == true) await _refresh();
  }

  Future<int> _sumOrganizationAmounts({
    required SupabaseClient client,
    required String table,
    required String amountColumn,
    required String organizationId,
    String? status,
    String? submittedBy,
  }) async {
    var query = client
        .from(table)
        .select(amountColumn)
        .eq('organization_id', organizationId);
    if (status != null) query = query.eq('status', status);
    if (submittedBy != null) query = query.eq('submitted_by', submittedBy);

    final rows = await query;
    return (rows as List).fold<int>(
      0,
      (total, row) => total + _toInt((row as Map)[amountColumn]),
    );
  }

  Future<_DashboardData> _loadDashboard() async {
    final client = Supabase.instance.client;
    final organizationId = widget.organization.organizationId;
    final userId = widget.authContext.user.id;
    final isAdmin = widget.organization.isAdmin;
    final isCashier = widget.organization.isCashier;
    final canReviewRequests = widget.organization.canReviewRequests;
    final canReviewExpenses = widget.organization.canReviewExpenses;
    final canViewCompanyCash = widget.organization.canViewCashAccounts;

    final walletFuture = client.rpc(
      'get_employee_cash_wallet',
      params: {'p_organization_id': organizationId, 'p_employee_id': userId},
    );
    final requestCountFuture = _countRequests(
      client: client,
      organizationId: organizationId,
      requesterId: canReviewRequests || isCashier ? null : userId,
      disbursementQueue: !canReviewRequests && isCashier,
    );
    final pendingRequestsFuture = canReviewRequests
        ? _countRequests(
            client: client,
            organizationId: organizationId,
            statuses: ['submitted', 'pending_approval'],
          )
        : isCashier
        ? Future<int>.value(0)
        : _countRequests(
            client: client,
            organizationId: organizationId,
            requesterId: userId,
            statuses: ['submitted', 'pending_approval'],
          );
    final expenseCountFuture = _countExpenses(
      client: client,
      organizationId: organizationId,
      submittedBy: canReviewExpenses ? null : userId,
    );
    final pendingExpensesFuture = canReviewExpenses
        ? _countExpenses(
            client: client,
            organizationId: organizationId,
            status: 'submitted',
          )
        : Future<int>.value(0);
    final requestsFuture = _fetchRecentRequests(
      client: client,
      organizationId: organizationId,
      userId: userId,
      canReviewRequests: canReviewRequests,
      isCashier: isCashier,
    );
    final expensesFuture = _fetchRecentExpenses(
      client: client,
      organizationId: organizationId,
      userId: userId,
      canReviewExpenses: canReviewExpenses,
    );
    final accountsFuture = canViewCompanyCash
        ? _fetchCompanyAccounts(client: client, organizationId: organizationId)
        : Future<List<Map<String, dynamic>>>.value(
            const <Map<String, dynamic>>[],
          );
    final companyDisbursedFuture = canViewCompanyCash
        ? _sumOrganizationAmounts(
            client: client,
            table: 'cash_disbursements',
            amountColumn: 'amount_minor',
            organizationId: organizationId,
          )
        : Future<int>.value(0);
    final companyExpensesFuture = isAdmin
        ? _sumOrganizationAmounts(
            client: client,
            table: 'expense_reports',
            amountColumn: 'total_minor',
            organizationId: organizationId,
            status: 'approved',
          )
        : Future<int>.value(0);
    final personalExpensesFuture = isAdmin
        ? Future<int>.value(0)
        : _sumOrganizationAmounts(
            client: client,
            table: 'expense_reports',
            amountColumn: 'total_minor',
            organizationId: organizationId,
            status: 'approved',
            submittedBy: userId,
          );

    final results = await Future.wait<Object?>([
      walletFuture,
      requestCountFuture,
      pendingRequestsFuture,
      expenseCountFuture,
      pendingExpensesFuture,
      requestsFuture,
      expensesFuture,
      accountsFuture,
      companyDisbursedFuture,
      companyExpensesFuture,
      personalExpensesFuture,
    ]);

    final wallet = Map<String, dynamic>.from(results[0] as Map);
    final totals = Map<String, dynamic>.from(
      (wallet['totals'] as Map?) ?? const <String, dynamic>{},
    );
    final requestCount = results[1] as int;
    final pendingRequests = results[2] as int;
    final expenseCount = results[3] as int;
    final pendingExpenses = results[4] as int;
    final requests = results[5] as List<Map<String, dynamic>>;
    final expenses = results[6] as List<Map<String, dynamic>>;
    final accounts = results[7] as List<Map<String, dynamic>>;
    final companyCashMinor = canViewCompanyCash
        ? await _companyCashBalance(client: client, accounts: accounts)
        : 0;
    final companyDisbursedMinor = results[8] as int;
    final companyExpensesMinor = results[9] as int;
    final personalExpensesMinor = results[10] as int;

    return _DashboardData(
      totals: totals,
      requests: requests,
      expenses: expenses,
      requestCount: requestCount,
      pendingRequestCount: pendingRequests,
      expenseCount: expenseCount,
      pendingApprovals: pendingRequests + pendingExpenses,
      companyCashMinor: companyCashMinor,
      companyDisbursedMinor: companyDisbursedMinor,
      companyExpensesMinor: companyExpensesMinor,
      personalExpensesMinor: personalExpensesMinor,
      cashAccountCount: accounts.length,
      isAdmin: isAdmin,
      isCashier: isCashier,
      canReviewRequests: canReviewRequests,
      canReviewExpenses: canReviewExpenses,
      canViewCompanyCash: canViewCompanyCash,
      canCreateRequests: widget.organization.canCreateRequests,
      canCreateExpenses: widget.organization.canCreateExpenses,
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

  String _shortMoney(dynamic minor, {required String currency}) {
    final amount = _toInt(minor).abs() ~/ 100;
    final grouped = amount.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    return '${_toInt(minor) < 0 ? '-' : ''}$grouped $currency';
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
          return RefreshableMessage(
            onRefresh: _refresh,
            child: _DashboardLoadError(
              message: snapshot.error.toString(),
              onRetry: _refresh,
            ),
          );
        }

        final data = snapshot.data!;
        final totals = data.totals;
        final currentlyHeld = _toInt(totals['currently_held_minor']);
        final disbursed = data.canViewCompanyCash
            ? data.companyDisbursedMinor
            : _toInt(totals['disbursed_minor']);
        final expensesMinor = data.isAdmin
            ? data.companyExpensesMinor
            : data.personalExpensesMinor;
        final notYetIssued = _toInt(totals['not_yet_issued_minor']);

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
                                  : data.canViewCompanyCash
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
                          data.canViewCompanyCash
                              ? data.companyCashMinor
                              : currentlyHeld,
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
                                  : data.canViewCompanyCash
                                  ? 'Cash disbursed'
                                  : 'Total received',
                              amount: _money(
                                disbursed,
                                currency: data.currencyCode,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _BalanceItem(
                              label: data.isAdmin
                                  ? 'Recorded expenses'
                                  : 'My expenses',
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

                if (data.canCreateRequests || data.canCreateExpenses) ...[
                  const SizedBox(height: 26),
                  const _SectionHeader(title: 'Quick actions'),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (data.canCreateRequests)
                        Expanded(
                          child: _QuickAction(
                            icon: Icons.add_rounded,
                            title: 'New request',
                            subtitle: 'Request cash',
                            onTap: () => widget.onNavigate(1),
                          ),
                        ),
                      if (data.canCreateRequests && data.canCreateExpenses)
                        const SizedBox(width: 12),
                      if (data.canCreateExpenses)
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
                ],

                const SizedBox(height: 26),
                const _SectionHeader(title: 'Overview'),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        icon: data.isCashier
                            ? Icons.account_balance_outlined
                            : Icons.assignment_outlined,
                        title: data.isCashier
                            ? 'Cash accounts'
                            : data.canReviewRequests
                            ? 'Organization requests'
                            : 'My requests',
                        value:
                            (data.isCashier
                                    ? data.cashAccountCount
                                    : data.requestCount)
                                .toString(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatCard(
                        icon: Icons.hourglass_empty_rounded,
                        title: data.isCashier
                            ? 'Ready to disburse'
                            : 'Pending requests',
                        value:
                            (data.isCashier
                                    ? data.requestCount
                                    : data.pendingRequestCount)
                                .toString(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        icon: data.isCashier
                            ? Icons.payments_outlined
                            : Icons.receipt_long_outlined,
                        title: data.isCashier
                            ? 'Cash disbursed'
                            : 'Expense reports',
                        value: data.isCashier
                            ? _shortMoney(
                                data.companyDisbursedMinor,
                                currency: data.currencyCode,
                              )
                            : data.expenseCount.toString(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatCard(
                        icon: data.canReviewRequests || data.canReviewExpenses
                            ? Icons.verified_outlined
                            : data.isCashier
                            ? Icons.receipt_long_outlined
                            : Icons.account_balance_wallet_outlined,
                        title: data.canReviewRequests || data.canReviewExpenses
                            ? 'To review'
                            : data.isCashier
                            ? 'My expense reports'
                            : 'Not yet issued',
                        value: data.canReviewRequests || data.canReviewExpenses
                            ? data.pendingApprovals.toString()
                            : data.isCashier
                            ? data.expenseCount.toString()
                            : _shortMoney(
                                notYetIssued,
                                currency: data.currencyCode,
                              ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 26),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _SectionHeader(
                      title: data.isCashier
                          ? 'Ready to disburse'
                          : data.canReviewRequests
                          ? 'Recent organization requests'
                          : 'Recent requests',
                    ),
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
                  _EmptyState(
                    icon: Icons.assignment_outlined,
                    title: data.isCashier
                        ? 'No approved requests to disburse'
                        : 'No requests yet',
                    subtitle: data.isCashier
                        ? 'Approved or partially disbursed requests will appear here.'
                        : data.canReviewRequests
                        ? 'Recent employee requests will appear here.'
                        : 'Your cash requests will appear here once submitted.',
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
                      onTap: () => _openRequest(request),
                    );
                  }),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _SectionHeader(
                      title: data.canReviewExpenses
                          ? 'Recent expense reports'
                          : 'Recent expenses',
                    ),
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
                      onTap: () => _openExpense(
                        expense,
                        currencyCode: data.currencyCode,
                      ),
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
  final int requestCount;
  final int pendingRequestCount;
  final int expenseCount;
  final int pendingApprovals;
  final int companyCashMinor;
  final int companyDisbursedMinor;
  final int companyExpensesMinor;
  final int personalExpensesMinor;
  final int cashAccountCount;
  final bool isAdmin;
  final bool isCashier;
  final bool canReviewRequests;
  final bool canReviewExpenses;
  final bool canViewCompanyCash;
  final bool canCreateRequests;
  final bool canCreateExpenses;
  final String currencyCode;

  const _DashboardData({
    required this.totals,
    required this.requests,
    required this.expenses,
    required this.requestCount,
    required this.pendingRequestCount,
    required this.expenseCount,
    required this.pendingApprovals,
    required this.companyCashMinor,
    required this.companyDisbursedMinor,
    required this.companyExpensesMinor,
    required this.personalExpensesMinor,
    required this.cashAccountCount,
    required this.isAdmin,
    required this.isCashier,
    required this.canReviewRequests,
    required this.canReviewExpenses,
    required this.canViewCompanyCash,
    required this.canCreateRequests,
    required this.canCreateExpenses,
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
  final VoidCallback onTap;

  const _RecentRequestTile({
    required this.requestNumber,
    required this.purpose,
    required this.amount,
    required this.status,
    required this.statusColor,
    required this.onTap,
    this.icon = Icons.assignment_outlined,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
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
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFF999999),
                ),
              ],
            ),
          ),
        ),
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
  final VoidCallback onManageMembers;
  final VoidCallback onOpenNotifications;

  const _ProfileTab({
    required this.authContext,
    required this.organization,
    required this.initials,
    required this.onLogout,
    required this.onManageMembers,
    required this.onOpenNotifications,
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
            icon: Icons.alternate_email_rounded,
            title: 'Username',
            value: authContext.username,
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

          if (organization.isAdmin) ...[
            SizedBox(
              width: double.infinity,
              height: 52,
              child: OutlinedButton.icon(
                onPressed: onManageMembers,
                icon: const Icon(Icons.manage_accounts_outlined),
                label: const Text('Manage organization users'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF111111),
                  side: const BorderSide(color: Color(0xFFEAEAEA)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton.icon(
              onPressed: onOpenNotifications,
              icon: const Icon(Icons.notifications_outlined),
              label: const Text('Notifications and push settings'),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF111111),
                side: const BorderSide(color: Color(0xFFEAEAEA)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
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
