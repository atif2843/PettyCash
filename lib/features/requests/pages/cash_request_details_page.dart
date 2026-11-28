import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../data/cash_request_repository.dart';
import '../models/cash_request.dart';
import '../widgets/request_status_badge.dart';
import 'cash_request_form_page.dart';

class CashRequestDetailsPage extends StatefulWidget {
  const CashRequestDetailsPage({
    super.key,
    required this.repository,
    required this.requestId,
    required this.canCreateRequests,
    this.canReviewRequests = false,
  });

  final CashRequestRepository repository;
  final String requestId;
  final bool canCreateRequests;
  final bool canReviewRequests;

  @override
  State<CashRequestDetailsPage> createState() => _CashRequestDetailsPageState();
}

class _CashRequestDetailsPageState extends State<CashRequestDetailsPage> {
  late Future<_DetailsData> _detailsFuture;
  late final CashlySyncSubscription _syncSubscription;
  bool _isDeciding = false;

  @override
  void initState() {
    super.initState();
    _detailsFuture = _load();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.repository.organizationId,
      category: CashlySyncCategory.requestDetails,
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

  Future<_DetailsData> _load() async {
    final results = await Future.wait([
      widget.repository.fetchRequest(widget.requestId),
      widget.repository.fetchApprovals(widget.requestId),
      widget.repository.fetchAttachments(widget.requestId),
    ]);
    return _DetailsData(
      request: results[0] as CashRequest,
      approvals: results[1] as List<Map<String, dynamic>>,
      attachments: results[2] as List<Map<String, dynamic>>,
    );
  }

  Future<void> _refresh() async {
    final future = _load();
    setState(() {
      _detailsFuture = future;
    });
    try {
      await future;
    } catch (error, stackTrace) {
      debugPrint('[RequestDetails] refresh failed: $error\n$stackTrace');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: const Color(0xFF111111),
        elevation: 0,
        title: const Text(
          'Request details',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
      ),
      body: ResponsiveContent(
        maxWidth: 1100,
        child: FutureBuilder<_DetailsData>(
          future: _detailsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(color: Color(0xFF111111)),
              );
            }
            if (snapshot.hasError) {
              return RefreshableMessage(
                onRefresh: _refresh,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 42),
                      const SizedBox(height: 12),
                      const Text(
                        'Unable to load request details',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        snapshot.error.toString(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF888888)),
                      ),
                      const SizedBox(height: 15),
                      OutlinedButton(
                        onPressed: _refresh,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              );
            }

            final data = snapshot.data!;
            final request = data.request;
            final hasReturnDecision = data.approvals.any(
              (approval) => approval['decision'] == 'returned_for_correction',
            );
            return RefreshIndicator(
              onRefresh: _refresh,
              color: const Color(0xFF111111),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                children: [
                  _AmountHeader(request: request),
                  const SizedBox(height: 15),
                  _InfoCard(
                    title: 'Request information',
                    children: [
                      if (widget.canReviewRequests)
                        _InfoRow('Requested by', request.requesterName),
                      _InfoRow('Purpose', request.purpose),
                      _InfoRow('Category', request.category ?? 'Not specified'),
                      _InfoRow(
                        'Required by',
                        request.neededBy == null
                            ? 'Not specified'
                            : _date(request.neededBy!),
                      ),
                      _InfoRow('Created', _date(request.createdAt)),
                      if (request.submittedAt != null)
                        _InfoRow('Submitted', _date(request.submittedAt!)),
                    ],
                  ),
                  if (request.status == 'returned_for_correction' &&
                      !hasReturnDecision) ...[
                    const SizedBox(height: 15),
                    const _InfoCard(
                      title: 'Admin comment',
                      children: [
                        Text(
                          'No comments added by admin',
                          style: TextStyle(
                            color: Color(0xFF555555),
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 15),
                  _InfoCard(
                    title: 'Approval history',
                    children: [
                      if (data.approvals.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'No approval activity yet.',
                            style: TextStyle(
                              color: Color(0xFF888888),
                              fontSize: 13,
                            ),
                          ),
                        )
                      else
                        ...data.approvals.map(
                          (approval) => _ApprovalItem(approval: approval),
                        ),
                    ],
                  ),
                  const SizedBox(height: 15),
                  _InfoCard(
                    title: 'Supporting documents',
                    children: [
                      if (data.attachments.isEmpty)
                        const Text(
                          'No documents attached.',
                          style: TextStyle(
                            color: Color(0xFF888888),
                            fontSize: 13,
                          ),
                        )
                      else
                        ...data.attachments.map(
                          (attachment) => _AttachmentItem(
                            attachment: attachment,
                            onTap: () => _openAttachment(attachment),
                          ),
                        ),
                    ],
                  ),
                  if (widget.canReviewRequests &&
                      request.status == 'pending_approval') ...[
                    const SizedBox(height: 18),
                    const Text(
                      'Review decision',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: _isDeciding
                            ? null
                            : () => _submitDecision('approved'),
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('Approve request'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF16794A),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isDeciding
                                ? null
                                : () => _submitDecision(
                                    'returned_for_correction',
                                  ),
                            child: const Text('Return for changes'),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isDeciding
                                ? null
                                : () => _submitDecision('rejected'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFB42318),
                              side: const BorderSide(color: Color(0xFFE7B7B3)),
                            ),
                            child: const Text('Reject'),
                          ),
                        ),
                      ],
                    ),
                    if (_isDeciding) ...[
                      const SizedBox(height: 12),
                      const Center(child: CircularProgressIndicator()),
                    ],
                  ],
                  if (widget.canCreateRequests && request.canEdit) ...[
                    const SizedBox(height: 18),
                    SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: () => _edit(request),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Edit request'),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF111111),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _submitDecision(String decision) async {
    final commentsController = TextEditingController();
    final needsComment = decision != 'approved';
    final title = switch (decision) {
      'approved' => 'Approve request?',
      'rejected' => 'Reject request?',
      _ => 'Return for correction?',
    };

    final comments = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: commentsController,
          autofocus: true,
          maxLines: 3,
          maxLength: 2000,
          decoration: InputDecoration(
            labelText: needsComment
                ? 'Reason (required)'
                : 'Comment (optional)',
            hintText: needsComment
                ? 'Explain what needs to change'
                : 'Add an optional note',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = commentsController.text.trim();
              if (needsComment && value.isEmpty) return;
              Navigator.pop(dialogContext, value);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    commentsController.dispose();
    if (comments == null || !mounted) return;

    setState(() => _isDeciding = true);
    try {
      await widget.repository.decideRequest(
        requestId: widget.requestId,
        decision: decision,
        comments: comments.isEmpty ? null : comments,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Request decision saved.')));
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _isDeciding = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to save decision: $error')),
        );
      }
    }
  }

  Future<void> _edit(CashRequest request) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CashRequestFormPage(
          repository: widget.repository,
          request: request,
        ),
      ),
    );
    if (changed == true) {
      await _refresh();
      if (mounted) Navigator.of(context).pop(true);
    }
  }

