import 'package:flutter/material.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../../requests/widgets/request_status_badge.dart';
import '../data/expense_repository.dart';
import 'expense_form_page.dart';
import 'expense_report_details_page.dart';

class ExpensesPage extends StatefulWidget {
  const ExpensesPage({
    super.key,
    required this.organizationId,
    required this.userId,
    this.userName = '',
    required this.canCreateExpenses,
    this.canReviewReports = false,
  });

  final String organizationId;
  final String userId;
  final String userName;
  final bool canCreateExpenses;
  final bool canReviewReports;

  @override
  State<ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends State<ExpensesPage> {
  static const Color ink = Color(0xFF111111);
  late final ExpenseRepository _repository = ExpenseRepository(
    organizationId: widget.organizationId,
    userId: widget.userId,
  );
  late Future<List<Map<String, dynamic>>> _future;
  late final CashlySyncSubscription _syncSubscription;

  String _filter = 'All';
  String _search = '';
  String _currencyCode = 'SAR';
  bool _showReviewQueue = false;

  static const List<String> _filters = [
    'All',
    'Pending',
    'Approved',
    'Needs changes',
    'Rejected',
    'Draft',
  ];

  @override
  void initState() {
    super.initState();
    _showReviewQueue = widget.canReviewReports && !widget.canCreateExpenses;
    _future = _loadInitial();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.expenses,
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

  Future<List<Map<String, dynamic>>> _loadInitial() async {
    final organization = await _repository.fetchOrganizationCurrency();
    _currencyCode = (organization?['currency_code'] ?? 'SAR').toString();
    return _loadVisibleReports();
  }

  Future<List<Map<String, dynamic>>> _loadVisibleReports() async {
    if (_showReviewQueue) return _repository.fetchOrganizationReports();

    final reports = await _repository.fetchMyReports();
    final submitterName = widget.userName.trim();
    if (submitterName.isNotEmpty) {
      for (final report in reports) {
        report['submitter_name'] = submitterName;
      }
    }
    return reports;
  }

  Future<void> _refresh() async {
    final future = _loadVisibleReports();
    setState(() {
      _future = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[Expenses] refresh failed: $error\n$stackTrace');
    }
  }

  Future<void> _switchMode(bool reviewQueue) async {
    setState(() {
      _showReviewQueue = reviewQueue;
      _filter = 'All';
      _search = '';
      _future = _loadVisibleReports();
    });
    await _future;
  }

  String _date(dynamic value) {
    final parsed = DateTime.tryParse((value ?? '').toString());
    if (parsed == null) return 'Not dated';
    final date = parsed.toLocal();
    return '${date.day.toString().padLeft(2, '0')} ${_month(date.month)} ${date.year}';
  }

  String _month(int month) => const [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ][month - 1];

  bool _matchesFilter(String status) {
    switch (_filter) {
      case 'Pending':
        return status == 'submitted';
      case 'Approved':
        return status == 'approved';
      case 'Needs changes':
        return status == 'returned_for_correction';
      case 'Rejected':
        return status == 'rejected';
      case 'Draft':
        return status == 'draft';
      default:
        return true;
    }
  }

  Future<void> _create() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ExpenseFormPage(
          repository: _repository,
          currencyCode: _currencyCode,
        ),
      ),
    );
    if (changed == true && mounted) await _refresh();
  }

