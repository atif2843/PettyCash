import 'package:flutter/material.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../data/cash_request_repository.dart';
import '../models/cash_request.dart';
import '../widgets/request_card.dart';
import 'cash_request_form_page.dart';
import 'cash_request_details_page.dart';

class RequestsPage extends StatefulWidget {
  const RequestsPage({
    super.key,
    required this.organizationId,
    required this.requesterId,
    required this.canCreateRequests,
    this.requesterName = '',
    this.canReviewRequests = false,
  });

  final String organizationId;
  final String requesterId;
  final bool canCreateRequests;
  final String requesterName;
  final bool canReviewRequests;

  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  static const Color ink = Color(0xFF111111);
  late final CashRequestRepository _repository;
  late Future<List<CashRequest>> _requestsFuture;
  late final CashlySyncSubscription _syncSubscription;

  String _filter = 'All';
  String _search = '';

  static const filters = [
    'All',
    'Pending',
    'Approved',
    'Disbursed',
    'Needs changes',
    'Rejected',
    'Draft',
  ];

  @override
  void initState() {
    super.initState();
    _repository = CashRequestRepository(
      organizationId: widget.organizationId,
      requesterId: widget.requesterId,
      requesterName: widget.requesterName,
    )..canReviewRequests = widget.canReviewRequests;
    _requestsFuture = _repository.fetchMyRequests();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.requests,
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
    final future = _repository.fetchMyRequests();
    setState(() {
      _requestsFuture = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[Requests] refresh failed: $error\n$stackTrace');
    }
  }

  bool _matchesFilter(CashRequest request) {
    final status = request.status.toLowerCase();
    switch (_filter) {
      case 'Pending':
        return status == 'pending_approval' || status == 'submitted';
      case 'Approved':
        return status == 'approved' ||
            status == 'partially_disbursed' ||
            status == 'closed';
      case 'Disbursed':
        return status == 'disbursed';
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
                                widget.canReviewRequests
                                    ? 'Requests to review'
                                    : 'My requests',
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                widget.canReviewRequests
                                    ? 'Review cash requests from your organization'
                                    : 'Track your petty cash requests',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF888888),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.canCreateRequests)
                          SizedBox(
                            height: 46,
                            child: FilledButton.icon(
                              onPressed: _createRequest,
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
                    const SizedBox(height: 18),
                    TextField(
                      onChanged: (value) =>
                          setState(() => _search = value.trim()),
                      decoration: InputDecoration(
                        hintText: widget.canReviewRequests
                            ? 'Search by employee, request number or purpose'
                            : 'Search requests',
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
                        itemCount: filters.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final item = filters[index];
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
                child: FutureBuilder<List<CashRequest>>(
                  future: _requestsFuture,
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
                          title: 'Could not load requests',
                          message: _friendlyError(snapshot.error),
                          actionLabel: 'Try again',
                          onAction: _refresh,
                        ),
                      );
                    }

                    final all = snapshot.data ?? const <CashRequest>[];
                    final filtered = all.where((request) {
                      final query = _search.toLowerCase();
                      final matchesSearch =
                          query.isEmpty ||
                          request.requestNumber.toLowerCase().contains(query) ||
                          request.purpose.toLowerCase().contains(query) ||
                          request.requesterName.toLowerCase().contains(query) ||
                          (request.category ?? '').toLowerCase().contains(
                            query,
                          );
                      return _matchesFilter(request) && matchesSearch;
                    }).toList();

                    if (all.isEmpty) {
                      return RefreshableMessage(
                        onRefresh: _refresh,
                        child: _MessageState(
                          icon: Icons.request_quote_outlined,
                          title: 'No requests yet',
                          message: widget.canCreateRequests
                              ? 'Create your first cash request to get started.'
                              : widget.canReviewRequests
                              ? 'No employee requests are available to review.'
                              : 'Your cash requests will appear here.',
                          actionLabel: widget.canCreateRequests
                              ? 'Create request'
                              : null,
                          onAction: widget.canCreateRequests
                              ? _createRequest
                              : null,
                        ),
                      );
                    }

                    if (filtered.isEmpty) {
                      return RefreshableMessage(
                        onRefresh: _refresh,
                        child: const _MessageState(
                          icon: Icons.search_off_rounded,
                          title: 'No matching requests',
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
                        itemBuilder: (context, index) {
                          final request = filtered[index];
                          return RequestCard(
                            request: request,
                            onTap: () => _openDetails(request),
                          );
                        },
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

  Future<void> _createRequest() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CashRequestFormPage(repository: _repository),
      ),
    );
    if (changed == true) _refresh();
  }

  Future<void> _openDetails(CashRequest request) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CashRequestDetailsPage(
          repository: _repository,
          requestId: request.id,
          canCreateRequests: widget.canCreateRequests,
          canReviewRequests: widget.canReviewRequests,
        ),
      ),
    );
    if (changed == true) _refresh();
  }

  static String _friendlyError(Object? error) {
    final value = error?.toString() ?? 'Unknown error';
    if (value.contains('permission') || value.contains('row-level')) {
      return 'You do not have permission to view these requests. Please contact your administrator.';
    }
    return value.replaceFirst('Exception: ', '');
  }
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