  Future<void> _openAttachment(Map<String, dynamic> attachment) async {
    try {
      final url = await widget.repository.createAttachmentUrl(
        attachment['storage_path'].toString(),
      );
      final launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        _showError('Could not open this attachment on your device.');
      }
    } catch (error) {
      if (mounted) _showError(error.toString());
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  static String _date(DateTime value) {
    final date = value.toLocal();
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }
}

class _DetailsData {
  const _DetailsData({
    required this.request,
    required this.approvals,
    required this.attachments,
  });

  final CashRequest request;
  final List<Map<String, dynamic>> approvals;
  final List<Map<String, dynamic>> attachments;
}

class _AmountHeader extends StatelessWidget {
  const _AmountHeader({required this.request});
  final CashRequest request;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(21),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        borderRadius: BorderRadius.circular(21),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'REQUEST AMOUNT',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 10,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              RequestStatusBadge(status: request.status),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _formatSar(request.amountMinor),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 30,
              letterSpacing: -0.8,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            request.requestNumber,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  static String _formatSar(int minor) {
    final whole = minor ~/ 100;
    final fraction = (minor % 100).toString().padLeft(2, '0');
    final grouped = whole.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
    return 'SAR $grouped.$fraction';
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.children});
  final String title;
  final List<Widget> children;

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
          Text(
            title,
            style: const TextStyle(
              color: Color(0xFF111111),
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 13),
          ...children,
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF888888), fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: Color(0xFF222222),
                fontSize: 12,
                height: 1.4,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ApprovalItem extends StatelessWidget {
  const _ApprovalItem({required this.approval});
  final Map<String, dynamic> approval;

  @override
  Widget build(BuildContext context) {
    final decision = (approval['decision'] ?? '').toString();
    final comments = (approval['comments'] ?? '').toString().trim();
    final showComment =
        comments.isNotEmpty || decision == 'returned_for_correction';
    final date = DateTime.tryParse((approval['decided_at'] ?? '').toString());
    return Container(
      margin: const EdgeInsets.only(bottom: 13),
      padding: const EdgeInsets.only(left: 13),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: Color(0xFFDDDDDD), width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _pretty(decision),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: Color(0xFF222222),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Approval level ${approval['approval_level'] ?? 1}'
            ' · Round ${approval['approval_round'] ?? 1}'
            '${date == null ? '' : ' · ${_date(date)}'}',
            style: const TextStyle(color: Color(0xFF888888), fontSize: 11),
          ),
          if (showComment) ...[
            const SizedBox(height: 7),
            Text(
              comments.isEmpty ? 'No comments added by admin' : comments,
              style: const TextStyle(
                color: Color(0xFF555555),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _pretty(String value) => value
      .replaceAll('_', ' ')
      .split(' ')
      .map((part) {
        if (part.isEmpty) return part;
        return '${part[0].toUpperCase()}${part.substring(1)}';
      })
      .join(' ');

  static String _date(DateTime value) {
    final date = value.toLocal();
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }
}

class _AttachmentItem extends StatelessWidget {
  const _AttachmentItem({required this.attachment, required this.onTap});

  final Map<String, dynamic> attachment;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = (attachment['original_filename'] ?? 'Attachment').toString();
    final size = attachment['size_bytes'] is num
        ? (attachment['size_bytes'] as num).toInt()
        : int.tryParse('${attachment['size_bytes']}') ?? 0;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const CircleAvatar(
        backgroundColor: Color(0xFFF0F0F0),
        child: Icon(Icons.insert_drive_file_outlined, color: Color(0xFF333333)),
      ),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${(size / 1024).ceil()} KB',
        style: const TextStyle(fontSize: 10, color: Color(0xFF888888)),
      ),
      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
      onTap: onTap,
    );
  }
}
