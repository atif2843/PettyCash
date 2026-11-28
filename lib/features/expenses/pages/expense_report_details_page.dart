import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/sync/cashly_sync_service.dart';
import '../../../core/widgets/responsive_content.dart';
import '../../../core/widgets/refreshable_message.dart';

import '../../requests/widgets/request_status_badge.dart';

class ExpenseReportDetailsPage extends StatefulWidget {
  const ExpenseReportDetailsPage({
    super.key,
    required this.organizationId,
    required this.reportId,
    required this.currentUserId,
    required this.canReviewReports,
    this.canReadSubmitterProfile = false,
    this.initialSubmitterName,
    this.currencyCode = 'SAR',
  });

  final String organizationId;
  final String reportId;
  final String currentUserId;
  final bool canReviewReports;
  final bool canReadSubmitterProfile;
  final String? initialSubmitterName;
  final String currencyCode;

  @override
  State<ExpenseReportDetailsPage> createState() =>
      _ExpenseReportDetailsPageState();
}

class _ExpenseReportDetailsPageState extends State<ExpenseReportDetailsPage> {
  late Future<_ExpenseDetails> _detailsFuture;
  late final CashlySyncSubscription _syncSubscription;
  bool _reviewing = false;

  static const Color _ink = Color(0xFF111111);
  static const Color _muted = Color(0xFF888888);