  Future<void> _open(Map<String, dynamic> report) async {
    if (_showReviewQueue) {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ExpenseReportDetailsPage(
            organizationId: widget.organizationId,
            reportId: report['id'].toString(),
            currentUserId: widget.userId,
            canReviewReports: true,
            initialSubmitterName: (report['submitter_name'] ?? 'Employee')
                .toString(),
            currencyCode: _currencyCode,
          ),
        ),
      );
      if (mounted && changed == true) await _refresh();
      return;
    }

    final status = (report['status'] ?? 'draft').toString();
    if (status == 'draft' || status == 'returned_for_correction') {
      final hasAttachments = await _repository.reportHasAttachments(
        report['id'].toString(),
      );
      if (!mounted) return;
      if (hasAttachments) {
        _showMessage(
          'This report has receipt attachments. The current database workflow does not allow editing its expense lines after receipts are attached.',
        );
        return;
      }
      final full = await _repository.fetchReport(report['id'].toString());
      if (!mounted) return;
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ExpenseFormPage(
            repository: _repository,
            currencyCode: _currencyCode,
            report: full,
          ),
        ),
      );
      if (changed == true && mounted) await _refresh();
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ExpenseReportDetailsPage(
          organizationId: widget.organizationId,
          reportId: report['id'].toString(),
          currentUserId: widget.userId,
          canReviewReports: false,
          currencyCode: _currencyCode,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      body: ResponsiveContent(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _showReviewQueue
                                    ? 'Expense reviews'
                                    : 'My expenses',
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                  color: ink,
                                ),
                              ),
                              SizedBox(height: 5),
                              Text(
                                _showReviewQueue
                                    ? 'Review expense reports submitted by your team'
                                    : 'Track your petty cash expenses',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF888888),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.canCreateExpenses && !_showReviewQueue)
                          SizedBox(
                            height: 46,
                            child: FilledButton.icon(
                              onPressed: _create,
                              icon: const Icon(Icons.add_rounded, size: 19),
                              label: const Text('New'),
                              style: FilledButton.styleFrom(
                                backgroundColor: ink,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 15,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (widget.canCreateExpenses &&
                        widget.canReviewReports) ...[
                      const SizedBox(height: 14),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('My expenses'),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('Team reviews'),
                          ),
                        ],
                        selected: {_showReviewQueue},
                        onSelectionChanged: (selection) =>
                            _switchMode(selection.first),
                        style: ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          textStyle: WidgetStateProperty.all(
                            const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    TextField(
                      onChanged: (value) =>
                          setState(() => _search = value.trim()),
                      decoration: InputDecoration(
                        hintText: _showReviewQueue
                            ? 'Search employee or expense'
                            : 'Search expenses',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(15),
                          borderSide: const BorderSide(
                            color: Color(0xFFEAEAEA),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(15),
                          borderSide: const BorderSide(
                            color: Color(0xFFEAEAEA),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 38,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _filters.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final item = _filters[index];
                          final selected = item == _filter;
                          return ChoiceChip(
                            label: Text(item),
                            selected: selected,
                            onSelected: (_) => setState(() => _filter = item),
                            selectedColor: ink,
                            backgroundColor: Colors.white,
                            labelStyle: TextStyle(
                              color: selected ? Colors.white : ink,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                            side: BorderSide(
                              color: selected ? ink : const Color(0xFFE5E5E5),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30),
                            ),
                            showCheckmark: false,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData) {
                      return const Center(
                        child: CircularProgressIndicator(color: ink),
                      );
                    }
                    if (snapshot.hasError) {
                      return RefreshableMessage(
                        onRefresh: _refresh,
                        child: _MessageState(
                          icon: Icons.cloud_off_outlined,
                          title: 'Could not load expenses',
                          message: _friendlyError(snapshot.error),
                          actionLabel: 'Try again',
                          onAction: _refresh,
                        ),
                      );
                    }

                    final reports =
                        snapshot.data ?? const <Map<String, dynamic>>[];
                    final filtered = reports.where((report) {
                      final status = (report['status'] ?? 'draft').toString();
                      final lines = report['lines'] as List? ?? const [];
                      final description = lines.isEmpty
                          ? 'Expense report'
                          : ((lines.first as Map)['description'] ?? '')
                                .toString();
                      final query = _search.toLowerCase();
                      final submitter = (report['submitter_name'] ?? '')
                          .toString()
                          .toLowerCase();
                      final matchesSearch =
                          query.isEmpty ||
                          description.toLowerCase().contains(query) ||
                          submitter.contains(query) ||
                          _date(
                            report['created_at'],
                          ).toLowerCase().contains(query);
                      return _matchesFilter(status) && matchesSearch;
                    }).toList();

                    if (reports.isEmpty) {
                      return RefreshableMessage(
                        onRefresh: _refresh,
                        child: _MessageState(
                          icon: Icons.receipt_long_outlined,
                          title: _showReviewQueue
                              ? 'No expense reports to review'
                              : 'No expenses yet',
                          message: _showReviewQueue
                              ? 'Submitted employee expense reports will appear here.'
                              : widget.canCreateExpenses
                              ? 'Add your first expense after cash has been disbursed to you.'
                              : 'Your expense reports will appear here.',
                          actionLabel:
                              !_showReviewQueue && widget.canCreateExpenses
                              ? 'Add expense'
                              : null,
                          onAction:
                              !_showReviewQueue && widget.canCreateExpenses
                              ? _create
                              : null,
                        ),
                      );
                    }
                    if (filtered.isEmpty) {
                      return RefreshableMessage(
                        onRefresh: _refresh,
                        child: const _MessageState(
                          icon: Icons.search_off_rounded,
                          title: 'No matching expenses',
                          message: 'Try another search or status filter.',
                        ),
                      );
                    }

                    return RefreshIndicator(
                      onRefresh: _refresh,
                      color: ink,
                      child: ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 11),
                        itemBuilder: (context, index) => _ExpenseReportCard(
                          report: filtered[index],
                          currencyCode: _currencyCode,
                          onTap: () => _open(filtered[index]),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _friendlyError(Object? error) {
    final value = error?.toString() ?? 'Unknown error';
    if (value.contains('permission') || value.contains('row-level')) {
      return 'You do not have permission to view these expenses. Please contact your administrator.';
    }
    return value.replaceFirst('Exception: ', '');
  }
}

class _ExpenseReportCard extends StatelessWidget {
  const _ExpenseReportCard({
    required this.report,
    required this.currencyCode,
    required this.onTap,
  });

  final Map<String, dynamic> report;
  final String currencyCode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = (report['status'] ?? 'draft').toString();
    final reviewComment = (report['review_comments'] ?? '').toString().trim();
    final lines = report['lines'] as List? ?? const [];
    final count = lines.length;
    final description = count == 0
        ? 'Expense report'
        : ((lines.first as Map)['description'] ?? 'Expense report').toString();
    final parentCompanies = lines
        .map((line) => (line as Map)['parent_company']?.toString() ?? '')
        .where((company) => company.isNotEmpty)
        .toSet()
        .toList();
    final submitterName = (report['submitter_name'] ?? '').toString().trim();
    final createdAt = DateTime.tryParse(
      (report['created_at'] ?? '').toString(),
    )?.toLocal();
    final dateLabel = createdAt == null
        ? 'Not dated'
        : '${createdAt.day.toString().padLeft(2, '0')} ${_month(createdAt.month)} ${createdAt.year}';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFEAEAEA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      submitterName.isNotEmpty
                          ? submitterName
                          : 'Expense report',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  RequestStatusBadge(status: status),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: Color(0xFF333333),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                (report['allocation_name'] ?? 'Cash allocation').toString(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF666666),
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (parentCompanies.isNotEmpty)
                Text(
                  'Parent company: ${parentCompanies.join(', ')}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF666666),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              Text(
                'Remaining ${_money(report['remaining_minor'], currencyCode)}',
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF555555),
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (status == 'returned_for_correction') ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFF3D3B1)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Admin comment',
                        style: TextStyle(
                          color: Color(0xFF8A4B08),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        reviewComment.isEmpty
                            ? 'No comments added by admin'
                            : reviewComment,
                        style: const TextStyle(
                          color: Color(0xFF5C3B1E),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 7),
              Text(
                '$count ${count == 1 ? 'expense item' : 'expense items'}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF888888)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    _money(report['total_minor'], currencyCode),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF111111),
                    ),
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 13,
                    color: Color(0xFF888888),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    dateLabel,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF888888),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Color(0xFF999999),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _money(dynamic minor, String currencyCode) {
    final amount = minor is num
        ? minor.toInt().abs()
        : (int.tryParse(minor?.toString() ?? '') ?? 0).abs();
    final whole = amount ~/ 100;
    final grouped = whole.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
    return '$currencyCode $grouped.${(amount % 100).toString().padLeft(2, '0')}';
  }

  static String _month(int month) => const [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ][month - 1];
}

class _MessageState extends StatelessWidget {
  const _MessageState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: Color(0xFFEDEDED),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 31, color: const Color(0xFF555555)),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: Color(0xFF111111),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                height: 1.45,
                color: Color(0xFF888888),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF111111),
                  foregroundColor: Colors.white,
                ),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