  @override
  void initState() {
    super.initState();
    _detailsFuture = _load();
    _syncSubscription = CashlySyncService.instance.listen(
      organizationId: widget.organizationId,
      category: CashlySyncCategory.expenseDetails,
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

  Future<_ExpenseDetails> _load() async {
    final client = Supabase.instance.client;
    var reportQuery = client
        .from('expense_reports')
        .select(
          'id, organization_id, submitted_by, status, total_minor, '
          'returned_cash_minor, submitted_at, reviewed_at, created_at, '
          'review_comments',
        )
        .eq('organization_id', widget.organizationId)
        .eq('id', widget.reportId);
    if (!widget.canReviewReports) {
      reportQuery = reportQuery.eq('submitted_by', widget.currentUserId);
    }
    final report = await reportQuery.single();

    final lines = await client
        .from('expense_lines')
        .select(
          'id, category, parent_company, vat_amount_minor, description, '
          'amount_minor, expense_date, merchant, created_at',
        )
        .eq('organization_id', widget.organizationId)
        .eq('expense_report_id', widget.reportId)
        .order('expense_date', ascending: false);

    final lineMaps = (lines as List)
        .map((line) => Map<String, dynamic>.from(line as Map))
        .toList();
    for (final line in lineMaps) {
      final attachments = await client
          .from('attachments')
          .select('id, storage_path, original_filename, mime_type')
          .eq('organization_id', widget.organizationId)
          .eq('expense_line_id', line['id'].toString())
          .order('created_at');
      line['attachments'] = (attachments as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
    }

    var submitterName =
        widget.initialSubmitterName ??
        (widget.canReviewReports ? 'Employee' : 'You');
    if (widget.canReadSubmitterProfile) {
      final profile = await client
          .from('profiles')
          .select('full_name')
          .eq('id', report['submitted_by'].toString())
          .maybeSingle();
      submitterName = (profile?['full_name'] ?? 'Employee').toString();
    }

    return _ExpenseDetails(
      report: Map<String, dynamic>.from(report),
      lines: lineMaps,
      submitterName: submitterName,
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
      debugPrint('[ExpenseDetails] refresh failed: $error\n$stackTrace');
    }
  }

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _money(dynamic minor) {
    final amount = _asInt(minor);
    final whole = (amount.abs() ~/ 100).toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    final fraction = (amount.abs() % 100).toString().padLeft(2, '0');
    return '${amount < 0 ? '-' : ''}${widget.currencyCode} $whole.$fraction';
  }

  String _date(dynamic value) {
    if (value == null) return 'Not available';
    final parsed = DateTime.tryParse(value.toString());
    if (parsed == null) return value.toString();
    final date = parsed.toLocal();
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  Future<void> _reviewReport(String decision) async {
    final commentsController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final decisionLabel = switch (decision) {
      'approved' => 'Approve expense report',
      'rejected' => 'Reject expense report',
      _ => 'Return for correction',
    };
    final commentsRequired = decision != 'approved';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(decisionLabel),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: commentsController,
            maxLines: 4,
            maxLength: 2000,
            decoration: InputDecoration(
              labelText: commentsRequired
                  ? 'Comments (required)'
                  : 'Comments (optional)',
              hintText: commentsRequired
                  ? 'Explain the reason to the employee'
                  : 'Add an optional review note',
              border: const OutlineInputBorder(),
            ),
            validator: (value) =>
                commentsRequired && (value == null || value.trim().isEmpty)
                ? 'Please provide a comment.'
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(dialogContext, true);
            },
            child: Text(decisionLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      commentsController.dispose();
      return;
    }

    setState(() => _reviewing = true);
    try {
      await Supabase.instance.client.rpc(
        'review_expense_report',
        params: {
          'p_report_id': widget.reportId,
          'p_decision': decision,
          'p_comments': commentsController.text.trim().isEmpty
              ? null
              : commentsController.text.trim(),
        },
      );
      commentsController.dispose();
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      commentsController.dispose();
      if (mounted) {
        setState(() => _reviewing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not review expense report: $error')),
        );
      }
    }
  }

  Future<void> _openReceiptUrl(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) throw Exception('Invalid receipt URL.');
    // url_launcher is already used by the Cashly request detail workflow.
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) throw Exception('No app could open this receipt.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: _ink,
        elevation: 0,
        title: const Text(
          'Expense details',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
      ),
      body: ResponsiveContent(
        maxWidth: 1100,
        child: FutureBuilder<_ExpenseDetails>(
          future: _detailsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(
                child: CircularProgressIndicator(color: _ink),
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
                        'Unable to load expense details',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        snapshot.error.toString(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                      const SizedBox(height: 14),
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
            final report = data.report;
            final status = (report['status'] ?? 'draft').toString();
            final hasReceiptAttachments = data.lines.any(
              (line) => (line['attachments'] as List? ?? const []).isNotEmpty,
            );
            return RefreshIndicator(
              onRefresh: _refresh,
              color: _ink,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                children: [
                  Container(
                    padding: const EdgeInsets.all(21),
                    decoration: BoxDecoration(
                      color: _ink,
                      borderRadius: BorderRadius.circular(21),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'EXPENSE TOTAL',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10,
                                  letterSpacing: 1.2,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            RequestStatusBadge(status: status),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _money(report['total_minor']),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 30,
                            letterSpacing: -0.8,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Expense report',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  _DetailsCard(
                    title: 'Report information',
                    children: [
                      if (widget.canReviewReports)
                        _DetailRow(
                          label: 'Submitted by',
                          value: data.submitterName,
                        ),
                      _DetailRow(
                        label: 'Created',
                        value: _date(report['created_at']),
                      ),
                      _DetailRow(
                        label: 'Submitted',
                        value: _date(report['submitted_at']),
                      ),
                      if (report['reviewed_at'] != null)
                        _DetailRow(
                          label: 'Reviewed',
                          value: _date(report['reviewed_at']),
                        ),
                      if (report['returned_cash_minor'] != null &&
                          _asInt(report['returned_cash_minor']) > 0)
                        _DetailRow(
                          label: 'Cash returned',
                          value: _money(report['returned_cash_minor']),
                        ),
                    ],
                  ),
                  if (report['status'] == 'returned_for_correction' ||
                      (report['review_comments'] ?? '')
                          .toString()
                          .trim()
                          .isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _DetailsCard(
                      title: 'Review comments',
                      children: [
                        Text(
                          (report['review_comments'] ?? '')
                                  .toString()
                                  .trim()
                                  .isEmpty
                              ? 'No comments added by admin'
                              : report['review_comments'].toString(),
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: _ink,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  _DetailsCard(
                    title: 'Expense items (${data.lines.length})',
                    children: [
                      if (data.lines.isEmpty)
                        const Text(
                          'No expense items found in this report.',
                          style: TextStyle(color: _muted, fontSize: 13),
                        )
                      else
                        ...data.lines.map((line) {
                          final description = (line['description'] ?? 'Expense')
                              .toString();
                          final merchant = (line['merchant'] ?? '').toString();
                          final parentCompany = (line['parent_company'] ?? '')
                              .toString()
                              .trim();
                          final vatAmount =
                              (line['vat_amount_minor'] as num?)?.toInt() ?? 0;
                          final metadata = [
                            (line['category'] ?? 'Uncategorised').toString(),
                            _date(line['expense_date']),
                            if (parentCompany.isNotEmpty) parentCompany,
                          ].join(' · ');
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 9),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF3F3F3),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: const Icon(
                                    Icons.receipt_long_outlined,
                                    size: 18,
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        description,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                      if (merchant.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          merchant,
                                          style: const TextStyle(
                                            color: _muted,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 3),
                                      Text(
                                        metadata,
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 10,
                                        ),
                                      ),
                                      if (vatAmount > 0) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          'VAT included: ${_money(vatAmount)}',
                                          style: const TextStyle(
                                            color: _muted,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _money(line['amount_minor']),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                  if (data.lines.any(
                    (line) =>
                        (line['attachments'] as List? ?? const []).isNotEmpty,
                  )) ...[
                    const SizedBox(height: 14),
                    _DetailsCard(
                      title: 'Receipts',
                      children: [
                        ...data.lines.expand(
                          (
                            line,
                          ) => (line['attachments'] as List? ?? const []).map((
                            raw,
                          ) {
                            final attachment = Map<String, dynamic>.from(
                              raw as Map,
                            );
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.attach_file,
                                color: _muted,
                              ),
                              title: Text(
                                (attachment['original_filename'] ?? 'Receipt')
                                    .toString(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                (attachment['mime_type'] ?? 'File').toString(),
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: _muted,
                                ),
                              ),
                              trailing: IconButton(
                                icon: const Icon(Icons.open_in_new, size: 18),
                                onPressed: () async {
                                  try {
                                    final url = await Supabase
                                        .instance
                                        .client
                                        .storage
                                        .from('receipts')
                                        .createSignedUrl(
                                          attachment['storage_path'].toString(),
                                          300,
                                        );
                                    if (!context.mounted) return;
                                    // Open the short-lived private receipt URL in the browser.
                                    await _openReceiptUrl(context, url);
                                  } catch (error) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Unable to open receipt: $error',
                                          ),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                            );
                          }),
                        ),
                      ],
                    ),
                  ],
                  if (widget.canReviewReports &&
                      status == 'submitted' &&
                      report['submitted_by']?.toString() !=
                          widget.currentUserId) ...[
                    const SizedBox(height: 18),
                    _DetailsCard(
                      title: 'Review decision',
                      children: [
                        const Text(
                          'Review the expense items and attached receipts before making a decision.',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _reviewing
                                ? null
                                : () => _reviewReport('approved'),
                            icon: const Icon(Icons.check_circle_outline),
                            label: const Text('Approve expenses'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF176B43),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                            ),
                          ),
                        ),
                        if (!hasReceiptAttachments) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _reviewing
                                  ? null
                                  : () => _reviewReport(
                                      'returned_for_correction',
                                    ),
                              icon: const Icon(Icons.edit_note_outlined),
                              label: const Text('Return for correction'),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 8),
                          const Text(
                            'Return for correction is unavailable because this report has receipt attachments and the current employee editing workflow cannot replace attached expense lines.',
                            style: TextStyle(
                              color: _muted,
                              fontSize: 11,
                              height: 1.4,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton.icon(
                            onPressed: _reviewing
                                ? null
                                : () => _reviewReport('rejected'),
                            icon: const Icon(
                              Icons.cancel_outlined,
                              color: Color(0xFF9B2E2E),
                            ),
                            label: const Text(
                              'Reject report',
                              style: TextStyle(color: Color(0xFF9B2E2E)),
                            ),
                          ),
                        ),
                      ],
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
}

class _ExpenseDetails {
  const _ExpenseDetails({
    required this.report,
    required this.lines,
    required this.submitterName,
  });

  final Map<String, dynamic> report;
  final List<Map<String, dynamic>> lines;
  final String submitterName;
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: const Color(0xFFEAEAEA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(color: Color(0xFF888888), fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
